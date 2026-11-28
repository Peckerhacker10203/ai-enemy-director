package.path='mod/?.lua;'..package.path
local contacts=require('field.contact_map')
local own={get_friend=function() return false end,get_cease_fire=function() return false end}
local rival={}
game={forces={enemy=own,neutral={}}}
local turrets={}
local surface={find_entities_filtered=function() return turrets end}
local function entity(kind,x,y,range)
  return {valid=true,health=100,destructible=true,type=kind,position={x=x,y=y},surface=surface,
    force=rival,prototype={attack_parameters={range=range}},direction=0}
end
local observer={valid=true,position={x=0,y=0},force=own,surface=surface,type='unit-spawner'}
local target=entity('radar',0,-12)
turrets={entity('fluid-turret',0,0,30),entity('ammo-turret',0,-14,18)}
turrets[1].prototype.attack_parameters.min_range=6
turrets[1].prototype.attack_parameters.turn_range=1/3
local key,risk=contacts.front_key(observer,target)
assert(key:find('F1') and key:find('G1') and risk>=2,'overlapping observed fire sectors missing')
turrets[1].direction=8
local flipped=contacts.front_key(observer,target)
assert(flipped:find('F0') and flipped:find('G1'),'flame facing away still covers target')
target.position={x=0,y=3}
assert(contacts.front_key(observer,target):find('F0'),'flame blind spot ignored')
target.position={x=120,y=0}
assert(contacts.front_key(observer,target)=='unknown','unseen destination leaked')
target.position={x=0,y=-12}
turrets={entity('electric-turret',0,-42,50)}
assert(contacts.front_key(observer,target):find('L0'),'out-of-sight tower leaked')
local water=false
local reads=0
surface.get_tile=function(x,y)
  assert(x==0 and y>=-12 and y<=0)
  reads=reads+1
  return {collides_with=function(layer) return layer=='water_tile' and water and y==-6 end}
end
local open,open_risk=contacts.front_key(observer,target)
water=true
local wet,wet_risk=contacts.front_key(observer,target)
assert(open~=wet and wet_risk>open_risk and reads==6,'a visible water crossing is a different approach')
target.position={x=0,y=-50}
assert(contacts.front_key(observer,target)=='unknown' and reads==6,'read tiles off sight')
surface.get_tile=nil
local gun=entity('ammo-turret',0,-7,18)
turrets={gun}
local before=contacts.front_key(observer,gun)
gun.health=0
assert(contacts.front_key(observer,gun)==before,'victory against a gun changed its own defense signature')
local tower=entity('ammo-turret',-8,-10,18)
turrets={tower}
target.position={x=0,y=-12}
local left=contacts.front_key(observer,target)
tower.position.x=8
assert(contacts.front_key(observer,target)~=left,'moving a covering turret across the approach reused the same evidence')
print('PASS observed coverage, facing, minimum range and unknown terrain')

-- Three distinct visible railguns remain three contacts even if the same
-- handle is presented twice. A sniper using the same ammo as an MG stays a sniper.
script={active_mods={['space-age']='2.0.77',bobwarfare='2.1.0',RampantArsenalFork='1.1.1'}}
local function device(id,name,kind,x,y,r,inner,arc)
  local d=entity(kind,x,y,r)
  d.unit_number,d.name=id,name
  d.prototype.name,d.prototype.type=name,kind
  d.prototype.attack_parameters.min_range=inner or 0
  d.prototype.attack_parameters.turn_range=arc or 1
  return d
end
local rails={}
for i=1,3 do rails[i]=device(i,'railgun-turret','ammo-turret',i,0,40,3.5,.2) end
local sniper=device(4,'bob-sniper-turret-2','ammo-turret',0,1,35)
local repair=device(5,'medic-ammo-turret-rampant-arsenal','ammo-turret',0,2,22)
local hidden=device(6,'railgun-turret','ammo-turret',50,0,40)
turrets={rails[2],sniper,repair,hidden,rails[1],rails[1],rails[3]}
local signature,risk=contacts.front_key(observer,target)
local brief=contacts.brief(signature)
assert(brief:find('3 railgun',1,true) and brief:find('1 sniper',1,true) and brief:find('1 repair',1,true),brief)
assert(risk==4,'unseen and support devices must not count as firing weapons')
local before=signature
rails[3].direction=8
assert(contacts.front_key(observer,target)~=before,'rotating a railgun changes the observed front')
local weapons=require('compat.weapons')
assert(weapons.profile(sniper.prototype).class=='sniper')
local nearby=weapons.profile({name='bob-plasma-turret-2',type='electric-turret',attack_parameters={range=59,min_range=30,turn_range=1/3}})
assert(nearby.class=='plasma' and nearby.range==59 and nearby.min_range==30)
assert(not weapons.of(repair).offensive)
-- No detection of buried mines by a bare scan. An actual witnessed impact is
-- handled through damage events instead.
local mine=device(7,'land-mine','land-mine',0,-10,5)
assert(not contacts.is_objective(mine))
local mod_turret=device(100,'modded-spit-emplacement','turret',2,-8,32)
local generic_profile=weapons.of(mod_turret)
assert(generic_profile.offensive and not generic_profile.known,'generic player-owned turret has a real attack')
local key,risk,cover=contacts.front_key(observer,gun,{mod_turret})
assert(risk>=1 and cover>=1 and key:find('emplacement',1,true),'unknown gun contributes measured coverage')
-- CMO's separate spitter flag and the loaded delivery both matter.
script.active_mods['combat-mechanics-overhaul']='0.7.2'
settings={startup={['spitter-spit-blockable']={value=true}}}
local spitter=entity('unit',0,0,18)
spitter.name,spitter.force='fed-reserve-spitter',own
spitter.prototype.attack_parameters={range=18,ammo_type={action={{action_delivery={{type='projectile',projectile='acid-stream-spitter-medium-blockable',max_range=15}}}}}}
local wall=device(8,'stone-wall','wall',0,-6,0)
wall.bounding_box={left_top={x=-.4,y=-6.4},right_bottom={x=.4,y=-5.6}}
turrets={wall}
assert(contacts.blocking_wall(spitter,target)==wall,'visible closed wall intercepts the loaded projectile')
settings.startup['spitter-spit-blockable'].value=false
assert(not contacts.blocking_wall(spitter,target),'disabled spitter blocker still blocks')
settings.startup['spitter-spit-blockable'].value=true
spitter.prototype.attack_parameters.ammo_type.action[1].action_delivery[1].type='stream'
assert(not contacts.blocking_wall(spitter,target),'unconverted stream still blocked')

-- The end of both detours is outside this short-range gun. Both approach
-- segments still enter its observed range before reaching the wall.
local narrow=device(9,'gun-turret','ammo-turret',6,0,4)
local obstacle=device(10,'stone-wall','wall',12,0,0)
obstacle.bounding_box={left_top={x=11.6,y=-.4},right_bottom={x=12.4,y=.4}}
surface.find_entities_filtered=function(filter)
  if filter.type[2]=='cliff' then return {obstacle} end
  if filter.type[2]=='gate' then return {} end
  return {narrow,obstacle}
end
surface.entity_prototype_collides=function() return false end
assert(not contacts.side_waypoint(spitter,{x=25,y=0}),'a clear destination led the group across a visible firing sector')
assert(not require('field.local_experience').check_approach(spitter,{shape='',position={x=12,y=4}}),
  'a past scout report led the group across a newly visible firing sector')
