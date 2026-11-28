-- Deliberately supply front evidence and funds so only the engine's human
-- progression can prevent this late-evolution nest from buying a branch.
local brood=require("campaign.brood")
local technology=require("campaign.brood_technology")
local budget=require("campaign.wave_budget")
local groups=require("field.recruitment")
local rules=budget.rules{difficulty="nightmare",experience=true,siege_trial=true,
  economy={start_credits=180,credit_cap=180}}
rules.model_missions=true
local sector,front="nauvis/2,0","qa-radar-approach"

local function choose(id,nest,tick)
  return brood.choose(id,nest,sector,front,tick,rules)
end

local function offered(nest,tick)
  local result={}
  for _,o in ipairs(brood.options(nest,sector,front,tick,rules)) do result[o.id]=true end
  return result
end

local function research(force,name,value)
  local technology=force.technologies[name]
  if value then
    for _,prerequisite in pairs(technology.prerequisites) do
      if not prerequisite.researched then research(force,prerequisite.name,true) end
    end
  end
  technology.researched=value
end

local function prepare(tick)
  local surface=game.surfaces.nauvis
  surface.peaceful_mode=false
  -- A retained player save can have water, buildings or map-edge tiles at the
  -- fixture coordinates. The brood trial needs the same open nursery each run.
  surface.request_to_generate_chunks({12,10},2)
  surface.force_generate_chunk_requests()
  for _,entity in ipairs(surface.find_entities_filtered{area={{-22,-22},{81,47}}}) do
    if entity.type~="character" then entity.destroy() end
  end
  local tiles={}
  for x=-22,81 do for y=-22,47 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  surface.set_tiles(tiles)
  local nest=assert(surface.create_entity{name="biter-spawner",position={12,10},force="enemy"})
  game.forces.enemy.set_evolution_factor(0.95,surface)
  local f=game.forces.player
  for _,tech in ipairs{"gun-turret","military-2","laser-turret","flamethrower"} do research(f,tech,false) end
  storage.fed_director=budget.new(tick,rules)
  brood.update(tick,rules)
  storage.fed_brood.research=24
  for i=1,4 do
    local ranged=i%2==0 and 45 or 30
    local started=tick-520+i*100
    assert(brood.record({sector=sector,front=front,objective="radar",target_id=8,
      observed=true,started=started,damage=ranged==45 and 80 or 10,max_health=100,cost=60,
      ranged=ranged,melee=60-ranged,dead_melee=ranged==45 and 10 or 22,dead_ranged=2,
      approach_losses=5,engaged_losses=5},started+80))
  end
  assert(not next(offered(nest,tick)),"unarmed human unexpectedly unlocked alien branches")
  research(f,"gun-turret",true)
  assert(f.recipes["gun-turret"].enabled,"gun research did not unlock game recipe")
  local a=offered(nest,tick)
  assert(a["incubate-ranged"] and a["research-runner"] and not a["research-armored"] and not a["research-siege"])
  local reserve=prototypes.entity["fed-reserve-spitter"].attack_parameters.range
  local gun=prototypes.entity["gun-turret"].attack_parameters.range
  assert(gun>=reserve+2,"early ranged brood outranges its only human counter")
  -- A recipe can be scripted on without the smelting chain its ammunition needs.
  f.recipes["piercing-rounds-magazine"].enabled=true
  local steel=f.recipes["steel-plate"]
  local had_steel=steel.enabled
  steel.enabled=false
  technology.invalidate()
  assert(not offered(nest,tick)["research-armored"],"unproducible piercing ammo admitted armor")
  steel.enabled=had_steel
  research(f,"military-2",true)
  a=offered(nest,tick)
  assert(f.recipes["piercing-rounds-magazine"].enabled and a["research-armored"] and not a["research-siege"])
  research(f,"laser-turret",true)
  assert(offered(nest,tick)["research-siege"])
  local player=game.get_player(1)
  local second=game.create_force("qa-newcomers")
  player.force=second
  assert(not next(offered(nest,tick)),"an advanced but empty faction overrode the unarmed player faction")
  research(second,"gun-turret",true)
  assert(offered(nest,tick)["research-runner"] and not offered(nest,tick)["research-siege"])
  player.force=f
  research(f,"laser-turret",false)
  local points=brood.status(nil,nil,tick,true).research
  assert(not choose("research-siege",nest,tick) and brood.status(nil,nil,tick,true).research==points,
    "delayed model choice bypassed research rollback")
  research(f,"flamethrower",true)
  assert(offered(nest,tick)["research-siege"] and choose("research-siege",nest,tick))
  research(f,"flamethrower",false)
  brood.update(tick,rules)
  assert(not brood.status(nil,nil,tick,true).project and not storage.fed_brood.unlocked.siege)
  research(f,"laser-turret",true)
  assert(choose("research-siege",nest,tick))
  log(string.format("TECH-STAGES none=0 gun=reserve+runner gun_range=%g reserve_range=%g piercing=armored laser=eligible flame=eligible stale_reply=blocked new_force=blocked",gun,reserve))
  return {nest=nest,phase="research",due=tick+3600}
