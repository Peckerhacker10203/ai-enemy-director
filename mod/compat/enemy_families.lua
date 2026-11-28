-- Runtime relationships only. A generated prototype must exist, have the expected
-- type and have been created by Smart Enemies before the director recognizes it.
local families={}
local smart="smart-enemy-ai"
local kinds={["biter-spawner"]="unit-spawner",["spitter-spawner"]="unit-spawner"}
local brood_parents={
  ["fed-reserve-spitter"]="medium-spitter",["fed-siege-spitter"]="big-spitter",
  ["fed-siege-ii-spitter"]="big-spitter",["fed-runner-biter"]="big-biter",["fed-armored-biter"]="big-biter"
}
for _,size in ipairs{"small","medium","big","behemoth"} do
  kinds[size.."-biter"]="unit"
  kinds[size.."-spitter"]="unit"
  kinds[size.."-worm-turret"]="turret"
end
for name in pairs(brood_parents) do kinds[name]="unit" end

local parents,children={},nil

function families.refresh()
  parents,children={},nil
end

function families.smart_active()
  return script and script.active_mods and script.active_mods[smart]
end

function families.base(name)
  if kinds[name] or not families.smart_active() then return name end
  if parents[name]~=nil then return parents[name] or name end
  local base,damage,level=name:match("^(.-)%-smart%-nest%-resist%-(.+)%-(%d+)$")
  local nest=base~=nil
  if not nest then base,damage,level=name:match("^(.-)%-smart%-resist%-(.+)%-(%d+)$") end
  local kind=base and kinds[base]
  local valid=kind and nest==(kind=="unit-spawner") and prototypes.damage[damage]
    and tonumber(level)>=1 and tonumber(level)<=10
  if valid then
    local proto,original=prototypes.entity[name],prototypes.entity[base]
    valid=proto and original and proto.type==kind and original.type==kind
      and prototypes.get_history(kind,name).created==smart
  end
  parents[name]=valid and base or false
  return parents[name] or name
end

function families.is_nest(name)
  return kinds[families.base(name)]=="unit-spawner"
end

-- Construct this index only when a player requests turret priorities. An
-- explicit specialist entry expands only to derivatives of that specialist.
function families.targets()
  if children then return children end
  children={}
  local function record(base,name)
    local list=children[base] or {}
    list[#list+1]=name
    children[base]=list
  end
  for name in pairs(prototypes.get_entity_filtered{
    {filter="type",type="unit"},{filter="type",type="unit-spawner"},{filter="type",type="turret"}
  }) do
    local base=families.base(name)
    if base~=name then record(base,name) end
    if brood_parents[base] then record(brood_parents[base],name) end
  end
  for _,list in pairs(children) do table.sort(list) end
  return children
end

-- Smart's documented opt-out takes the real LuaCommandable. Protect a new
-- empty director group before transferring its first paid member.
function families.protect(group)
  if not families.smart_active() then return true end
  local api=remote.interfaces[smart]
  if not (api and api.ignore_group) then return false end
  return remote.call(smart,"ignore_group",group)==true
end

-- Configuration changes can introduce Smart into an existing map. Reclaim an
-- old exemption only while both its command and its recorded roster match.
function families.protect_roster(group,roster)
  if not roster then return false end
  for _,animal in ipairs(group.members) do
    if not animal.valid or not roster[animal.unit_number] then return false end
  end
  return families.protect(group)
end

function families.create_group(surface,position,force)
  local group=surface.create_unit_group{position=position,force=force}
  if group and not families.protect(group) then
    group.destroy()
    return
  end
  return group
end

return families
