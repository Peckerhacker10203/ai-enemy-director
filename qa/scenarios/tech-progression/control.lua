-- The role-tiers the swarm may field against the force the player plays, as
-- the engine's own research and recipes decide it: a gun turret counters every
-- tier but artillery 2-4, lasers counter those, and an unarmed or newcomer
-- faction keeps the whole swarm away.
local technology=require("campaign.brood_technology")

local ROLES={"tank","runner","swarm","mirror","ceramic","spitter"}

local function research(force,name,value)
  local tech=force.technologies[name]
  if value then
    for _,prerequisite in pairs(tech.prerequisites) do
      if not prerequisite.researched then research(force,prerequisite.name,true) end
    end
  end
  tech.researched=value
end

-- A gain of research reaches the cache of the counters within 300 ticks; the
-- scene reads it at once. A loss is read through the cache's own proof.
local function fielded(gain)
  if gain then technology.invalidate() end
  return technology.allowed(game.forces.enemy,true)
end

local function none(open,label)
  for key,value in pairs(open) do assert(not value,label..": "..key.." is fielded") end
end

local function gun_only(open,label)
  assert(open["artillery-1"],label..": the gun turret counters artillery tier 1")
  for tier=2,4 do assert(not open["artillery-"..tier],label..": a gun turret cannot counter artillery tier "..tier) end
  for _,role in ipairs(ROLES) do
    for tier=1,4 do assert(open[role.."-"..tier],label..": the gun turret counters "..role.." tier "..tier) end
  end
  for _,key in ipairs{"tank-5","artillery-5","spitter-5"} do assert(not open[key],label..": "..key.." needs Nightmare") end
end

local function prepare()
  local f=game.forces.player
  game.surfaces.nauvis.peaceful_mode=false
  game.forces.enemy.set_evolution_factor(0.95,game.surfaces.nauvis)
  for _,tech in ipairs{"gun-turret","military-2","laser-turret","flamethrower"} do research(f,tech,false) end
  none(fielded(true),"an unarmed human")

  research(f,"gun-turret",true)
  assert(f.recipes["gun-turret"].enabled,"gun research did not unlock game recipe")
  gun_only(fielded(true),"with the gun turret")

  research(f,"laser-turret",true)
  local lasers=fielded(true)
  for tier=1,4 do assert(lasers["artillery-"..tier],"lasers counter artillery tier "..tier) end

  local player=game.get_player(1)
  local second=game.create_force("qa-newcomers")
  player.force=second
  none(fielded(true),"an advanced but empty faction")
  research(second,"gun-turret",true)
  gun_only(fielded(true),"a newcomer faction with the gun turret")

  player.force=f
  research(f,"laser-turret",false)
  gun_only(fielded(false),"after the laser research was taken back")

  log("TECH-STAGES none=0 gun=all-but-artillery-2-4 laser=artillery-2-4 new_force=gun-only rollback=gun-only")
  log("ENEMY-DIRECTOR-PASS tech-progression")
  script.finish_test(true)
end

script.on_nth_tick(17,function(e)
  if not script.test_arg or not game.get_player(1) or e.tick<750 then return end
  if storage.qa_tech then return end
  storage.qa_tech=true
  prepare()
end)
