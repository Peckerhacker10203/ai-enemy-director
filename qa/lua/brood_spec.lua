-- Fairness is stubbed here; role_fairness_spec runs it on a built supply graph.
local fair={["tank-3"]=true,["artillery-3"]=true}
package.loaded["campaign.brood_technology"]={allowed=function() return fair end,kept=function() return fair end}
local brood=require("campaign.brood")
local function reset()
  storage={fed_director={credits=80,income_tick=0,booked={},recon_credits=0,recon_booked={}}}
  settings={global={["fed-experience"]={value=true}}}
end
reset()
local rules=require("campaign.wave_budget").rules{experience=true,difficulty="nightmare",
  economy={start_credits=80,credit_cap=100}}
rules.model_missions=true
local sector,front="nauvis/1,2","east:gun:grass"
local enemy={index=2,get_evolution_factor=function() return 0.95 end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local player_force={index=1,recipes={}}
game={tick=0,forces={enemy=enemy,player=player_force},players={{force=player_force}},print=function() end}
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}
local births,blocked={},false
defines={command={stop=6},distraction={by_enemy=3}}
local surface={name="nauvis",find_non_colliding_position=function() if not blocked then return {x=2,y=2} end end,
  get_tile=function() return {collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=100+#births,name=args.name,position=args.position,force=args.force}
    u.destroy=function() u.valid=false end
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}
-- The spawning area and radius base-game spawners report on 2.1.25
-- (data/base/prototypes/entity/enemies.lua); a nest whose spawn holds a
-- vanilla biter and two role units.
local nest={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=85,
  prototype={spawning_radius=2,spawning_spacing=1,radius=3.11,spawn_cooldown={min=360,max=150},
    result_units={{unit="big-biter",spawn_points={{evolution_factor=0.5,weight=0.3}}},
      {unit="fed-tank-biter-3",spawn_points={{evolution_factor=0.5,weight=0.1}}},
      {unit="fed-artillery-spitter-3",spawn_points={{evolution_factor=0.5,weight=0.1}}}}}}
local function step(tick)
  game.tick=tick
  brood.update(tick,rules)
end
local function trial(start,ranged,damage,dm,dr,patch)
  local r={sector=sector,front=front,objective="radar",target_id=815,started=start,
    melee=60-ranged,ranged=ranged,dead_melee=dm,dead_ranged=dr,cost=60,
    approach_losses=math.floor(dm/2),engaged_losses=dm-math.floor(dm/2),
    damage=damage,max_health=100,destroyed=false,observed=true}
  for k,v in pairs(patch or {}) do r[k]=v end
  return brood.record(r,start+300)
end
local function count(list,name)
  local n=0
  for _,u in ipairs(list) do if (u.name or u)==name then n=n+1 end end
  return n
end
step(0)
assert(#brood.options(nest,sector,front,0,rules)==0)
assert(#brood.options({},sector,front,0,rules)==0)
assert(brood.role("unknown-spitter")==nil and brood.role("big-spitter")=="ranged")
assert(brood.role("fed-runner-biter-3")=="melee" and brood.role("fed-artillery-spitter-2")=="ranged")
assert(brood.role("fed-reserve-spitter")==nil,"the 0.20 brood is retired")
assert(brood.is_siege("fed-artillery-spitter-3") and brood.siege_limit(60)==7 and brood.siege_limit(7)==0)
assert(not trial(100,30,5,22,2,{observed=false}))
assert(not trial(150,30,5,22,2,{uncertain=true}))
assert(not trial(160,30,5,101,2))
assert(not trial(180,30,5,22,2,{max_health=0}))
assert(trial(200,30,10,22,2))
assert(not trial(200,30,10,22,2))
assert(brood.mix(sector,front,510)==0.75, "run a ranged trial after the baseline")
assert(brood.mix(sector,"rebuilt",510)==0.5)

-- An assault clutch hatches the nest's own spawn, role units included while fair.
local spawn=brood.assault_spawn(nest,1)
assert(count(spawn,"big-biter")==1 and count(spawn,"fed-tank-biter-3")==1 and count(spawn,"fed-artillery-spitter-3")==1)
local paid=storage.fed_director.credits
local n,due,list=brood.start_assault(nest,4,510,rules,1,nil,2110)
assert(n==4 and due==510+math.ceil(4*160.5),"four eggs at the nest's cooldown")
assert(count(list,"big-biter")==2 and count(list,"fed-tank-biter-3")==1 and count(list,"fed-artillery-spitter-3")==1,
  "the clutch is split by spawn weight")
assert(storage.fed_director.credits==paid-4,"one main-bank credit per egg")
assert(brood.start_assault(nest,4,511,rules,2,nil,2110)==0,"one assault clutch per nest")
step(570)
assert(#births==0)
fair["artillery-3"]=nil
step(2000)
assert(#births==3,"three eggs hatch")
assert(count(births,"fed-artillery-spitter-3")==0,"an egg whose role-tier became unfair fails")
assert(brood.status(nil,nil,2000,true).failed==1)
local tank,biter
for _,u in ipairs(births) do
  if u.name=="fed-tank-biter-3" then tank=u else biter=u end
end
assert(tank and brood.origin(tank)==85,"the role unit hatched from the clutch")
assert(brood.birth_cost(tank)==6 and brood.birth_cost(biter)==0,"a role unit's price; vanilla units cost nothing here")
assert(brood.birth_cost({name="fed-tank-biter-3",unit_number=999999})==0,"an unstocked unit cost nothing")
local roster=require("campaign.brood_units")
assert(roster.standby(births[1],births[1].commandable.command))
assert(not roster.standby(births[1],births[2].commandable.command))
spawn=brood.assault_spawn(nest,1)
assert(count(spawn,"fed-artillery-spitter-3")==0,"an unfair role unit does not march with an assault")

assert(trial(2100,45,80,11,3,{cost=120}))
assert(trial(2401,45,80,11,3,{target_id=816,objective="stone-wall"}))
assert(trial(2450,45,80,11,3,{target_id=817,initial_health=20}))
assert(trial(2800,45,80,11,3,{front="east:laser:concrete"}))
assert(brood.status(sector,front,3110).comparisons==0)
assert(trial(3200,45,80,11,3,{target_id=819,destroyed=true}),
  "a new radar behind equivalent defenses can serve as a fresh trial")
assert(brood.status(sector,front,3510).comparisons==1)
assert(trial(3600,30,12,22,3) and trial(4100,45,88,11,3))
step(15000)
assert(brood.status(sector,front,15000).comparisons==2 and brood.mix(sector,front,15000)==0.75)
local campaign=brood.status(nil,nil,15000)
assert(campaign.fronts==2 and campaign.comparisons==2 and campaign.samples==8 and campaign.ranged==nil)
local west={sector="nauvis/-2,0",front="west:wall"}
for i=1,2 do
  assert(trial(5000+i*1000,30,92,3,2,west))
  assert(trial(5450+i*1000,45,10,8,29,west))
end
assert(brood.mix(west.sector,west.front,15000)==0.5 and brood.mix(sector,front,15000)==0.75)
campaign=brood.status(nil,nil,15000)
assert(campaign.fronts==3 and campaign.samples==12 and campaign.comparisons==4 and campaign.ranged==nil)
local comparison=campaign.latest_comparison
assert(comparison.objective=="radar" and comparison.completed_tick==7750 and not comparison.sector)
assert(comparison.balanced.melee==30 and comparison.balanced.ranged==30 and comparison.balanced.dead_melee==3)
assert(comparison.ranged_heavy.melee==15 and comparison.ranged_heavy.ranged==45 and comparison.ranged_heavy.dead_ranged==29)
assert(comparison.ranged_heavy.cost==60 and comparison.ranged_heavy.confirmed_damage==10 and not comparison.ranged_heavy.destroyed)
assert(comparison.balanced.duration==300 and not comparison.balanced.target and not comparison.balanced.front)
assert(not brood.status(nil,nil,15000,true).latest_comparison)
local wall={valid=true,name="stone-wall",max_health=100,health=100}
assert(brood.mix(sector,front,15000,wall)==0.5)

-- A role unit the fairness rule no longer fields leaves the field.
fair["tank-3"]=nil
step(15060)
assert(not tank.valid and brood.status(nil,nil,15060,true).retired==1,"an unfair stocked tank is retired")
assert(biter.valid,"a vanilla unit from the clutch stays")
fair["tank-3"]=true

-- A blocked hatchery keeps its clutch until it hatches or expires.
local old=#births
assert(brood.start_assault(nest,2,15060,rules,3,nil,16000)==2)
blocked=true
step(15500)
assert(#births==old, "blocked hatcheries cannot produce")
blocked=false
step(15560)
assert(#births==old+2)
assert(brood.start_assault(nest,2,15560,rules,4,nil,16500)==2)
nest.valid=false
step(16000)
assert(#births==old+2 and brood.status(nil,nil,16000).queued==0,"a dead nest's clutch is dropped")
nest.valid=true
settings.global["fed-experience"].value=false
assert(brood.mix(sector,front,34000)==0.5 and not trial(34000,30,20,23,1))
settings.global["fed-experience"].value=true
assert(brood.mix(sector,front,999999)==0.5, "expired evidence is local and inconclusive")
assert(brood.status(nil,nil,999999).fronts==0)
assert(trial(34200,45,6,14,36))
assert(brood.mix(sector,front,34600)==0.5, "a poor result triggers a balanced control")
for i=1,3 do assert(trial(34700+i*400,45,85,4,2)) end
assert(brood.mix(sector,front,36300)==0.5, "successful mixes also face periodic controls")
