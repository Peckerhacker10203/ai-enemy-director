local priorities=require("compat.turret_priorities")
local families=require("compat.enemy_families")
local brood=require("campaign.brood_units")
local function same(a,b) assert(a==b,tostring(a).." ~= "..tostring(b)) end
local function proto(name) return {name=name,type="unit"} end
local base=proto("big-biter")
local explicit=proto("fed-armored-biter")
local extra=proto("another-unit")
prototypes={entity={[explicit.name]=explicit,["fed-runner-biter"]=proto("fed-runner-biter")}}
same(brood.role("big-biter"),"melee")
same(brood.role(extra.name),nil)
same(families.is_nest("spitter-spawner"),true)
same(families.is_nest("another-spawner"),false)
local force={}
local circuit={set_priority_list=false}
local turret={valid=true,type="ammo-turret",force=force,priority_targets={extra,base,explicit},
  ignore_unprioritised_targets=true,get_control_behavior=function() return circuit end}
function turret.set_priority_target(i,name) turret.priority_targets[i]=prototypes.entity[name] end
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
same(turret.priority_targets[4].name,"fed-runner-biter")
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
