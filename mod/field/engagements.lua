local groups = require("field.recruitment")
local observations = require("field.contact_map")
local orders = require("field.squad_orders")
local battle = require("field.battle")
local rally = require("field.battle_rally")
local corridor=require('field.breach_corridor')
local bridge = require("inference.map_session")
local fronts = require("campaign.front_recruits")
local brood = require("campaign.brood")
local intelligence = require("field.intelligence")
local origin_reports=require('field.origin_reports')
local flow=require("field.recruitment_flow")
local funnel=require("field.funnel")
local retry=require("field.command_retry")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local registry=require("field.nest_registry")
local units=require("campaign.brood_units")
local ordered=require("field.ordered")
local engagements = {}

local ALARM_TICKS = 360
local OPERATION_TICKS = 3600

function engagements.state()
  if not storage.fed_combat then
    storage.fed_combat = {nests={}, index={}, scan=1, replace=1, offer=1, operations={}, alarms=0}
  end
  return storage.fed_combat
end

local remember=registry.remember
engagements.touch=registry.touch
engagements.migrate=registry.migrate

function engagements.on_spawned(event)
  local nest = event.spawner or event.entity
  if observations.is_nest(nest) then
    local s=engagements.state()
    if event.spawner then flow.birth(s,event.entity,nest,event.tick or game.tick) end
    local fresh=not s.index[nest.unit_number]
    local entry=remember(s,nest,event.tick or game.tick)
    if fresh and entry and not event.spawner then s.new_origin=entry.id end
  end
end

-- Native units can report a field hit; away from the nest its position
-- may later be investigated. No live entity handle enters remote knowledge.
function engagements.report_contact(event)
  local scout,target=event.cause,event.entity
  if not observations.is_objective(target) or not scout or not scout.valid or scout.type~="unit"
    or scout.force~=game.forces.enemy or not scout.commandable or not observations.hostile(scout,target) then return end
  local ai=scout.commandable
  local op=ai.parent_group and storage.fed_combat and storage.fed_combat.operations[ai.parent_group.unique_id]
  local nest=ai.spawner or (op and op.nest)
  if not observations.is_nest(nest) or not nest.active or nest.surface.peaceful_mode or nest.surface~=target.surface then return end
  local dx,dy=scout.position.x-target.position.x,scout.position.y-target.position.y
  local sight=math.min(36,scout.prototype.vision_distance or 30)
  if dx*dx+dy*dy>sight*sight or observations.at_nest(nest,target) then return end
  local s=engagements.state()
  if not remember(s,nest,event.tick) then return end
  intelligence.impact(s,nest,target,event.tick,scout)
end

function engagements.on_damage(event)
  local n, attacker = event.entity,event.cause
  if not observations.is_nest(n) or n.surface.peaceful_mode or n.surface.no_enemies_mode or not n.active or
    event.final_damage_amount <= 0 or not observations.at_nest(n,attacker) or not attacker.unit_number then
    return false
  end
  local s = engagements.state()
  local entry=remember(s,n,event.tick)
  if not entry then return false end
  local burst=entry.damage_burst
  if not burst or event.tick-burst.started>ALARM_TICKS then
    burst={started=event.tick,hits=0,damage=0}
    entry.damage_burst=burst
  end
  burst.hits=burst.hits+1
  burst.damage=burst.damage+event.final_damage_amount
  burst.remaining=event.final_health or n.health
  if burst.held_at_damage then burst.damage_since_wait=burst.damage-burst.held_at_damage end
  local last=s.alarm
  local episode=last and last.nest==n and last.attacker==attacker and last.burst==burst and last.episode
  s.alarm={nest=n,attacker=attacker,tick=event.tick,burst=burst,episode=episode or s.alarms+1}
  s.alarms = s.alarms+1
  return true
end

