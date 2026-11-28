local families=require("compat.enemy_families")
local groups = {}
local brood=require("campaign.brood_units")
local tech=require("campaign.brood_technology")

local function pledged(id)
  local s=storage and storage.fed_combat
  if s then
    for _,op in pairs(s.operations or {}) do if op.recruits and op.recruits[id] then return true end end
    for _,trip in pairs(s.missions or {}) do if trip.recruits and trip.recruits[id] then return true end end
  end
  local colonies=storage and storage.fed_colonies
  for _,m in pairs(colonies and colonies.missions or {}) do if m.members and m.members[id] then return true end end
  return false
end

function groups.eligible(unit, nest, defending_against, allowed)
  if not (unit.valid and brood.role(unit.name) and unit.force == nest.force and unit.active) then
    return false
  end
  local branch=brood.branch(unit.name)
  if branch and not (allowed or tech.allowed(nest.force))[branch] then return false end
  local ai = unit.commandable
  if not ai or ai.parent_group or not unit.ai_settings.join_attacks or
    (ai.spawner and ai.spawner ~= nest) then return false end
  if pledged(unit.unit_number) then return false end
  local origin=not ai.spawner and brood.origin(unit)
  if origin and origin~=nest.unit_number then return false end
  -- A detached Smart raid unit has no proven home. Only native ownership
  -- or a surviving director hatch record can associate a variant with a nest.
  if not ai.spawner and not origin and families.base(unit.name)~=unit.name then return false end
  local distraction = ai.distraction_command
  if distraction and (not defending_against or distraction.target ~= defending_against) then
    return false
  end
  -- Factorio 2.1 wraps a returning guard's idle wander in a one-part
  -- compound command. Ignore patrols, attacks and mixed command sequences.
  local cmd = ai.command
  if not cmd then return true end
  if origin and brood.standby(unit,cmd) then return true end
  if ai.spawner ~= nest or not unit.ai_settings.allow_try_return_to_spawner then return false end
  if cmd.type == defines.command.compound and #cmd.commands == 1 then cmd = cmd.commands[1] end
  -- In 2.1.25 a script-issued wander, even without an explicit duration,
  -- reads back with ticks_to_wait. Native idle patrols omit that field.
  return cmd.type == defines.command.wander and cmd.radius == 10 and not cmd.ticks_to_wait
end

function groups.free_units(nest, defending_against, scan_limit)
  local nearby = nest.surface.find_entities_filtered{
    position=nest.position, radius=20, force=nest.force, type="unit", limit=scan_limit or 48
  }
  local free = {}
  local allowed
  for _, unit in ipairs(nearby) do
    if not allowed and brood.branch(unit.name) then allowed=tech.allowed(nest.force) end
    if groups.eligible(unit, nest, defending_against, allowed) then free[#free+1] = unit end
  end
  table.sort(free,function(a,b) return a.unit_number<b.unit_number end)
  return free
end

function groups.capacity(nest,limit,garrison,defending_against)
  local free=groups.free_units(nest,defending_against)
  local ordinary=0
  for _,u in ipairs(free) do if not brood.is_siege(u.name) then ordinary=ordinary+1 end end
  return math.max(0,math.min(limit,#free-garrison,ordinary+math.floor(ordinary/7)))
end

-- Add ordinary units first so a failed engine transfer cannot leave too many
-- siege specialists in the actual (possibly smaller) departing group.
function groups.form(nest, units, limit, assembly_point)
  if #units==0 or limit<1 then return end
  local group=families.create_group(nest.surface,assembly_point or units[1].position,nest.force)
  if not group then return end
  local admitted,siege=0,0
  local allowed
  local function add(u)
    if u.valid and u.commandable and not u.commandable.parent_group then
      local branch=brood.branch(u.name)
      if branch then
        allowed=allowed or tech.allowed(nest.force)
        if not allowed[branch] then return false end
      end
      group.add_member(u)
      if u.commandable.parent_group==group then admitted=admitted+1 return true end
    end
  end
  for _,u in ipairs(units) do
    if admitted>=limit then break end
    if not brood.is_siege(u.name) then add(u) end
  end
  for _,u in ipairs(units) do
    if admitted>=limit or siege+1>brood.siege_limit(admitted+1) then break end
    if brood.is_siege(u.name) and add(u) then siege=siege+1 end
  end
  local assigned=group.members
  if #assigned==0 then group.destroy() return end
  local first=assigned[1]
  local function distance(u)
    return (u.position.x-nest.position.x)^2+(u.position.y-nest.position.y)^2
  end
  for _,u in ipairs(assigned) do
    if distance(u)<distance(first) or (distance(u)==distance(first) and u.unit_number<first.unit_number) then first=u end
  end
  return group, first, #assigned
end

function groups.recruit(nest, limit, garrison, defending_against)
  local free=groups.free_units(nest,defending_against)
  return groups.form(nest,free,math.min(limit,#free-garrison))
end

function groups.owned(op)
  local g = op.group
  if not (g.valid and g.unique_id == op.id and g.is_script_driven and not g.parent_group) then
    return false
  end
  if op.paid_only then
    for _,member in ipairs(g.members) do if not op.recruits[member.unit_number] then return false end end
  end
  local cmd = g.command
  -- A different script may have deliberately taken this group over.
  if op.command_point and cmd then
    local p=cmd.destination
    return cmd.type==defines.command.go_to_location and p and
      math.abs(p.x-op.command_point.x)<0.01 and math.abs(p.y-op.command_point.y)<0.01
  end
  if not cmd or not op.target then return true end
  if op.phase == "detour" then
    local p = cmd.destination
    return cmd.type == defines.command.go_to_location and p and
      math.abs(p.x-op.waypoint.x)<0.01 and math.abs(p.y-op.waypoint.y)<0.01
  end
  if cmd.type ~= defines.command.attack then return false end
  local target = cmd.target
  if target and target.valid then return target.unit_number == op.target_id end
  return not op.target.valid
end

function groups.scout(op)
  if op.scout.valid and op.scout.commandable.parent_group == op.group then return op.scout end
  local unit = op.group.members[1]
  if unit then op.scout = unit end
  return unit
end

return groups
