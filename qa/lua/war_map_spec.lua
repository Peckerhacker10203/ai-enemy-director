-- The plan and the measure of the war map (qa/scenarios/war-map), without an engine.
package.path='qa/scenarios/war-map/?.lua;'..package.path
local plan=require('plan')

-- A generator as the engine's: random(n) and random(a,b), alike for close seeds.
local function generator(map_seed)
  local state=plan.seed(map_seed)
  state=state-state%342
  return function(a,b)
    state=(state*1103515245+12345)%2147483648
    local low,high=b and a or 1,b or a
    return low+math.floor(state/2147483648*(high-low+1))
  end
end

local function counts(drawn)
  local by={}
  for _,row in ipairs(drawn.buildings) do by[row.name]=(by[row.name] or 0)+1 end
  return by
end

-- Every seed gives the same factory: the sides change places, not numbers. Only
-- the power line grows with the way to the outposts, and a wall gives way to it.
local first=counts(plan.draw(generator(1)))
local arrangements={}
for seed=1,200 do
  local drawn=plan.draw(generator(seed))
  for name,n in pairs(counts(drawn)) do
    if name~='big-electric-pole' and name~='stone-wall' then
      assert(n==first[name],'seed '..seed..' has '..n..' '..name..', seed 1 has '..tostring(first[name]))
    end
  end
  local main,iron,coal=drawn.places[1],drawn.places[2],drawn.places[3]
  local key={}
  for _,side in ipairs(plan.ORDER) do key[#key+1]=main.kinds[side] end
  key[#key+1]=iron.x..','..iron.y..','..coal.x..','..coal.y..','..iron.kinds.north
  arrangements[table.concat(key,' ')]=true
  assert(iron.kinds.north~=coal.kinds.north,'both outposts have one kind')
  assert(#drawn.nests==4,'four enemy bases')
  for _,nest in ipairs(drawn.nests) do
    local far=math.sqrt(nest.x^2+nest.y^2)
    -- 170 to 200 tiles, and both coordinates are rounded down.
    assert(far>=168 and far<=202,'a base at '..far..' tiles')
  end
end
local different=0
for _ in pairs(arrangements) do different=different+1 end
assert(different>100,'only '..different..' arrangements in 200 seeds')

-- The measure: what counts as destroyed, and what it is worth.
prototypes={
  recipe={
    ['stone-wall']={ingredients={{type='item',name='stone-brick',amount=5}},products={{name='stone-wall',amount=1}}},
    ['stone-brick']={ingredients={{type='item',name='stone',amount=2}},products={{name='stone-brick',amount=1}}},
    ['laser-turret']={ingredients={{type='item',name='steel-plate',amount=20},{type='fluid',name='sulfuric-acid',amount=7}},
      products={{name='laser-turret',amount=2}}},
    ['steel-plate']={ingredients={{type='item',name='iron-plate',amount=5}},products={{name='steel-plate',amount=1}}},
    ['iron-plate']={ingredients={{type='item',name='iron-ore',amount=1}},products={{name='iron-plate',amount=1}}}},
  entity={}}
defines={events={on_unit_group_created=1,on_unit_added_to_group=2,on_unit_group_finished_gathering=3,
  on_entity_damaged=4,on_entity_died=5},entity_status={working=1}}
local handlers={}
script={active_mods={base='2.1.25'},on_event=function(id,fn) handlers[id]=fn end}
game={forces={enemy={get_evolution_factor=function() return .5 end}}}
local measure=require('measure')

local q={origin={x=1000,y=1000},nests={{x=200,y=0}},places={{name='main',x=0,y=0,half=48,
  kinds={north='light',east='firm',south='firm',west='heavy'}},{name='iron',x=-200,y=0,half=20,kinds={}}}}
local surface={map_gen_settings={seed=7}}
local attacked={}
measure.listen(function() return q end,function(_,tick,place,side) attacked[#attacked+1]=tick..' '..place.name..' '..side end)

local player,enemy={name='player'},{name='enemy'}
local function entity(name,kind,force,x,y,id)
  return {valid=true,name=name,type=kind,force=force,position={x=1000+x,y=1000+y},unit_number=id,max_health=75,
    prototype={is_building=force==player,items_to_place_this={{name=name,count=1}}}}
end
local biter=entity('medium-biter','unit',enemy,0,-50,11)
local wall=entity('stone-wall','wall',player,0,-48.5)
handlers[5]{entity=wall,force=enemy,cause=biter,tick=50}
q.record=measure.new(surface,q,60,600)
local r=q.record
assert(r.destroyed.total==0,'an event before the run counts')
handlers[1]{group={unique_id=3,position={x=1200,y=1000},is_script_driven=false},tick=70}
handlers[2]{group={unique_id=3},unit=biter,tick=71}
handlers[3]{group={valid=true,unique_id=3,members={biter}},tick=90}
handlers[4]{entity=wall,force=enemy,cause=biter,final_damage_amount=12,tick=100}
handlers[4]{entity=wall,force=player,cause=nil,final_damage_amount=12,tick=101}
assert(r.hits.damage==12 and r.hits.first==40 and attacked[1]=='100 main north' and not attacked[2],'only the enemy attacks a side')
handlers[5]{entity=wall,force=enemy,cause=biter,tick=110}
handlers[5]{entity=entity('laser-turret','electric-turret',player,60,0),force=enemy,tick=120}
handlers[5]{entity=entity('stone-wall','wall',player,0,48.5),force=player,tick=130}
handlers[5]{entity=entity('stone-wall','wall',player,0,48.5),tick=131}
assert(r.destroyed.total==2 and r.destroyed.class.walls==1 and r.destroyed.class.turrets==1,'what the enemy did not destroy counts')
assert(r.other_deaths['stone-wall']==2,'a death of another cause is not kept apart')
assert(r.value.total==60 and r.value.class.walls==10,'a wall is ten stones, a laser turret here half of a hundred ore')
assert(r.destroyed.first==50 and r.destroyed.place['main-north']==1 and r.destroyed.place['main-east']==1,'time and place of a loss')
handlers[5]{entity=biter,force=player,cause=entity('gun-turret','ammo-turret',player,0,-44),tick=140}
local g=r.groups[3]
assert(g.destroyed==1 and g.value==10 and g.damage==12 and g.hit.at=='main-north' and g.dead['main-north']==1,'the group of the attacker')
assert(r.aliens.lost==1 and r.aliens.by['gun-turret']==1 and r.member[11]==nil,'the unit lost')
assert(r.inside.units==0 and r.inside.value==0,'a wall, a turret and a unit outside count as a breakthrough')

-- Behind the line: the wave that a script divided counts once, and a building
-- within the wall, not a turret there.
local function march(id,script_made,unit)
  if not r.groups[id] then handlers[1]{group={unique_id=id,position={x=1200,y=1000},is_script_driven=script_made},tick=200} end
  handlers[2]{group={unique_id=id},unit=unit,tick=201}
end
local one,two,three=entity('medium-biter','unit',enemy,0,-44,21),entity('medium-biter','unit',enemy,0,-38,22),entity('medium-spitter','unit',enemy,0,42,23)
march(4,false,one) march(4,false,two) march(5,true,two) march(6,false,three)
local pipe=entity('stone-wall','boiler',player,0,-40)
handlers[4]{entity=pipe,force=enemy,cause=one,final_damage_amount=1,tick=210}
assert(r.inside.units==0,'a unit among the turrets is behind them')
handlers[5]{entity=pipe,force=enemy,cause=two,tick=220}
handlers[5]{entity=entity('stone-wall','furnace',player,0,49),force=enemy,tick=221}
handlers[5]{entity=entity('laser-turret','electric-turret',player,0,40),force=enemy,tick=222}
assert(r.inside.value==10 and r.inside.buildings==1 and r.inside.class.power==10,'the value within the wall')
assert(r.inside.main.value==10 and r.inside.main.buildings==1 and r.inside.main.class.power==10
  and r.inside.outposts.value==0 and r.inside.outposts.buildings==0,'the value within the wall of the main place')
handlers[5]{entity=entity('stone-wall','assembling-machine',player,-200,0),force=enemy,tick=223}
handlers[5]{entity=entity('laser-turret','electric-turret',player,-200,18),force=enemy,tick=224}
assert(r.inside.value==20 and r.inside.buildings==2 and r.inside.class.production==10 and r.inside.class.power==10,
  'the value within the wall of every place')
assert(r.inside.outposts.value==10 and r.inside.outposts.buildings==1 and r.inside.outposts.class.production==10
  and r.inside.outposts.class.power==nil,'the value within the wall of an outpost, apart from the main place')
assert(r.inside.main.value==10 and r.inside.main.class.production==nil,'an outpost adds nothing to the main place')
handlers[4]{entity=pipe,force=enemy,cause=two,final_damage_amount=1,tick=230}
handlers[5]{entity=three,force=player,tick=240}
assert(r.inside.units==1 and r.inside.places.main==170,'the first unit behind the line breaks it')
handlers[4]{entity=pipe,force=enemy,cause=one,final_damage_amount=1,tick=241}
one.position={x=1000,y=1000}
handlers[4]{entity=pipe,force=enemy,cause=one,final_damage_amount=1,tick=242}
three.position={x=1000,y=1038}
march(6,false,three)
handlers[5]{entity=three,force=player,tick=250}
assert(r.inside.units==3 and r.groups[4].inside.main==170 and not r.groups[5].inside and r.groups[6].inside.main==190,
  'the groups behind the line')
r.finished=true
handlers[5]{entity=wall,force=enemy,cause=biter,tick=700}
assert(r.destroyed.total==7,'an event after the run counts')
