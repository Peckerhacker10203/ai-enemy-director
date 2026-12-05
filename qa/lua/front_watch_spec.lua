package.path='mod/?.lua;'..package.path
local watch=require('interface.front_watch')
local handlers={}
local surface={name='nauvis',index=1}
local seen=true
local force={index=1,is_chunk_visible=function() return seen end}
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
game={forces={enemy=enemy,player=force},tick=0}
prototypes={quality={normal={},legendary={}},get_entity_filtered=function()
  return {radar={get_max_distance_of_nearby_sector_revealed=function(quality) return quality=='legendary' and 3 or 2 end}}
end}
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

-- The first 64 matches are unpowered. Only the last, off-center radar can warn its team.
storage={}
local crowded={}
for i=1,64 do
  crowded[i]={valid=true,energy=0,active=false,force=force,position={x=12,y=12},surface=surface}
end
radar.energy=20
radar.position={x=64,y=0}
unit.position={x=70,y=0}
crowded[65]=radar
surface.find_entities_filtered=function(q)
  local out={}
  if q.type~='radar' then return out end
  for _,r in ipairs(crowded) do
    local area=q.area
    local x,y=r.position.x,r.position.y
    if not area or (x>=area[1][1] and y>=area[1][2] and x<area[2][1] and y<area[2][2]) then
      out[#out+1]=r
      if #out==q.limit then break end
    end
  end
  return out
end
for tick=60,1800,60 do watch.tick(tick,{group},true) end
assert(#watch.echoes(force,1800)==1,'powered radar hidden behind 64 offline candidates')
-- The search goes on where it was when the group is looked at in turns with others,
-- 256 waves in shares of 16.
storage={}
for tick=960,9600,960 do watch.tick(tick,{group},true) end
assert(#watch.echoes(force,9600)==1,'a group looked at in turns never finds the powered radar')

-- An animal that no hostile force sees costs no search, and one that is seen only a search
-- of the chunks from which the best radar can see its own.
storage={}
crowded={radar}
local find,searched=surface.find_entities_filtered,nil
surface.find_entities_filtered=function(q)
  if q.type=='radar' then searched=q end
  return find(q)
end
seen=false
watch.tick(60,{group},true)
assert(not searched and #watch.echoes(force,60)==0,'a radar search for an animal nobody sees')
seen,enemy.get_cease_fire=true,function() return true end
watch.tick(120,{group},true)
assert(not searched and #watch.echoes(force,120)==0,'a force in cease-fire is warned')
enemy.get_cease_fire=function() return false end
watch.tick(180,{group},true)
assert(#watch.echoes(force,180)==1 and #searched.force==1 and searched.force[1]==force,'a seen animal warns nobody')
local area=searched.area
assert(area[1][1]==-32 and area[1][2]==-96 and area[2][1]==192 and area[2][2]==128,'the search is not the reach of the best radar')
print('PASS no radar search for an unseen animal, a bounded one for a seen one')

local exported
remote={call=function() return {
  host={roles={tactic='ready'},private_field='private'},
  status='ready',credits=170,brood={queued=3},active_units=60,colonies={sites=6},
  recent_decisions={{chosen='secret-rally'}},decision_counts={operation={requested=4,applied=3}},
  compatibility={signature='safe'}
} end}
script={active_mods={base='2.0.77',director='0.10.20'},mod_name='director'}
storage.fed_campaign_orders={classified='plan'}
helpers={table_to_json=function(value) exported=value;return '{}' end,write_file=function() end}
local report=require('interface.support_report')
local viewer={index=2,admin=false,print=function() end}
report.export(viewer)
assert(exported.decision_counts.operation.applied==3 and exported.host.roles.tactic=='ready')
for _,field in ipairs{'counts','economy','brood','campaign_orders','colonies','recent_decisions'} do
  assert(not exported[field],field..' disclosed to ordinary player')
end
assert(not exported.host.private_field)
viewer.admin=true
report.export(viewer)
assert(exported.economy.credits==170 and exported.campaign_orders and exported.recent_decisions)
