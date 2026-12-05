local watch={}
local ttl=1800

local function state()
  if not storage.fed_watch then storage.fed_watch={feeds={},sensors={},sensor_ids={},cursor=1} end
  return storage.fed_watch
end

function watch.built(entity)
  if not entity or not entity.valid or entity.name~='fed-motion-sensor' then return end
  local s=state()
  if s.sensor_ids[entity.unit_number] then return end
  s.sensor_ids[entity.unit_number]=true
  s.sensors[#s.sensors+1]={entity=entity,id=entity.unit_number,output=0}
  entity.operable=false
  entity.get_or_create_control_behavior().parameters={first_constant=0,second_constant=0,operation='+',
    output_signal={type='virtual',name='signal-fed-motion'}}
end

local function measure(s,tick,enabled)
  for _=1,math.min(#s.sensors,48) do
    if s.cursor>#s.sensors then s.cursor=1 end
    local reading=s.sensors[s.cursor]
    if not reading then break end
    local e=reading.entity
    if not e.valid then
      s.sensor_ids[reading.id]=nil
      s.sensors[s.cursor]=s.sensors[#s.sensors]
      s.sensors[#s.sensors]=nil
    else
      -- Factorio puts a constant zero-output combinator to sleep even while
      -- it has power and a connected wire. A new reading must wake it.
      local powered=enabled and not e.disabled_by_script and e.energy>0 and e.surface.name=='nauvis'
      if powered then
        local enemies=e.surface.find_entities_filtered{position=e.position,radius=12,force=game.forces.enemy,type='unit',limit=20}
        if #enemies>0 then reading.seen,reading.count=tick,#enemies end
      else reading.seen=nil end
      local output=reading.seen and math.max(0,reading.count-math.floor((tick-reading.seen)/60)) or 0
      if reading.output~=output then
        e.get_or_create_control_behavior().parameters={first_constant=output,second_constant=0,operation='+',
          output_signal={type='virtual',name='signal-fed-motion'}}
        reading.output=output
      end
      s.cursor=s.cursor+1
    end
  end
end

-- How many chunks the best radar of this game sees around its own. The same on
-- every peer, because it comes from the prototypes alone.
local farthest
local function reach()
  if not farthest then
    farthest=0
    for _,radar in pairs(prototypes.get_entity_filtered{{filter='type',type='radar'}}) do
      for quality in pairs(prototypes.quality) do
        farthest=math.max(farthest,radar.get_max_distance_of_nearby_sector_revealed(quality) or 0)
      end
    end
  end
  return farthest
end

-- The hostile forces that see the chunk of the animal, with a radar or otherwise.
local function observers(member,chunk)
  local found={}
  for _,force in pairs(game.forces) do
    if force~=member.force and not member.force.get_friend(force) and not member.force.get_cease_fire(force)
      and force.is_chunk_visible(member.surface,chunk) then found[#found+1]=force end
  end
  return found
end

local function echo(s,id,member,radar,tick)
  if not (radar.valid and radar.active and radar.energy>0 and radar.status==defines.entity_status.working) then return end
  local p=member.position
  local cx,cy=math.floor(p.x/32),math.floor(p.y/32)
  local range=radar.prototype.get_max_distance_of_nearby_sector_revealed(radar.quality)
  if math.abs(cx-math.floor(radar.position.x/32))>range or math.abs(cy-math.floor(radar.position.y/32))>range then return end
  local index=radar.force.index
  local feed=s.feeds[index] or {}
  s.feeds[index]=feed
  local observation=feed[id] or {id=id}
  if observation.tick==tick then return end
  if not feed[id] then
    for _,player in pairs(radar.force.connected_players or {}) do
      player.add_custom_alert(radar,{type='item',name='radar'},{'enemy-director.new-echo',math.floor(p.x),math.floor(p.y)},true)
    end
  end
  if observation.x then
    local dx,dy=p.x-observation.x,p.y-observation.y
    if math.abs(dx)+math.abs(dy)>2 then
      observation.direction=math.abs(dx)>math.abs(dy) and (dx>0 and 'E' or 'W') or (dy>0 and 'S' or 'N')
    else observation.direction=nil end
  end
  observation.x,observation.y,observation.tick=math.floor(p.x),math.floor(p.y),tick
  feed[id]=observation
end

-- A saturated query can return only unpowered radars. Visit the remaining
-- area in bounded subdivisions across updates, also for pre-existing saves.
local function dense_radars(s,group,member,forces,around,tick)
  s.radar_search=s.radar_search or {}
  local search=s.radar_search[group.unique_id]
  if not search or search.first>#search.cells then
    search={first=1,cells={{0,0,around[2][1]-around[1][1]}}}
    s.radar_search[group.unique_id]=search
  end
  search.seen=tick
  local left,top=around[1][1],around[1][2]
  for _=1,8 do
    local cell=search.cells[search.first]
    if not cell then break end
    search.first=search.first+1
    local x,y,size=cell[1],cell[2],cell[3]
    local area={{left+x,top+y},{left+x+size,top+y+size}}
    local limit=size>32 and 64 or nil
    local radars=member.surface.find_entities_filtered{area=area,type='radar',force=forces,limit=limit}
    for _,radar in ipairs(radars) do echo(s,group.unique_id,member,radar,tick) end
    if limit and #radars>=limit then
      local half=size/2
      for _,dx in ipairs{0,half} do for _,dy in ipairs{0,half} do
        search.cells[#search.cells+1]={x+dx,y+dy,half}
      end end
    end
  end
end

function watch.tick(tick,groups,enabled)
  local s=state()
  measure(s,tick,enabled)
  for force,feed in pairs(s.feeds) do
    for id,e in pairs(feed) do if not enabled or tick-e.tick>ttl then feed[id]=nil end end
    if not next(feed) then s.feeds[force]=nil end
  end
  for id,search in pairs(s.radar_search or {}) do
    if not enabled or tick-search.seen>ttl then s.radar_search[id]=nil end
  end
  if not enabled then return end
  for _,g in ipairs(groups) do
    local member=g.valid and g.members[1]
    if member and member.valid then
      -- Most animals walk where nobody sees them, and then no radar is searched. A
      -- search of the map for each animal costs a large factory tens of milliseconds.
      local p=member.position
      local x,y=math.floor(p.x/32),math.floor(p.y/32)
      local forces=observers(member,{x=x,y=y})
      if #forces>0 then
        -- The chunks from which a radar can see this one, including radars from
        -- existing saves. A radar must prove its own coverage of this chunk.
        local range=reach()
        local around={{(x-range)*32,(y-range)*32},{(x+range+1)*32,(y+range+1)*32}}
        local radars=member.surface.find_entities_filtered{area=around,type='radar',force=forces,limit=64}
        for _,radar in ipairs(radars) do echo(s,g.unique_id,member,radar,tick) end
        if #radars>=64 then dense_radars(s,g,member,forces,around,tick) end
      end
    end
  end
end

function watch.echoes(force,tick)
  local result={}
  local s=storage.fed_watch
  for _,e in pairs(s and s.feeds[force.index] or {}) do
    if tick-e.tick<=ttl then result[#result+1]=e end
  end
  table.sort(result,function(a,b) return a.tick>b.tick or (a.tick==b.tick and a.id<b.id) end)
  return result
end

function watch.claim(force,id,player,action,tick)
  local feed=state().feeds[force.index]
  local e=feed and feed[id]
  if not e or tick-e.tick>ttl or (e.owner and e.owner~=player) then return false end
  if action=='take' or action=='ammo' then
    e.owner,e.action=player,action
  elseif action=='release' and e.owner==player then
    e.owner,e.action=nil,nil
  else return false end
  return true
end

function watch.leave(player)
  local s=storage.fed_watch
  for _,f in pairs(s and s.feeds or {}) do
    for _,e in pairs(f) do if e.owner==player then e.owner,e.action=nil,nil end end
  end
end

return watch