function engagements.has_alarm(tick)
  local s = storage.fed_combat
  local a = s and s.alarm
  if not a then return false end
  if tick-a.tick <= ALARM_TICKS and observations.is_nest(a.nest) and a.nest.active and
    not a.nest.surface.peaceful_mode and not a.nest.surface.no_enemies_mode and observations.at_nest(a.nest,a.attacker) then return true end
  s.alarm = nil
  return false
end

function engagements.goal_available(s,id,except,order_id)
  for _, op in pairs(s.operations) do
    if not op.primary_end and op.objective_id==id and (not order_id or op.joint_order~=order_id) then return false end
  end
  for _,trip in pairs(s.missions or {}) do
    if trip~=except and trip.spec and trip.spec.kind=="lead" and trip.spec.contact_id==id then return false end
  end
  return true
end

function engagements.target_available(s,target,order_id)
  return engagements.goal_available(s,target.unit_number,nil,order_id)
end

local function changed_front(op,observer,target)
  local front=observations.front_key(observer,target)
  if op.field_observer then return not observations.same_destination(front,op.trial.front) end
  return front~=op.trial.front
end

local function start(s,rules,tick,nest,target,kind,model,group,first,count,trip,front_key,requested_ranged)
  local op = {
    id=group.unique_id, group=group, scout=first, nest=nest, origin=nest.position,
    destination=target.position, objective=target, objective_id=target.unit_number,
    kind=kind, objective_name=target.name:sub(1,48), started=tick, generation=0, samples={}, retry_intercept=0,
    model=model, cost=count, sector=observations.sector(nest.position), damage=0, hits=0,nest_hit=kind=="defend",
    legacy_profile=trip and trip.legacy_profile
  }
  local book=bases.book(s,nest)
  local note=book and book.danger
  if note and tick-note.seen<=1800 then op.known_danger=note end
  op.recruits,op.deaths=trip and trip.recruits or {},trip and trip.deaths or 0
  if not trip then
    for _,member in ipairs(group.members) do op.recruits[member.unit_number]=brood.role(member.name) or true end
  end
  if trip and trip.large_lead then
    op.trial,op.field_observer,op.started=trip.trial,true,trip.started
    if op.trial then
      op.trial.initial_health,op.trial.max_health=target.health,target.max_health
      op.trial.uncertain=op.trial.uncertain or changed_front(op,first,target)
    end
  elseif front_key and count>6 then
    battle.begin_muster(op,tick)
    if rules.experience~=false then
      local trial={sector=observations.sector(target.position),front=front_key,objective=target.name,target_id=target.unit_number,
        started=tick,melee=0,ranged=0,dead_melee=0,dead_ranged=0,cost=count,max_health=target.max_health,initial_health=target.health,
        requested_ranged=requested_ranged,
        roster=brood.roster(group.members),struck={},approach_losses=0,engaged_losses=0,
        uncertain=front_key=='unknown',observed=false}
      for _,member in ipairs(group.members) do
        local role=op.recruits[member.unit_number]
        trial[role]=trial[role]+1
        trial.cost=trial.cost+brood.birth_cost(member)
      end
      op.trial=trial
    end
  end
  local options = orders.candidates(op,first,tick,rules)
  local first_order = model and options[#options] or options[1]
  if not first_order or not orders.apply_order(op,1,options,first_order.id,tick) then return end
  intelligence.observe_industry(op,tick)
  s.operations[op.id] = op
  funnel.count("raids_launched",1,op.kind)
  engagements.touch(s,nest.unit_number)
  return op.id, count
end

function engagements.launch(s, rules, tick, nest, target, kind, model,offered,defense_garrison)
  if not engagements.target_available(s,target,rules.joint_id) then return end
  local garrison = kind == "defend" and (defense_garrison or 1) or (rules.garrison or (rules.reserve and 3 or 2))
  local group,first,count,key,requested_ranged
  if model and kind=="objective" and fronts.enabled(rules) then
    group,first,count,key,requested_ranged=fronts.recruit(s,nest,target,tick,rules,offered)
  else
    group,first,count=groups.recruit(nest,rules.recruit_limit,garrison,kind=="defend" and target or nil)
  end
  if not group then return end
  local id=start(s,rules,tick,nest,target,kind,model,group,first,count,nil,key,requested_ranged)
  if not id then group.destroy() return end
  return id,count
end

-- Reuse a paid search party after it personally reacquires its objective.
-- The caller retires the original trip only after this succeeds.
function engagements.adopt(s,rules,tick,trip,target)
  if not trip or not s.missions or s.missions[trip.id]~=trip or s.operations[trip.id] or
    not trip.recruits or not observations.is_nest(trip.nest) or not trip.nest.active or
    trip.nest.surface.peaceful_mode or trip.nest.surface.no_enemies_mode or not trip.group.valid or
    not groups.owned{id=trip.id,group=trip.group,command_point=trip.command_point or trip.destination} then return end
  local scout=trip.scout
  if not scout.valid or not scout.commandable or scout.commandable.parent_group~=trip.group or
    not trip.recruits[scout.unit_number] or not observations.is_objective(target) or
    not observations.hostile(scout,target) or not engagements.goal_available(s,target.unit_number,trip) then return end
  local dx,dy=scout.position.x-target.position.x,scout.position.y-target.position.y
  if dx*dx+dy*dy>units.sight(scout)^2 then return end
  for _,member in ipairs(trip.group.members) do
    if not trip.recruits[member.unit_number] then return end
  end
  local id=start(s,rules,tick,trip.nest,target,"objective",true,trip.group,scout,trip.cost,trip)
  if id then s.operations[id].source_kind=trip.spec.kind end
  return id
end

function engagements.owns_attacker(cause, target)
  if not (cause and cause.valid and cause.type == "unit" and target and target.valid) then return false end
  local group = cause.commandable and cause.commandable.parent_group
  local s = storage.fed_combat
  local op = group and s and s.operations[group.unique_id]
  if op and (not op.recruits or op.recruits[cause.unit_number]) and
    op.target_id == target.unit_number and groups.owned(op) then return op end
end

function engagements.hit(cause,target,damage,remaining)
  local op=engagements.owns_attacker(cause,target)
  if not op then return false end
  local command=op.group.command
  if op.phase=='cross_opening' or op.phase=='gap_check' then return false end
  if op.phase=='interior_attack' and (not command or command.type~=defines.command.attack or command.target~=target or
      op.target_id~=op.objective_id or not corridor.hit(op,cause)) then return false end
  if op.model and command and command.type==defines.command.attack and command.target==target
    and op.target_id==op.objective_id then
    if damage>0 and op.recruits and op.recruits[cause.unit_number] then
      -- Both counters cover director-chosen (model) operations only, so live runs
      -- stay comparable with the measured 0.11 baseline of 139 hits. The combat
      -- counter is the session's (cleared when the mode suspends); the funnel
      -- keeps the lifetime count by kind.
      local s=storage.fed_combat
      s.paid_objective_hits=(s.paid_objective_hits or 0)+1
      funnel.count("paid_objective_hits",1,op.source_kind or op.kind)
      if op.phase=='interior_attack' then intelligence.report_opening(s,op,cause,target,game.tick) end
    end
    op.hits=op.hits+1
    op.damage=op.damage+damage
    if damage>0 and op.trial and op.trial.struck and op.recruits[cause.unit_number]=='melee' then
      op.trial.struck[cause.unit_number]=true
    end
    battle.note_hit(op,game.tick,remaining)
    if remaining and remaining<=0 then
      corridor.wall_lost(op,cause,target,game.tick)
      op.lethal_hit=true
      if op.trial and changed_front(op,op.field_observer and cause or op.nest,target) then op.trial.uncertain=true end
    end
  end
  return true,op
end

function engagements.battle_damage(event)
  local s=storage.fed_combat
  if not s then return end
  local victim=event.entity
  if (victim.type=='wall' or victim.type=='gate') and event.cause and event.cause.valid and
      event.cause.type=='unit' and event.cause.force==game.forces.enemy then
    local attacker=event.cause
    local group=attacker.commandable and attacker.commandable.parent_group
    local op=group and s.operations[group.unique_id]
    local command=group and group.command
    if op and groups.owned(op) and (not op.recruits or op.recruits[attacker.unit_number]) and command and
        command.type==defines.command.attack and command.target==op.objective and victim~=op.objective then
      battle.wall_hit(op,attacker,victim,event.tick)
    end
  end
  if victim.unit_number and victim.type~="unit" then
    for _,op in pairs(s.operations) do
      if op.trial and op.objective_id==victim.unit_number and engagements.owns_attacker(event.cause,victim)~=op
        and ((op.field_observer and observations.front_key(op.scout,victim)~="unknown") or
          (observations.is_nest(op.nest) and observations.at_nest(op.nest,victim))) then op.trial.uncertain=true end
    end
  end
  if victim.type=="unit" and victim.force==game.forces.enemy then
    local group=victim.commandable and victim.commandable.parent_group
    local op=group and s.operations[group.unique_id]
    if op and groups.owned(op) and (not op.recruits or op.recruits[victim.unit_number]) then battle.damage(op,event) end
    if group and not op then
      for _,parent in pairs(s.operations) do
        local reserve=parent.battle and parent.battle.reserve
        if reserve and reserve.group==group and groups.owned(reserve) and
          (not parent.recruits or parent.recruits[victim.unit_number]) then battle.damage(parent,event) break end
      end
    end
  elseif event.cause and event.cause.valid and event.cause.force==game.forces.enemy and event.cause.type=="turret" then
    for _,op in pairs(s.operations) do battle.worm_hit(op,event) end
  end
end

local function melee_loss(op,unit,cause)
  local trial=op.trial
  if not trial.struck or not observations.hostile(unit,cause) or not op.objective.valid then return end
  local command=op.group and op.group.valid and op.group.command
  if not command or command.type~=defines.command.attack or command.target~=op.objective then return end
  local sight=math.min(36,unit.prototype.vision_distance or 30)
  local function visible(other)
    return (unit.position.x-other.position.x)^2+(unit.position.y-other.position.y)^2<=sight^2
  end
  if not visible(cause) or not visible(op.objective) then return end
  if trial.struck[unit.unit_number] then trial.engaged_losses=trial.engaged_losses+1;return end
  local own,target=unit.bounding_box,op.objective.bounding_box
  local attack=unit.prototype.attack_parameters
  if not own or not target or not attack then return end
  local dx=math.max(0,own.left_top.x-target.right_bottom.x,target.left_top.x-own.right_bottom.x)
  local dy=math.max(0,own.left_top.y-target.right_bottom.y,target.left_top.y-own.right_bottom.y)
  if dx*dx+dy*dy>attack.range^2 then trial.approach_losses=trial.approach_losses+1 end
end

function engagements.death(entity,cause)
  local s=storage.fed_combat
  if not s or not entity.valid then return end
  for _,op in pairs(s.operations) do
    if op.recruits and op.recruits[entity.unit_number] then
      if op.trial then
        local g=entity.commandable and entity.commandable.parent_group
        local b=op.battle or {}
        local owned=(g==op.group and groups.owned(op)) or (b.reserve and g==b.reserve.group and groups.owned(b.reserve))
          or (b.rescue and g==b.rescue.group and groups.owned(b.rescue))
        local role=op.recruits[entity.unit_number]
        if owned then
          op.trial["dead_"..role]=op.trial["dead_"..role]+1
          if role=='melee' and g==op.group then melee_loss(op,entity,cause) end
        else op.trial.uncertain=true end
        if op.trial.struck then op.trial.struck[entity.unit_number]=nil end
      end
      op.recruits[entity.unit_number]=nil
      op.deaths=op.deaths+1
      local escort=op.battle and (op.battle.rescue or op.battle.rescue_all)
      if escort and escort.members[entity.unit_number] then escort.deaths=escort.deaths+1 end
      return
    end
  end
  for _,trip in pairs(s.missions or {}) do
    if trip.recruits and trip.recruits[entity.unit_number] then
      if trip.trial then
        local role=trip.recruits[entity.unit_number]
        if entity.commandable and entity.commandable.parent_group==trip.group and
            groups.owned{id=trip.id,group=trip.group,command_point=trip.command_point or trip.destination} then
          trip.trial["dead_"..role]=trip.trial["dead_"..role]+1
        else trip.trial.uncertain=true end
      end
      trip.recruits[entity.unit_number]=nil
      trip.deaths=(trip.deaths or 0)+1
      return
    end
  end
end

local function observe_nest(s,tick,model_missions)
  local surface = game.surfaces.nauvis
  if not surface or surface.peaceful_mode or surface.no_enemies_mode then return end
  -- Existing maps can already have fully populated nests that never emit a
  -- new spawn event. Look in one generated chunk per second to bootstrap them.
  if tick%60 == 0 then
    local c = surface.get_random_chunk()
    if c then
      local x,y = c.x*32,c.y*32
      for _, nest in ipairs(surface.find_entities_filtered{
        area={{x,y},{x+32,y+32}},type="unit-spawner",force="enemy",limit=4
      }) do
        if observations.is_nest(nest) then remember(s,nest,tick) end
      end
    end
  end
  if #s.nests > 0 then
    local e = s.nests[s.scan]
    s.scan = s.scan%#s.nests+1
    if observations.is_nest(e.nest) and e.nest.active then
      e.targets = observations.structures(e.nest,tick)
    else
      e.targets = {}
    end
    if model_missions and tick>=(s.next_industry_look or 0) then
      s.next_industry_look=tick+60
      local entry=s.new_origin and s.nests[s.index[s.new_origin] or 0]
      if entry and not s.last_industry_priority then
        s.new_origin=nil
        s.last_industry_priority=true
      else
        -- This once-per-second cursor must advance independently of the radar scan.
        local slot=s.industry_scan or 1
        entry=s.nests[slot]
        s.industry_scan=slot%#s.nests+1
        s.last_industry_priority=nil
      end
      origin_reports.inspect(s,entry,tick)
    end
  end
end

local function model_order(op, options, tick)
  local group=tostring(op.id)
  local current
  local public,signature={},{}
  local objective_name=op.objective_name or (op.objective.valid and op.objective.name:sub(1,48)) or "objective"
  local ids={}
  for i,v in ipairs(options) do ids[i]=v.id end
  local all=table.concat(ids,';')
  if op.all_options~=all then
    op.before_options,op.previous_options=op.previous_options,{}
    for _,id in ipairs(ids) do op.previous_options[id]=true end
    op.all_options=all
  end
  local offered=orders.model_menu(options,op.choice_id,op.before_options)
  for _,v in ipairs(offered) do
    if v.id==op.choice_id then current=v end
    local label
    if v.label then label=v.label
    elseif v.phase=="intercept" then label="Intercept approaching occupied car in "..math.ceil(v.time).." ticks"
    elseif v.phase=="feint" then label="Feint toward second visible radar for up to 90 ticks"
    elseif v.phase=="detour" then label="Take visible side route around obstruction"
    elseif v.phase=="defend" then label="Protect the threatened nest"
    else label="Continue to observed "..objective_name end
    public[#public+1]={id=v.id,label=label}
    signature[#signature+1]=v.id
  end
  -- Restore a legal base order immediately when a detour or intercept expires.
  if not current then
    local base=options[#options]
    orders.apply_order(op,op.generation+1,options,base.id,tick)
    bridge.cancel("tactic",group)
    op.mask=nil
  end
  local chosen,generation=bridge.take("tactic",group,tick)
  if chosen and generation==op.generation and (not op.last_model_order or tick-op.last_model_order>=45) then
    -- A proposal cannot prolong a chase, replace another script's command,
    -- or select an option that disappeared between observation and reply.
    if orders.apply_order(op,op.generation+1,options,chosen,tick) then
      bridge.applied("tactic")
      op.last_model_order=tick
      if chosen=="evacuate" and op.battle and op.battle.rescue then
        bridge.cancel("tactic",group)
        op.mask=nil
        return
      end
    end
  end
  local mask=table.concat(signature,";")
  if #options<2 then bridge.cancel("tactic",group) op.mask=nil return end
  if mask~=op.mask then bridge.cancel("tactic",group)
  elseif tick-(op.asked or 0)<120 then return end
  local condition=battle.condition(op,tick)
  local prompt="Current order "..op.phase..". "..condition
  for _,v in ipairs(options) do
    if v.phase=='exploit_gap' then
      prompt="The mission is to reach the "..objective_name..
        ". The scout confirmed the breach is open for the reserve. "..condition
    end
  end
  local danger=op.known_danger
  local advice=orders.field_advice(offered)
  if advice then prompt=prompt..' '..advice end
  if danger and tick-danger.seen<=1800 and op.scout.valid then
    local p,q=op.scout.position,danger.position
    if (p.x-q.x)^2+(p.y-q.y)^2<=24^2 then
      prompt=prompt..(danger.source_class and (" A survivor reported "..danger.source_class.." fire here.")
        or danger.turret_seen and " A survivor saw turret fire here." or " A survivor reported damage here; source unknown.")
    end
  end
  if bridge.request("tactic",group,op.generation,tick,75,prompt,
    public,op.sector) then op.mask,op.asked=mask,tick end
end

local function finish(s,op,tick,reason)
  funnel.count("raids_ended",1,op.kind)
  if not op.model then return end
  if reason=='ownership changed' and op.battle and op.battle.corridor and s.corridors then
    local counters=s.corridors.counts
    counters.ownership=(counters.ownership or 0)+1
  end
  battle.release(op,false)
  battle.finish_whole_escort(op,reason)
  bridge.cancel("tactic",tostring(op.id))
  bridge.cancel("operation","muster:"..op.id)
  bridge.cancel("operation","opening:"..op.id)
  if op.field_observer and ((op.deaths or 0)>=op.cost or reason=="group lost" or reason=="no surviving scout") then
    -- The home nest knows the paid departure. With no field witness it cannot
    -- attribute a kill, diagnose a weapon or train on the target's final health.
    bridge.record(op.sector,"lost-contact",tick,
      string.format("Lost contact with the distant group. %d units were dispatched. Objective outcome unknown.",op.cost),
      nil,op.legacy_profile,op.id,"raid")
    return
  end
  local outcome=battle.outcome(op,reason)
  local comparison
  if op.trial then
    battle.deliver_effects(op,tick)
    local trial=op.trial
    local repaired=op.battle and op.battle.repaired or 0
    trial.observed=op.lethal_hit or op.hits>0 or (op.deaths==op.cost and op.nest.valid and op.objective.valid)
    trial.uncertain=trial.uncertain or outcome=="aborted" or repaired>0 or
      (reason=="group lost" and not op.lethal_hit and op.deaths<op.cost) or
      (op.nest.valid and (op.nest.surface.peaceful_mode or op.nest.surface.no_enemies_mode)) or
      (not op.lethal_hit and changed_front(op,op.field_observer and op.scout or op.nest,op.objective)) or
      (not op.objective.valid and not op.lethal_hit)
    trial.damage,trial.destroyed=math.max(0,op.damage-repaired),op.lethal_hit==true
    local accepted=brood.record(trial,tick)
    comparison=string.format("Mix %d melee/%d ranged, deaths %d/%d, cost %d. %s. Net goal damage %.1f. ",
      trial.melee,trial.ranged,trial.dead_melee,trial.dead_ranged,trial.cost,
      accepted and "Witnessed trial" or "Inconclusive trial",trial.damage)
  end
  intelligence.outcome(s,op,tick,outcome)
  intelligence.deliver_opening(s,op,tick)
  if op.nest.valid then battle.deliver_danger(bases.book(s,op.nest),op,tick) end
  local note=string.format("%s damage goal. %d units committed, %d observed recruit deaths. %d observed objective hits, %.1f damage, %s. End: %s.",
    op.kind,op.cost,op.deaths or 0,op.hits,op.damage,op.lethal_hit and "lethal hit" or "no confirmed kill",reason)
  local counts=op.tactical_counts or {}
  note=note..string.format(" Objective %s. Interceptions %d, detours %d, feints %d.",
    op.objective_name or "unrecorded",counts.intercept or 0,counts.detour or 0,counts.feint or 0)
  local b=op.battle or {}
  note=note..string.format(" Last order %s. Repairs seen %d. Later effect unknown.",op.phase or "unknown",b.repairs or 0)
  if comparison then note=comparison..note end
  if b.rescue_result then
    local r=b.rescue_result
    local statement=string.format(" Escort %s. %d/%d home, %d/%d wounded home, %d deaths.",
      r.status,r.returned,r.sent,r.injured_returned,r.injured,r.deaths)
    note=note:sub(1,384-#statement)..statement
  end
  if op.trial and op.trial.front and op.trial.front:find('|',1,true) then
    note=observations.brief(op.trial.front):sub(1,128)..'. '..note
  end
  bridge.record(op.sector,outcome,tick,note,op.trial and op.trial.front,op.legacy_profile,op.id,op.kind=='defend' and 'defend' or 'raid')
end

local function paid_strength(op)
  local count=0
  local function add(part)
    if not part or not groups.owned(part) then return end
    for _,u in ipairs(part.group.members) do
      if u.valid and u.commandable.parent_group==part.group and (not op.recruits or op.recruits[u.unit_number]) then
        count=count+1
      end
    end
  end
  add(op)
  if op.battle then add(op.battle.reserve) add(op.battle.rescue) end
  return count
end

-- A stagger reserve and an escort repeat the walk to their own point.
local function walk_again(part,radius)
  if not groups.owned(part) then return false end
  part.walk_completed=nil
  part.group.set_command{type=defines.command.go_to_location,destination=part.command_point,radius=radius,
    distraction=defines.distraction.none}
  part.group.start_moving()
  return true
end
local function reserve_walk(part) return walk_again(part,2) end
local function escort_walk(part) return walk_again(part,3) end

-- A reserve that exhausts its re-issues keeps its own stagger deadline. An
-- operation that exhausts them ends with path_failed.
local function recover(op,tick)
  local reserve=op.battle and op.battle.reserve
  if reserve then retry.update(reserve,tick,reserve_walk) end
  return retry.update(op,tick,orders.reissue)
end

-- OPERATION_TICKS count from the attack command. Before it, the walk to the
-- objective has a travel window like a mission's outbound leg; it opens once
-- the group leaves its muster, which keeps its own deadline. A recall keeps
-- its own return window (battle.recall_window). Walks and attacks can
-- alternate, but no operation outlasts 18,000 ticks from its start.
local function within_window(op,tick)
  if tick>=op.started+deadlines.cap then return false end
  if battle.returning(op) then return true end
  if op.attack_started then return tick-op.attack_started<=OPERATION_TICKS end
  if op.battle and op.battle.muster then return true end
  op.travel_deadline=op.travel_deadline or deadlines.at(deadlines.length{op.group.position,op.destination},
    deadlines.slowest(op.group.members),tick)
  return tick<=op.travel_deadline
end

function engagements.update(tick, rules)
  local s = engagements.state()
  observe_nest(s,tick,rules.model_missions)
  rally.update(s,tick,rules)
  local active = {}
  -- Operations can compete for one goal or slot in one tick: they move by id.
  for _,id in ipairs(ordered.keys(s.operations)) do
    local op=s.operations[id]
    local escort_pending=battle.update_rescue(op,tick)
    -- An escort walks home on its own, also after its parent ended, and
    -- keeps its own deadline when its re-issues are exhausted.
    if escort_pending then retry.update(op.battle.rescue,tick,escort_walk) end
    local owned = not op.primary_end and groups.owned(op)
    local scout = owned and groups.scout(op)
    local path_failed = scout and recover(op,tick)=="exhausted"
    local expired = scout and not path_failed and not within_window(op,tick)
    local options
    if scout and not path_failed and not expired and not scout.surface.peaceful_mode and not scout.surface.no_enemies_mode then
      if op.trial and not op.trial.uncertain and op.objective.valid and tick>=(op.next_front_check or op.started+120) then
        op.trial.uncertain=changed_front(op,op.field_observer and op.scout or op.nest,op.objective)
        op.next_front_check=tick+120
      end
      if op.model then intelligence.sample_combat(op,scout,tick) end
      options = orders.candidates(op,scout,tick,rules)
    end
    if options and options[1] then
      if op.model then
        model_order(op,options,tick)
      else
        local choice = options[1]
        -- Stay on the same vehicle while the existing intercept is still valid.
        if op.phase == "intercept" then
          for _, option in ipairs(options) do
            if option.id == op.choice_id then choice=option break end
          end
        end
        if choice.id ~= op.choice_id then orders.apply_order(op,op.generation+1,options,choice.id,tick) end
      end
      active[id] = paid_strength(op)
      if op.trial and not op.trial.uncertain then
        local rescue=op.battle and op.battle.rescue_result
        op.trial.uncertain=active[id]+op.deaths+(rescue and rescue.returned or 0)<op.cost
      end
    else
      if op.model and not op.primary_end and not owned then flow.command_lost(s,tick,op.group,op.recruits) end
      local reason=not op.group.valid and "group lost" or (not owned and "ownership changed" or
        (not scout and "no surviving scout" or (path_failed and "path_failed" or
        (expired and "deadline reached" or "objective no longer eligible"))))
      reason=op.primary_end or (op.battle and op.battle.finished) or reason
      if escort_pending then
        if not op.primary_end then
          op.primary_end=reason
          bridge.cancel("tactic",tostring(id))
          battle.release(op,false)
          if owned then op.group.destroy() end
          for member in pairs(op.recruits) do
            if not op.battle.rescue.members[member] then op.recruits[member]=nil end
          end
        end
        active[id]=paid_strength(op)
      else
        finish(s,op,tick,reason)
        if owned then op.group.destroy() end
        s.operations[id] = nil
      end
    end
  end
  return active
end

function engagements.status()
  local s = storage.fed_combat
  local result = {operations={},observed_structures=0,alarms=s and s.alarms or 0,
    paid_objective_hits=s and s.paid_objective_hits or 0}
  if not s then return result end
  for _, e in ipairs(s.nests) do result.observed_structures=result.observed_structures+#e.targets end
  for _, op in pairs(s.operations) do
    result.operations[#result.operations+1] = {
      id=op.id, generation=op.generation, phase=op.primary_end and "escort_return" or op.phase, target_id=op.target_id,
      base_target_id=op.objective_id, started=op.started, committed=op.cost, present=paid_strength(op),joint_order=op.joint_order,
      order_tick=op.since,choice=op.choice_id,
      arrived=op.battle and op.battle.muster_arrived
    }
  end
  table.sort(result.operations,function(a,b) return a.id < b.id end)
  return result
end

function engagements.suspend()
  local s = storage.fed_combat
  if s then
    for _, op in pairs(s.operations) do
      battle.update_rescue(op,game.tick,"mode changed")
      finish(s,op,game.tick,"mode changed")
      if groups.owned(op) then op.group.destroy() end
    end
    storage.fed_combat = nil
  end
end

return engagements
