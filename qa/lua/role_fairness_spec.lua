-- Role units reach the field only where every hostile force can counter them
-- (design 5.3.4): the counter-supply graph is built over the role units, a
-- role-tier is fielded once the evolution unlocks it and a turret of every
-- hostile force outranges it by 2 tiles, tier 5 only on Nightmare from 0.95.
-- Scouts hatch at the tier of the evolution and never join a group. The 0.20
-- brood branches, their research, their menu and their setting are retired.
local function equal(v,w,label) assert(v==w,(label or "")..": expected "..tostring(w).." got "..tostring(v)) end

-- The data stage on the vanilla fixture, with a gun turret firing magazines,
-- a laser turret and a flamethrower turret burning crude oil, each from its
-- own recipe.
local raw=dofile("qa/lua/data_fixture.lua")("2.1").raw
local function hit(kind)
  return {type="direct",action_delivery={type="instant",target_effects={type="damage",damage={type=kind,amount=5}}}}
end
raw.character={character={crafting_categories={"crafting"}}}
raw.item=raw.item or {}
for _,name in ipairs{"gun-turret","laser-turret","flamethrower-turret"} do
  raw.item[name]={type="item",name=name,stack_size=50,place_result=name}
end
raw.ammo={["firearm-magazine"]={type="ammo",name="firearm-magazine",stack_size=200,ammo_category="bullet",
  ammo_type={action=hit("physical")}}}
raw.recipe={}
for _,name in ipairs{"gun-turret","laser-turret","flamethrower-turret","firearm-magazine"} do
  raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
end
raw.recipe["crude-oil"]={type="recipe",name="crude-oil",ingredients={},results={{type="fluid",name="crude-oil",amount=10}}}
raw["ammo-turret"]={["gun-turret"]={name="gun-turret",attack_parameters={range=18,ammo_category="bullet"}}}
raw["electric-turret"]={["laser-turret"]={name="laser-turret",energy_source={type="void"},
  attack_parameters={range=24,ammo_type={action=hit("laser")}}}}
raw["fluid-turret"]={["flamethrower-turret"]={name="flamethrower-turret",
  attack_parameters={range=30,min_range=6,fluids={{type="crude-oil"}},ammo_type={action=hit("fire")}}}}
-- A worm, and a launcher whose rounds may only target worms.
raw.turret={["small-worm-turret"]={name="small-worm-turret",attack_parameters={range=20}}}
raw.item["worm-launcher"]={type="item",name="worm-launcher",stack_size=50,place_result="worm-launcher"}
raw.ammo["worm-round"]={type="ammo",name="worm-round",stack_size=200,ammo_category="worm",
  ammo_type={action=hit("explosion"),target_filter={"small-worm-turret"}}}
for _,name in ipairs{"worm-launcher","worm-round"} do
  raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
end
raw["ammo-turret"]["worm-launcher"]={name="worm-launcher",attack_parameters={range=30,ammo_category="worm"}}
dofile("mod/data.lua")
dofile("mod/data-final-fixes.lua")
local graph=raw["mod-data"]["fed-nauvis-counter-supply"].data
local roles=raw["mod-data"]["fed-roles"].data

-- The graph holds counters for every fighting role unit and nothing else.
local countered={}
for _,c in pairs(graph.counters) do countered[c.target]=true end
local fighting=0
for name,row in pairs(roles.units) do
  local own=name:sub(1,4)=="fed-"
  equal(countered[name]==true,own and row.role~="scout",name.." has a counter in the supply graph")
  if own and row.role~="scout" then fighting=fighting+1 end
end
equal(fighting,31,"fighting role units: 6 roles x 5 tiers and fed-spitter-5")
for _,old in ipairs{"fed-reserve-spitter","fed-runner-biter","fed-armored-biter","fed-siege-spitter","fed-siege-ii-spitter"} do
  assert(not countered[old],old.." is a retired unit")
