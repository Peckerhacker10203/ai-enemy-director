local groups = require("field.recruitment")
local observations = require("field.contact_map")
local battle = require("field.battle")
local foot_search=require('field.foot_search')
local intelligence = require("field.intelligence")
local retry = require("field.command_retry")
local orders = {}

-- Preserve both continuity and the legal default when a busy encounter has
-- more actions than fit on the wire. Rank sightings before trimming labels.
local urgency={evacuate=12,retreat=11,fire_wait=10,cross_opening=10,exploit_gap=9,breach=8,supply_arm=8,
  stagger=7,worm_counter=7,intercept=5,foot_search=5,detour=4,feint=3}
function orders.model_menu(options,current,previous)
  if #options<=6 then return options end
  local ranked={}
  for i,v in ipairs(options) do
    local priority=urgency[v.phase] or 1
    if previous and not previous[v.id] then priority=priority+5 end
    if v.id==current or i==#options then priority=100 end
    ranked[i]={index=i,priority=priority}
  end
  table.sort(ranked,function(a,b)
    return a.priority>b.priority or (a.priority==b.priority and a.index<b.index)
  end)
  local selected,result={},{}
  for i=1,6 do selected[ranked[i].index]=true end
  for i,v in ipairs(options) do if selected[i] then result[#result+1]=v end end
  return result
end

function orders.field_advice(options)
  local present={}
  for _,v in ipairs(options) do present[v.phase]=true end
  if present.cross_opening then return 'The interior facility is visible beyond a checked wall opening. Compare its value with the current target.' end
  if present.exploit_gap then return 'Reserve mission: reinforce only while the lead group can still fight. An opening alone is insufficient.' end
  if present.supply_arm then return 'A witnessed reload depends on its inserter. Compare interrupting ammunition with finishing the gun.' end
  if present.intercept then return 'Intercept only during the closing window. Keep the original objective when the driver escapes.' end
  if present.foot_search then return 'A paid recruit saw an engineer fire. Weigh checking the last firing position against finishing the assigned structure.' end
  if present.fire_wait or present.stagger then return 'Limit exposure to witnessed fire. Check the second approach before committing reserves.' end
end

function orders.candidates(op, scout, tick, rules)
  local extra,exclusive=battle.candidates(op,scout,tick,rules)
  if exclusive then return extra end
  if not observations.hostile(scout,op.objective) then return {} end
  local base = {phase=op.kind, entity=op.objective, id=op.kind.."/"..op.objective_id}
  if op.kind == "defend" then
    if not rules.reserve or not observations.is_nest(op.nest) or
      not observations.at_nest(op.nest,op.objective) then return {} end
    extra[#extra+1]=base
    return extra
  end
  local search=foot_search.option(op,tick,rules)
  if op.phase=='foot_search' then
    return search and {search,base} or {base}
  end
  if search then extra[#extra+1]=search end
  local approach=rules.alternate_route and intelligence.tactical_approach(op,scout,tick,rules)
  if approach then
    table.insert(extra,1,{phase="detour",id="via:"..approach.target..":"..approach.seen,
      label="Use the scout's checked "..approach.side.." approach",entity=op.objective,
      point=approach.position,learned=approach.seen})
  end
  if not op.route_checked and rules.alternate_route then
    op.route_checked=true
    op.waypoint=observations.side_waypoint(scout,op.destination)
  end
  if op.waypoint and not op.route_done then
    local p,q = scout.position,op.waypoint
    if not rules.alternate_route or (p.x-q.x)^2+(p.y-q.y)^2 <= 3.5^2 or
      -- The route already passed its terrain check; moving group members now
      -- occupy that leg. Recheck newly observed firing sectors as it advances.
      tick-op.started >= 480 or not observations.safe_leg(scout,q,nil,false) then
      op.route_done=true
    else
      extra[#extra+1]={phase="detour",entity=op.objective,id="detour/"..op.objective_id,point=q}
      extra[#extra+1]=base
      return extra
    end
  end
  if (op.phase == "intercept" and tick-op.since >= rules.chase_ticks) or tick < op.retry_intercept then
    extra[#extra+1]=base
    return extra
  end
  local options = observations.vehicles(op,scout,tick,rules.chase_ticks)
  if op.model and rules.feint and not op.feint_done then
    if op.phase=="feint" and tick-op.since>=90 then
      op.feint_done=true
    else
      local decoy=observations.decoy(scout,op)
      if decoy then
        options[#options+1]={phase="feint",entity=decoy,id="feint/"..decoy.unit_number}
      end
    end
  end
  for _,v in ipairs(options) do extra[#extra+1]=v end
  extra[#extra+1] = base
  return extra
end

-- A new command starts a new walk: forget the last one's completion.
local function command(op, phase, point, entity)
  op.walk_completed,op.home_interrupted=nil,nil
  if point then
    local crossing=phase=='cross_opening'
    op.group.set_command{type=defines.command.go_to_location,destination=point,
      radius=crossing and .35 or 1.5,distraction=defines.distraction.none,
      pathfind_flags=crossing and {cache=false,allow_paths_through_own_entities=true} or nil}
  else
    op.group.set_command{type=defines.command.attack,target=entity,distraction=defines.distraction.none}
  end
  op.group.start_moving()
end

-- Repeat the current order after its command failed. Unlike a model choice,
-- the same order may be given again.
function orders.reissue(op)
  if op.phase=="muster" or not groups.owned(op) then return false end
  if not op.command_point and not observations.hostile(op.group,op.target) then return false end
  command(op,op.phase,op.command_point,op.target)
  return true
end

function orders.apply_order(op, generation, options, id, tick)
  if generation ~= op.generation+1 or not groups.owned(op) then return false end
  for _, choice in ipairs(options) do
    if choice.id == id and (choice.point or (choice.entity and observations.hostile(op.group,choice.entity))) then
      if op.choice_id == id then return false end
      if choice.phase=='foot_search' and not foot_search.select(op,choice,tick) then return false end
      if choice.learned then
        local current=intelligence.tactical_approach(op,op.scout,tick)
        if not current or current.seen~=choice.learned then return false end
      end
      if op.model then
        local selection=battle.selected(op,choice,tick)
        if not selection then return false end
        if selection=="detached" then
          op.generation=generation
          return true
        end
      end
      if op.phase=="feint" then op.feint_done=true end
      if op.phase == "intercept" then op.retry_intercept = tick+120 end
      -- A group created at its assembly point must remain in Factorio's
      -- gathering state while its recruits approach from different nests.
      if choice.phase~="muster" then
        retry.forget(op)
        command(op,choice.phase,choice.point,choice.entity)
        -- The attack window opens when the group turns to attacking. A switch
        -- from one attack target to another keeps the open window.
        if not choice.point and (op.command_point or not op.attack_started) then op.attack_started=tick end
      end
      if op.model and (choice.phase=="intercept" or choice.phase=="detour" or choice.phase=="feint") then
        op.tactical_counts=op.tactical_counts or {}
        op.tactical_counts[choice.phase]=(op.tactical_counts[choice.phase] or 0)+1
      end
      op.generation, op.choice_id, op.since = generation, id, tick
      op.phase, op.target, op.target_id = choice.phase, choice.entity, choice.entity and choice.entity.unit_number
      op.command_point=choice.point
      return true
    end
  end
  return false
end

return orders
