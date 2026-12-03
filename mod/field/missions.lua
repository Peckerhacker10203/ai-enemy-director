local intelligence=require('field.intelligence')
local colonies=require('campaign.colonies')
local recruits=require('field.recruitment')
local flow=require('field.recruitment_flow')
local contacts=require('field.contact_map')
local bridge=require('inference.map_session')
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
local work=require('campaign.work_phases')
local missions={}

local function near(a,b,radius)
  local x,y=a.x-b.x,a.y-b.y
  return x*x+y*y<=radius*radius
end

-- Every trip is reconnaissance and passes by what it sees: every attack is
-- a commanded wave (spec 5.2.12).
local function march(op,point)
  op.command_point={x=point.x,y=point.y}
  op.walk_completed=nil
  if kinds.follows_trail(op.spec.kind) and op.scout.valid then
    op.walk_from={x=op.scout.position.x,y=op.scout.position.y}
  end
  op.group.set_command{type=defines.command.go_to_location,destination=op.command_point,radius=2,
    distraction=defines.distraction.none}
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
-- moment the group forms.
local function steady(op)
  for _,unit in ipairs(op.group.members) do
    unit.commandable.set_command{type=defines.command.group,group=op.group,distraction=defines.distraction.none,
      use_group_distraction=false}
  end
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

-- A carrier reports to its base at the living member its trip chooses, which
-- becomes the nest the trip answers to.
local function walk_home(s,op,unit)
  trail.answer(s,op,unit)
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
  local command=g.command
  if not command then return true end
  return command.type==defines.command.go_to_location and command.destination
    and near(command.destination,op.command_point or op.destination,0.01)
end

missions.deadline=deadlines.at

-- A scout that leaves its party alive goes back to its nest's stock.
local function release(op,tick)
  local u=op.scout
  if u and u.valid and units.is_scout(u.name) and not u.commandable.parent_group then brood.release(u,tick) end
end

