-- Runs in an isolated copy of the shipped director after its regular control handlers.
local priorities=require("compat.turret_priorities")

local function place(name,x,y,force)
  return assert(game.surfaces.nauvis.create_entity{name=name,position={x,y},force=force})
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
  local selected="fed-runner-biter"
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
  t.report={variant=selected,targets_added=n,active=loaded}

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
  if t.report.shots then
    t.done=true
    t.report.tick=game.tick
    log("DIRECTOR-FAMILY-PASS "..helpers.table_to_json(t.report))
  end
end)
