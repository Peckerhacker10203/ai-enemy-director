-- Native map and unit-group services shared by the Lua front scenarios.
return function()
  local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
  local function unseen() return false end
  -- A force without research and without radars.
  local player={index=1,is_chunk_visible=unseen,get_ammo_damage_modifier=function() return 0 end,get_turret_attack_modifier=function() return 0 end}
  local map={name='nauvis',index=1,count_tiles_filtered=function() return 0 end,entity_prototype_collides=function() return false end,get_random_chunk=function() end,
    is_chunk_generated=function() return true end,
    get_tile=function() return {name='grass-1',collides_with=function() return false end} end,
    find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end}
  -- The vanilla unit group settings (data/base/prototypes/map-settings.lua).
  game={forces={enemy=enemy,neutral={is_chunk_visible=unseen},player=player},tick=0,surfaces={nauvis=map},connected_players={player},is_multiplayer=function() return false end,
    map_settings={unit_group={min_group_radius=5,max_group_radius=30,min_group_gathering_time=3600,max_group_gathering_time=36000,
      max_unit_group_size=200}}}
  prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
  -- The values Factorio 2.0.77 and 2.1.25 report.
  defines={command={attack=1,go_to_location=2,compound=3,group=4,attack_area=5,wander=6,build_base=7,flee=8,stop=9},
    distraction={none=0,by_enemy=1,by_anything=3,by_damage=4},entity_status={working=1}}
  storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready'},session='s',world='w',
    seq=0,pending={},host_port=10}}
  local packets={}
  helpers={table_to_json=function(p) packets[#packets+1]=p return tostring(#packets) end,
    json_to_table=function(k) return packets[tonumber(k)] end}
  local world={}
  -- The entities a spec places itself, as a list or by unit number. The
  -- turrets of these scenarios are book sightings: none stands in this world
  -- unless a spec places it.
  local services={placed=function() return {} end}
  local sequence=0
  local function entity(kind,name,x,y,force)
    sequence=sequence+1
    local u={unit_number=sequence,name=name,type=kind,valid=true,active=true,health=100,max_health=100,
      surface=map,position={x=x,y=y},force=force,prototype={vision_distance=32,speed=.2,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}},destructible=true}
    -- Spawners carry the spawning area and radius base-game spawners report
    -- on 2.1.25 (data/base/prototypes/entity/enemies.lua).
    if kind=='unit-spawner' then u.prototype.spawning_radius,u.prototype.spawning_spacing,u.prototype.radius=2,1,3.11 end
    world[#world+1]=u
    return u
  end
  -- An entity dies: it leaves the world and, as a LuaEntity does, fails every
  -- read but its validity. Returns its unit number.
  function services.bury(e)
    local id=e.unit_number
    for i,other in ipairs(world) do
      if other==e then table.remove(world,i) break end
    end
    for key in pairs(e) do e[key]=nil end
    setmetatable(e,{__index=function(_,key)
      if key=='valid' then return false end
      error('read '..tostring(key)..' of a dead entity',2)
    end})
    return id
  end
  -- A placed turret without a prototype has the gun turret's collision box
  -- (data/base/prototypes/entity/turrets.lua).
  local GUN_BOX={left_top={x=-0.7,y=-0.7},right_bottom={x=0.7,y=0.7}}
  -- A search at a position without a radius finds the entities whose
  -- collision box holds it, of any quality unless the filter names one.
  local function standing_at(q)
    local found={}
    for _,list in ipairs{world,services.placed()} do
      for _,e in pairs(list) do
        local box=e.prototype and e.prototype.collision_box or GUN_BOX
        local x,y=q.position.x-e.position.x,q.position.y-e.position.y
        if e.valid and e.name==q.name and (not q.quality or q.quality==(e.quality and e.quality.name or 'normal'))
            and x>=box.left_top.x and x<=box.right_bottom.x and y>=box.left_top.y and y<=box.right_bottom.y then found[#found+1]=e end
      end
    end
    return found
  end
  function map.find_entities_filtered(q)
    if q.position and not q.radius then return standing_at(q) end
    local kinds,found={},{}
    for _,kind in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[kind]=true end
    for _,u in ipairs(world) do
      local same_force=not q.force or q.force==u.force
      if type(q.force)=='table' then for _,force in ipairs(q.force) do if force==u.force then same_force=true end end end
      local inside
      if q.area then
        inside=u.position.x>=q.area[1][1] and u.position.x<=q.area[2][1]
          and u.position.y>=q.area[1][2] and u.position.y<=q.area[2][2]
      else inside=(u.position.x-q.position.x)^2+(u.position.y-q.position.y)^2<=q.radius^2 end
      if u.valid and (not q.type or kinds[u.type]) and same_force and inside then
        found[#found+1]=u
        if #found==q.limit then break end
      end
    end
    return found
  end
  -- A unit group with the fields. As in the engine, an invalid one raises on
  -- every read but valid; what a spec records on it stays readable.
  local OPEN={valid=true,log=true,joined=true,started=true}
  local function group(fields)
    return setmetatable({},{__newindex=fields,__index=function(_,key)
      if not fields.valid and not OPEN[key] then error('LuaCommandable was invalid: '..key,2) end
      return fields[key]
    end})
  end
  local made=0
  function map.create_unit_group(q)
    made=made+1
    local g=group{unique_id=made,valid=true,members={},is_script_driven=true,force=q.force,surface=map,position=q.position}
    function g.set_command(c) g.command=c end
    function g.start_moving() end
    function g.add_member(u)
      local old=u.commandable.parent_group
      if old then
        for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
      end
      u.commandable.parent_group=g
      g.members[#g.members+1]=u
    end
    -- As the engine does, a destroyed group leaves each member wandering.
    function g.destroy()
      for _,u in ipairs(g.members) do
        u.commandable.parent_group=nil
        u.commandable.command={type=defines.command.wander,radius=10,distraction=defines.distraction.by_enemy}
      end
      g.members={}
      g.valid=false
    end
    return g
  end
  local function guard(nest,name)
    local u=entity('unit',name,nest.position.x+1,nest.position.y,enemy)
    u.commandable={spawner=nest,set_command=function(c) u.commandable.command=c end}
    u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
    return u
  end
  -- The group is adopted and sets out at once, as with the mass a wave waits for at its
  -- base. Returns its record.
  function services.sets_out(waves,g,tick)
    game.tick=tick
    local size=waves.target_slots
    waves.target_slots=function() return 0 end
    waves.on_gathered{group=g,tick=tick}
    waves.target_slots=size
    return waves.state().records[g.unique_id]
  end
  -- From now on another wave counts as on its way to every wave of fewer slots, so that
  -- it holds to its deadline; without slots only a real one does.
  function services.awaited(slots)
    local order=require('campaign.target_order')
    services.coming=services.coming or order.coming
    order.coming=slots and function(wave) return wave.slots<slots or services.coming(wave) end or services.coming
  end
  services.entity,services.guard,services.enemy,services.player,services.map,services.group=entity,guard,enemy,player,map,group
  services.packets,services.count=packets,function() return made end
  return services
end
