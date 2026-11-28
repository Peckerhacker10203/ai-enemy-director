package.path='mod/?.lua;'..package.path
local watch=require('interface.front_watch')
local handlers={}
local surface={name='nauvis',index=1}
local force={index=1,is_chunk_visible=function() return true end}
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local radar={valid=true,name='radar',type='radar',position={x=32,y=0},force=force,active=true,energy=20,
  surface=surface,status=1,prototype={get_max_distance_of_nearby_sector_revealed=function() return 2 end}}
local unit={valid=true,position={x=35,y=0},force=enemy,surface=surface}
local group={unique_id=7,valid=true,members={unit}}
local sensor={name='fed-motion-sensor',unit_number=3,valid=true,active=false,disabled_by_script=false,position={x=10,y=0},
  force=force,surface=surface,energy=30,get_or_create_control_behavior=function() return handlers end}
local nearby=true
surface.find_entities_filtered=function(q)
  if q.type=='radar' then return {radar} end
  if q.type=='unit' and nearby then return {unit} end
  return {}
end
storage={}
defines={entity_status={working=1}}
game={forces={enemy=enemy},tick=0}
watch.built(sensor)
watch.tick(60,{group},true)
assert(handlers.parameters.first_constant>0)
local echo=watch.echoes(force,60)[1]
assert(echo and echo.x==35 and echo.tick==60)
radar.energy=0
unit.position.x=80
nearby=false
watch.tick(120,{group},true)
assert(watch.echoes(force,120)[1].x==35)
local other={index=2}
assert(#watch.echoes(other,120)==0)
assert(watch.claim(force,7,2,'take',120))
assert(not watch.claim(force,7,3,'take',120))
watch.leave(2)
assert(watch.claim(force,7,3,'take',120))
sensor.energy=0
watch.tick(180,{},true)
assert(handlers.parameters.first_constant==0)
sensor.energy,nearby,sensor.disabled_by_script=30,true,true
watch.tick(240,{},true)
assert(handlers.parameters.first_constant==0)
watch.tick(4000,{},true)
assert(#watch.echoes(force,4000)==0)
print('PASS powered sensor, stale radar, force isolation and team claims')
