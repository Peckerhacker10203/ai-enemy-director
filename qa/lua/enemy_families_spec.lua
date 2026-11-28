local families=require("compat.enemy_families")
local priorities=require("compat.turret_priorities")
local brood=require("campaign.brood_units")
local groups=require("field.recruitment")
local mod="smart-enemy-ai"
script={active_mods={[mod]="10.9.20"}}
local owners={}
local entities={}
prototypes={entity=entities,damage={fire=true,["ion-beam"]=true},get_entity_filtered=function() return entities end,
  get_history=function(_,name) return {created=owners[name]} end}
local function proto(name,kind,owner)
  entities[name]={name=name,type=kind}
  owners[name]=owner
  return name
end
local function variant(base,kind,damage,level,owner)
  local suffix=kind=="unit-spawner" and "-smart-nest-resist-" or "-smart-resist-"
  return proto(base..suffix..damage.."-"..level,kind,owner or mod)
end
local function same(a,b) assert(a==b,tostring(a).." ~= "..tostring(b)) end
local base=proto("big-biter","unit","base")
local armored=proto("fed-armored-biter","unit","factorio-enemy-director")
local siege=proto("fed-siege-ii-spitter","unit","factorio-enemy-director")
local nest=proto("biter-spawner","unit-spawner","base")
local bad=variant(base,"unit","fire",5,"another-mod")
local good=variant(base,"unit","ion-beam",1)
local fake=variant("unknown-biter","unit","fire",1)
local long=variant(siege,"unit","fire",1)
local wrong_kind=proto("medium-biter-smart-resist-fire-1","turret",mod)
local unknown_damage=variant(base,"unit","fiction",1)
local profile=variant(nest,"unit-spawner","fire",3)
same(brood.role(bad),nil)
same(brood.role(fake),nil)
same(brood.role(wrong_kind),nil)
same(brood.role(unknown_damage),nil)
same(brood.role(good),"melee")
same(brood.branch(long),"siege-ii")
same(brood.is_siege(long),true)
same(families.is_nest(profile),true)
local force={}
local home={force=force,unit_number=5}
local wrong={force=force,unit_number=7}
local animal={valid=true,active=true,name=good,unit_number=8,force=force,commandable={spawner=home},ai_settings={join_attacks=true}}
storage={}
same(groups.eligible(animal,home),true)
same(groups.eligible(animal,wrong),false)
animal.commandable.spawner=nil
same(groups.eligible(animal,home),false)
animal.commandable.spawner=home
animal.commandable.parent_group={}
same(groups.eligible(animal,home),false)
animal.commandable.parent_group=nil
animal.commandable.command={type=99}
same(groups.eligible(animal,home),false)
local circuit={set_priority_list=false}
local turret={valid=true,type="ammo-turret",force=force,priority_targets={entities[bad],entities[base],entities[armored]},
  ignore_unprioritised_targets=true,get_control_behavior=function() return circuit end}
function turret.set_priority_target(i,name) turret.priority_targets[i]=entities[name] end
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
same(turret.priority_targets[4].name,good)
same(turret.priority_targets[1].name,bad)
same(turret.priority_targets[2].name,base)
same(turret.priority_targets[3].name,armored)
same(turret.ignore_unprioritised_targets,true)
same(priorities.apply(turret),"unchanged")
turret.priority_targets={entities[good]}
same(priorities.apply(turret),"unchanged")
turret.priority_targets={}
same(priorities.apply(turret),"empty")
local group,removed={valid=true},false
group.destroy=function() removed=true end
local surface={create_unit_group=function() return group end}
local protected
remote={interfaces={[mod]={ignore_group=true}},call=function(name,method,object)
  same(name,mod);same(method,"ignore_group");protected=object;return true
end}
same(families.create_group(surface,{},force),group)
same(protected,group)
group.members={{valid=true,unit_number=4},{valid=true,unit_number=7}}
protected=nil
same(families.protect_roster(group,{[4]=true}),false)
same(protected,nil)
same(families.protect_roster(group,{[4]=true,[7]=true}),true)
same(protected,group)
remote.call=function() return false end
same(families.create_group(surface,{},force),nil)
same(removed,true)
script.active_mods={}
families.refresh()
same(families.base(good),good)
same(families.create_group(surface,{},force),group)
return true
