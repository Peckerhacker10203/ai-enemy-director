local brood=require("campaign.brood")
local function reset()
  storage={fed_director={credits=80,income_tick=0,booked={},recon_credits=0,recon_booked={}}}
  settings={global={["fed-experience"]={value=true}}}
end
reset()
local rules=require("campaign.wave_budget").rules{experience=true,difficulty="nightmare",siege_trial=true,
  economy={start_credits=80,credit_cap=100}}
rules.model_missions=true
local sector,front="nauvis/1,2","east:gun:grass"
local acid="fed-siege-spitter"
local enemy={index=2,get_evolution_factor=function() return 0.95 end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local player_force={index=1,recipes={["gun-turret"]={enabled=true},["piercing-rounds-magazine"]={enabled=false},
  ["laser-turret"]={enabled=true}}}
local messages={}
game={tick=0,forces={enemy=enemy,player=player_force},players={{force=player_force}},
  print=function(message) messages[#messages+1]=message end}
prototypes={entity={["gun-turret"]={attack_parameters={range=18}},["laser-turret"]={attack_parameters={range=24}},
  ["fed-reserve-spitter"]={attack_parameters={range=14}},[acid]={attack_parameters={range=20}}}}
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
-- (data/base/prototypes/entity/enemies.lua).
local nest={valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=0,y=0},unit_number=85,
  prototype={spawning_radius=2,spawning_spacing=1,radius=3.11}}
local function step(tick)
  game.tick=tick
  brood.update(tick,rules)
end
local function has(id,tick)
  for _,o in ipairs(brood.options(nest,sector,front,tick,rules)) do
    assert(#o.label<=90 and #o.id<=80)
    if o.id==id then return true end
  end
  return false
end
local function select_option(id,tick)
  return brood.choose(id,nest,sector,front,tick,rules)
end
local function trial(start,ranged,damage,dm,dr,patch)
  local r={sector=sector,front=front,objective="radar",target_id=815,started=start,
    melee=60-ranged,ranged=ranged,dead_melee=dm,dead_ranged=dr,cost=60,
    approach_losses=math.floor(dm/2),engaged_losses=dm-math.floor(dm/2),
    damage=damage,max_health=100,destroyed=false,observed=true}
  for k,v in pairs(patch or {}) do r[k]=v end
  return brood.record(r,start+300)
end
step(0)
assert(#brood.options(nest,sector,front,0,rules)==0)
assert(#brood.options({},sector,front,0,rules)==0)
assert(brood.role("unknown-spitter")==nil and brood.role("big-spitter")=="ranged")
assert(brood.role("fed-runner-biter")=="melee" and brood.role("fed-reserve-spitter")=="ranged")
assert(brood.is_siege(acid) and brood.siege_limit(60)==7 and brood.siege_limit(7)==0)
assert(not trial(100,30,5,22,2,{observed=false}))
assert(not trial(150,30,5,22,2,{uncertain=true}))
assert(not trial(160,30,5,101,2))
assert(not trial(180,30,5,22,2,{max_health=0}))
assert(trial(200,30,10,22,2))
assert(not trial(200,30,10,22,2))
assert(brood.mix(sector,front,510)==0.75, "run a ranged trial after the baseline")
assert(brood.mix(sector,"rebuilt",510)==0.5)
player_force.recipes["gun-turret"].enabled=false
assert(not has("incubate-ranged",510), "no paid reserve brood before the defenders unlock a gun turret")
assert(not select_option("incubate-ranged",510), "discard an offer if the human unlock disappeared")
player_force.recipes["gun-turret"].enabled=true
assert(has("incubate-ranged",510))
assert(not has("research-siege",510))
local paid=storage.fed_director.credits
assert(select_option("incubate-ranged",510))
assert(storage.fed_director.credits<paid and #births==0)
assert(not select_option("incubate-ranged",511), "one clutch per nest")
step(570)
assert(#births==0)
step(2000)
assert(#births>0 and births[1].name=="fed-reserve-spitter" and brood.origin(births[1])==85)
assert(brood.birth_cost(births[1])>0 and brood.birth_cost({name="small-biter"})==0)
assert(brood.birth_cost({name="fed-reserve-spitter",unit_number=999999})==0)
local roster=require("campaign.brood_units")
assert(roster.standby(births[1],births[1].commandable.command))
assert(not roster.standby(births[1],births[2].commandable.command))
assert(trial(2100,45,80,11,3,{cost=120}))
assert(trial(2401,45,80,11,3,{target_id=816,objective="stone-wall"}))
assert(trial(2450,45,80,11,3,{target_id=817,initial_health=20}))
assert(trial(2800,45,80,11,3,{front="east:laser:concrete"}))
assert(brood.status(sector,front,3110).comparisons==0)
assert(trial(3200,45,80,11,3,{target_id=819,destroyed=true}),
  "a new radar behind equivalent defenses can serve as a fresh trial")
assert(brood.status(sector,front,3510).comparisons==1 and not has("research-siege",3510))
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
assert(brood.mix(sector,front,15000,wall)==0.5 and not brood.choose("research-siege",nest,sector,front,15000,rules,wall))
assert(has("research-siege",15000) and has("research-runner",15000) and has("research-armored",15000))
rules.siege_trial=false
assert(not has("research-siege",15000))
rules.siege_trial=true
player_force.recipes["laser-turret"].enabled=false
assert(not has("research-siege",15000))
assert(has("research-runner",15000) and not has("research-armored",15000))
player_force.recipes["piercing-rounds-magazine"].enabled=true
assert(has("research-armored",15000) and not has("research-siege",15000))
game.players[2]={force={index=4,recipes={}}}
assert(not has("research-runner",15000) and not has("incubate-ranged",15000))
game.players[2].force.recipes["gun-turret"]={enabled=true}
assert(has("research-runner",15000) and not has("research-armored",15000))
game.players[2]=nil
game.players={}
assert(has("research-runner",15000),"empty dedicated server should use the default player force")
game.players={{force=player_force}}
player_force.recipes["laser-turret"].enabled=true
prototypes.entity["laser-turret"].attack_parameters.range=19
assert(not has("research-siege",15000))
prototypes.entity["laser-turret"].attack_parameters.range=24
rules.experience=false
assert(not has("research-runner",15000))
rules.experience=true
local knowledge=brood.status(sector,front,15000).research
assert(select_option("research-siege",15000))
assert(brood.status(sector,front,15001).research<knowledge and not has("incubate-siege",15001))
assert(not select_option("research-runner",15001))
step(19000)
assert(has("activate-siege",19000) and select_option("activate-siege",19000))
assert(#messages==1 and not has("incubate-siege",19001))
step(24000)
assert(brood.status(sector,front,24000).active=="siege" and has("incubate-siege",24000))
assert(select_option("incubate-siege",24000))
local old=#births
blocked=true
step(26500)
assert(#births==old, "blocked hatcheries cannot produce")
blocked=false
step(26560)
assert(#births>old and births[#births].name==acid)
local old_siege=births[#births]
assert(select_option("research-runner",26560))
step(29900)
assert(select_option("activate-runner",29900) and not select_option("activate-armored",29901))
step(31800)
assert(has("incubate-runner",31800) and not has("incubate-siege",31800))
assert(old_siege.valid and old_siege.name==acid)
assert(select_option("incubate-runner",31800))
nest.valid=false
step(34000)
assert(births[#births]==old_siege and brood.status(nil,nil,34000).queued==0)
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
for _,phase in ipairs{'approach','engaged','unknown'} do
  reset();step(0);storage.fed_brood.research=24
  for i=1,4 do
    local ranged=i%2==0 and 45 or 30
    assert(trial(400*i,ranged,i%2==0 and 80 or 10,12,0,{
      approach_losses=phase=='approach' and 12 or 0,engaged_losses=phase=='engaged' and 12 or 0}))
  end
  assert(has('research-runner',2000)==(phase=='approach'),'runner must answer witnessed approach casualties')
  assert(has('research-armored',2000)==(phase=='engaged'),'armor must answer witnessed contact casualties')
end