-- The deadline covers the planned walk in straight legs: from the given
-- point out to the goal, then home.
local function schedule(op,from,goal,tick)
  local path={from}
  if goal then path[#path+1]=goal end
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

-- Missions saved before deadlines were planned keep the old fixed limit. The
-- supply check and the route test of a 0.20 save retired with the raids they
-- served: one on its way goes on as a search of its place, or as a probe that
-- has no card to look for there.
function missions.migrate(s)
  for _,op in pairs(s and s.missions or {}) do
    if not op.deadline then op.deadline=op.started+3600 end
    local v=op.spec
    if v.kind=='survey' then v.kind,v.subject='search',nil
    elseif v.route_side then v.route_side,v.contact_id=nil,nil end
  end
end

-- A reconnaissance party: a trail or an escort, or another trip led by a
-- stocked scout or an ordinary unit of the nest.
function missions.launch(s,spec,rules,tick)
  if not intelligence.eligible(s,spec,tick,rules) then return end
  s.missions=s.missions or {}
  local group,scout,count
  if kinds.follows_trail(spec.kind) then group,scout,count=trail_party(spec,rules)
  else group,scout,count=recon_party(spec,spec.limit or 1,rules) end
  if not group then return end
  local op={id=group.unique_id,group=group,scout=scout,spec=spec,nest=spec.nest,base=bases.of(s,spec.nest).id,cost=count,
    sector=contacts.sector(spec.nest.position),origin=spec.nest.position,started=tick,recruits={},deaths=0}
  for _,unit in ipairs(group.members) do op.recruits[unit.unit_number]=true end
  local start=intelligence.begin(s,op,tick)
  if start and start.outcome then
    group.destroy()
    release(op,tick)
    return
  end
  steady(op)
  local departure=start and start.position or spec.position
  if rules.difficulty=='easy' and spec.kind=='scout' then
    op.leave_after,op.first_leg=tick+180,departure
    walk(op,op.origin)
  else walk(op,departure) end
  -- A trail plans its whole route: twelve legs out and the trail back. Any
  -- other party plans the way to its goal, also when it stands off from it: a
  -- turret its base told it of may be gone (spec 5.7.2).
  if kinds.follows_trail(spec.kind) then op.deadline=missions.deadline(trail.route,deadlines.pace(group.members),tick)
  else schedule(op,op.origin,spec.position,tick) end
  s.missions[op.id]=op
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
-- other end failed.
local function finish(s,op,tick,outcome,reason)
  local kind=op.spec.kind
  -- A trip that ran out of time and still came home timed out; it is no loss.
  if outcome=='success' and (at_home(op) or kind=='relay') then funnel.count(op.overtime and "recon_timeout" or "recon_returned",1,kind)
  elseif reason=='carrier lost' or (reason=='mission deadline' and not at_home(op)) then
    intelligence.record_loss(s,op,tick)
  else funnel.count("recon_failed",1,kind) end
  -- A probe confirms its goal when it saw it (directives.outcome).
  local confirmed
  if kind=='probe' then
    for _,card in ipairs(op.field_notes.cards) do
      if card.id==op.spec.contact_id then confirmed=card.id end
    end
  end
  bridge.record(op.sector,outcome,tick,string.format('%s. %d committed. %s',op.spec.kind,op.cost,reason):sub(1,384),
    nil,op.legacy_profile,op.id,op.spec.kind,confirmed)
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
-- a third failure makes it observe where it stands or turn home.
local function regroup(op,unit,tick)
  if op.group.valid or not (unit.valid and (unit.health or 0)>0 and unit.commandable)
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

function missions.update(s,tick,rules)
  local active,regrouped={},{}
  -- Trips can compete for one goal in one tick: they move by id.
  for _,id in ipairs(ordered.keys(s.missions)) do
    local op=s.missions[id]
    local result
    local unit=op.scout
    -- A carrier the engine dropped from its party (it fell behind) is taken
    -- back in: an alive scout is never lost while its party stands (R83).
    if op.group.valid and unit.valid and (unit.health or 0)>0 and unit.commandable
        and not unit.commandable.parent_group then
      op.group.add_member(unit)
      if unit.commandable.parent_group==op.group then steady(op) end
    end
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
    elseif tick>=op.deadline then
      -- Reconnaissance out of time walks home once, under a deadline for the
      -- walk home; only a second deadline away ends it (R83).
      if op.field_notes and not homeward(op) and not op.overtime then
        op.overtime=true
        if op.field_notes.trail then trail.finish(op,'timeout') end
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
      if exhausted then
        if homeward(op) then
          local tile=arrival.next_home_point(op.nest,unit,op.destination)
          if tile then walk(op,tile) end
        elseif op.spec.kind=='relay' then
          op.field_notes.stage,op.field_notes.route_failed='home',true
          walk_home(s,op,unit)
        else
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
      if arrived or work.phase(tick)==2 then
        op.colony_report=colonies.observe(op.nest,unit,tick) or op.colony_report
      end
      -- A relay that could not reach its receiver files its payload nowhere.
      if lost then result={outcome='failure',reason='group lost'}
      elseif arrived and homeward(op) and op.field_notes.route_failed then
        result={outcome='failure',reason='relay route failed'}
      else
        result=intelligence.step(s,op,unit,tick,arrived,rules)
      end
      if result and result.position then
        if homeward(op) then walk_home(s,op,unit) else walk(op,result.position) end
      elseif not arrived and not result and not retry.pending(op) then
        close_distance(op,unit,tick)
      end
      -- A trail party never stands without a command: one whose walk ended
      -- with no next order walks to its point again, at most every 60 ticks
      -- (R73, R81).
      if not result and kinds.follows_trail(op.spec.kind) and not stop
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

-- The party's living member nearest the entity (ties to the lower unit
-- number) that has it in its own sight.
local function witness(op,e)
  local best,nearest
  for _,unit in ipairs(op.group.members) do
    local p=unit.valid and unit.surface==e.surface and unit.position
    local d=p and (p.x-e.position.x)^2+(p.y-e.position.y)^2
    if d and d<=units.sight(unit)^2 and (not best or d<nearest or d==nearest and unit.unit_number<best.unit_number) then
      best,nearest=unit,d
    end
  end
  return best
end

-- A player defense died (on_entity_died): every party with a living carrier
-- and a member that saw it takes it into its field notes (spec 5.2.6).
function missions.defense_died(s,event)
  local e=event.entity
  if not (s and s.missions and next(s.missions) and contacts.player_defense(e)) then return end
  for _,id in ipairs(ordered.keys(s.missions)) do
    local op=s.missions[id]
    local unit=op.field_notes and op.scout.valid and op.group.valid and witness(op,e)
    if unit then intelligence.defense_died(op,unit,e,event.tick) end
  end
end

function missions.suspend(s,tick)
  for _,op in pairs(s and s.missions or {}) do finish(s,op,tick,'aborted','mode changed') end
end

return missions