end

script.on_nth_tick(17,function(e)
  if not script.test_arg or not game.get_player(1) or e.tick<750 then return end
  local q=storage.qa_tech
  if not q then storage.qa_tech=prepare(e.tick);return end
  local tick=e.tick
  if tick<q.due then return end
  brood.update(tick,rules)
  if q.phase=="research" then
    assert(storage.fed_brood.unlocked.siege and choose("activate-siege",q.nest,tick))
    q.due=tick+3600;q.phase="activate"
  elseif q.phase=="activate" then
    assert(storage.fed_brood.active=="siege" and choose("incubate-siege",q.nest,tick))
    q.due=tick+1800;q.phase="hatch"
  else
    local units=q.nest.surface.find_entities_filtered{position=q.nest.position,radius=20,name="fed-siege-spitter"}
    if #units~=2 or not groups.eligible(units[1],q.nest) then
      log("TECH-HATCH "..serpent.line{count=#units,brood=brood.status(nil,nil,tick,true),eligible=units[1] and groups.eligible(units[1],q.nest),
        free_position=q.nest.surface.find_non_colliding_position("fed-siege-spitter",q.nest.position,12,1),
        distracted=units[1] and units[1].commandable.distraction_command~=nil,
        command=units[1] and units[1].commandable.command and units[1].commandable.command.type})
    end
    assert(#units==2 and groups.eligible(units[1],q.nest),"siege brood did not hatch in the legal tier")
    local roster={}
    for _=1,7 do
      local p=q.nest.surface.find_non_colliding_position("small-biter",q.nest.position,16,1)
      roster[#roster+1]=assert(q.nest.surface.create_entity{name="small-biter",position=p,force="enemy"})
    end
    roster[8]=units[1]
    local group,_,count=groups.form(q.nest,roster,8)
    assert(group and count==8 and units[1].commandable.parent_group==group)
    group.set_command{type=defines.command.go_to_location,destination={x=64,y=16},distraction=defines.distraction.none}
    assert(choose("incubate-siege",q.nest,tick))
    research(game.forces.player,"laser-turret",false)
    assert(not groups.eligible(units[2],q.nest),"prior roster can still recruit siege after counter disappeared")
    brood.update(tick,rules)
    local s=brood.status(nil,nil,tick,true)
    assert(s.queued==0 and s.stock==0 and s.retired==2 and not units[1].valid and not units[2].valid)
    assert(group.valid and #group.members==7,"downgrade disturbed ordinary members of an existing group")
    assert(s.active=="none" and not offered(q.nest,tick)["activate-siege"] and s.failed==2)
    research(game.forces.player,"laser-turret",true)
    assert(offered(q.nest,tick)["activate-siege"] and not offered(q.nest,tick)["incubate-siege"],
      "restored counter bypassed the fresh warning")
    log("TECH-ROLLBACK pending-research=cancelled queued-eggs=2 cancelled existing-siege=2 retired ordinary_marching=7 fresh-warning=required")
    log("ENEMY-DIRECTOR-PASS tech-progression")
    script.finish_test(true)
  end
end)
