-- Three radar approaches, each supplied by sixteen standard seven-animal nests.
-- Install into the ordinary replica after the simulated host handshake. The
-- raids, joint operations and savings it once staged retired (spec 5.2.12);
-- it stages the nests a reserve plan and an emergency defense draw on.
local combat=require('field.engagements')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local map={name='nauvis',index=1,get_random_chunk=function() end,
  is_chunk_generated=function() return false end,entity_prototype_collides=function() return false end}
local guards,targets,sites={},{},{}
game.forces,game.surfaces.nauvis={enemy=enemy,neutral={}},map
settings.global['fed-difficulty'].value='nightmare'
settings.global['fed-experience'].value=false
storage.fed_host_options['fed-brain-profile']='permitted'
storage.fed_director.maturity=100
for i=1,3 do
  targets[i]={name='radar',type='radar',unit_number=1000+i,valid=true,destructible=true,
    health=250,max_health=250,position={x=i*320-20,y=0},force={},surface=map}
end
for j=0,15 do
  for i=1,3 do
    local x=i*320+(j==0 and 0 or 40+(j-1)%3*16)
    local y=j==0 and 0 or (math.floor((j-1)/3)-2)*16
    local n={name='biter-spawner',type='unit-spawner',unit_number=j*3+i,valid=true,active=true,health=350,
      position={x=x,y=y},surface=map,force=enemy}
    sites[#sites+1]=n
    combat.on_spawned{spawner=n}
    for k=1,7 do
      guards[#guards+1]={name='small-biter',type='unit',unit_number=2000+#guards,valid=true,active=true,
        surface=map,force=enemy,position={x=x+1,y=y},commandable={spawner=n},ai_settings={join_attacks=true}}
    end
  end
end
function map.find_entities_filtered(q)
  local pool=q.type=='radar' and targets or q.type=='unit' and guards or q.type=='unit-spawner' and sites
  local result={}
  if pool and q.position then
    for _,object in ipairs(pool) do
      if object.valid and (object.position.x-q.position.x)^2+(object.position.y-q.position.y)^2<=q.radius^2 then
        result[#result+1]=object
        if #result==q.limit then break end
      end
    end
  end
  return result
end
map.create_unit_group=function() error('a group formed before departures were allowed') end
function alarm_first_nest()
  assert(combat.on_damage{entity=sites[1],cause=targets[1],final_damage_amount=1,tick=game.tick})
end
function allow_departures()
  defines.command={go_to_location='move',attack='attack',compound='compound',wander='wander'}
  defines.distraction={none='none'}
  local sequence=0
  for _,u in ipairs(guards) do
    u.health,u.max_health,u.prototype=50,50,{vision_distance=30,speed=.2}
  end
  map.create_unit_group=function(q)
    sequence=sequence+1
    local g={unique_id=sequence,valid=true,is_script_driven=true,members={},position=q.position,force=enemy,surface=map}
    function g.add_member(u) g.members[#g.members+1]=u;u.commandable.parent_group=g end
    function g.set_command(c) g.command=c end
    function g.start_moving() end
    function g.destroy()
      g.valid=false
      for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    end
    return g
  end
end
