-- The composition clutch (spec 5.5.4): the chosen preset becomes a paid
-- clutch at the base's nests through brood.start_assault. Its units are the
-- preset's share roles at the highest tier the swarm may hatch now (the
-- fairness rule for role units, the evolution unlock for the normal
-- spitter's vanilla tiers; tier 5 only on Nightmare), split by largest
-- remainder; each costs its fed-roles price, the bank pays the sum, and the
-- clutch leaves the next scout clutch its room (R85). Every credit the bank
-- paid ends hatched, queued or lost on every way a clutch can end.
local function equal(v,w,label) assert(v==w,(label or "")..": expected "..tostring(w).." got "..tostring(v)) end

-- The data stage on the vanilla fixture, with a gun turret firing magazines
-- and a laser turret, each from its own recipe (as role_fairness_spec).
local raw=dofile("qa/lua/data_fixture.lua")("2.1").raw
local function hit(kind)
  return {type="direct",action_delivery={type="instant",target_effects={type="damage",damage={type=kind,amount=5}}}}
end
raw.character={character={crafting_categories={"crafting"}}}
raw.item=raw.item or {}
for _,name in ipairs{"gun-turret","laser-turret"} do
  raw.item[name]={type="item",name=name,stack_size=50,place_result=name}
end
raw.ammo={["firearm-magazine"]={type="ammo",name="firearm-magazine",stack_size=200,ammo_category="bullet",
  ammo_type={action=hit("physical")}}}
raw.recipe={}
for _,name in ipairs{"gun-turret","laser-turret","firearm-magazine"} do
  raw.recipe[name]={type="recipe",name=name,ingredients={},results={{type="item",name=name,amount=1}}}
end
raw["ammo-turret"]={["gun-turret"]={name="gun-turret",attack_parameters={range=18,ammo_category="bullet"}}}
raw["electric-turret"]={["laser-turret"]={name="laser-turret",energy_source={type="void"},
  attack_parameters={range=24,ammo_type={action=hit("laser")}}}}
dofile("mod/data.lua")
dofile("mod/data-final-fixes.lua")
local graph=raw["mod-data"]["fed-nauvis-counter-supply"].data
local catalog=raw["mod-data"]["fed-roles"].data

