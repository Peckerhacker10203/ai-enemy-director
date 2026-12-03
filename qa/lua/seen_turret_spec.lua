-- The entity of a seen turret (spec 5.2.14): the engine finds no turret by
-- its unit number (the prototypes lack the get-by-unit-number flag), so it is
-- looked up by name where it was seen, and only the seen unit number is it.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
prototypes.entity['gun-turret']={name='gun-turret'}
local seen_turret=require('field.seen_turret')
local orders=require('campaign.wave_orders')

local standing={}
f.placed=function() return standing end
local function turret(id,x,quality)
  return {unit_number=id,name='gun-turret',valid=true,position={x=x,y=0},quality={name=quality or 'normal'}}
end
local function place(x) return {name='gun-turret',position={x=x,y=0},surface='nauvis'} end
local searches=0
local find=f.map.find_entities_filtered
f.map.find_entities_filtered=function(q)
  assert(prototypes.entity[q.name],'the engine was asked for a name it does not know')
  assert(q.position and not q.radius and not q.area,'the search looked beyond the place of the sighting')
  searches=searches+1
  return find(q)
end

standing={turret(1,10),turret(2,30,'legendary')}
assert(seen_turret.find(1,place(10))==standing[1],'a standing turret was not found')
assert(seen_turret.find(2,place(30))==standing[2],'a turret above normal quality was not found')
assert(seen_turret.find(1,place(50))==nil,'a turret was found where it was not seen')
assert(seen_turret.find(1,place(10.6)) and not seen_turret.find(1,place(10.8)),'the search does not follow the collision box')
-- Built in place of the seen one (a fast upgrade): another turret.
standing[1].unit_number=7
assert(seen_turret.find(1,place(10))==nil,'the turret built in its place counts as the seen one')
standing[1].unit_number,standing[1].valid=1,false
local search=f.map.find_entities_filtered
f.map.find_entities_filtered=function() return {standing[1]} end
assert(seen_turret.find(1,place(10))==nil,'an invalid turret was found')
f.map.find_entities_filtered=search
standing[1].valid=true
print('PASS a seen turret is found by name at its place, of any quality, and only under its unit number')

-- What cannot be looked up is gone: a step of an older save without its
-- place, a turret of a mod that is no longer loaded, a surface that went.
searches=0
assert(not orders.gone{type='attack',target_id=1,name='gun-turret',position={x=10,y=0},surface='nauvis'})
assert(searches==1)
assert(orders.gone{type='attack',target_id=1,distraction='none'},'a step without its place was kept')
for _,change in ipairs{{'name','modded-turret'},{'surface','vulcanus'}} do
  local at=place(10)
  at[change[1]]=change[2]
  assert(seen_turret.find(1,at)==nil,'found with another '..change[1])
end
assert(searches==1,'a place without a surface or a known name was searched')
print('PASS a step without its place, an unknown name and a missing surface count as gone')
