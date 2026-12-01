local groups = require("field.recruitment")
local observations = require("field.contact_map")
local battle = require("field.battle")
local retry = require("field.command_retry")
local orders = {}

-- Preserve both continuity and the legal default when a busy encounter has
-- more actions than fit on the wire. Rank sightings before trimming labels.
local urgency={evacuate=12,retreat=11,fire_wait=10,cross_opening=10,exploit_gap=9,breach=8,supply_arm=8,
  stagger=7,worm_counter=7}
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
  if present.fire_wait or present.stagger then return 'Limit exposure to witnessed fire. Check the second approach before committing reserves.' end
end

-- Every operation is a defense (spec 5.2.12): it engages the attacker while
-- the attacker stands at the nest.
function orders.candidates(op, scout, tick, rules)
  local extra,exclusive=battle.candidates(op,scout,tick,rules)
  if exclusive then return extra end
  if not observations.hostile(scout,op.objective) or not rules.reserve or not observations.is_nest(op.nest) or
    not observations.at_nest(op.nest,op.objective) then return {} end
  extra[#extra+1]={phase=op.kind, entity=op.objective, id=op.kind.."/"..op.objective_id}
  return extra
end

-- A new command starts a new walk: forget the last one's completion.
local function command(op, phase, point, entity)
  op.walk_completed=nil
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
  if not groups.owned(op) then return false end
  if not op.command_point and not observations.hostile(op.group,op.target) then return false end
  command(op,op.phase,op.command_point,op.target)
  return true
end

function orders.apply_order(op, generation, options, id, tick)
  if generation ~= op.generation+1 or not groups.owned(op) then return false end
  for _, choice in ipairs(options) do
    if choice.id == id and (choice.point or (choice.entity and observations.hostile(op.group,choice.entity))) then
      if op.choice_id == id then return false end
      if op.model then
        local selection=battle.selected(op,choice,tick)
        if not selection then return false end
        if selection=="detached" then
          op.generation=generation
          return true
        end
      end
      retry.forget(op)
      command(op,choice.phase,choice.point,choice.entity)
      -- The attack window opens when the group turns to attacking. A switch
      -- from one attack target to another keeps the open window.
      if not choice.point and (op.command_point or not op.attack_started) then op.attack_started=tick end
      op.generation, op.choice_id, op.since = generation, id, tick
      op.phase, op.target, op.target_id = choice.phase, choice.entity, choice.entity and choice.entity.unit_number
      op.command_point=choice.point
      return true
    end
  end
  return false
end

return orders
