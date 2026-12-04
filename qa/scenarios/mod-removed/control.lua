-- The mod is removed from a running game (design 5.10.2, item 15). This is the
-- part that runs with the mod: nests in the smoke of boilers form engine
-- groups, which the Director takes over as waves, and a base knows a target.
-- The three variants wait for one state each: a wave inside the wall of a
-- walled target, a wave on its way to a far one, a wave gathering at home. The
-- game is saved in that tick, and removed.lua loads the save without the mod.
local checkpoint=require('enemy-director-qa-phase')
local engagements=require('field.engagements')
local bases=require('field.bases')
local waves=require('campaign.waves')
local ordered=require('field.ordered')

local NAME='mod-removed'
local LIMIT=30000

local state_names={}
for name,value in pairs(defines.group_state) do state_names[value]=name end
local command_names={}
for name,value in pairs(defines.command) do command_names[value]=name end

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end
local function round(v) return math.floor(v*10+0.5)/10 end

local function note(label,value)
  log('MOD-REMOVED '..label..' '..helpers.table_to_json(value))
end

local function build(s,name,p,force)
  return assert(s.create_entity{name=name,position=p,force=force or 'player'},'could not place '..name)
end

-- Fixture ground: generated, cleared of every entity and native enemy, grass only.
local function prepare(o,x1,y1,x2,y2)
  local s=game.surfaces.nauvis
  for x=o.x+x1,o.x+x2+32,32 do
    for y=o.y+y1,o.y+y2+32,32 do s.request_to_generate_chunks({x,y},0) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  local tiles={}
  for x=o.x+x1,o.x+x2-1 do
    for y=o.y+y1,o.y+y2-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_evolution_factor(0.5,s)
  -- Vanilla draws each pollution group's gathering time between these bounds
  -- (default 3,600 to 36,000 ticks); the scene keeps its time short.
  game.map_settings.unit_group.min_group_gathering_time=1200
  game.map_settings.unit_group.max_group_gathering_time=1800
  return s
end

-- A base of six nests and four boilers in one chunk, so that the nests absorb
-- the smoke, and a card for a target east of them. The target of the variant
-- 'inside' stands behind a closed wall with turrets; that of 'way' is far.
local LANES={
  inside={target=192,walled=true},
  way={target=380},
  gathering={target=192}}
local TOWN={{'assembling-machine-1',192,0},{'iron-chest',197,5},{'solar-panel',208,-16},{'small-electric-pole',212,-18},
  {'assembling-machine-1',212,19},{'stone-furnace',218,21},{'iron-chest',236,4},{'solar-panel',240,7}}

local function wall_in(s,o)
  for x=176,264 do
    for _,y in ipairs{-40,40} do build(s,'stone-wall',at(o,x+0.5,y+0.5)) end
  end
  for y=-39,39 do
    for _,x in ipairs{176,264} do build(s,'stone-wall',at(o,x+0.5,y+0.5)) end
  end
end

