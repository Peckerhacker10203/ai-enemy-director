local intelligence=require('field.intelligence')
local colonies=require('campaign.colonies')
local recruits=require('field.recruitment')
local flow=require('field.recruitment_flow')
local contacts=require('field.contact_map')
local bridge=require('inference.map_session')
local combat=require('field.engagements')
local fronts=require('campaign.front_recruits')
local battle=require('field.battle')
local brood=require('campaign.brood')
local kinds=require('campaign.mission_kinds')
local units=require('campaign.brood_units')
local arrival=require('field.arrival')
local retry=require('field.command_retry')
local deadlines=require('field.deadlines')
local bases=require('field.bases')
local funnel=require('field.funnel')
local trail=require('field.trail')
local budget=require('campaign.wave_budget')
local ordered=require('field.ordered')
local missions={}

local function near(a,b,radius)
  local x,y=a.x-b.x,a.y-b.y
  return x*x+y*y<=radius*radius
end

-- An outbound lead or assault fights its way in as a vanilla attack group
-- does (R81): attack_area, distraction by_enemy, so the group attacks the
-- enemies in its way and around the point. At the goal the area has radius
-- 16; at a gap or confirmed approach on the way (R86) it never reaches into
-- the reach of a turret the base has seen, so the group answers fire there
-- without clearing the defended line. Every other walk, and a lead's way
-- home, passes by what it sees.
local fight_radius=16
missions.fight_radius=fight_radius
local function fighting(op)
  return op.spec.kind=='lead' and op.field_notes and op.field_notes.stage=='out'
end

local function fight_area(op,point)
  local goal=not op.spec.final_position or op.field_notes.next_position
  if goal then return fight_radius end
  local radius=fight_radius
  local book=bases.book(combat.state(),op.nest)
  for _,t in ipairs(book and book.defenses or {}) do
    radius=math.min(radius,math.sqrt((t.position.x-point.x)^2+(t.position.y-point.y)^2)-t.reach)
  end
  return math.max(1,math.floor(radius))
end

local function march(op,point)
  op.command_point={x=point.x,y=point.y}
  op.walk_completed=nil
  if kinds.follows_trail(op.spec.kind) and op.scout.valid then
    op.walk_from={x=op.scout.position.x,y=op.scout.position.y}
  end
  if fighting(op) then
    op.command_radius=fight_area(op,point)
    op.group.set_command{type=defines.command.attack_area,destination=op.command_point,radius=op.command_radius,
      distraction=defines.distraction.by_enemy}
  else
    op.command_radius=nil
    op.group.set_command{type=defines.command.go_to_location,destination=op.command_point,radius=2,
      distraction=defines.distraction.none}
  end
  op.group.start_moving()
end

local function reissue(op)
  march(op,op.command_point)
  return true
end

-- Between two walks a unit group holds no command, and its members fall back
-- to attacking what they see. A scout sees 40 tiles, past every turret's
-- reach + 8, and walks straight at the turret; on Factorio 2.1 the group then
-- attacks the distraction and no new walk ends it. A reconnaissance party's
-- members follow the group with a distraction of their own, none, from the
-- moment the group forms. A party handed over to an operation follows its
-- group's distraction again, as any member that joined a group.
local function follow(op,distraction,own)
  for _,unit in ipairs(op.group.members) do
    unit.commandable.set_command{type=defines.command.group,group=op.group,distraction=distraction,
      use_group_distraction=not own}
  end
end

local function steady(op)
  if kinds.is_recon(op.spec.kind) then follow(op,defines.distraction.none,true) end
end

-- A new leg ends an observation stop left by an unreachable waypoint.
local function walk(op,position)
  op.destination={x=position.x,y=position.y}
  op.approaches,op.last_approach=0,nil
  if op.field_notes then op.field_notes.stop=nil end
  retry.forget(op)
  march(op,op.destination)
end

local function homeward(op)
  return op.field_notes and op.field_notes.stage=='home'
end

