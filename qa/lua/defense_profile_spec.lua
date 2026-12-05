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
-- handle is presented twice. Another mod's turret is read by its entity type.
script={active_mods={['space-age']='2.0.77'}}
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
local hidden=device(6,'railgun-turret','ammo-turret',50,0,40)
turrets={rails[2],sniper,hidden,rails[1],rails[1],rails[3]}
local signature,risk=contacts.front_key(observer,target)
assert(signature:find('|railgun=3',1,true) and signature:find('|ammo-emplacement=1',1,true),signature)
assert(risk==4,'unseen devices must not count as firing weapons')
local before=signature
rails[3].direction=8
assert(contacts.front_key(observer,target)~=before,'rotating a railgun changes the observed front')
local weapons=require('compat.weapons')
local generic=weapons.profile(sniper.prototype)
assert(generic.class=='ammo-emplacement' and not generic.known and generic.offensive and generic.range==35)
local nearby=weapons.profile({name='bob-plasma-turret-2',type='electric-turret',attack_parameters={range=59,min_range=30,turn_range=1/3}})
assert(nearby.class=='electric-emplacement' and nearby.range==59 and nearby.min_range==30 and nearby.turn_range==1/3)
-- No detection of buried mines by a bare scan. An actual witnessed impact is
-- handled through damage events instead.
local mine=device(7,'land-mine','land-mine',0,-10,5)
assert(not contacts.is_objective(mine))
local mod_turret=device(100,'modded-spit-emplacement','turret',2,-8,32)
local generic_profile=weapons.of(mod_turret)
assert(generic_profile.offensive and not generic_profile.known,'generic player-owned turret has a real attack')
local key,risk,cover=contacts.front_key(observer,gun,{mod_turret})
assert(risk>=1 and cover>=1 and key:find('emplacement',1,true),'unknown gun contributes measured coverage')

-- A list of visible buildings is read from the game once for all targets of a look, and
-- each target is judged as with a list of its own.
do
  local reads,line=0,{}
  for i=1,6 do
    local gun=device(200+i,'gun-turret','ammo-turret',i,-6,18)
    line[i]=setmetatable({},{__index=function(_,key) reads=reads+1 return gun[key] end})
  end
  local goals,apart={},{}
  for i=1,3 do
    goals[i]=entity('radar',2*i,-12)
    goals[i].unit_number=300+i
    apart[i]=table.concat({contacts.front_key(observer,goals[i],{table.unpack(line)})},' ')
  end
  local look=table.pack(table.unpack(line))
  reads=0
  assert(table.concat({contacts.front_key(observer,goals[1],look)},' ')==apart[1],'the first target is judged differently')
  local first=reads
  for i=2,3 do assert(table.concat({contacts.front_key(observer,goals[i],look)},' ')==apart[i],'a shared look changes the judgement') end
  assert(first>0 and reads==first,'the buildings are read again for each target')
end
print('PASS the buildings of a look are read once for all its targets')
