local priorities=require("compat.turret_priorities")
local families=require("compat.enemy_families")
local brood=require("campaign.brood_units")
local function same(a,b) assert(a==b,tostring(a).." ~= "..tostring(b)) end
local function proto(name) return {name=name,type="unit"} end
local base=proto("big-biter")
local explicit=proto("fed-tank-biter-3")
local extra=proto("another-unit")
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}
for name in pairs(prototypes.mod_data["fed-roles"].data.units) do prototypes.entity[name]=proto(name) end
prototypes.entity[explicit.name]=explicit
same(brood.role("big-biter"),"melee")
same(brood.role(extra.name),nil)
-- Every fighting role unit descends from the vanilla unit of its chassis and
-- tier, tier 5 from the behemoth; scouts are no variant.
local targets=families.targets()
same(table.concat(targets["big-biter"],","),
  "fed-ceramic-biter-3,fed-mirror-biter-3,fed-runner-biter-3,fed-swarm-biter-3,fed-tank-biter-3")
same(table.concat(targets["small-spitter"],","),"fed-artillery-spitter-1")
same(table.concat(targets["behemoth-spitter"],","),"fed-artillery-spitter-4,fed-artillery-spitter-5,fed-spitter-5")
same(#targets["behemoth-biter"],10)
for _,list in pairs(targets) do
  for _,name in ipairs(list) do assert(not name:find("scout",1,true),name) end
end
same(families.is_nest("spitter-spawner"),true)
same(families.is_nest("another-spawner"),false)
local force={}
local circuit={set_priority_list=false}
local turret={valid=true,type="ammo-turret",force=force,priority_targets={extra,base,explicit},
  ignore_unprioritised_targets=true,get_control_behavior=function() return circuit end}
-- The engine reads priority_targets as a fresh array, so a caller's earlier
-- read does not grow while it writes.
function turret.set_priority_target(i,name)
  local list={table.unpack(turret.priority_targets)}
  list[i]=prototypes.entity[name]
  turret.priority_targets=list
end
local player={selected=turret,force=force,can_reach_entity=function() return false end,print=function() end}
local allowed=false
game={get_player=function() return player end,permissions={get_group=function() return {allows_action=function() return allowed end} end}}
defines={input_action={select_entity_filter_slot=42}}
priorities.request{player_index=1}
same(#turret.priority_targets,3)
player.can_reach_entity=function() return true end
priorities.request{player_index=1}
same(#turret.priority_targets,3)
allowed=true
player.force={}
priorities.request{player_index=1}
same(#turret.priority_targets,3)
player.force=force
circuit.set_priority_list=true
priorities.request{player_index=1}
same(#turret.priority_targets,3)
circuit.set_priority_list=false
priorities.request{player_index=1}
same(#turret.priority_targets,7)
same(turret.priority_targets[4].name,"fed-ceramic-biter-3")
same(turret.priority_targets[7].name,"fed-swarm-biter-3")
same(turret.priority_targets[1],extra)
same(turret.priority_targets[2],base)
same(turret.priority_targets[3],explicit)
same(turret.ignore_unprioritised_targets,true)
same(priorities.apply(turret),"unchanged")
turret.priority_targets={explicit}
same(priorities.apply(turret),"unchanged")
turret.priority_targets={}
same(priorities.apply(turret),"empty")
return true