-- Home and a relay's receiving nest are points next to a spawner.
local function nest_leg(op)
  return homeward(op) or op.spec.kind=='relay'
end

-- A trail point on the way home, before the walk to the nest itself.
local function trail_point(op)
  return kinds.follows_trail(op.spec.kind) and op.field_notes.stage=='back'
end

-- A trail party's walk that completed without moving its scout by a tile
-- toward a point more than a tile away left the scout behind a group the
-- engine considers arrived, and a re-walk will not move it. The second such
-- walk in a row to the same point, within the same tile, is a stall,
-- whether or not the group's walk counts as an arrival: a point planned
-- again from a scout that moved under a tile lies under a tile apart. A walk
-- to where the scout stands is none. Each completed walk is judged once.
local function stalled(op,unit)
  local from=op.walk_from
  if not (op.walk_completed and from) then return false end
  op.walk_from=nil
  local p,still=op.destination,op.still
  if near(p,from,1) or not near(unit.position,from,1) then
    op.still=nil
    return false
  end
  if still and near(still,p,1) then
    op.still=nil
    return true
  end
  op.still={x=p.x,y=p.y}
  return false
end

-- A carrier reports to its base at the living member nearest to it, which
-- becomes the nest the trip answers to.
local function walk_home(s,op,unit)
  op.nest=bases.home(s,bases.get(s,op.base),unit) or op.nest
  walk(op,arrival.home_point(op.nest,unit))
end

-- When the nest a trip answers to dies or goes dormant, the trip answers to
-- the nearest living member of its base; a homeward walk turns there.
local function answering(s,op,unit)
  if op.nest.valid and op.nest.active then return true end
  local other=bases.home(s,bases.get(s,op.base),unit)
  if not other then return false end
  op.nest=other
  if homeward(op) then walk_home(s,op,unit) end
  return true
end

-- A completed walk can leave the courier outside the arrival radius, short of
-- a destination inside a building or a spawner. Walk again, at most three
-- times per leg, to the nearest tile next to the destination the courier can
-- stand on. The search stays inside the courier's own sight.
local function close_distance(op,unit,tick)
  if op.group.command or (op.approaches or 0)>=3 or (op.last_approach and tick-op.last_approach<60) then return end
  local p=op.destination
  local dx,dy=p.x-unit.position.x,p.y-unit.position.y
  if math.sqrt(dx*dx+dy*dy)+8>units.sight(unit) then return end
  local reachable=unit.surface.find_non_colliding_position(unit.name,p,8,1)
  if not reachable then return end
  op.approaches,op.last_approach=(op.approaches or 0)+1,tick
  retry.forget(op)
  march(op,reachable)
end

local function owned(op)
  local g=op.group
  if not (g.valid and g.is_script_driven and not g.parent_group and g.unique_id==op.id) then return false end
  if op.large_lead then
    for _,member in ipairs(g.members) do if not op.recruits[member.unit_number] then return false end end
  end
  local command=g.command
  if not command then return true end
  local walk=command.type==defines.command.go_to_location or command.type==defines.command.attack_area and fighting(op)
  return walk and command.destination and near(command.destination,op.command_point or op.destination,0.01)
end

missions.owned=owned
missions.deadline=deadlines.at

-- A scout that leaves its party alive goes back to its nest's stock.
local function release(op,tick)
  local u=op.scout
  if u and u.valid and units.is_scout(u.name) and not u.commandable.parent_group then brood.release(u,tick) end
end

