local observations = require("field.contact_map")
local weapons=require('compat.weapons')
local trials=require('campaign.brood_trials')
local losses=require('field.loss_observations')
local foot_search=require('field.foot_search')
local groups = require("field.recruitment")
local flow=require('field.recruitment_flow')
local bridge = require("inference.map_session")
local arrival=require('field.arrival')
local deadlines=require('field.deadlines')
local battle = {}
local corridor=require('field.breach_corridor')
local tactics=require("campaign.brood_manoeuvres")
local units=require("campaign.brood_units")

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

local function state(op)
  if not op.battle then op.battle={repairs=0} end
  op.battle.repairs=op.battle.repairs or 0
  return op.battle
end

local function visible(scout,e)
  return e and e.valid and e.surface==scout.surface and
    distance(scout.position,e.position)<=math.min(36,scout.prototype.vision_distance or 30)^2
end

local function local_entities(scout,kind,radius,force)
  return scout.surface.find_entities_filtered{type=kind,position=scout.position,
    radius=math.min(radius,scout.prototype.vision_distance or 30),limit=12,force=force}
end

local function option(phase,label,entity,point)
  return {phase=phase,id=phase..(entity and "/"..entity.unit_number or ""),label=label,entity=entity,point=point}
end

local function home(op,phase,label)
  if observations.is_nest(op.nest) and op.nest.active then return option(phase,label,nil,arrival.home(op)) end
end

