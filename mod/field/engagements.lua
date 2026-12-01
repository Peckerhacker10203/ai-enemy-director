local groups = require("field.recruitment")
local observations = require("field.contact_map")
local orders = require("field.squad_orders")
local battle = require("field.battle")
local rally = require("field.battle_rally")
local corridor=require('field.breach_corridor')
local bridge = require("inference.map_session")
local brood = require("campaign.brood")
local intelligence = require("field.intelligence")
local origin_reports=require('field.origin_reports')
local flow=require("field.recruitment_flow")
local funnel=require("field.funnel")
local retry=require("field.command_retry")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local registry=require("field.nest_registry")
local ordered=require("field.ordered")
-- Every attack is a commanded wave (spec 5.2.12). The operations here are
-- defenses: a nest's free units against an attacker at the nest.
local engagements = {}

local ALARM_TICKS = 360
local OPERATION_TICKS = 3600

function engagements.state()
  if not storage.fed_combat then
    storage.fed_combat = {nests={}, index={}, scan=1, offer=1, operations={}, alarms=0}
  end
  return storage.fed_combat
end

local remember=registry.remember
engagements.migrate=registry.migrate

-- A 0.20 operation menu or plan draft can still hold a retired option: a
-- raid, a lead, a joint order or a brood purchase.
local RETIRED={objective=true,lead=true,joint=true}
local function offers_retired(candidates)
  for _,v in ipairs(candidates or {}) do
    if RETIRED[v.kind] or v.source=='brood' then return true end
  end
  return false
end

-- 0.20 saves: raids, leads and joint operations retired (5.2.12). Each one
-- in flight dissolves in place with its stagger reserve and its escort, its
-- model questions are withdrawn and its booking leaves the front ledger, so
-- no front slot or unit count stays committed; its credits were spent at
-- launch. The joint order and the raid donor cursors go with them, and so do
-- a menu awaiting its answer and a draft awaiting its plan that offer a
-- retired option, so no answer reaches one.
function engagements.retire(s,director)
  if not s then return end
  local function dissolve(part)
    if part and part.group and part.group.valid then part.group.destroy() end
  end
  local function drop(id)
    bridge.cancel("tactic",tostring(id))
    bridge.cancel("operation","muster:"..id)
    bridge.cancel("operation","opening:"..id)
    if director then director.booked[id]=nil end
  end
  for _,id in ipairs(ordered.keys(s.operations)) do
    local op=s.operations[id]
    if op.kind~="defend" then
      local b=op.battle or {}
      dissolve(op) dissolve(b.reserve) dissolve(b.rescue)
      drop(id)
      s.operations[id]=nil
    end
  end
  for _,id in ipairs(ordered.keys(s.missions or {})) do
    local trip=s.missions[id]
    if trip.spec.kind=="lead" then
      dissolve(trip)
      drop(id)
      s.missions[id]=nil
    end
  end
  for _,entry in ipairs(s.nests) do entry.donor_cursor=nil end
  s.joint=nil
  if offers_retired(s.proposed) then
    s.proposed,s.proposed_order,s.proposed_wait_key,s.proposed_alarm=nil,nil,nil,nil
  end
  if s.awaiting_plan and offers_retired(s.awaiting_plan.candidates) then s.awaiting_plan=nil end
end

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
  intelligence.impact(s,nest,target,event.tick)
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

-- An attacker another defense already engages is not offered again.
function engagements.target_available(s,target)
  for _, op in pairs(s.operations) do
    if not op.primary_end and op.objective_id==target.unit_number then return false end
  end
  return true
end