local function lane(s,row,tick)
  local o={x=4000,y=4000}
  local nests={}
  for i,p in ipairs{{4,6},{12,6},{4,16},{12,16},{4,26},{12,26}} do
    nests[i]=build(s,i%2==0 and 'spitter-spawner' or 'biter-spawner',at(o,p[1],p[2]),'enemy')
    engagements.on_spawned{entity=nests[i],tick=tick}
  end
  local boilers={}
  for i=0,3 do
    local b=at(o,24.5,4+i*7)
    boilers[#boilers+1]=build(s,'boiler',b)
    build(s,'infinity-pipe',at(b,2,0.5)).set_infinity_pipe_filter{name='water',percentage=1,mode='at-least'}
    build(s,'infinity-pipe',at(b,0,-1.5)).set_infinity_pipe_filter{name='steam',percentage=0,mode='exactly'}
  end
  local base=assert(bases.of(storage.fed_combat,nests[1]),'the nest has no base')
  local target=build(s,'assembling-machine-1',at(o,row.target,0))
  base.book.cards={{id=target.unit_number,name=target.name,kind=target.type,
    position={x=target.position.x,y=target.position.y},seen=tick,purpose_rank=1}}
  base.book.defenses={}
  if row.walled then
    for i=2,#TOWN do build(s,TOWN[i][1],at(o,TOWN[i][2],TOWN[i][3])) end
    wall_in(s,o)
    for i,p in ipairs{{180,0},{222,17},{222,23}} do
      local turret=build(s,'gun-turret',at(o,p[1],p[2]))
      turret.insert{name='firearm-magazine',count=50}
      if i==1 then
        base.book.defenses[1]={id=turret.unit_number,name=turret.name,type=turret.type,
          position={x=turret.position.x,y=turret.position.y},reach=18,seen=tick}
      end
    end
  end
  return {boilers=boilers,base=base.id}
end

local function setup(tick,state)
  local row=assert(LANES[state],NAME..': unknown variant '..tostring(state))
  prepare({x=4000,y=4000},-64,-96,row.target+128,96)
  return {start=tick,state=state,lane=lane(game.surfaces.nauvis,row,tick)}
end

-- A lit boiler burns wood the scene puts in.
local function stoke(q)
  for _,b in ipairs(q.lane.boilers) do
    local fuel=b.get_fuel_inventory()
    local missing=50-fuel.get_item_count('wood')
    if missing>0 then fuel.insert{name='wood',count=missing} end
  end
end

local function trace(q,tick)
  local rows={}
  for id,wave in pairs(waves.state().records) do
    local g=wave.group
    local cmd=g.valid and g.command
    rows[#rows+1]={id=id,base=wave.base,phase=wave.phase,inside=wave.inside~=nil,state=g.valid and state_names[g.state] or 'invalid',
      command=cmd and command_names[cmd.type],members=g.valid and #g.members or 0,
      x=g.valid and round(g.position.x-4000),y=g.valid and round(g.position.y-4000),script=g.valid and g.is_script_driven,
      support=wave.chain and wave.chain.group and wave.chain.group.valid or nil}
  end
  local gathering=0
  for _,u in ipairs(game.surfaces.nauvis.find_entities_filtered{force='enemy',type='unit'}) do
    local g=u.commandable.parent_group
    if g and g.state==defines.group_state.gathering then gathering=gathering+1 end
  end
  note('trace',{tick=tick-q.start,waves=rows,gathering_units=gathering})
end

-- The id of a wave in the state: inside the wall, walking to its staging point,
-- or waiting at home for the next group.
local function wave_in(state)
  for _,id in ipairs(ordered.keys(waves.state().records)) do
    local wave=waves.state().records[id]
    local g=wave.group
    if g.valid then
      if state=='inside' and wave.inside and wave.phase=='dispatched' then return id end
      if state=='way' and wave.phase=='staging' and g.state==defines.group_state.moving then return id end
      if state=='gathering' and wave.phase=='gathering' then return id end
    end
  end
end

script.on_nth_tick(15,function(event)
  local name=script.test_arg or checkpoint
  if not name or event.tick<60 then return end
  local tick=event.tick
  local q=storage.qa_mod_removed
  if not q then
    if game.is_multiplayer() then game.speed=32 end
    q=setup(tick,name)
    storage.qa_mod_removed=q
    return
  end
  if q.done then return end
  if tick%600==0 then
    stoke(q)
    trace(q,tick)
  end
  local id=wave_in(q.state)
  if id then
    q.done=true
    note('saved',{state=q.state,wave=id,tick=tick-q.start})
    trace(q,tick)
    if checkpoint then game.server_save('qa-'..checkpoint)
    else
      log('ENEMY-DIRECTOR-PASS '..NAME)
      script.finish_test(true)
    end
  elseif tick-q.start>LIMIT then
    error(NAME..': no wave was '..q.state..' within '..LIMIT..' ticks')
  end
end)