end
for key,c in pairs(graph.counters) do
  if c.target=="fed-artillery-spitter-2" and key:find("gun-turret",1,true) then equal(c.range,18,"gun range") end
end
print("PASS the counter-supply graph covers the fighting role units")

-- The fed-roles fixture the other specs run on is, field by field, the
-- catalog this data stage built.
local function same(v,w,label)
  if type(v)~="table" or type(w)~="table" then return equal(v,w,label) end
  for key,x in pairs(v) do same(x,w[key],label.."."..tostring(key)) end
  for key in pairs(w) do assert(v[key]~=nil,label.."."..tostring(key).." is missing from the fixture") end
end
same(dofile("qa/lua/roles_fixture.lua").units(),roles.units,"fed-roles")
print("PASS the roles fixture matches the built fed-roles")

-- The runtime reads both tables only from the mod-data. LuaModData.data
-- copies the table on every read, so the role units are read once per
-- prototype set.
local units=require("campaign.brood_units")
local tech=require("campaign.brood_technology")
local groups=require("field.recruitment")
local reads=0
local fed_roles=setmetatable({},{__index=function(_,key)
  if key=="data" then reads=reads+1 return roles end
end})
prototypes={entity={["small-worm-turret"]={attack_parameters={range=20}}},
  mod_data={["fed-roles"]=fed_roles,["fed-nauvis-counter-supply"]={data=graph}}}