prototypes={entity={},mod_data={["fed-roles"]={data=catalog},["fed-nauvis-counter-supply"]={data=graph}}}
local evolution=0.6
local enemy={index=2,name="enemy",get_evolution_factor=function() return evolution end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local function human(...)
  local force={index=1,recipes={}}
  for _,name in ipairs{...} do force.recipes[name]={enabled=true} end
  return force
end
local guns=human("gun-turret","firearm-magazine")
local lasers=human("gun-turret","firearm-magazine","laser-turret")
local unarmed=human()
local births={}
local surface={name="nauvis",map_gen_settings={},get_property=function() return 1000 end,
  find_non_colliding_position=function() return {x=4,y=0} end,
  get_tile=function() return {collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=500+#births,name=args.name,position=args.position,force=args.force}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}
game={tick=0,forces={enemy=enemy,player=lasers,neutral={index=3}},players={{force=lasers}},surfaces={nauvis=surface}}
settings={global={["fed-difficulty"]={value="hard"},["fed-experience"]={value=true}}}
defines={command={stop=6},distraction={by_enemy=3}}

local tech=require("campaign.brood_technology")
local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")
local composition=require("campaign.composition")
local units=require("campaign.brood_units")

-- A biter spawner of 2.1.25: spawning area, cooldown at evolution 0 and 1.
local next_nest=80
local function spawner()
  next_nest=next_nest+1
  return {valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},
    unit_number=next_nest,prototype={spawning_radius=2,spawning_spacing=1,radius=3.11,
      spawn_cooldown={min=360,max=150},result_units={{unit="small-biter",spawn_points={{evolution_factor=0,weight=1}}}}}}
end
local rules
local function reset(o)
  o=o or {}
  storage={fed_director={credits=o.credits or 200,income_tick=0,booked={},recon_credits=o.recon or 0,recon_booked={}}}
  rules=budget.rules{difficulty=o.difficulty or "hard",experience=true,economy={start_credits=200,credit_cap=400}}
  rules.model_missions=true
  settings.global["fed-difficulty"].value=o.difficulty or "hard"
  evolution=o.evolution or 0.6
  game.players={{force=o.force or lasers}}
  tech.invalidate()
  births={}
end
local function mix_of(preset)
  local mix=composition.clutch(preset)
  if not mix then return "none" end
  local parts={}
  for i,row in ipairs(mix) do parts[i]=row.unit.."="..row.w end
  return table.concat(parts,",")
end
-- Counts by name of a unit list or of hatched units.
local function counts(list)
  local n={}
  for _,e in ipairs(list) do
    local name=e.name or e
    n[name]=(n[name] or 0)+1
  end
  return n
end
local function price_of(list)
  local sum=0
  for _,name in ipairs(list) do sum=sum+units.price(name) end
  return sum
end

-- Prices are the fed-roles prices: tier price 1/2/3/5/6 x role factor
-- (swarm 0.5, runner and normal spitter 1, artillery and specialists 1.5,
-- tank 2), rounded up, at least 1.
do
  reset()
  equal(units.price("fed-tank-biter-3"),6,"tank tier 3")
  equal(units.price("fed-artillery-spitter-3"),5,"artillery tier 3 (4.5 rounded up)")
  equal(units.price("big-spitter"),3,"normal spitter tier 3, a vanilla unit")
  equal(units.price("fed-swarm-biter-1"),1,"swarm tier 1 (0.5, at least 1)")
  equal(units.price("another-unit"),nil,"a unit the catalog does not list")
  local name,row=units.tier("spitter",2)
  equal(name,"medium-spitter","the normal spitter's tier 2 is the vanilla unit")
  equal(row.price,2,"its price")
end
print("PASS a clutch unit's price is its fed-roles price")

-- Siege line at evolution 0.6 with lasers researched: tank, artillery and
-- normal spitter, each at tier 3, weighted 40/35/25. Ten units split 4/3.5/2.5:
-- the tied remainder goes to the larger share, so 4/4/2.
do
  reset()
  equal(mix_of("siege-line"),"fed-tank-biter-3=40,fed-artillery-spitter-3=35,big-spitter=25","siege line, lasers")
  local nest=spawner()
  local n,due,list=brood.start_assault(nest,10,0,rules,7,nil,100000,composition.clutch("siege-line"))
  equal(n,10,"clutch size")
  local c=counts(list)
  equal(c["fed-tank-biter-3"],4,"tanks") equal(c["fed-artillery-spitter-3"],4,"artillery") equal(c["big-spitter"],2,"spitters")
  equal(due,math.ceil(10*(360+(150-360)*0.6)),"due at the nest's cooldown")
  -- The bank pays the sum of the prices: 4 x 6 + 4 x 5 + 2 x 3.
  equal(storage.fed_director.credits,200-50,"the bank paid the prices")
  equal(storage.fed_director.brood_spent,50,"brood spending")
  equal(brood.status(nil,nil,0,true).spent,50,"the brood's spent credits")
  -- Sixteen units split 6/6/4: 6.4/5.6/4 by share, and the largest
  -- remainder (0.6) gives the artillery the sixteenth.
  reset()
  _,_,list=brood.start_assault(spawner(),16,0,rules,7,nil,100000,composition.clutch("siege-line"))
  c=counts(list)
  equal(#list,16,"room of a nest") equal(c["fed-tank-biter-3"],6) equal(c["fed-artillery-spitter-3"],6) equal(c["big-spitter"],4)
end
print("PASS a siege line hatches tank, artillery and normal spitter at tier 3 by largest remainder")

-- Without lasers no hostile force outranges artillery tiers 2-4: artillery
-- falls to tier 1, which the gun turret counters; the others stay at tier 3.
do
  reset{force=guns}
  equal(mix_of("siege-line"),"fed-tank-biter-3=40,fed-artillery-spitter-1=35,big-spitter=25","siege line, guns only")
end
print("PASS without lasers the artillery falls to tier 1")

-- Tier 5 only on Nightmare from evolution 0.95; Hard keeps tier 4.
do
  reset{difficulty="nightmare",evolution=0.95}
  equal(mix_of("siege-line"),"fed-tank-biter-5=40,fed-artillery-spitter-5=35,fed-spitter-5=25","Nightmare at 0.95")
  reset{difficulty="nightmare",evolution=0.94}
  equal(mix_of("siege-line"),"fed-tank-biter-4=40,fed-artillery-spitter-4=35,behemoth-spitter=25","Nightmare at 0.94")
  reset{difficulty="hard",evolution=0.95}
  equal(mix_of("siege-line"),"fed-tank-biter-4=40,fed-artillery-spitter-4=35,behemoth-spitter=25","Hard at 0.95")
  equal(mix_of("flood"),"fed-swarm-biter-4=60,fed-runner-biter-4=40","flood on Hard at 0.95")
end
print("PASS tier 5 on Nightmare from 0.95, tier 4 on Hard")

-- The normal spitter's vanilla tiers need their evolution unlock and the gun
-- turret, as every role-tier of a clutch does; a role with no fielded tier drops
-- out and the others keep their shares; a preset none of whose roles can be
-- fielded, and the nests' mix, hatch the nests' own spawn.
do
  reset{evolution=0.3,force=guns}
  equal(mix_of("shore"),"fed-artillery-spitter-1=50,medium-spitter=50","shore at 0.3")
  reset{evolution=0.3,force=unarmed}
  for _,preset in ipairs{"shore","siege-line","flood"} do
    equal(mix_of(preset),"none",preset..": a role is fielded against a force without a turret")
  end
  equal(mix_of("nests"),"none","the nests' mix")
  equal(mix_of("unknown"),"none","an unknown preset")
  -- The clutch of a lone role is that role alone: here only the medium spitter has a
  -- counter.
  reset{evolution=0.3,force=guns}
  local counters=graph.counters
  graph.counters={}
  for key,c in pairs(counters) do if c.target=="medium-spitter" then graph.counters[key]=c end end
  equal(mix_of("siege-line"),"medium-spitter=25","the siege line of a lone role")
  local _,_,list=brood.start_assault(spawner(),5,0,rules,7,nil,100000,composition.clutch("siege-line"))
  equal(counts(list)["medium-spitter"],5,"five medium spitters")
  graph.counters=counters
  -- Without a mix the nest hatches its own spawn.
  _,_,list=brood.start_assault(spawner(),3,0,rules,8,nil,100000)
  equal(counts(list)["small-biter"],3,"the nest's own spawn")
  equal(storage.fed_director.credits,200-10-3,"the spawn's prices")
end
print("PASS vanilla tiers by evolution unlock; unfieldable roles drop out; no fieldable role hatches the nests' mix")

-- The bank bounds the clutch: the largest count whose split it can pay.
-- With 30 credits a siege line of 6 (2/2/2) costs 28; 7 (3/2/2) would cost 34.
do
  reset{credits=30}
  local n,_,list=brood.start_assault(spawner(),16,0,rules,7,nil,100000,composition.clutch("siege-line"))
  equal(n,6,"the clutch the bank pays")
  equal(price_of(list),28,"its price")
  equal(storage.fed_director.credits,2,"the bank's rest")
  reset{credits=2}
  equal(brood.start_assault(spawner(),16,0,rules,7,nil,100000,composition.clutch("siege-line")),0,
    "no unit of the siege line fits 2 credits")
  equal(storage.fed_director.credits,2,"a clutch that did not start paid nothing")
  equal(storage.fed_brood.assault_jobs[next_nest],nil,"nor was it queued")
  -- A clutch the bank refuses to charge never starts, whatever its
  -- credits: a price outside whole credits is refused by the bank.
  reset()
  local price=units.price
  units.price=function() return 1.5 end
  equal(brood.start_assault(spawner(),1,0,rules,7,nil,100000,composition.clutch("flood")),0,
    "a clutch the bank refused started")
  units.price=price
  equal(storage.fed_director.credits,200,"a refused clutch paid")
  equal(storage.fed_brood.assault_jobs[next_nest],nil,"a refused clutch was queued")
end
print("PASS the bank pays the sum of the prices and bounds the clutch")

-- Small clutches keep the shares as far as whole units go: one unit goes to
-- the largest share, two to the two largest, three to all three roles.
do
  for n,expected in ipairs{
      {["fed-tank-biter-3"]=1},
      {["fed-tank-biter-3"]=1,["fed-artillery-spitter-3"]=1},
      {["fed-tank-biter-3"]=1,["fed-artillery-spitter-3"]=1,["big-spitter"]=1}} do
    reset()
    local started,_,list=brood.start_assault(spawner(),n,0,rules,7,nil,100000,composition.clutch("siege-line"))
    equal(started,n,n.." units")
    local c=counts(list)
    for name,k in pairs(expected) do equal(c[name],k,n.." units: "..name) end
    equal(#list,n,n.." units in the list")
    equal(storage.fed_director.credits,200-price_of(list),n.." units: the bank paid their prices")
  end
end
print("PASS a clutch of one to three units keeps the largest shares")

-- R85: at the scout nursery a composition clutch leaves the next scout
-- clutch its room (16 - 2 of the nest's own room).
do
  reset{recon=4}
  local nursery=spawner()
  local n=brood.start_assault(nursery,16,0,rules,7,nursery,100000,composition.clutch("flood"))
  equal(n,14,"the nursery's clutch")
  assert(brood.scout_option(nursery,0,rules),"the next scout clutch lost its room")
  assert(brood.ensure_scouts(0,rules,nursery),"the scout clutch did not start")
end
print("PASS a composition clutch never takes the next scout clutch's room")

-- Every credit balances: what the brood spent is what hatched, what is
-- queued and what was lost, on every way a clutch ends.
local function balanced(label,tick)
  local s=storage.fed_brood
  local hatched,queued=0,0
  for _,u in ipairs(births) do hatched=hatched+units.price(u.name) end
  for _,j in pairs(s.assault_jobs) do for i=1,j.remaining do queued=queued+j.prices[i] end end
  local status=brood.status(nil,nil,tick,true)
  equal(status.spent,hatched+queued+status.lost,label..": spent = hatched + queued + lost")
  equal(storage.fed_director.brood_spent,status.spent,label..": the bank paid what the brood spent")
end
do
  -- Hatched, with an artillery egg failing as unfair: lasers are gone when
  -- the clutch hatches, and its 5 credits are lost.
  reset()
  local nest=spawner()
  local _,due=brood.start_assault(nest,10,0,rules,7,nil,100000,composition.clutch("siege-line"))
  balanced("queued",0)
  game.players={{force=guns}}
  tech.invalidate()
  brood.update(due,rules)
  local c=counts(births)
  equal(c["fed-artillery-spitter-3"],nil,"no unfair artillery hatched")
  equal(c["fed-tank-biter-3"],4) equal(c["big-spitter"],2)
  equal(brood.status(nil,nil,due,true).lost,4*5,"the unfair eggs' credits")
  equal(brood.status(nil,nil,due,true).failed,4,"the unfair eggs")
  balanced("hatched and unfair",due)
  -- Expired: a blocked hatchery keeps its clutch until it expires.
  game.players={{force=lasers}}
  tech.invalidate()
  local blocked=spawner()
  surface.find_non_colliding_position=function() end
  local _,late=brood.start_assault(blocked,3,due,rules,8,nil,100000,composition.clutch("flood"))
  brood.update(late+1801,rules)
  equal(brood.status(nil,nil,late+1801,true).queued,0,"the expired clutch is gone")
  balanced("expired",late+1801)
  surface.find_non_colliding_position=function() return {x=4,y=0} end
  -- Base lost: the nest died before its clutch hatched.
  local dead=spawner()
  brood.start_assault(dead,3,late+1801,rules,9,nil,100000,composition.clutch("siege-line"))
  dead.valid=false
  brood.update(late+1900,rules)
  balanced("nest lost",late+1900)
  -- Suspended: model missions stop and every queued clutch fails.
  brood.start_assault(spawner(),3,late+1900,rules,10,nil,100000,composition.clutch("siege-line"))
  rules.model_missions=false
  brood.update(late+1960,rules)
  equal(brood.status(nil,nil,late+1960,true).queued,0,"the suspended clutch is gone")
  balanced("suspended",late+1960)
end
-- Migration: a 0.20 assault clutch paid one credit per egg; its eggs keep
-- that price whether they hatch or fail.
do
  reset()
  local nest=spawner()
  storage.fed_director.brood_spent=4
  storage.fed_brood={research=4,research_tick=0,unlocked={},scout_jobs={},stock={},stock_size=0,local_count={},born=0,
    spent=4,research_spent=0,failed=0,assault_jobs={[nest.unit_number]={nest=nest,units={"small-biter","small-biter",
      "big-biter","big-biter"},remaining=4,due=0,expires=1800,assault=5}}}
  brood.migrate()
  balanced("migrated",0)
  brood.update(1861,rules)
  equal(brood.status(nil,nil,1861,true).lost,4,"the 0.20 eggs' credits")
  balanced("migrated and expired",1861)
end
print("PASS every credit a clutch paid is hatched, queued or lost on every way it ends")