-- A reserve is split from the paid members of this operation. Other mods'
-- commands take precedence, including a takeover of the reserve itself.
local function split(op,scout,tick,ranged_only)
  local members=op.group.members
  if #members<3 then return false end
  local chosen={}
  for i=#members,1,-1 do
    local u=members[i]
    if ranged_only then
      if not op.recruits or not op.recruits[u.unit_number] then return false end
      if units.role(u.name)=="ranged" then chosen[#chosen+1]=u end
    elseif u~=scout and #chosen<math.floor(#members/2) then chosen[#chosen+1]=u end
  end
  if #chosen==0 or #chosen>=#members then return false end
  local reserve=scout.surface.create_unit_group{position=scout.position,force=scout.force}
  if not reserve then return false end
  for _,u in ipairs(chosen) do reserve.add_member(u) end
  if not reserve.valid then return false end
  if #reserve.members~=#chosen then
    local partial=reserve.members
    for i=#partial,1,-1 do op.group.add_member(partial[i]) end
    if reserve.valid then reserve.destroy() end
    return false
  end
  groups.scout(op)
  local p={x=scout.position.x,y=scout.position.y}
  reserve.set_command{type=defines.command.go_to_location,destination=p,radius=2,distraction=defines.distraction.none}
  reserve.start_moving()
  op.battle.reserve={id=reserve.unique_id,group=reserve,command_point=p,started=tick}
  return true
end

function battle.release(op,rejoin)
  local b=op.battle
  local reserve=b and b.reserve
  if not reserve then return end
  b.reserve=nil
  if not groups.owned(reserve) then
    flow.command_lost(storage.fed_combat,game.tick,reserve.group,op.recruits)
    return
  end
  if rejoin and groups.owned(op) then
    local members=reserve.group.members
    for i=#members,1,-1 do
      local unit=members[i]
      if unit.valid and unit.commandable.parent_group==reserve.group then op.group.add_member(unit) end
    end
  end
  if reserve.group.valid then reserve.group.destroy() end
end

-- Knowledge on a distant front stays with the witnesses. A nearby nest can
-- receive its own direct observation. Otherwise only a surviving bearer
-- arriving home delivers it. Keys are limited to the known kinds of evidence.
local function evidence(op,kind,tick,witness,position)
  local b=state(op)
  b.last_effect={kind=kind,seen=tick}
  if op.legacy_profile then return end
  local trial=op.trial
  if not trial or not trial.front or trial.front=='unknown' or trial.front:find('+',1,true) then return end
  b.field_effects=b.field_effects or {}
  local old=b.field_effects[kind]
  if old and tick-old.seen<60 then return end
  local nest=op.nest
  local direct=observations.is_nest(nest) and nest.surface==witness.surface and
    distance(nest.position,witness.position)<=36^2 and distance(nest.position,position)<=36^2
  b.field_effects[kind]={seen=tick,bearer=witness,direct=direct}
  if direct then
    trial.effects=trial.effects or {}
    trial.effects[kind]=true
    if trials.note then trials.note(trial.sector,trial.front,kind,tick) end
  end
end

function battle.deliver_effects(op,tick)
  local b,trial,nest=op.battle,op.trial,op.nest
  if op.legacy_profile or not b or not trial or not b.field_effects or not observations.is_nest(nest) then return end
  for kind,row in pairs(b.field_effects) do
    local u=row.bearer
    if not row.direct and tick>=row.seen and tick-row.seen<=1800 and u and u.valid and (u.health or 0)>0 and
        u.force==nest.force and u.surface==nest.surface and distance(u.position,nest.position)<=8^2 then
      trial.effects=trial.effects or {}
      trial.effects[kind]=true
      if trials.note then trials.note(trial.sector,trial.front,kind,tick) end
    end
  end
end

function battle.damage(op,event)
  if not op.model then return end
  local b=state(op)
  local unit=event.entity
  local group=unit.commandable and unit.commandable.parent_group or op.group
  local dead=(event.final_health or unit.health or 0)<=0
  local witness=unit
  if dead then
    witness=nil
    for _,u in ipairs(group.valid and group.members or {}) do
      if u~=unit and u.valid and (u.health or 0)>0 and u.force==unit.force and
          (not op.recruits or op.recruits[u.unit_number]) and visible(u,unit) then witness=u break end
    end
    if not witness then return end
  end
  local damage_type=event.damage_type and event.damage_type.name
  local source=event.force or (event.cause and event.cause.valid and event.cause.force)
  if op.trial and op.recruits and op.recruits[unit.unit_number] and damage_type and source and
      source~=unit.force and source~=game.forces.neutral and not unit.force.get_friend(source) and
      not unit.force.get_cease_fire(source) and (event.final_damage_amount or 0)>0 and trials.learning() then
    local scout=op.scout
    local reporter=witness
    if scout and scout.valid and (scout.health or 0)>0 and scout.force==unit.force and
        op.recruits[scout.unit_number] and scout.commandable and scout.commandable.parent_group==group and
        visible(scout,unit) and (scout~=unit or not dead) then reporter=scout end
    local mixed,clustered=losses.observe(b,reporter.unit_number,unit.unit_number,unit.position,event.tick,
      damage_type,event.final_damage_amount,unit.max_health,dead)
    -- A loss on the way to a distant objective, or after visible rebuilding,
    -- cannot teach a lesson about the original destination's layout.
    if (mixed or clustered) and visible(reporter,op.objective) then
      local current=observations.front_key(reporter,op.objective)
      if observations.same_destination(current,op.trial.front) then
        if mixed then evidence(op,'mixed_finish',event.tick,reporter,unit.position) end
        if clustered then evidence(op,'clustered_losses',event.tick,reporter,unit.position) end
      end
    end
  end
  b.last_hurt=event.tick
  b.danger_at={x=unit.position.x,y=unit.position.y}
  b.turret_seen=false
  if event.damage_type and event.damage_type.name=="fire" then
    b.fire_tick=event.tick
    b.fire_at={x=unit.position.x,y=unit.position.y}
  end
  local cause=event.cause
  if (event.final_damage_amount or 0)>0 then foot_search.observe(op,witness,event) end
  b.source_class,b.source_name=nil,nil
  b.damage_kind=event.damage_type and event.damage_type.name
  if cause and cause.valid and visible(witness,cause) and observations.hostile(witness,cause) then
    local p=weapons.of(cause)
    if not p.offensive and not (weapons.mobile_enabled() and (p.mobile or p.class=='mine')) then return end
    b.shot_tick=event.tick
    b.turret_seen=p.stationary
    b.source_class,b.source_name=p.class,cause.name
    if p.effect=='line' or p.effect=='area' then evidence(op,p.effect,event.tick,witness,cause.position)
    elseif p.class=='flame' and b.damage_kind=='fire' then evidence(op,'area',event.tick,witness,cause.position) end
  end
end

function battle.deliver_danger(entry,op,tick)
  local b=op.battle
  if not entry or not b or b.finished~="survivors returned" or not b.danger_at or
    tick-b.last_hurt>1800 or not op.group.valid or not battle.arrived(op,arrival.home(op),true) then return false end
  entry.danger={position=b.danger_at,seen=b.last_hurt,turret_seen=b.turret_seen,source_class=b.source_class,
    damage_kind=b.damage_kind}
  return true
end

function battle.worm_hit(op,event)
  local b=op.battle
  if b and op.phase=="worm_guard" and b.worm and b.worm.valid and event.cause==b.worm and
    event.entity==op.objective and op.scout and op.scout.valid and visible(op.scout,event.entity) then
    b.counter_tick=event.tick
  end
end

local function stats(op,scout,tick)
  local b=state(op)
  if visible(scout,op.objective) then
    local health=op.objective.health
    if b.last_health and health and health>b.last_health and op.hits>0 then
      b.repairs=b.repairs+1
      b.repaired=(b.repaired or 0)+health-b.last_health
      if op.objective.type=='wall' or op.objective.type=='gate' then evidence(op,'repair',tick,scout,op.objective.position) end
    end
    b.last_health,b.observed_tick=health,tick
  else
    b.last_health=nil
  end
  local block=b.blocked_hit
  if block and tick>block.tick then
    if (op.hits or 0)==block.goal_hits and tick-block.tick<=90 and block.witness.valid then
      evidence(op,'blocked',block.tick,block.witness,block.position)
    end
    b.blocked_hit=nil
  end
  return b
end

function battle.wall_hit(op,shooter,wall,tick)
  if op.model and visible(shooter,op.objective) and observations.blocking_wall(shooter,op.objective)==wall then
    local b=state(op)
    if not b.blocked_hit and b.last_progress~=tick then
      b.blocked_hit={tick=tick,witness=shooter,position={x=wall.position.x,y=wall.position.y},goal_hits=op.hits or 0}
    end
  end
end

function battle.note_hit(op,tick,remaining)
  local b=state(op)
  b.last_progress=tick
  if remaining then b.last_health,b.observed_tick=remaining,tick end
end

local function severely_hurt(member)
  return member.health and member.max_health and member.health<member.max_health*0.45
end

local function wounded(op)
  for _,member in ipairs(op.group.members) do
    if member.valid and severely_hurt(member) then return true end
  end
  return false
end

local function index_escort(s,op,r)
  if s then
    s.escort_parents=s.escort_parents or {}
    s.escort_parents[r.id]=op.id
  end
end

function battle.reindex_escorts(s)
  if not s then return end
  s.escort_parents=nil
  for _,op in pairs(s.operations) do
    local r=op.battle and op.battle.rescue
    if r and r.group.valid then index_escort(s,op,r) end
  end
end

-- Recalls and escorts saved by 0.11 walk to the spawner centre and record a
-- successful home walk as home_completed. Current saves choose the home tile
-- before any of these states begins, so a recall without one is from 0.11: it
-- keeps the point it walks to, and no home tile is chosen from a scout that
-- may have died since.
-- A recall is judged by its own return window, set when it starts: the walk
-- from where the group stands to its home tile. Without a living nest there
-- is no home, and the recall ends as a failed return.
function battle.recall_window(op,tick)
  local b=op.battle
  b.return_by=observations.is_nest(op.nest) and op.group.valid and deadlines.recall(op.group,arrival.home(op),tick) or nil
end

-- A recall walks home under its own return window, never under the attack window.
function battle.returning(op)
  local b=op.battle
  return op.phase=="evacuate" or op.phase=="retreat" or op.phase=="probe_retreat" or (b and b.recall) or false
end

function battle.migrate(s)
  for _,op in pairs(s and s.operations or {}) do
    local b=op.battle
    local recall=op.phase=="evacuate" or op.phase=="retreat" or op.phase=="probe_retreat" or
      (b and (b.recall or b.finished or b.rescue or b.rescue_all))
    if recall and not op.home_tile then op.home_tile=op.origin end
    -- A 0.11 raid already on an attack order keeps its window from its start.
    if not op.command_point and not (b and b.muster) then op.attack_started=op.attack_started or op.started end
    for _,party in ipairs{op,b and b.rescue} do
      if party.home_completed then party.walk_completed=true end
      party.home_completed=nil
    end
  end
end

-- Factorio clears the group's command before firing its completion event.
-- A deleted or failed home order cannot be credited by a later command.
function battle.command_completed(event)
  local s=storage.fed_combat
  if not s or event.was_distracted then return end
  local id=event.unit_number
  local op=s.operations[id]
  local party=op
  if op then
    if op.phase~="evacuate" and op.phase~="retreat" and op.phase~="probe_retreat" then return end
  else
    op=s.escort_parents and s.operations[s.escort_parents[id]]
    party=op and op.battle and op.battle.rescue
  end
  if not party or party.id~=id or not party.command_point or not op.home_tile or
      distance(party.command_point,op.home_tile)>.01^2 then return end
  if event.result==defines.behavior_result.success then
    if not party.home_interrupted and groups.owned(party) then party.walk_completed=true end
  elseif event.result==defines.behavior_result.fail or event.result==defines.behavior_result.deleted then
    party.home_interrupted,party.walk_completed=true,nil
  end
end

-- Transfer only paid members. Two fit units must be able to carry on
-- together. Otherwise the existing group escorts its wounded home as one.
local function detach_wounded(op,tick)
  local injured,fit={},{}
  for _,u in ipairs(op.group.members) do
    if not u.valid or not op.recruits or not op.recruits[u.unit_number] then return false end
    local selected=severely_hurt(u) and injured or fit
    selected[#selected+1]=u
  end
  if #injured==0 then return false end
  if #fit<3 then
    local roster={}
    for _,u in ipairs(injured) do roster[u.unit_number]="injured" end
    for _,u in ipairs(fit) do roster[u.unit_number]="escort" end
    op.battle.rescue_all={members=roster,sent=#fit+#injured,injured=#injured,deaths=0}
    return "together"
  end
  table.sort(fit,function(a,b) return a.unit_number<b.unit_number end)
  local group=op.nest.surface.create_unit_group{position=injured[1].position,force=op.nest.force}
  if not group then return false end
  local home=arrival.home(op)
  local payload={id=group.unique_id,group=group,command_point=home,
    members={},sent=#injured+1,injured=#injured,deaths=0}
  for _,u in ipairs(injured) do payload.members[u.unit_number]="injured" end
  injured[#injured+1]=fit[1]
  payload.members[fit[1].unit_number]="escort"
  for _,u in ipairs(injured) do group.add_member(u) end
  if not group.valid then return false end
  payload.deadline=deadlines.recall(group,home,tick)
  if #group.members~=payload.sent then
    local partial=group.members
    for i=#partial,1,-1 do op.group.add_member(partial[i]) end
    if group.valid then group.destroy() end
    return false
  end
  group.set_command{type=defines.command.go_to_location,destination=home,radius=3,distraction=defines.distraction.none}
  group.start_moving()
  op.battle.rescue=payload
  index_escort(storage.fed_combat,op,payload)
  groups.scout(op)
  return "detached"
end

-- The parent owns the only budget slot. The escort keeps its own roster and
-- can complete after the parent loses its command, last fighter or objective.
function battle.update_rescue(op,tick,stop_reason)
  local b=op.battle
  local r=b and b.rescue
  if not r then return false end
  local owned=groups.owned(r)
  if not owned then flow.command_lost(storage.fed_combat,tick,r.group,r.members) end
  local home_exists=observations.is_nest(op.nest) and op.nest.active
  local present,returned,injured_returned=0,0,0
  if owned then
    -- The escort is judged at the point it was sent home to.
    local home=r.command_point
    local radius=arrival.radius(r,home,true)
    for _,u in ipairs(r.group.members) do
      if u.valid and u.commandable and u.commandable.parent_group==r.group and r.members[u.unit_number] then
        present=present+1
        if home_exists and distance(u.position,home)<=radius^2 then
          returned=returned+1
          if r.members[u.unit_number]=="injured" then injured_returned=injured_returned+1 end
        end
      end
    end
  end
  local status=stop_reason
  if not status then
    if not r.group.valid then status="group lost"
    elseif not owned then status="ownership changed"
    elseif not home_exists or op.nest.surface.peaceful_mode or op.nest.surface.no_enemies_mode then status="home unavailable"
    elseif present==0 then status="group lost"
    elseif returned==present then status="home"
    elseif tick>=r.deadline then status="deadline"
    else return true end
  end
  if owned then r.group.destroy() end
  if storage.fed_combat and storage.fed_combat.escort_parents then storage.fed_combat.escort_parents[r.id]=nil end
  -- Future deaths of released or reassigned units no longer belong to the raid.
  for id in pairs(r.members) do op.recruits[id]=nil end
  b.rescue_result={status=status,sent=r.sent,injured=r.injured,returned=returned,
    injured_returned=injured_returned,deaths=r.deaths}
  b.rescue=nil
  return false
end

function battle.finish_whole_escort(op,reason)
  local b=op.battle
  local r=b and b.rescue_all
  if not r then return end
  local returned,injured=0,0
  if observations.is_nest(op.nest) and groups.owned(op) then
    local home=arrival.home(op)
    local radius=arrival.radius(op,home,true)
    for _,u in ipairs(op.group.members) do
      if u.valid and r.members[u.unit_number] and distance(u.position,home)<=radius^2 then
        returned=returned+1
        if r.members[u.unit_number]=="injured" then injured=injured+1 end
      end
    end
  end
  b.rescue_result={status=reason,sent=r.sent,injured=r.injured,returned=returned,injured_returned=injured,deaths=r.deaths}
  b.rescue_all=nil
end

function battle.condition(op,tick)
  local alive,injured=0,0
  local function count(group)
    if not group or not group.valid then return end
    for _,unit in ipairs(group.members) do
      if unit.valid and (not op.recruits or op.recruits[unit.unit_number]) then
        alive=alive+1
        if unit.health and unit.max_health and unit.health<0.45*unit.max_health then injured=injured+1 end
      end
    end
  end
  count(op.group)
  local b=op.battle or {}
  if b.reserve and groups.owned(b.reserve) then count(b.reserve.group) end
  local text=string.format('%d of %d recruits present, %d severely hurt, %d observed goal hits.',alive,op.cost or alive,injured,op.hits or 0)
  local paid=op.cost or alive
  if paid>0 and (alive-injured)*4>=paid*3 then
    text=text..' Most of the attacking group is fit for combat.'
  elseif paid>0 and (alive-injured)*2<=paid then
    text=text..' Most of the attacking group is missing or badly wounded.'
  end
  if b.last_hurt then
    local age=tick-b.last_hurt
    if age>=120 then text=text..' No recent incoming damage.'
    else text=text..string.format(' Recent incoming damage %.1f seconds ago.',age/60) end
    if age<120 and (weapons.mobile_enabled() or weapons.active('combat-mechanics-overhaul') or b.source_class=='railgun') then
      text=text..' Impact: '..(b.damage_kind or 'unknown damage')..'; '..(b.source_name and
        ('witness saw '..b.source_name..' ('..b.source_class..')') or 'source unknown')..'.'
    end
  end
  return text
end

-- Each real animal must arrive, not only the scout.
local function arrived(op,point,near_nest)
  local members=op.group.members
  if #members==0 then return false end
  local radius=arrival.radius(op,point,near_nest)
  for _,member in ipairs(members) do
    if not member.valid or distance(member.position,point)>radius^2 then return false end
  end
  return true
end
battle.arrived=arrived

-- A large group occupies a formation. Count the paid animals at the point,
-- independently of the virtual group position and of detached reserves.
function battle.at_muster(op,point)
  local radius=math.max(7,math.min(16,math.ceil(math.sqrt(op.cost or 1)*1.5)))
  local present,alive,injured=0,0,0
  for _,u in ipairs(op.group.members) do
    if u.valid and u.commandable.parent_group==op.group and
      (not op.recruits or op.recruits[u.unit_number]) then
      alive=alive+1
      if distance(u.position,point)<=radius^2 then
        present=present+1
        if severely_hurt(u) then injured=injured+1 end
      end
    end
  end
  return present,alive,injured
end

function battle.begin_muster(op,tick)
  local p=op.group.position
  state(op).muster={point={x=p.x,y=p.y},deadline=tick+1200}
end

function battle.muster_decision(op,tick,goal_available)
  local b=op.battle
  local m=b.muster
  local count=battle.at_muster(op,m.point)
  local key='muster:'..op.id
  local advance=count>=math.ceil(op.cost*.75) and tick>=(m.release_after or op.started+90)
  local recall=false
  if not observations.is_nest(op.nest) or not goal_available then recall=true
  elseif not advance and tick>=m.deadline then
    -- An unanswered question, or one the host cannot take, resolves as an
    -- advance would: on with a third of the paid animals present, else home.
    -- Only an explicit recall brings a group home that could advance.
    local quorum=count>=math.ceil(op.cost/3)
    if m.asked then
      local choice=bridge.take("operation",key,tick)
      local go=choice=='advance' or (not choice and tick>=m.asked+150)
      advance=go and quorum
      if advance and choice=='advance' or choice=='recall' then bridge.applied("operation") end
      recall=choice=='recall' or (go and not quorum)
    elseif not quorum then recall=true
    elseif not bridge.request("operation",key,storage.fed_generation,tick,150,
      string.format("Muster deadline. %d/%d paid animals physically present. Advance with this strength or recall?",count,op.cost),
      {{id="advance",label="Advance with the present group"},{id="recall",label="Return to the origin"}},op.sector) then
      advance=true
    else m.asked=tick end
  end
  if not advance and not recall then return "gather" end
  bridge.cancel("operation",key)
  b.muster,b.muster_arrived,b.recall=nil,count,recall
  if recall then battle.recall_window(op,tick) end
  return recall and "recall" or "advance"
end

local function muster_orders(op,b,tick)
  if battle.muster_decision(op,tick,op.objective.valid)=="gather" then
    return {option("muster","Assemble the paid front",nil,b.muster.point)},true
  end
end

local function clear_gap(op,scout)
  local b=op.battle
  if not b.gap or distance(scout.position,b.gap)>math.min(36,scout.prototype.vision_distance or 30)^2 then return false end
  local q,delta=b.gap,b.forward
  local checked={}
  local crossing=b.reserve and b.reserve.group.members or op.group.members
  for _,member in ipairs(crossing) do
    if not checked[member.name] then
      checked[member.name]=true
      for i=-2,4 do
        local p={x=q.x+i*delta.x,y=q.y+i*delta.y}
        if distance(scout.position,p)>math.min(36,scout.prototype.vision_distance or 30)^2 or
          scout.surface.entity_prototype_collides(member.name,p,false) then return false end
      end
    end
  end
  return true
end

local function breach_options(op,scout,tick)
  local b=op.battle
  if not b.reserve or not groups.owned(b.reserve) or tick>=b.breach_deadline then
    battle.release(op,true)
    return {home(op,"retreat","Return after the unsuccessful breach")},true
  end
  if visible(scout,b.wall) then return {option("breach","Break the observed wall while the reserve waits",b.wall)},true end
  if clear_gap(op,scout) then
    if scout.surface.request_path and (b.saw_factory or weapons.facility_roles[op.objective.type]) then
      return {option("gap_watch","Keep the reserve outside while checking the factory route",nil,b.gap_watch)},true
    end
    local exit={x=b.gap.x+b.forward.x*4,y=b.gap.y+b.forward.y*4}
      return {option("exploit_gap","Reinforce a fit attacking group through the open breach",nil,exit),
        option("gap_watch","Keep the reserve outside when the attackers are depleted or badly wounded",nil,b.gap_watch)},true
  end
  return {option("gap_watch","Wait and inspect the opening",nil,b.gap_watch)},true
end

local function wall_ahead(op,scout)
  if not visible(scout,op.objective) or op.objective.type=="wall" then return end
  local p,q=scout.position,op.destination
  local dx,dy=q.x-p.x,q.y-p.y
  local span=math.sqrt(dx*dx+dy*dy)
  if span<6 then return end
  local best,nearest
  for _,wall in ipairs(local_entities(scout,"wall",24)) do
    if observations.hostile(scout,wall) then
      local x,y=wall.position.x-p.x,wall.position.y-p.y
      local along=(x*dx+y*dy)/span
      if along>1 and along<span-1 and math.abs(x*dy-y*dx)/span<1.4 and
        (not nearest or along<nearest or (along==nearest and wall.unit_number<best.unit_number)) then best,nearest=wall,along end
    end
  end
  return best
end

local function local_fire(op,scout)
  local q=op.battle.fire_at
  if distance(scout.position,q)>math.min(36,scout.prototype.vision_distance or 30)^2 then return nil end
  return #scout.surface.find_entities_filtered{type="fire",position=q,radius=3,limit=1}>0
end

local function short_of(op,scout,q)
  local p=scout.position
  local dx,dy=op.origin.x-q.x,op.origin.y-q.y
  local span=math.sqrt(dx*dx+dy*dy)
  if span<1 then return p end
  local dest={x=q.x+dx/span*6,y=q.y+dy/span*6}
  if distance(p,dest)<=math.min(36,scout.prototype.vision_distance or 30)^2 and
    not scout.surface.entity_prototype_collides(scout.name,dest,false) then return dest end
  return p
end

-- Returns (options, exclusive). Exclusive phases have a deadline and carry
-- their own safe fallback, even if the old attack target has disappeared.
function battle.candidates(op,scout,tick,rules)
  if not op.model or not op.group then return {},false end
  local b=stats(op,scout,tick)
  local maneuver=tactics.current(op,scout,tick,rules)
  if b.finished then return {},true end
  if b.muster then
    local opts,exclusive=muster_orders(op,b,tick)
    if opts then return opts,exclusive end
  end
  if b.rally_point then return {option("rally","Meet the other paid squad",nil,b.rally_point)},true end
  if b.recall or op.phase=="evacuate" or op.phase=="retreat" or op.phase=="probe_retreat" then
    local has_nest=observations.is_nest(op.nest)
    local homeward=has_nest and arrived(op,arrival.home(op),true)
    -- A recall started without a window (an evacuation that detached an
    -- escort, a recall after a configuration change, or a save from 0.11) is
    -- timed from here.
    if has_nest and not b.return_by then battle.recall_window(op,tick) end
    if homeward or not has_nest or tick>=b.return_by then
      b.finished=homeward and "survivors returned" or "return failed"
      return {},true
    end
    return {home(op,b.recall and "retreat" or op.phase,"Bring the surviving group home")},true
  end
  local crossing,exclusive=corridor.option(op,scout,tick,rules)
  if exclusive then return crossing and {crossing} or {},true end
  if not op.objective.valid and op.lethal_hit and ((b.corridor and not b.corridor.committed) or b.wall_loss) then
    -- The attacking group may have just opened the wall itself. Keep its
    -- original slot while the witness checks the route and the field role
    -- chooses whether to enter or finish the old mission.
    local loss=b.wall_loss
    if (not loss or (tick<=loss.expires and loss.witness.valid and
        (not b.corridor or distance(loss.position,b.corridor.gap)<=4^2))) then
      b.inspection_point=b.inspection_point or scout.position
      local wait=option('gap_check','Hold at the old objective while observing the opening',nil,b.inspection_point)
      return crossing and {crossing,wait} or {wait},true
    end
  end
  if op.phase=="breach" or op.phase=="gap_watch" or op.phase=="exploit_gap" then
    if not observations.hostile(scout,op.objective) then
      battle.release(op,true)
      return {home(op,"retreat","Return with the reserve after the breach objective is gone")},true
    end
    if op.phase~="exploit_gap" then
      local choices=breach_options(op,scout,tick)
      if crossing then table.insert(choices,1,crossing) end
      return choices,true
    end
  end
  if b.stagger then
    local stage,reserve=b.stagger,b.reserve
    if not reserve or not groups.owned(reserve) or tick>=stage.deadline or not rules.reserve then
      b.stagger=nil
      battle.release(op,true)
      return {home(op,"retreat","Recall the staggered front after losing its approach")},true
    end
    if not stage.sent and tick>=stage.release_tick then
      local rear=reserve.group.members[1]
      if not rear or not observations.safe_leg(rear,stage.right) then
        b.stagger=nil
        battle.release(op,true)
        return {home(op,"retreat","The second approach is now blocked")},true
      end
      reserve.group.set_command{type=defines.command.go_to_location,destination=stage.right,radius=2,
        distraction=defines.distraction.none}
      reserve.group.start_moving()
      -- A new walk for the reserve: no completion and no failures yet.
      reserve.command_point,stage.sent,reserve.walk_completed,reserve.retry=stage.right,true,nil,nil
    end
    if stage.sent and arrived(op,stage.left,false) and arrived(reserve,stage.right,false) then
      b.stagger=nil
      battle.release(op,true)
    else
      return {option("stagger","Advance in two timed groups along the observed flanks",nil,stage.left)},true
    end
  end
  if op.phase=="exploit_gap" then
    if tick-op.since>=180 then return {home(op,"retreat","The crossing took too long; return")},true end
    local all=true
    for _,member in ipairs(op.group.members) do
      local p=member.position
      if (p.x-b.gap.x)*b.forward.x+(p.y-b.gap.y)*b.forward.y<1.5 then all=false break end
    end
    if not all then
      if not clear_gap(op,scout) then return {home(op,"retreat","The gap closed; return")},true end
      return {option("exploit_gap","Cross the observed opening",nil,op.command_point)},true
    end
  end
  if op.phase=="fire_wait" then
    local fire=local_fire(op,scout)
    if fire==false and b.fire_sample~=tick then b.clear_samples=b.clear_samples+1
    elseif fire~=false then b.clear_samples=0 end
    b.fire_sample=tick
    if tick>=b.fire_deadline then return {home(op,"retreat","Fire persists; bring the survivors home")},true end
    if b.clear_samples<2 then return {option("fire_wait","Wait outside the burning passage",nil,b.fire_wait)},true end
    b.fire_tick=nil
  end
  if op.phase=="worm_guard" then
    if tick>=b.worm_deadline or not visible(scout,op.objective) or not b.worm.valid then
      return {home(op,"retreat","End the ambush and return")},true
    end
    if b.counter_tick and tick-b.counter_tick<=90 then
      return {option("worm_counter","Counter after the stationary worm hit the pursuer",op.objective),
        option("worm_guard","Hold the guard by the worm",nil,b.worm_point)},true
    end
    return {option("worm_guard","Gather by the worm",nil,b.worm_point)},true
  end
  if op.phase=="worm_counter" then
    if tick-op.since<90 and visible(scout,op.objective) then
      return {option("worm_counter","Counter the pursuer briefly",op.objective)},true
    end
    return {home(op,"retreat","Return to the nest")},true
  end
  if op.phase=="supply_arm" or op.phase=="other_wall" then
    if visible(scout,op.target) and tick-op.since<180 and (op.deaths or 0)<(b.switch_losses or 0)+2 then
      return {option(op.phase,"Finish the observed local target",op.target)},true
    end
    return {home(op,"retreat","Finish the short raid and return")},true
  end
  if op.kind=="defend" and op.nest_hit and observations.is_nest(op.nest) and
    distance(scout.position,op.origin)<=20^2 and not observations.at_nest(op.nest,op.objective) then b.threat_cleared=true end
  if not (rules.alternate_route or rules.reserve) then return {},false end
  local opts=crossing and {crossing} or {}
  if not b.rescue and not b.rescue_result and (op.deaths or 0)>0 and wounded(op) then
    opts[#opts+1]=home(op,"evacuate","Escort the wounded home")
  end
  if (op.deaths or 0)>=math.ceil(op.cost/2) and tick-(b.last_progress or op.started)>=120 then
    opts[#opts+1]=home(op,"retreat","Recall survivors after losses and no progress")
  end
  if b.fire_tick and tick-b.fire_tick<=90 and local_fire(op,scout) then
    opts[#opts+1]=option("fire_wait","Wait outside the observed fire",nil,short_of(op,scout,b.fire_at))
  end
  if b.shot_tick and tick-b.shot_tick<=90 then
    opts[#opts+1]=home(op,"probe_retreat","Report the turret fire and return")
  end
  if op.kind=="defend" and rules.reserve and (b.last_hurt or op.nest_hit) and visible(scout,op.objective) then
    for _,worm in ipairs(local_entities(scout,"turret",24,scout.force)) do
      if worm.name:match("%-worm%-turret$") and distance(op.origin,worm.position)<=24^2 then
        local v=option("worm_guard","Draw the pursuer to this nest's worm",nil,short_of(op,scout,worm.position))
        v.worm=worm
        opts[#opts+1]=v
        break
      end
    end
  end
  if op.kind~="objective" or not visible(scout,op.objective) then return opts,false end
  if maneuver=="stagger" and not b.stagger_used and not b.reserve and op.recruits and #op.group.members>=3 then
    local left,right=tactics.routes(scout,op.objective)
    if left then
      local plan=option("stagger","Lead on one clear flank; send the paid reserve later on the second",nil,left)
      plan.right=right
      table.insert(opts,1,plan)
    end
  end
  if op.objective.type=="wall" and b.repairs>=2 and not b.switched then
    local spitter=false
    for _,u in ipairs(op.group.members) do if u.name:find("spitter",1,true) then spitter=true break end end
    if spitter then
      for _,w in ipairs(local_entities(scout,"wall",24)) do
        if w~=op.objective and distance(w.position,op.destination)<=4 and observations.hostile(scout,w) and
          w.max_health and w.health<w.max_health then
          opts[#opts+1]=option("other_wall","Switch to the damaged adjacent wall",w)
          break
        end
      end
    end
  end
  local hands={}
  for _,arm in ipairs(local_entities(scout,"inserter",20)) do
    if observations.hostile(scout,arm) then
      local stack,turret=arm.held_stack,arm.drop_target
      if stack and stack.valid_for_read and stack.type=="ammo" and visible(scout,turret) and
        turret.type=="ammo-turret" and observations.hostile(scout,turret) and arm.held_stack_position then
        local old=b.hands and b.hands[arm.unit_number]
        local reach=distance(arm.held_stack_position,turret.position)
        if old and old.target==turret.unit_number and tick-old.tick<=45 and tick>old.tick and reach<old.reach-.01 then
          b.delivery,b.delivered_tick=arm,tick
        end
        hands[arm.unit_number]={reach=reach,target=turret.unit_number,tick=tick}
      end
    end
  end
  b.hands=hands
  if b.delivery and tick-b.delivered_tick<=90 and visible(scout,b.delivery) then
    opts[#opts+1]=option("supply_arm","Attack the inserter seen carrying a magazine to its turret",b.delivery)
  end
  if rules.reserve and not b.breached and #op.group.members>=3 then
    local wall=wall_ahead(op,scout)
    if wall then
      local breach=option("breach","Break the wall and keep a reserve outside",wall)
      if maneuver=="breach-reserve" then
        local melee,ranged=0,0
        for _,u in ipairs(op.group.members) do
          if units.role(u.name)=="ranged" then ranged=ranged+1 else melee=melee+1 end
        end
        breach.typed_reserve=melee>0 and ranged>0
        if breach.typed_reserve then breach.label="Send melee to breach the wall; hold spitters for a confirmed gap" end
      end
      table.insert(opts,breach.typed_reserve and 1 or #opts+1,breach)
    end
  end
  return opts,false
end

function battle.selected(op,choice,tick)
  local b=state(op)
  if choice.phase=="cross_opening" then
    if not corridor.select(op,choice,tick) then return false end
    battle.release(op,true)
  elseif choice.phase=="breach" and not b.breached then
    if not split(op,op.scout,tick,choice.typed_reserve) then return false end
    b.breached,b.wall,b.gap,b.gap_watch,b.breach_deadline=true,choice.entity,choice.entity.position,op.scout.position,tick+240
    local dx,dy=op.destination.x-b.gap.x,op.destination.y-b.gap.y
    local n=math.max(.001,math.sqrt(dx*dx+dy*dy))
    b.forward={x=dx/n,y=dy/n}
  elseif choice.phase=="stagger" and not b.stagger_used then
    if not choice.right or b.reserve or not split(op,op.scout,tick) then return false end
    b.stagger_used=true
    b.stagger={left=choice.point,right=choice.right,release_tick=tick+90,deadline=tick+480}
  elseif choice.phase=="exploit_gap" then battle.release(op,true)
  elseif choice.phase=="worm_guard" then
    b.worm,b.worm_point,b.worm_deadline=choice.worm,choice.point,tick+180
  elseif choice.phase=="fire_wait" then
    b.fire_wait,b.fire_deadline,b.clear_samples=choice.point,tick+300,0
  elseif choice.phase=="supply_arm" or choice.phase=="other_wall" then
    b.switched,b.switch_losses=true,op.deaths or 0
  elseif choice.phase=="retreat" or choice.phase=="evacuate" or choice.phase=="probe_retreat" then
    battle.release(op,true)
    if choice.phase=="evacuate" and op.recruits then
      local result=detach_wounded(op,tick)
      if result~="together" then return result end
    end
    b.recall=nil
    battle.recall_window(op,tick)
  end
  return true
end

function battle.outcome(op,reason)
  local b=op.battle or {}
  if reason=="ownership changed" or reason=="mode changed" then return "aborted" end
  local deaths=op.deaths or 0
  if op.kind=="defend" and observations.is_nest(op.nest) and
    (b.threat_cleared or (op.lethal_hit and deaths<op.cost)) then return "success" end
  if op.lethal_hit then return "success" end
  if deaths>=math.max(1,math.ceil(op.cost/2)) then return "failure" end
  if op.hits>0 and op.damage>(b.repaired or 0) then return "partial" end
  return "failure"
end

return battle
