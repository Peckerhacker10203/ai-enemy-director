-- Runs in an isolated copy of the shipped director after its regular control handlers.
local families=require("compat.enemy_families")
local priorities=require("compat.turret_priorities")
local groups=require("field.recruitment")
local units=require("campaign.brood_units")
local contacts=require("field.contact_map")
local smart=script.active_mods["smart-enemy-ai"]

local function place(name,x,y,force)
  return assert(game.surfaces.nauvis.create_entity{name=name,position={x,y},force=force})
end

local function member(name)
  local proto=assert(prototypes.entity[name])
  assert(prototypes.get_history(proto.type,name).created=="smart-enemy-ai")
  return name
end

local function setup()
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({0,0},4)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{-60,-60},{60,60}}}) do
    if e.valid and e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=-60,60 do for y=-60,60 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles)
  local t={start=game.tick}
  storage.family_test=t
  local root="big-biter"
  local selected=smart and member("big-biter-smart-resist-fire-1") or "fed-runner-biter"
  local gun=place("gun-turret",28,35,"player")
  gun.set_priority_target(1,"small-spitter")
  gun.set_priority_target(2,root)
  gun.set_priority_target(3,"fed-armored-biter")
  gun.ignore_unprioritised_targets=true
  local circuit=gun.get_or_create_control_behavior()
  circuit.set_priority_list=true
  assert(priorities.apply(gun)=="circuit" and #gun.priority_targets==3)
  circuit.set_priority_list=false
  local result,n=priorities.apply(gun)
  assert(result=="added",result)
  assert(gun.priority_targets[1].name=="small-spitter" and gun.priority_targets[2].name==root)
  assert(gun.priority_targets[3].name=="fed-armored-biter" and gun.ignore_unprioritised_targets)
  local target_seen=false
  for _,p in ipairs(gun.priority_targets) do if p.name==selected then target_seen=true end end
  assert(target_seen and priorities.apply(gun)=="unchanged")
  local outsider=place("small-biter",33,35,"enemy")
  local target=place(selected,39,35,"enemy")
  for _,e in ipairs{outsider,target} do
    e.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none,ticks_to_wait=3600}
  end
  t.gun,t.target,t.outsider,t.health,t.other_health=gun,target,outsider,target.health,outsider.health
  t.ammo=gun.insert{name="firearm-magazine",count=20}
  assert(t.ammo==20)
  local loaded={}
  for name,version in pairs(script.active_mods) do loaded[name]=version end
  t.report={smart=smart or "absent",variant=selected,targets_added=n,active=loaded}

  if smart then
    local profile=member("biter-spawner-smart-nest-resist-fire-1")
    local nest=place(profile,-30,-25,"enemy")
    assert(contacts.is_nest(nest) and families.base(profile)=="biter-spawner")
    assert(units.role(member("small-spitter-smart-resist-fire-1"))=="ranged")
    assert(units.role(member("small-biter-smart-resist-fire-1"))=="melee")
    t.nest=nest
    t.foreign_home=place("spitter-spawner",-18,-26,"enemy")
    local other=place(member("small-biter-smart-resist-fire-1"),-26,-25,"enemy")
    local foreign=s.create_unit_group{position=other.position,force="enemy"}
    foreign.add_member(other)
    foreign.set_command{type=defines.command.go_to_location,destination={-55,-25},distraction=defines.distraction.none}
    assert(not groups.eligible(other,nest))
    assert(other.commandable.parent_group==foreign and foreign.command.destination.x==-55)
    local control_squad=remote.call("smart-enemy-ai","test_squad_from_group",foreign,{x=-55,y=-25})
    assert(control_squad,"foreign group's adoption control failed")
    t.report.foreign_group=foreign.unique_id
    t.report.foreign_squad=control_squad
    local solo=place(member("small-biter-smart-resist-fire-1"),-22,-25,"enemy")
    assert(not solo.commandable.spawner and not groups.eligible(solo,nest))
    local detached=place("biter-spawner-smart-nest-resist-fire-1",2,-25,"player")
    assert(not contacts.is_nest(detached))
  end
end

script.on_nth_tick(7,function()
  local t=storage.family_test
  if not t then setup();return end
  if t.done then return end
  if not t.report.shots and (not t.target.valid or t.target.health<t.health) then
    assert(t.gun.valid and t.gun.damage_dealt>0 and t.outsider.valid and t.outsider.health==t.other_health)
    t.report.shots={damage=t.gun.damage_dealt,unlisted_health=t.outsider.health}
    t.gun.destroy()
  end
  if smart and not t.report.owned_group then
    -- The engine itself hatches the variant and supplies its native home handle.
    for _,animal in ipairs(groups.free_units(t.nest,nil,32)) do
      if animal.commandable.spawner==t.nest and families.base(animal.name)~=animal.name then
        assert(not groups.eligible(animal,t.foreign_home))
        local combat=assert(storage.fed_combat)
        assert(combat.index[t.nest.unit_number],"profile birth was not observed")
        local group,scout,count=groups.form(t.nest,{animal},1)
        assert(group and scout==animal and count==1)
        group.set_command{type=defines.command.go_to_location,destination={-44,-45},distraction=defines.distraction.none}
        local accepted=remote.call("smart-enemy-ai","test_squad_from_group",group,{x=-26,y=-34})
        assert(not accepted and scout.commandable.parent_group==group and group.command.destination.x==-44)
        -- Smart raises a build for its replacement. The map must observe the
        -- new handle without inheriting the old notebook, guards or roster.
        local old=t.nest.unit_number
        local previous=combat.nests[combat.index[old]]
        local at=t.nest.position
        previous.notebook=previous.notebook or {}
        previous.notebook.qa_old_site=true
        local original=t.nest.name
        t.nest.destroy{raise_destroy=true}
        local replacement=place("biter-spawner-smart-nest-resist-fire-3",at.x,at.y,"enemy")
        script.raise_script_built{entity=replacement}
        assert(replacement.valid and replacement.unit_number~=old)
        local observed=combat.nests[assert(combat.index[replacement.unit_number])]
        assert(observed.nest==replacement and (not observed.notebook or not observed.notebook.qa_old_site))
        assert(scout.commandable.parent_group==group and not groups.eligible(scout,replacement))
        t.report.replacement=observed.nest.name
        t.report.owned_group=group.unique_id
        t.report.native_birth=scout.name
        t.report.nest=original
        break
      end
    end
  end
  if t.report.shots and (not smart or t.report.owned_group) then
    t.done=true
    t.report.tick=game.tick
    log("DIRECTOR-FAMILY-PASS "..helpers.table_to_json(t.report))
  end
end)