local evolution=0.92
local enemy={index=2,name="enemy",get_evolution_factor=function() return evolution end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local function human(index,...)
  local force={index=index,recipes={}}
  for _,name in ipairs{...} do force.recipes[name]={enabled=true} end
  return force
end
local nauvis={name="nauvis",map_gen_settings={},get_property=function() return 1000 end}
local player=human(1,"gun-turret","firearm-magazine")
game={tick=100,forces={enemy=enemy,player=player,neutral={index=3}},players={{force=player}},surfaces={nauvis=nauvis}}
settings={global={["fed-difficulty"]={value="hard"},["fed-experience"]={value=true}}}
storage={}
local function allowed()
  tech.invalidate()
  return tech.allowed(enemy,true)
end

equal(units.branch("fed-tank-biter-3"),"tank-3","branch of a role unit")
equal(units.branch("fed-spitter-5"),"spitter-5","branch of the tier-5 normal spitter")
for _,name in ipairs{"small-biter","behemoth-spitter","fed-scout-biter-2","fed-siege-spitter","another-unit"} do
  equal(units.branch(name),nil,name.." has no branch")
end
assert(units.is_siege("fed-artillery-spitter-1") and units.is_siege("fed-artillery-spitter-5"),"artillery is the long-range role")
assert(not units.is_siege("big-spitter") and not units.is_siege("fed-spitter-5"),"normal spitters are no siege units")
equal(units.role("fed-artillery-spitter-3"),"ranged","artillery fights at range")
equal(units.role("fed-mirror-biter-4"),"melee","the laser-resistant biter fights in melee")
equal(units.role("fed-scout-biter-5"),"recon","scouts serve reconnaissance")

-- The sorted list of role units is built with that read and shared by every
-- caller; a new prototype set builds it again.
local list=units.names()
assert(rawequal(units.names(),list),"every caller shares one role list")
equal(#list,36,"role units: 31 fighting units and 5 scouts")
for i=2,#list do assert(list[i-1]<list[i],"the role list is sorted: "..list[i-1].." before "..list[i]) end
equal(reads,1,"fed-roles reads in one prototype set")
prototypes={entity=prototypes.entity,mod_data=prototypes.mod_data}
assert(not rawequal(units.names(),list),"a new prototype set builds a new role list")
equal(reads,2,"fed-roles reads after a new prototype set")
print("PASS fed-roles is read once per prototype set into one sorted role list")

-- Only gun turrets: the gun (18) outranges artillery tier 1 (16) by 2 tiles,
-- but not tiers 2-4 (18, 20, 22). Melee roles and normal spitters need the gun.
local a=allowed()
assert(a["artillery-1"],"the gun turret counters artillery tier 1")
for tier=2,4 do assert(not a["artillery-"..tier],"a gun turret cannot counter artillery tier "..tier) end
for _,role in ipairs{"tank","runner","swarm","mirror","ceramic"} do
  for tier=1,4 do assert(a[role.."-"..tier],"the gun turret counters "..role.." tier "..tier) end
end
assert(a.stagger and a["breach-reserve"],"an armed defender allows both manoeuvres")
for _,branch in ipairs{"tank-5","artillery-5","spitter-5"} do assert(not a[branch],branch.." is not fielded on Hard") end

-- Lasers (24) outrange artillery tiers 2-4.
player.recipes["laser-turret"]={enabled=true}
a=allowed()
for tier=1,4 do assert(a["artillery-"..tier],"lasers counter artillery tier "..tier) end
player.recipes["laser-turret"]=nil

-- A flamethrower (30, minimum range 6) does as well; artillery stands beyond 6.
player.recipes["flamethrower-turret"],player.recipes["crude-oil"]={enabled=true},{enabled=true}
a=allowed()
for tier=2,4 do assert(a["artillery-"..tier],"a flamethrower counters artillery tier "..tier) end
player.recipes["flamethrower-turret"],player.recipes["crude-oil"]=nil,nil

-- Melee closes in, so a turret's minimum range never shields a biter; a
-- ranged unit must stand at or beyond it. Flamethrowers alone, made to start
-- at 21: every melee tier-1 role is countered, artillery only at tier 4 (22).
local flamers=human(1,"flamethrower-turret","crude-oil")
game.players={{force=flamers}}
local minimum={}
for key,c in pairs(graph.counters) do
  if key:find("flamethrower-turret",1,true) then minimum[key]=c.min c.min=21 end
end
a=allowed()
for _,role in ipairs{"tank","runner","swarm"} do assert(a[role.."-1"],"a flamethrower counters "..role.." tier 1") end
for tier=1,3 do assert(not a["artillery-"..tier],"artillery tier "..tier.." stands outside the flamethrower's reach") end
assert(a["artillery-4"],"artillery tier 4 stands inside the flamethrower's reach")
for key,min in pairs(minimum) do graph.counters[key].min=min end
game.players={{force=player}}

-- No turret at all: nothing that fights is fielded and no manoeuvre.
local unarmed=human(1)
game.players={{force=unarmed}}
a=allowed()
for _,branch in ipairs{"tank-1","swarm-1","artillery-1","runner-3"} do assert(not a[branch],branch.." without a counter") end
assert(not a.stagger and not a["breach-reserve"],"an unarmed defender allows no manoeuvre")
assert(not a["small-worm-turret"],"nor a worm")

-- A defender that can hurt only worms gets worms but neither role units nor manoeuvres.
game.players={{force=human(1,"worm-launcher","worm-round")}}
a=allowed()
assert(a["small-worm-turret"],"the launcher outranges the worm")
assert(not a["tank-1"] and not a.stagger and not a["breach-reserve"],"worm-only rounds do not arm the defender")

-- Every hostile force must hold the counter: a second team without lasers
-- keeps artillery tiers 2-4 out although the first has lasers.
local lasers=human(1,"gun-turret","firearm-magazine","laser-turret")
game.players={{force=lasers},{force=human(4,"gun-turret","firearm-magazine")}}
a=allowed()
assert(a["artillery-1"] and not a["artillery-2"],"the least armed hostile force decides")
game.players={{force=lasers}}
a=allowed()
assert(a["artillery-2"] and a["artillery-4"],"a single armed force fields artillery tiers 2-4")

-- Tiers unlock by evolution: 0.00, 0.20, 0.50, 0.90.
evolution=0.1
a=allowed()
assert(a["tank-1"] and not a["tank-2"] and not a["artillery-2"],"tier 2 waits for evolution 0.2")
evolution=0.5
a=allowed()
assert(a["tank-3"] and not a["tank-4"],"tier 3 from 0.5, tier 4 from 0.9")

-- Tier 5: never on Hard, on Nightmare from 0.95 and only with its counter.
evolution=0.99
a=allowed()
for _,role in ipairs{"tank","runner","swarm","artillery","spitter","mirror","ceramic"} do
  assert(not a[role.."-5"],role.." tier 5 is not fielded on Hard")
end
settings.global["fed-difficulty"].value="nightmare"
evolution=0.94
a=allowed()
assert(a["tank-4"] and not a["tank-5"],"tier 5 waits for evolution 0.95 on Nightmare")
evolution=0.95
a=allowed()
for _,role in ipairs{"tank","runner","swarm","artillery","spitter","mirror","ceramic"} do
  assert(a[role.."-5"],role.." tier 5 is fielded on Nightmare at 0.95")
end
game.players={{force=player}}
a=allowed()
assert(a["tank-5"] and a["spitter-5"] and not a["artillery-5"],"artillery tier 5 (22) still needs a laser or flamethrower")
settings.global["fed-difficulty"].value="hard"

-- Without a hostile force nothing is fielded.
enemy.get_friend=function() return true end
a=allowed()
equal(next(a),nil,"no hostile force")
enemy.get_friend=function() return false end
print("PASS a role-tier is fielded only where every hostile force can counter it")

-- The composition menu offers only presets the swarm may field (5.5.3,
-- 5.5.4). Early game, with no turret researched and a low evolution, no
-- role-tier is fair: a front whose picture offers Flood gets the nests' mix
-- alone until a gun turret counters the swarm and the runner.
do
  local composition=require("campaign.composition")
  local base={id=1,anchor={x=0,y=0},surface=1,members={},book={cards={{id=60,name="radar",kind="radar",
    position={x=200,y=0},seen=0,purpose_rank=1}},defenses={}}}
  local s={bases={[1]=base}}
  local function menu()
    tech.invalidate()
    local ids={}
    for i,o in ipairs(composition.options(s,1,100)) do ids[i]=o.id end
    return table.concat(ids,",")
  end
  evolution=0.1
  game.players={{force=unarmed}}
  equal(menu(),"mix:1:nests","the early-game menu")
  game.players={{force=player}}
  equal(menu(),"mix:1:flood,mix:1:nests","the menu once a gun turret counters the swarm")
end
print("PASS the composition menu offers only presets the swarm may field now")

-- Scouts: the tier of the current evolution, tier 5 only on Nightmare; never
-- recruited for raids, leads, defense or colony jobs, at any tier.
equal(units.scout_name(0),"fed-scout-biter-1","scout at evolution 0")
equal(units.scout_name(0.2),"fed-scout-biter-2","scout at evolution 0.2")
equal(units.scout_name(0.49),"fed-scout-biter-2","scout at evolution 0.49")
equal(units.scout_name(0.5),"fed-scout-biter-3","scout at evolution 0.5")
equal(units.scout_name(0.97),"fed-scout-biter-4","no tier-5 scout below Nightmare")
equal(units.scout_name(0.97,true),"fed-scout-biter-5","tier-5 scout on Nightmare")
equal(units.scout_name(0.9,true),"fed-scout-biter-4","tier-5 scout from 0.95")
defines={command={stop=1,wander=2,compound=3},distraction={none=0,by_enemy=1}}
local nest={force=enemy,unit_number=7,valid=true}
storage.fed_brood={stock={},stock_size=0,local_count={},scout_jobs={},assault_jobs={}}
local function stocked(name,number)
  local u={valid=true,name=name,unit_number=number,force=enemy,active=true,ai_settings={join_attacks=true},commandable={}}
  u.commandable.set_command=function(c) u.commandable.command=c end
  storage.fed_brood.stock[number]={unit=u,origin=nest.unit_number,home=nest}
  units.wait_at_nest(u)
  return u
end
evolution=0.92
local fielded=allowed()
for tier=1,5 do
  local scout=stocked("fed-scout-biter-"..tier,20+tier)
  assert(units.is_scout(scout.name),scout.name.." is a scout")
  assert(not groups.eligible(scout,nest,nil,fielded),scout.name.." is never recruited")
  assert(not groups.eligible(scout,nest,{valid=true},fielded),scout.name.." never joins a defense")
end
assert(groups.eligible(stocked("fed-tank-biter-3",30),nest,nil,fielded),"a fair waiting tank can join")
assert(not groups.eligible(stocked("fed-artillery-spitter-3",31),nest,nil,fielded),"unfair artillery stays out")
assert(not units.is_scout("fed-scout-biter") and not units.is_scout("small-biter"),"the 0.20 name is gone")
print("PASS scouts take the tier of the evolution and are never recruited")

-- A scout clutch hatches the scout of the evolution when it hatches.
local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")
local births={}
local surface={name="nauvis",find_non_colliding_position=function() return {x=4,y=0} end,
  get_tile=function() return {collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=500+#births,name=args.name,position=args.position,force=args.force}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}
local hatchery={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=85,
  prototype={spawning_radius=2,spawning_spacing=1,radius=3.11}}
storage={fed_director={credits=40,income_tick=0,booked={},recon_credits=10,recon_booked={}}}
local rules=budget.rules{difficulty="hard",experience=true,economy={}}
rules.model_missions=true
evolution=0.3
budget.advance(storage.fed_director,rules,0)
local credits=storage.fed_director.recon_credits
assert(brood.choose_scouts(hatchery,0,rules),"a scout clutch starts")
equal(credits-storage.fed_director.recon_credits,2,"a scout costs one recon credit")
evolution=0.6
brood.update(1200,rules,hatchery)
equal(#births,2,"both scouts hatch")
equal(births[1].name,"fed-scout-biter-3","hatched at the tier of the evolution at hatching")
rules.difficulty,evolution="nightmare",0.96
storage.fed_director.recon_credits=2
assert(brood.choose_scouts(hatchery,1200,rules),"a second scout clutch starts")
brood.update(1800,rules,hatchery)
equal(births[3].name,"fed-scout-biter-5","a Nightmare scout at evolution 0.96 is tier 5")
rules.difficulty="hard"
print("PASS scout clutches hatch the scout of the evolution")

-- Assault clutches hatch the nest's role units only while they are fair.
local spawner={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=86,
  prototype={result_units={{unit="big-biter",spawn_points={{evolution_factor=0.5,weight=0.3}}},
    {unit="fed-tank-biter-3",spawn_points={{evolution_factor=0.5,weight=0.1}}},
    {unit="fed-artillery-spitter-3",spawn_points={{evolution_factor=0.5,weight=0.1}}}}}}
local function names(list) local set={} for _,n in ipairs(list) do set[n]=true end return set end
local spawn=names(brood.assault_spawn(spawner,1))
assert(spawn["big-biter"] and spawn["fed-tank-biter-3"],"the nest's vanilla and fair role units")
assert(not spawn["fed-artillery-spitter-3"],"artillery tier 3 needs a laser or flamethrower")
game.players={{force=lasers}}
tech.invalidate()
spawn=names(brood.assault_spawn(spawner,1))
assert(spawn["fed-artillery-spitter-3"],"with lasers artillery tier 3 joins the clutch")
game.players={{force=player}}
tech.invalidate()
print("PASS assault clutches hatch fair role units")

-- The brood menu: no research, switch or clutch for roles; the manoeuvres keep theirs.
local trials=require("campaign.brood_trials")
local tactics=require("campaign.brood_manoeuvres")
tactics.evidenced=function() return true end
local sector,front="nauvis/1,2","east:gun:grass"
storage={fed_director={credits=80,income_tick=0,booked={},recon_credits=0,recon_booked={}}}
rules.difficulty="nightmare"
trials.note(sector,front,"repair",1900)
brood.update(2000,rules,hatchery)
storage.fed_brood.research=24
local function offered(tick)
  local ids={}
  for _,o in ipairs(brood.options(hatchery,sector,front,tick,rules)) do ids[#ids+1]=o.id end
  table.sort(ids)
  return table.concat(ids,",")
end
equal(offered(2000),"research-breach-reserve,research-stagger","only manoeuvre research")
assert(#brood.options(hatchery,sector,"west:wall",2000,rules)==0,"research at a front without a witnessed field effect")
assert(brood.choose("research-stagger",hatchery,sector,front,2000,rules),"manoeuvre research starts")
equal(storage.fed_brood.research,18,"research costs 6 points")
brood.update(4400,rules,hatchery)
assert(storage.fed_brood.unlocked.stagger,"stagger researched after 40 s")
equal(offered(4400),"activate-stagger,research-breach-reserve","the switch to a researched manoeuvre")
for _,id in ipairs{"incubate-ranged","research-runner","activate-runner","research-armored","research-siege","incubate-siege-ii"} do
  assert(not brood.choose(id,hatchery,sector,front,4400,rules),id.." is retired")
end
print("PASS the brood menu offers only the manoeuvres")

-- A 0.20 brood with spent branch research migrates without error or refund.
local old_unit={valid=true,name="fed-tank-biter-3",unit_number=77,force=enemy,commandable={}}
old_unit.commandable.set_command=function(c) old_unit.commandable.command=c end
storage={fed_director={credits=5,income_tick=0,booked={},recon_credits=0,recon_booked={}},
  fed_brood={research=3,research_tick=0,research_spent=26,spent=30,failed=1,born=9,spots=9,
    unlocked={runner=true,armored=true,siege=true,["siege-ii"]=true,ranged=true,stagger=true},
    active="siege",project={branch="armored",action="research",due=9000,nest=hatchery},
    jobs={[85]={nest=hatchery,branch="runner",remaining=3,due=900,expires=2700}},
    scout_jobs={},stock={[77]={unit=old_unit,origin=85,home=hatchery,quarantined=true}},stock_size=1,local_count={[85]=1}}}
brood.migrate()
local s=storage.fed_brood
assert(s.unlocked.stagger and not s.unlocked.runner and not s.unlocked.armored and not s.unlocked.siege
  and not s.unlocked["siege-ii"] and not s.unlocked.ranged,"branch research is dropped, manoeuvres stay")
equal(s.research,3,"no research point is refunded")
equal(s.research_spent,26,"spent research stays spent")
assert(not s.project and not s.active and not s.jobs,"branch project, active branch and branch clutches go")
equal(s.failed,4,"the queued branch eggs count as failed")
assert(s.assault_jobs and not s.stock[77].quarantined,"assault clutches exist and the recall hold ends")
equal(old_unit.commandable.command.type,defines.command.stop,"the held unit waits at its nest")
brood.update(9000,rules,hatchery)
equal(brood.status(nil,nil,9000,true).research,13,"research points accrue again for the manoeuvres")
storage.fed_brood.project={branch="stagger",action="activate",due=10000,nest=hatchery}
brood.migrate()
assert(storage.fed_brood.project,"a manoeuvre project survives the migration")
print("PASS a 0.20 brood migrates without refund")

-- Evolution only rises, so its unlock gates hatching alone. A 0.20 siege-ii
-- unit is artillery tier 4 now (unlock 0.9): at evolution 0.85 it stays after
-- the migration while every hostile force counters it. Below Nightmare a
-- tier-5 unit leaves, and so does a unit no hostile force can counter.
local function held(name,number,quarantined)
  local u={valid=true,name=name,unit_number=number,force=enemy,commandable={}}
  u.commandable.set_command=function(c) u.commandable.command=c end
  u.destroy=function() u.valid=false end
  local s=storage.fed_brood
  s.stock[number]={unit=u,origin=85,home=hatchery,quarantined=quarantined}
  s.stock_size,s.local_count[85]=s.stock_size+1,s.local_count[85]+1
  return u
end
evolution=0.85
game.players={{force=lasers}}
tech.invalidate()
local siege=held("fed-artillery-spitter-4",78,true)
brood.migrate()
brood.update(10800,rules,hatchery)
assert(siege.valid and storage.fed_brood.stock[78],"a migrated siege-ii unit stays below its evolution unlock")
equal(storage.fed_brood.retired,nil,"no unit is retired")
local behemoth=held("fed-tank-biter-5",79)
brood.update(10860,rules,hatchery)
assert(not behemoth.valid and siege.valid,"a tier-5 unit leaves below Nightmare")
game.players={{force=player}}
tech.invalidate()
brood.update(10920,rules,hatchery)
assert(not siege.valid and not storage.fed_brood.stock[78],"artillery tier 4 leaves when no laser counters it")
equal(storage.fed_brood.retired,2,"both units are retired")
print("PASS a stocked unit stays below its evolution unlock and leaves when unfair")

-- A 0.11.21 brood, as its state() built it: no scout or assault clutches and
-- no hatch spots. Its 0.11 recall held back an armored biter, a tank tier 3
-- now. It migrates the same way and plays on.
local armored={valid=true,name="fed-tank-biter-3",unit_number=88,force=enemy,commandable={}}
armored.commandable.set_command=function(c) armored.commandable.command=c end
storage={fed_director={credits=5,income_tick=0,booked={},recon_credits=0,recon_booked={}},
  fed_brood={research=2,research_tick=0,unlocked={ranged=true,runner=true,armored=true,stagger=true},
    jobs={[85]={nest=hatchery,branch="runner",remaining=3,due=900,expires=2700}},
    stock={[88]={unit=armored,origin=85,home=hatchery,quarantined=true}},stock_size=1,local_count={[85]=1},
    born=7,spent=12,research_spent=18,failed=0,active="armored",warning=600,
    project={branch="siege",action="research",due=12000,nest=hatchery}}}
brood.migrate()
local s11=storage.fed_brood
assert(s11.unlocked.stagger and not s11.unlocked.ranged and not s11.unlocked.runner and not s11.unlocked.armored,
  "the 0.11 branch research is dropped, the manoeuvre stays")
assert(not s11.jobs and not s11.active and not s11.warning and not s11.project,
  "the 0.11 branch clutches, active branch, warning and project go")
equal(s11.failed,3,"the queued 0.11 eggs count as failed")
assert(s11.scout_jobs and s11.assault_jobs and not s11.stock[88].quarantined,"the 0.11 brood gains both clutch kinds")
equal(armored.commandable.command.type,defines.command.stop,"the held 0.11 unit waits at its nest")
brood.update(12000,rules,hatchery)
equal(s11.spots,7,"hatch spots count on from the 0.11 births")
assert(armored.valid and s11.stock[88],"the fair 0.11 unit stays in the stock")
print("PASS a 0.11 brood migrates the same way")

-- The 0.20 siege brood setting is retired: settings.lua declares it no more,
-- the locale names it no more and the map rules no longer read it.
do
  local declared={}
  data={extend=function(_,list) for _,prototype in ipairs(list) do declared[prototype.name]=prototype end end}
  dofile("mod/settings.lua")
  assert(declared["fed-difficulty"] and not declared["fed-siege-trial"],"fed-siege-trial is still declared")
  for line in io.lines("mod/locale/en/brood.cfg") do
    assert(not line:find("fed-siege-trial",1,true),"brood.cfg still names fed-siege-trial")
  end
  settings={global={["fed-siege-trial"]={value=true}},startup={}}
  for name,prototype in pairs(declared) do settings.global[name]={value=prototype.default_value} end
  storage={enemy_director={},fed_host_options={}}
  equal(require("campaign.map_rules").get().siege_trial,nil,"the map rules read fed-siege-trial")
end
print("PASS the siege brood setting is retired")