local function start(s,rules,tick,nest,target,model,group,first,count)
  local op = {
    id=group.unique_id, group=group, scout=first, nest=nest, origin=nest.position,
    destination=target.position, objective=target, objective_id=target.unit_number,
    kind="defend", objective_name=target.name:sub(1,48), started=tick, generation=0, samples={}, retry_intercept=0,
    model=model, cost=count, sector=observations.sector(nest.position), damage=0, hits=0, nest_hit=true,
    recruits={}, deaths=0
  }
  local book=bases.book(s,nest)
  local note=book and book.danger
  if note and tick-note.seen<=1800 then op.known_danger=note end
  for _,member in ipairs(group.members) do op.recruits[member.unit_number]=brood.role(member.name) or true end
  local options = orders.candidates(op,first,tick,rules)
  local first_order = model and options[#options] or options[1]
  if not first_order or not orders.apply_order(op,1,options,first_order.id,tick) then return end
  intelligence.observe_industry(op,tick)
  s.operations[op.id] = op
  funnel.count("raids_launched",1,op.kind)
  return op.id, count
end

-- The nest's free units engage the attacker at the nest; defense_garrison
-- units (1 unless given) stay home. Idle units are recruited for nothing else.
function engagements.defend(s,rules,tick,nest,attacker,model,defense_garrison)
  if not engagements.target_available(s,attacker) then return end
  local group,first,count=groups.recruit(nest,rules.recruit_limit,defense_garrison or 1,attacker)
  if not group then return end
  local id=start(s,rules,tick,nest,attacker,model,group,first,count)
  if not id then group.destroy() return end
  return id,count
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
      funnel.count("paid_objective_hits",1,op.kind)
      if op.phase=='interior_attack' then intelligence.report_opening(s,op,cause,target,game.tick) end
    end
    op.hits=op.hits+1
    op.damage=op.damage+damage
    battle.note_hit(op,game.tick,remaining)
    if remaining and remaining<=0 then
      corridor.wall_lost(op,cause,target,game.tick)
      op.lethal_hit=true
    end
  end
  return true,op
end

function engagements.battle_damage(event)
  local s=storage.fed_combat
  if not s then return end
  local victim=event.entity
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

function engagements.death(entity)
  local s=storage.fed_combat
  if not s or not entity.valid then return end
  for _,op in pairs(s.operations) do
    if op.recruits and op.recruits[entity.unit_number] then
      op.recruits[entity.unit_number]=nil
      op.deaths=op.deaths+1
      local escort=op.battle and (op.battle.rescue or op.battle.rescue_all)
      if escort and escort.members[entity.unit_number] then escort.deaths=escort.deaths+1 end
      return
    end
  end
  for _,trip in pairs(s.missions or {}) do
    if trip.recruits and trip.recruits[entity.unit_number] then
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
  battle.release(op,false)
  battle.finish_whole_escort(op,reason)
  bridge.cancel("tactic",tostring(op.id))
  local outcome=battle.outcome(op,reason)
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
  if b.rescue_result then
    local r=b.rescue_result
    local statement=string.format(" Escort %s. %d/%d home, %d/%d wounded home, %d deaths.",
      r.status,r.returned,r.sent,r.injured_returned,r.injured,r.deaths)
    note=note:sub(1,384-#statement)..statement
  end
  bridge.record(op.sector,outcome,tick,note,nil,nil,op.id,op.kind)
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
-- attacker has a travel window like a mission's outbound leg. A recall keeps
-- its own return window (battle.recall_window). Walks and attacks can
-- alternate, but no operation outlasts 18,000 ticks from its start.
local function within_window(op,tick)
  if tick>=op.started+deadlines.cap then return false end
  if battle.returning(op) then return true end
  if op.attack_started then return tick-op.attack_started<=OPERATION_TICKS end
  op.travel_deadline=op.travel_deadline or deadlines.at(deadlines.length{op.group.position,op.destination},
    deadlines.pace(op.group.members),tick)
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
    else
      if op.model and not op.primary_end and not owned then flow.command_lost(s,tick,op.group,op.recruits) end
      -- Death comes first (5.8): an operation whose units all died is lost,
      -- whatever the engine then did to its emptied group.
      local reason=op.deaths>=op.cost and "lost" or (not op.group.valid and "group lost" or
        (not owned and "ownership changed" or (not scout and "no surviving scout" or
        (path_failed and "path_failed" or (expired and "deadline reached" or "objective no longer eligible")))))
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
      base_target_id=op.objective_id, started=op.started, committed=op.cost, present=paid_strength(op),
      order_tick=op.since,choice=op.choice_id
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