-- The deadline covers the planned walk in straight legs: from the given
-- point out through the departure and any final position, then home.
local function schedule(op,from,departure,tick)
  local path={from}
  if departure then
    path[#path+1]=departure
    if op.spec.final_position then path[#path+1]=op.spec.final_position end
  end
  path[#path+1]=op.origin
  op.deadline=missions.deadline(deadlines.length(path),deadlines.pace(op.group.members),tick)
end

-- A party led by a stocked scout forms only with the scout in it; the scout
-- carries the trip's notes.
local function stocked_party(nest,stocked,party)
  local group,_,count=recruits.form(nest,party,#party)
  if not group then return end
  if stocked.commandable.parent_group~=group then
    group.destroy()
    return
  end
  return group,stocked,count
end

-- A trail takes the nest's stocked scout. An escort adds up to four ordinary
-- units of the nest, no more than the bank and the recruit limit pay for, so
-- the booking accepts every group that forms; it needs at least one. A
-- stocked scout that cannot join leaves the trip to the next one by unit
-- number; when none can, nothing launches.
local function trail_party(spec,rules)
  local scouts=brood.scouts(spec.nest)
  if #scouts==0 then return end
  local escorts={}
  if spec.kind=='escort' then
    local account=storage.fed_director
    local room=math.min(trail.escorts,rules.recruit_limit or 0,account and account.credits or 0)
    local free=recruits.free_units(spec.nest)
    local ordinary={}
    for _,u in ipairs(free) do if not units.is_siege(u.name) then ordinary[#ordinary+1]=u end end
    room=math.min(room,#ordinary,#free-(rules.garrison or (rules.reserve and 3 or 2)))
    if room<1 then return end
    for i=1,room do escorts[i]=ordinary[i] end
  end
  for _,stocked in ipairs(scouts) do
    local party={stocked}
    for _,u in ipairs(escorts) do party[#party+1]=u end
    local group,scout,count=stocked_party(spec.nest,stocked,party)
    if group then return group,scout,count end
  end
end

-- Other reconnaissance prefers a stocked scout of the nest and sends an
-- ordinary unit when none is stocked or the stocked scout cannot join.
local function recon_party(spec,limit,rules)
  local stocked=brood.take_scout(spec.nest)
  if stocked then
    local group,scout,count=stocked_party(spec.nest,stocked,{stocked})
    if group then return group,scout,count end
  end
  return recruits.recruit(spec.nest,limit,rules.garrison or (rules.reserve and 3 or 2))
end

-- Missions saved before deadlines were planned keep the old fixed limit.
function missions.migrate(s)
  for _,op in pairs(s and s.missions or {}) do
    if not op.deadline then op.deadline=op.started+3600 end
  end
end

function missions.launch(s,spec,rules,tick)
  if not intelligence.eligible(s,spec,tick,rules) then return end
  s.missions=s.missions or {}
  if spec.kind=='lead' and spec.contact_id and not combat.goal_available(s,spec.contact_id) then return end
  -- Reconnaissance recruits its own size; the main bank and its recruit limit pay fronts only.
  local limit=kinds.is_recon(spec.kind) and (spec.limit or 1) or math.min(spec.limit or 1,rules.recruit_limit)
  -- A lead recruits as a raid of its offered capacity; more than six muster first.
  local lead=spec.kind=='lead'
  local large=lead and spec.report and (spec.capacity or 0)>6
  local group,scout,count,front,requested_ranged
  if lead then
    local local_rules={}
    for key,value in pairs(rules) do local_rules[key]=value end
    local_rules.recruit_limit=limit
    -- An assault's lead leaves the units other assaults counted (R77f).
    if spec.assault then local_rules.claimed=fronts.assault_claims(s,bases.of(s,spec.nest).id) end
    if rules.defense_only or not colonies.raid_allowed(spec.nest,tick,rules) then return end
    group,scout,count,front,requested_ranged=fronts.recruit(s,spec.nest,spec.report,tick,local_rules,spec.capacity,spec)
  elseif kinds.follows_trail(spec.kind) then
    group,scout,count=trail_party(spec,rules)
  else
    group,scout,count=recon_party(spec,limit,rules)
  end
  if not group then return end
  local op={id=group.unique_id,group=group,scout=scout,spec=spec,nest=spec.nest,base=bases.of(s,spec.nest).id,cost=count,
    sector=contacts.sector(spec.nest.position),origin=spec.nest.position,started=tick,recruits={},deaths=0}
  op.large_lead=large
  if large and rules.experience~=false then
    local report=spec.report
    op.trial={sector=contacts.sector(report.position),front=front,objective=report.name,target_id=report.unit_number,
      requested_ranged=requested_ranged,
      roster=brood.roster(group.members),struck={},approach_losses=0,engaged_losses=0,
      started=tick,melee=0,ranged=0,dead_melee=0,dead_ranged=0,cost=count,
      uncertain=front=='unknown'}
  end
  for _,unit in ipairs(group.members) do
    local role=large and brood.role(unit.name)
    op.recruits[unit.unit_number]=role or true
    if op.trial then
      op.trial[role]=op.trial[role]+1
      op.trial.cost=op.trial.cost+brood.birth_cost(unit)
    end
  end
  local start=intelligence.begin(s,op,tick)
  if start and start.outcome then
    group.destroy()
    release(op,tick)
    return
  end
  steady(op)
  local departure=start and start.position or spec.position
  if large then
    battle.begin_muster(op,tick)
    op.destination,op.first_leg=op.battle.muster.point,departure
  elseif rules.difficulty=='easy' and spec.kind=='scout' then
    op.leave_after,op.first_leg=tick+180,departure
    walk(op,op.origin)
  else walk(op,departure) end
  -- A muster keeps its own deadline; the march is scheduled when it ends. A
  -- trail plans its whole route: twelve legs out and the trail back.
  if kinds.follows_trail(spec.kind) then op.deadline=missions.deadline(trail.route,deadlines.pace(group.members),tick)
  elseif not large then schedule(op,op.origin,departure,tick) end
  if lead then
    funnel.count("leads_mustered",1,"lead")
    if not large then funnel.count("leads_departed",1,"lead") end
  end
  s.missions[op.id]=op
  combat.touch(s,op.nest.unit_number)
  return op.id,count
end

-- A reconnaissance party counts as launched once its booking holds.
function missions.booked(s,id)
  local kind=s.missions[id].spec.kind
  funnel.count("recon_launched",1,kind)
  if kind=='escort' then funnel.count("escorts_launched",1,kind) end
end

-- The carrier stands at home at the end of its homeward walk.
local function at_home(op)
  return homeward(op) and arrival.reached(op,op.destination,true)
end

-- Reconnaissance that ends at home has returned, and so has a relay that
-- delivered its report to the receiving base. Its carrier lost, or its
-- deadline passed with the carrier away, the base records a lost route. Any
-- other end failed. A lead that ends here was never handed over.
local function finish(s,op,tick,outcome,reason)
  local kind=op.spec.kind
  if kinds.is_recon(kind) then
    -- A trip that ran out of time and still came home timed out; it is no loss.
    if outcome=='success' and (at_home(op) or kind=='relay') then funnel.count(op.overtime and "recon_timeout" or "recon_returned",1,kind)
    elseif reason=='carrier lost' or (reason=='mission deadline' and not at_home(op)) then
      intelligence.record_loss(s,op,tick)
    else funnel.count("recon_failed",1,kind) end
  elseif kind=='lead' then
    funnel.count("leads_failed",1,kind)
    -- Survivors of a mustered lead who come home after it took fire witnessed
    -- its march: its trial is recorded as a raid's is, with no damage at the
    -- goal, so the next raid or assault on that front can shift its mix. A
    -- lead that turned home unengaged teaches nothing.
    if op.trial and at_home(op) and ((op.deaths or 0)>0 or op.field_notes.hit) then
      local trial,report=op.trial,op.spec.report
      trial.observed,trial.damage,trial.destroyed=true,0,false
      trial.max_health,trial.initial_health=report.max_health,report.health
      brood.record(trial,tick)
    end
  end
  if op.large_lead then bridge.cancel('operation','muster:'..op.id) end
  local book=op.spec.kind=='probe' and bases.book(s,op.nest)
  local route=book and book.approved
  local confirmed=route and op.field_notes and op.field_notes.approach and route.seen==op.field_notes.approach.seen
    and route.target==op.spec.contact_id and route.target
  bridge.record(op.sector,outcome,tick,string.format('%s. %d committed. %s',op.spec.kind,op.cost,reason):sub(1,384),
    nil,op.legacy_profile,op.id,op.spec.kind,confirmed or op.confirmed_supply_goal)
  if owned(op) then op.group.destroy() end
  release(op,tick)
  s.missions[op.id]=nil
end

-- A party whose booking is refused after it formed ends at once, its units
-- released as on any abort. It counts as launched and failed, so every
-- launched party has one outcome.
function missions.refused(s,id,tick)
  missions.booked(s,id)
  finish(s,s.missions[id],tick,'failure','not booked')
end

-- After repeated command failures the engine can dissolve a party's group
-- while its scout lives. The party forms a new group around the scout and its
-- living escorts in the scout's sight, the dissolution counts as one failed
-- command of the current order, and the trip continues under the new group:
-- a third failure makes it observe where it stands or turn home. A large
-- lead keeps its own carrier rule.
local function regroup(op,unit,tick)
  if op.large_lead or op.group.valid or not (unit.valid and (unit.health or 0)>0 and unit.commandable)
      or unit.commandable.parent_group then return false end
  local party={unit}
  for _,u in ipairs(unit.surface.find_entities_filtered{position=unit.position,radius=units.sight(unit),type='unit',force=unit.force}) do
    if u~=unit and u.valid and op.recruits[u.unit_number] and (u.health or 0)>0 and u.commandable
        and not u.commandable.parent_group then party[#party+1]=u end
  end
  table.sort(party,function(a,b)
    if (a==unit)~=(b==unit) then return a==unit end
    return a.unit_number<b.unit_number
  end)
  local group=unit.surface.create_unit_group{position=unit.position,force=unit.force}
  if not group then return false end
  for _,u in ipairs(party) do group.add_member(u) end
  if unit.commandable.parent_group~=group then
    group.destroy()
    return false
  end
  op.group,op.id=group,group.unique_id
  steady(op)
  retry.failed(op,op.spec.kind,tick)
  return true
end

-- A unit the engine adds to a muster group while it gathers (no command yet)
-- is not paid for: it leaves through a group of its own, released at once,
-- so the paid party keeps its group (2.1 megabase: 35 paid, 36 members).
-- Once the party marches, a foreign member still means another owner.
local function shed(op)
  for _,member in ipairs(op.group.members) do
    if member.valid and not op.recruits[member.unit_number] then
      local own=member.surface.create_unit_group{position=member.position,force=member.force}
      if own then
        own.add_member(member)
        own.destroy()
        -- A brood-stock unit goes back to waiting at its nest.
        if units.origin(member) and not member.commandable.parent_group then units.wait_at_nest(member) end
      end
    end
  end
end

function missions.update(s,tick,rules)
  local active,regrouped={},{}
  -- Trips can compete for one goal in one tick: they move by id.
  for _,id in ipairs(ordered.keys(s.missions)) do
    local op=s.missions[id]
    local result
    local unit=op.scout
    -- A lead is a raid: while a paid member stays in its group, the next one
    -- carries the lead on when its carrier dies or leaves the group.
    if op.spec.kind=='lead' and op.group.valid and not op.field_notes.bearer and
        (not unit.valid or not unit.commandable or unit.commandable.parent_group~=op.group) then
      for _,member in ipairs(op.group.members) do
        if member.valid and op.recruits[member.unit_number] and member.commandable.parent_group==op.group then
          op.scout,unit=member,member
          break
        end
      end
    end
    -- A carrier the engine dropped from its party (it fell behind) is taken
    -- back in: an alive scout is never lost while its party stands (R83).
    if not op.large_lead and op.group.valid and unit.valid and (unit.health or 0)>0 and unit.commandable
        and not unit.commandable.parent_group then
      op.group.add_member(unit)
      if unit.commandable.parent_group==op.group then steady(op) end
    end
    if op.large_lead and op.battle.muster and op.group.valid and not op.group.command then shed(op) end
    if not op.group.valid and regroup(op,unit,tick) then
      regrouped[#regrouped+1]={old=id,op=op}
    elseif not op.group.valid and unit.valid and (unit.health or 0)>0 then
      result={outcome='failure',reason='group lost'}
    elseif not op.group.valid or not unit.valid or not unit.commandable or unit.commandable.parent_group~=op.group then
      result={outcome='failure',reason='carrier lost'}
    elseif not owned(op) then
      flow.command_lost(s,tick,op.group,op.recruits)
      result={outcome='aborted',reason='group ownership changed'}
    elseif not answering(s,op,unit) or op.nest.surface.peaceful_mode or op.nest.surface.no_enemies_mode then
      result={outcome='aborted',reason='origin unavailable'}
    elseif op.large_lead and op.battle.muster then
      local point=op.battle.muster.point
      local decision=battle.muster_decision(op,tick,tick<=op.spec.fresh_until)
      if decision=='advance' then
        walk(op,op.first_leg)
        schedule(op,point,op.first_leg,tick)
        funnel.count("leads_departed",1,"lead")
      elseif decision=='recall' then
        op.field_notes.stage='home'
        walk_home(s,op,unit)
        schedule(op,point,nil,tick)
      end
    elseif tick>=op.deadline then
      -- Reconnaissance out of time walks home once, under a deadline for the
      -- walk home; only a second deadline away ends it (R83).
      if kinds.is_recon(op.spec.kind) and op.field_notes and not homeward(op) and not op.overtime then
        op.overtime=true
        op.field_notes.stage='home'
        walk_home(s,op,unit)
        schedule(op,unit.position,nil,tick)
      else result={outcome='failure',reason='mission deadline'} end
    elseif op.leave_after then
      if tick>=op.leave_after then
        walk(op,op.first_leg)
        op.leave_after,op.first_leg=nil,nil
      end
    else
      -- After its second re-issue fails, a homeward walk tries the next home
      -- tile, a relay turns home and any other outbound leg observes where
      -- the scout stands, then continues or turns home.
      local exhausted=retry.update(op,tick,reissue)=='exhausted'
      -- A lead keeps trying its point after its re-issues run out, but one
      -- that has not moved since the last time they ran out ends.
      local stuck=exhausted and op.spec.kind=='lead' and op.exhausted_at and near(unit.position,op.exhausted_at,2)
      if exhausted and op.spec.kind=='lead' then op.exhausted_at={x=unit.position.x,y=unit.position.y} end
      if exhausted then
        if homeward(op) then
          local tile=arrival.next_home_point(op.nest,unit,op.destination)
          if tile then walk(op,tile) end
        elseif op.spec.kind=='relay' then
          op.field_notes.stage,op.field_notes.route_failed='home',true
          walk_home(s,op,unit)
        elseif op.spec.kind~='lead' then
          op.field_notes.stop={x=unit.position.x,y=unit.position.y}
        end
      end
      local stop=op.field_notes and op.field_notes.stop
      -- On the way home a trail point counts as reached once the walk parked
      -- the group there, however far its scout lags.
      local standoff=not stop and not homeward(op) and op.field_notes and op.field_notes.standoff
      local arrived=arrival.reached(op,stop or op.destination,not stop and nest_leg(op))
        or not stop and trail_point(op) and arrival.walked(op,op.destination)
        or standoff and arrival.reached(op,op.field_notes.next_position or op.spec.position,op.spec.kind=='relay') or false
      -- A stalled trail party re-forms around its scout, as a dissolved one
      -- does, and takes the point as reached; the walk home is given again.
      -- Its group's arrival is no arrival of its scout (R96): a scout left
      -- behind a group parked at a back-out or go-around point is given that
      -- point again from where it stands, and the walk does not move it.
      local lost
      if not stop and stalled(op,unit) then
        op.group.destroy()
        if regroup(op,unit,tick) then
          regrouped[#regrouped+1]={old=id,op=op}
          if homeward(op) then walk(op,op.destination) else arrived=true end
        else lost=true end
      end
      -- A large lead is home when three quarters stand at the home point, or
      -- when its walk there finished with the group centre near it (a group
      -- spread around its nest would otherwise stand until its deadline).
      if op.large_lead and op.field_notes.stage=='home' then
        local present,alive=battle.at_muster(op,op.destination)
        arrived=arrived and (present>=math.ceil(.75*alive) or arrival.walked(op,op.destination))
      end
      if arrived or tick%60==0 then
        op.colony_report=colonies.observe(op.nest,unit,tick) or op.colony_report
      end
      -- A relay that could not reach its receiver files its payload nowhere.
      if lost then result={outcome='failure',reason='group lost'}
      elseif stuck then result={outcome='failure',reason='lead route failed'}
      elseif arrived and homeward(op) and op.field_notes.route_failed then
        result={outcome='failure',reason='relay route failed'}
      else
        result=intelligence.step(s,op,unit,tick,arrived,rules)
      end
      if result and result.attack and result.attack.valid and contacts.hostile(unit,result.attack) and
        near(unit.position,result.attack.position,units.sight(unit)) then
        if combat.adopt(s,rules,tick,op,result.attack) then
          if kinds.is_recon(op.spec.kind) then follow(op,defines.distraction.by_enemy,false) end
          if op.spec.kind=='lead' then funnel.count("leads_confirmed",1,"lead") end
          s.missions[id]=nil
        elseif op.large_lead then
          op.field_notes.stage='home'
          walk_home(s,op,unit)
        else
          result={outcome='aborted',reason='observed objective unavailable for handover'}
        end
      elseif result and result.position then
        if homeward(op) then walk_home(s,op,unit) else walk(op,result.position) end
      elseif not arrived and not result and not retry.pending(op) then
        close_distance(op,unit,tick)
      end
      -- A trail party or a launched lead never stands without a command: one
      -- whose walk ended with no next order walks to its point again, at most
      -- every 60 ticks (R73, R81). A lead that cannot reach its point keeps
      -- trying until its deadline instead of standing still.
      local idle_kind=kinds.follows_trail(op.spec.kind) or op.spec.kind=='lead' and not (op.battle and op.battle.muster)
      if not result and s.missions[id]==op and idle_kind and not stop
          and op.group.valid and not op.group.command and not retry.pending(op)
          and not (op.idle_walk and tick-op.idle_walk<60) then
        op.idle_walk=tick
        march(op,op.destination)
      end
    end
    if result and result.outcome then
      if result.outcome=='success' and op.colony_report and op.nest.valid and at_home(op) then
        colonies.deliver(op.nest,op.colony_report,tick)
      end
      finish(s,op,tick,result.outcome,result.reason or op.spec.kind)
    else
      active[op.id]=true
    end
  end
  -- Re-key after the walk over the missions: the booking and the campaign
  -- order follow the party to its new group.
  for _,row in ipairs(regrouped) do
    s.missions[row.old],s.missions[row.op.id]=nil,row.op
    if storage.fed_director then budget.rebook(storage.fed_director,row.old,row.op.id) end
    bridge.regroup(row.old,row.op.id)
  end
  return active
end

function missions.attacker(s,cause)
  if not (s and s.missions and cause and cause.valid and cause.type=='unit') then return end
  local ai=cause.commandable
  local group=ai and ai.parent_group
  local op=group and s.missions[group.unique_id]
  return op and owned(op) and op.recruits[cause.unit_number] and op
end

-- The first damage a mission's carrier takes is written into its field notes.
function missions.wounded(s,unit)
  local ai=unit.commandable
  local group=ai and ai.parent_group
  local op=group and s and s.missions and s.missions[group.unique_id]
  if op and op.group==group and op.scout==unit and op.field_notes then op.field_notes.hit=true end
end

function missions.suspend(s,tick)
  for _,op in pairs(s and s.missions or {}) do finish(s,op,tick,'aborted','mode changed') end
end

return missions
