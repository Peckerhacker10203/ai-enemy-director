local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end
local units=require('campaign.brood_units')
equal(units.is_siege('fed-siege-ii-spitter'),true,'shared siege quota')
equal(units.role('fed-siege-ii-spitter'),'ranged')
local source={loot={{item='artifact-ore',probability=.83,count_min=1,count_max=6}}}
local original={item='other',count_min=1,count_max=1}
local own={loot={original}}
local raw={unit={['big-spitter']=source,['fed-siege-spitter']=own,['fed-siege-ii-spitter']={attack_parameters={}},['fed-armored-biter']={loot={{item='artifact-ore',probability=.2}}}}}
raw.unit['fed-siege-spitter'].attack_parameters={range=21}
raw.unit['big-biter']=source
mods={['alien-module']='2.1.8',['combat-mechanics-overhaul']='0.7.2'}
data={raw=raw}
table.deepcopy=table.deepcopy or function(s) local r={} for k,v in pairs(s) do r[k]=v end return r end
local final=require('campaign.brood_final')
final.complete(data.raw,mods)
equal(own.loot[1],original)
equal(own.loot[2].probability,.83)
assert(own.loot[2]~=source.loot[1])
equal(raw.unit['fed-armored-biter'].loot[1].probability,.2)
equal(raw.unit['fed-siege-ii-spitter'].attack_parameters.range,23)
final.complete(data.raw,mods)
equal(#own.loot,2)
local native_drop={type='item',name='artifact-ore',amount_min=1,amount_max=6,independent_probability=.83}
local tower_drop={type='item',name='artifact-ore',amount=1,independent_probability=.15}
local native={unit={['big-biter']={loot={native_drop}},['fed-runner-biter']={loot={original}},
  ['fed-armored-biter']={loot={tower_drop}}}}
final.complete(native,{})
equal(#native.unit['fed-runner-biter'].loot,1,'inactive Alien Loot')
final.complete(native,{['alien-module']='3.0.5'})
local copied=native.unit['fed-runner-biter'].loot[2]
assert(copied,'2.1 late-added parent drop missing')
assert(copied~=native_drop and copied.name=='artifact-ore' and copied.independent_probability==.83)
equal(copied.amount_min,1);equal(copied.amount_max,6)
final.complete(native,{['alien-module']='3.0.5'})
equal(#native.unit['fed-runner-biter'].loot,2,'no duplicate added')
equal(#native.unit['fed-armored-biter'].loot,1,'preserve existing 2.1 drop')
equal(native.unit['fed-armored-biter'].loot[1],tower_drop)
local trials=require('campaign.brood_trials')
storage={}
trials.note('nauvis/0,0','F','line',100)
equal(trials.effects('nauvis/0,0','F',101).line,true)
equal(trials.effects('nauvis/0,0','different',101).line,nil)
equal(trials.effects('nauvis/0,0','F',100000).line,nil)
print('PASS brood prototype and witnessed effect integration')
local supply=require('campaign.brood_supply')
local recipe=function(on) return {enabled=on} end
local surface={get_property=function() return 1000 end,map_gen_settings={autoplace_controls={}}}
local force={recipes={ore=recipe(true),mag=recipe(true),tower=recipe(true),cycle=recipe(true),other=recipe(false)}}
local graph={rules={
 {requires={},yields={'ore'},source='iron-ore'},
 {requires={'ore'},yields={'bullet'},recipe='mag'},
 {requires={'ore'},yields={'turret'},recipe='tower'},
 {requires={'turret','bullet'},yields={'counter:sniper'}},
 {requires={'import'},yields={'import'},recipe='cycle'},
 {requires={'import'},yields={'counter:ghost'}},
 {requires={'ore'},yields={'counter:offworld'},conditions={{property='pressure',max=0}}},
 {requires={'ore'},yields={'counter:alternate'},recipe='other'}
}, counters={sniper={min=0,range=35},ghost={min=0,range=100},offworld={min=0,range=200},alternate={min=0,range=40}}}
local function reach() return supply.maximum(graph,force,surface) end
equal(reach(),35)
force.recipes.mag.enabled=false
equal(reach(),0)
force.recipes.other.enabled=true
equal(reach(),40)
surface.map_gen_settings.autoplace_controls['iron-ore']={size=0}
equal(reach(),0)
print('PASS counter supply alternatives, disabled recipes, cyclic and offworld chains')
local brood=require('campaign.brood')
local tech=require('campaign.brood_technology')
local enemy={index=2,get_evolution_factor=function() return 1 end,get_friend=function() return false end,get_cease_fire=function() return false end}
local home={valid=true,active=true,unit_number=1,name='biter-spawner',position={x=0,y=0},force=enemy,surface=surface}
surface.name='nauvis';surface.map_gen_settings={}
local player={index=1,recipes={tower=recipe(true),mag=recipe(true)}}
game={tick=200,forces={enemy=enemy,player=player},players={{force=player}},surfaces={nauvis=surface},print=function() end}
prototypes={mod_data={['fed-nauvis-counter-supply']={data=graph}},entity={
 ['fed-reserve-spitter']={attack_parameters={range=14}},['fed-siege-spitter']={attack_parameters={range=20}},
 ['fed-siege-ii-spitter']={attack_parameters={range=22}}}}
-- The physical supply fixture above uses abstract names. Give this gate a
-- concrete derivation for each actual species, exactly as the compiler does.
graph={schema=2,rules=graph.rules,counters=graph.counters}
prototypes.mod_data['fed-nauvis-counter-supply'].data=graph
for _,node in pairs(units.nodes) do
  prototypes.entity[node.name]=prototypes.entity[node.name] or {attack_parameters={range=1}}
  graph.counters[node.name]={target=node.name,min=0,range=35}
  graph.rules[#graph.rules+1]={requires={'counter:sniper'},yields={'counter:'..node.name}}
end
local rules={model_missions=true,experience=true,siege_trial=true,difficulty='nightmare'}
storage={fed_director={credits=20,booked={}}}
local sector,front='nauvis/0,0','F'
trials.note(sector,front,'blocked',200)
brood.update(200,rules)
storage.fed_brood.research=24
local function choose(id,t) return brood.choose(id,home,sector,front,t,rules) end
assert(not choose('research-siege-ii',200))
assert(choose('research-breach-reserve',200),'delivered wall interception unlocks a paid tactical study')
equal(storage.fed_brood.research,18)
brood.update(2600,rules)
assert(storage.fed_brood.unlocked['breach-reserve'])
storage.fed_director.booked[99]=5
assert(not choose('activate-breach-reserve',2601),'cannot switch a formation while a front is committed')
storage.fed_director.booked={}
assert(choose('activate-breach-reserve',2602))
brood.update(3510,rules)
equal(storage.fed_brood.maneuver,'breach-reserve')
assert(not storage.fed_brood.active)
rules.difficulty='medium';assert(not choose('research-stagger',3600))
print('PASS paid reserve study, slot, cooldown, live-op switch guard')
rules.difficulty='nightmare'
local function trial(start,ranged,damage)
 return trials.record({observed=true,started=start,melee=60-ranged,ranged=ranged,dead_melee=4,dead_ranged=2,damage=damage,
   max_health=100,cost=60,objective='radar',target_id=10,sector=sector,front=front},start+80)
end
assert(trial(3700,30,5) and trial(3800,45,80) and trial(3900,30,5) and trial(4000,45,80))
assert(not choose('research-siege-ii',4100),'prior siege research required')
storage.fed_brood.unlocked.siege=true
game.players[2]={force={index=3,recipes={tower=recipe(true),mag=recipe(false)}}}
tech.invalidate()
assert(not choose('research-siege-ii',4100),'second force cannot supply ammo')
game.players[2]=nil;tech.invalidate()
assert(choose('research-siege-ii',4101))
brood.update(7701,rules)
assert(storage.fed_brood.unlocked['siege-ii'])
assert(choose('activate-siege-ii',7702))
brood.update(11302,rules)
equal(storage.fed_brood.active,'siege-ii')
equal(storage.fed_brood.maneuver,'breach-reserve')
local waiting={name='fed-siege-ii-spitter',unit_number=70,valid=true,active=true,force=enemy,
 position={x=0,y=0},surface=surface,commandable={}}
waiting.commandable.set_command=function(c) waiting.commandable.command=c end
waiting.destroy=function() waiting.valid=false end
defines={command={stop=1,go_to_location=2},distraction={none=0,by_enemy=1}}
storage.fed_brood.stock[70]={unit=waiting,origin=1}
storage.fed_brood.stock_size=1;storage.fed_brood.local_count[1]=1
player.recipes.mag.enabled=false;tech.invalidate()
brood.update(11362,rules)
assert(waiting.valid and waiting.commandable.command.distraction==defines.distraction.none,'tech rollback retains and safely holds existing tier II')
assert(not storage.fed_brood.active)
local group={valid=true,unique_id=31,is_script_driven=true,members={waiting},
  command={type=defines.command.go_to_location,destination={x=20,y=4}}}
local op={id=31,group=group,command_point={x=8,y=8},recruits={[70]='ranged'}}
waiting.commandable.parent_group=group
local detaches=0
surface.create_unit_group=function()
  detaches=detaches+1
  return {add_member=function(unit) unit.commandable.parent_group=nil end,destroy=function() end}
end
storage.fed_combat={operations={[31]=op}}
brood.update(11422,rules)
equal(detaches,0,'foreign movement command on the same group survives a technology rollback')
storage.fed_combat.operations={};storage.fed_combat.missions={[31]=op}
brood.update(11482,rules)
equal(detaches,0,'a taken-over field mission also survives rollback')
group.command.destination={x=8,y=8}
brood.update(11542,rules)
equal(detaches,1,'an owned, still-unfair specialist can be detached from a Director mission')
print('PASS higher siege prerequisite, evidence, weakest force, slot and surviving fair rollback')
local raw={unit={['fed-siege-ii-spitter']={}},character={character={crafting_categories={'crafting'}}},
  item={tower={stack_size=1,place_result='gun'}},recipe={tower={results={{name='tower'}}},round={results={{name='round'}}}},
  ammo={round={stack_size=1,ammo_category='test',ammo_type={range_modifier=.5,action={type='direct',action_delivery={type='projectile',projectile='bolt',max_range=12}}}}},
  projectile={bolt={action={type='direct',action_delivery={type='instant',target_effects={type='damage',damage={type='physical',amount=3}}}}}},
  ['ammo-turret']={gun={name='gun',attack_parameters={range=50,ammo_category='test'}}}}
local force={recipes={tower=recipe(true),round=recipe(true)}}
local compile=require('campaign.brood_catalog').build
equal(supply.maximum(compile(raw),force,surface),12,'a projectile that expires at 12 does not cover 50')
raw.ammo.round.ammo_type.action.action_delivery.max_range=90
equal(supply.maximum(compile(raw),force,surface),25,'magazine range modifier')
raw.ammo.round.ammo_type.target_filter={'asteroid'}
equal(supply.maximum(compile(raw),force,surface),0,'ammunition cannot select a ground spitter')
print('PASS ammunition-specific range, projectile reach and target whitelist')
do
  local old_graph=prototypes.mod_data['fed-nauvis-counter-supply'].data
  raw.unit['fed-reserve-spitter']={}
  raw.unit['fed-siege-spitter']={}
  force.index=12
  game.players={{force=force}}
  for _,target in ipairs{'fed-reserve-spitter','fed-siege-spitter','fed-siege-ii-spitter'} do
    raw.ammo.round.ammo_type.target_filter={target}
    prototypes.mod_data['fed-nauvis-counter-supply'].data=compile(raw)
    tech.invalidate()
    local allowed=tech.allowed(enemy,true)
    for _,branch in ipairs{'ranged','siege','siege-ii'} do
      equal(allowed[branch]==true,units.nodes[branch].name==target,'target-specific counter for '..target..'/'..branch)
    end
  end
  prototypes.mod_data['fed-nauvis-counter-supply'].data=old_graph
  game.players={{force=player}}
  raw.unit['fed-reserve-spitter']=nil
end
raw.unit['fed-siege-ii-spitter']=nil
raw.unit['fed-siege-spitter']={}
raw.ammo.round.ammo_type.target_filter={'fed-siege-spitter'}
equal(supply.maximum(compile(raw),force,surface),25,'base Nauvis counter needs the correct ground target')
force.recipes.round.enabled=false
equal(supply.maximum(compile(raw),force,surface),0,'gun without craftable ammo is not a counter on base Nauvis')

-- A burner-powered counter is only reachable with a craftable, compatible fuel.
force.recipes.round.enabled=true
local round=raw.recipe.round.results[1]
round.independent_probability=0
equal(supply.maximum(compile(raw),force,surface),0,'2.1 ammunition with zero chance of production')
round.independent_probability=.5
round.shared_probability={min=.4,max=.4}
equal(supply.maximum(compile(raw),force,surface),0,'empty shared roll cannot supply ammunition')
round.shared_probability.max=.8
equal(supply.maximum(compile(raw),force,surface),25,'a possible shared roll can supply ammunition')
raw.item.coal={stack_size=50,fuel_value='4MJ',fuel_category='chemical'}
raw.recipe.coal={results={{name='coal'}}}
force.recipes.coal=recipe(true)
raw['ammo-turret'].gun.energy_source={type='burner',fuel_categories={'chemical'}}
equal(supply.maximum(compile(raw),force,surface),25,'2.0 single-category fuel')
raw.item.coal.fuel_category=nil
raw.item.coal.fuel_categories={'biofuel','chemical'}
equal(supply.maximum(compile(raw),force,surface),25,'2.1 second compatible fuel category')
raw.item.coal.fuel_categories={'biofuel'}
equal(supply.maximum(compile(raw),force,surface),0,'incompatible fuel cannot supply a counter')
