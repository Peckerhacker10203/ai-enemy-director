-- Each lane uses the real base weapons against two spawned units. The QA
-- script never applies damage or adjusts the health of a combatant.
local function position(l,forward,side)
  return {x=l.x+forward*l.dx-side*l.dy,y=l.y+forward*l.dy+side*l.dx}
end

local function build(l,name,forward,side,direction)
  return assert(game.surfaces.nauvis.create_entity{name=name,position=position(l,forward,side),
    direction=direction,force="player"},name)
end

local function prepare(l)
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({l.x,l.y},2)
  s.force_generate_chunk_requests()
  local area={{l.x-43,l.y-43},{l.x+44,l.y+44}}
  for _,e in pairs(s.find_entities_filtered{area=area}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=l.x-43,l.x+43 do
    for y=l.y-43,l.y+43 do tiles[#tiles+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(tiles)
  local direction=l.dx==1 and defines.direction.east or defines.direction.north
  l.turret=build(l,l.weapon,0,0,direction)
  l.turret_id=l.turret.unit_number
  if l.weapon=="gun-turret" then
    assert(l.turret.insert{name="piercing-rounds-magazine",count=20}==20)
  elseif l.weapon=="laser-turret" then
    build(l,"substation",-4,0)
    for f=1,3 do
      for _,side in ipairs{-3,3} do
        local battery=build(l,"accumulator",-2*f,side)
        battery.energy=battery.electric_buffer_size
      end
    end
  else
    assert(l.turret.insert_fluid{name="crude-oil",amount=100}>0)
    assert(l.turret.get_fluid_contents()["crude-oil"]>0)
  end
  -- Offset the wall two tiles farther out on the right of the open approach.
  if l.wall then
    for side=-5,5 do
      if math.abs(side)>=2 then build(l,"stone-wall",side>0 and 5 or 3,side) end
    end
  end
  l.units={};l.ids={};l.incoming=0;l.outgoing=0
end

local function start(l)
  if l.weapon=="laser-turret" then assert(l.turret.energy>0,"laser has no network supply") end
  for _,side in ipairs{-1.5,1.5} do
    local u=assert(game.surfaces.nauvis.create_entity{name=l.brood,position=position(l,36,side),force="enemy"})
    l.units[#l.units+1]=u;l.ids[u.unit_number]=true
    u.commandable.set_command{type=defines.command.attack,target=l.turret,distraction=defines.distraction.none}
  end
end

script.on_event(defines.events.on_entity_damaged,function(e)
  for _,l in ipairs(storage.lanes or {}) do
    if e.entity.unit_number==l.turret_id and e.force==game.forces.enemy then
      l.incoming=l.incoming+e.final_damage_amount
      if not l.first_hit and e.cause and e.cause.valid then
        local a,b=l.turret.position,e.cause.position
        l.first_hit=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
      end
    end
    if l.ids and l.ids[e.entity.unit_number] and e.force==game.forces.player then l.outgoing=l.outgoing+e.final_damage_amount end
  end
end)

local function finish(elapsed)
  for _,l in ipairs(storage.lanes) do
    local live=0
    for _,u in ipairs(l.units) do if u.valid then live=live+1 end end
    local hp=l.turret.valid and l.turret.health or 0
    log(string.format("BROOD-COUNTER %s ticks=%d first_hit_distance=%.2f defender_hp=%.1f incoming=%.1f outgoing=%.1f survivors=%d",
      l.label,l.resolved or elapsed,l.first_hit or 0,hp,l.incoming,l.outgoing,live))
  end
  for _,l in ipairs(storage.lanes) do
    if l.label=="siege-vs-gun" then
      assert(l.incoming>0 and not l.turret.valid and l.outgoing==0,"gun line did not demonstrate siege standoff")
    else
      assert(l.turret.valid and l.outgoing>0,l.label.." lost the defender or did not inflict damage")
      for _,u in ipairs(l.units) do assert(not u.valid,l.label.." left a live attacker") end
    end
  end
  log("ENEMY-DIRECTOR-PASS brood-counter")
  script.finish_test(true)
end

script.on_event(defines.events.on_tick,function(e)
  if not game.get_player(1) then return end
  if not storage.start then
    storage.start=e.tick
    game.surfaces.nauvis.peaceful_mode=false
    storage.lanes={
      {label="ordinary-vs-gun",weapon="gun-turret",brood="big-spitter",x=320,y=0,dx=1,dy=0},
      {label="reserve-vs-gun",weapon="gun-turret",brood="fed-reserve-spitter",x=320,y=-96,dx=1,dy=0},
      {label="siege-vs-gun",weapon="gun-turret",brood="fed-siege-spitter",x=320,y=96,dx=1,dy=0},
      {label="siege-vs-laser",weapon="laser-turret",brood="fed-siege-spitter",x=320,y=192,dx=1,dy=0,wall=true},
      {label="siege-vs-flame-east",weapon="flamethrower-turret",brood="fed-siege-spitter",x=320,y=288,dx=1,dy=0,wall=true},
      {label="siege-vs-flame-north",weapon="flamethrower-turret",brood="fed-siege-spitter",x=320,y=384,dx=0,dy=-1,wall=true}}
    for _,l in ipairs(storage.lanes) do prepare(l) end
  end
  local elapsed=e.tick-storage.start
  if elapsed==180 then for _,l in ipairs(storage.lanes) do start(l) end end
  if elapsed<=180 or elapsed%15~=0 then return end
  local all=true
  for _,l in ipairs(storage.lanes) do
    if not l.resolved then
      if not l.turret.valid or (not l.units[1].valid and not l.units[2].valid) then l.resolved=elapsed-180
      else all=false end
    end
  end
  if all or elapsed>=3600 then finish(elapsed-180) end
end)
