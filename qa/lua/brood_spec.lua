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
local function count(list,name)
  local n=0
  for _,u in ipairs(list) do if (u.name or u)==name then n=n+1 end end
  return n
end
step(0)
assert(brood.role("unknown-spitter")==nil and brood.role("big-spitter")=="ranged")
assert(brood.role("fed-runner-biter-3")=="melee" and brood.role("fed-artillery-spitter-2")=="ranged")
assert(brood.role("fed-reserve-spitter")==nil,"the 0.20 brood is retired")
assert(brood.is_siege("fed-artillery-spitter-3") and brood.siege_limit(60)==7 and brood.siege_limit(7)==0)

-- An assault clutch hatches the nest's own spawn, role units included while fair.
local spawn=brood.assault_spawn(nest,1)
assert(count(spawn,"big-biter")==1 and count(spawn,"fed-tank-biter-3")==1 and count(spawn,"fed-artillery-spitter-3")==1)
local paid=storage.fed_director.credits
local n,due,list=brood.start_assault(nest,4,510,rules,1,nil,2110)
assert(n==4 and due==510+math.ceil(4*160.5),"four eggs at the nest's cooldown")
assert(count(list,"big-biter")==2 and count(list,"fed-tank-biter-3")==1 and count(list,"fed-artillery-spitter-3")==1,
  "the clutch is split by spawn weight")
-- Each egg costs its fed-roles price: a big biter 3, tank tier 3 6 and
-- artillery tier 3 5 credits.
assert(storage.fed_director.credits==paid-17 and brood.status(nil,nil,510,true).spent==17,
  "the bank did not pay the clutch's prices")
assert(brood.start_assault(nest,4,511,rules,2,nil,2110)==0,"one assault clutch per nest")
step(570)
assert(#births==0)
fair["artillery-3"]=nil
step(2000)
assert(#births==3,"three eggs hatch")
assert(count(births,"fed-artillery-spitter-3")==0,"an egg whose role-tier became unfair fails")
assert(brood.status(nil,nil,2000,true).failed==1 and brood.status(nil,nil,2000,true).lost==5,
  "the unfair egg's credits were not counted as lost")
local tank,biter
for _,u in ipairs(births) do
  if u.name=="fed-tank-biter-3" then tank=u else biter=u end
end
assert(tank and brood.origin(tank)==85,"the role unit hatched from the clutch")
local roster=require("campaign.brood_units")
assert(roster.standby(births[1],births[1].commandable.command))
assert(not roster.standby(births[1],births[2].commandable.command))
spawn=brood.assault_spawn(nest,1)
assert(count(spawn,"fed-artillery-spitter-3")==0,"an unfair role unit does not march with an assault")

-- The status carries the composition trials of every front, or of one
-- base's front, and none when compact.
local trials=require("campaign.brood_trials")
assert(trials.record(3,sector,"siege-line","failure",2100))
assert(trials.record(3,sector,"flood","success",2400))
assert(trials.record(4,"nauvis/-2,0","flood","success",2800))
step(15000)
local campaign=brood.status(nil,nil,15000)
assert(campaign.fronts==2 and campaign.samples==3 and campaign.successes.flood==2 and campaign.failures["siege-line"]==1)
local here=brood.status(3,sector,15000)
assert(here.samples==2 and here.successes.flood==1 and here.failures["siege-line"]==1 and here.fronts==nil)
assert(brood.status(nil,nil,15000,true).samples==nil,"the compact status read the trials")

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
-- The composition outcomes do not depend on past experience.
settings.global["fed-experience"].value=false
assert(brood.status(nil,nil,16000).samples==3 and trials.record(3,sector,"flood","success",16000),
  "a world without past experience hid or refused the composition outcomes")
settings.global["fed-experience"].value=true
assert(brood.status(nil,nil,16000).samples==4)
assert(brood.status(nil,nil,999999).fronts==0,"expired outcomes are still evidence")

-- The order of pairs is no contract: animals get their orders by unit number, scouts
-- whose walk home failed as well as fighters whose group ended.
do
  local ascending=pairs
  dofile("qa/lua/descending_pairs.lua")
  reset()
  step(20000)
  local stock,ordered=storage.fed_brood,{}
  for id=306,301,-1 do
    local scout=id>303
    local u={valid=true,unit_number=id,name=scout and "fed-scout-biter-1" or "big-biter",position={x=scout and 60 or 5,y=0},
      force=enemy,surface=surface}
    u.commandable={set_command=function(c) u.commandable.command=c ordered[#ordered+1]=id end}
    stock.stock[id]={unit=u,origin=nest.unit_number,home=nest,
      homing=scout and {tile={x=0,y=0},since=20000,reissues=0,failed_at=20000} or nil}
    stock.stock_size=stock.stock_size+1
    stock.local_count[nest.unit_number]=(stock.local_count[nest.unit_number] or 0)+1
  end
  defines.command.go_to_location,defines.distraction.none=2,0
  step(20060)
  pairs=ascending
  assert(table.concat(ordered," ")=="301 302 303 304 305 306","the brood gave its orders to "..table.concat(ordered," "))
end
