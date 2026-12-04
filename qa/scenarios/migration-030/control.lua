-- A save written by the 0.20 package goes on under 0.30 (design 5.10.2, item
-- 14). Phase old runs on the 0.20 game package: a trail scout and a raid of one
-- base and a colony job of another are under way, and units of every name 0.30
-- renames are stocked at the nests. It saves. Phase new loads that save with this
-- package and checks what the migration did, then plays 10,000 ticks: the raid
-- is gone and its members idle, the scout and the colony job end as they would
-- have, the old units live under their new names, and the first native group of
-- the migrated base becomes a wave.
local checkpoint=require('enemy-director-qa-phase')
local engagements=require('field.engagements')
local bridge=require('inference.map_session')
local units=require('campaign.brood_units')
local ordered=require('field.ordered')
local bases=require('field.bases')
-- The 0.20 game package has no wave layer.
local function optional(name)
  local ok,module=pcall(require,name)
  return ok and module or nil
end
local waves=optional('campaign.waves')

local NAME='migration-030'
local RUN=10000

-- mod/migrations/0.30.0.json, as this scene expects it. fed-siege-ii-spitter
-- (fed-artillery-spitter-4) exists in 0.20 only beside a combat mod, so no unit is stocked.
local RENAMED={
  ['fed-scout-biter']='fed-scout-biter-1',
  ['fed-runner-biter']='fed-runner-biter-3',
  ['fed-armored-biter']='fed-tank-biter-3',
  ['fed-siege-spitter']='fed-artillery-spitter-3',
  ['fed-reserve-spitter']='medium-spitter'}

local function variant() return script.test_arg or checkpoint end
local function at(o,x,y) return {x=o.x+x,y=o.y+y} end

local function check(condition,message,detail)
  if not condition then
    error(NAME..' '..tostring(variant())..': '..message..(detail and (' '..serpent.line(detail)) or ''),2)
  end
end

local function note(label,value)
  log('MIGRATION-030 '..variant()..' '..label..' '..helpers.table_to_json(value))
end

local function pass(evidence)
  storage.qa_migration.done=true
  note('evidence',evidence)
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

local function build(s,name,p,force)
  return assert(s.create_entity{name=name,position=p,force=force or 'player',raise_built=force=='enemy'},
    'could not place '..name)
end

-- Fixture ground: generated, cleared of every entity and native enemy, grass only.
local function prepare(o,x1,y1,x2,y2)
  local s=game.surfaces.nauvis
  for x=o.x+x1,o.x+x2+64,64 do
    for y=o.y+y1,o.y+y2+64,64 do s.request_to_generate_chunks({x,y},1) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  local tiles={}
  for x=o.x+x1,o.x+x2-1 do
    for y=o.y+y1,o.y+y2-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  return s
end

-- The unit-number ledger of what the old phase stocked, kept for the new phase.
local function remember(q,unit,name)
  q.stocked[#q.stocked+1]={number=unit.unit_number,old=name,unit=unit}
end

-- A unit stocked as the 0.20 brood keeps it: homed at the nest and waiting there.
local function stock(q,nest,name,dx,dy)
  local b=storage.fed_brood
  check(b and b.stock,'brood state missing before stocking')
  local p=nest.surface.find_non_colliding_position(name,at(nest.position,dx,dy),6,1)
  local u=assert(nest.surface.create_entity{name=name,position=p,force=nest.force},'could not place '..name)
  b.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest}
  b.stock_size=b.stock_size+1
  b.local_count[nest.unit_number]=(b.local_count[nest.unit_number] or 0)+1
  units.wait_at_nest(u)
  remember(q,u,name)
  return u
end

local function defenders(nest)
  local count=0
  for _,u in ipairs(nest.surface.find_entities_filtered{position=nest.position,radius=20,force=nest.force,type='unit'}) do
    if u.commandable and u.commandable.spawner==nest then count=count+1 end
  end
  return count
end

-- A chunk at least at its reading: a polluter's plume.
local function plume(s,cells)
  for _,cell in ipairs(cells) do
    local p={x=cell.x*32+16,y=cell.y*32+16}
    local now=s.get_pollution(p)
    if now<cell.value then s.pollute(p,cell.value-now) end
  end
end

local function chunk_of(p) return {x=math.floor(p.x/32),y=math.floor(p.y/32)} end

-- The model's menu is answered through the bridge, as the host does.
local function connect()
  local link=storage.fed_link
  link.roles={operation='ready',tactic='ready'}
  link.world,link.session='qa','migration-030'
  link.pending=link.pending or {}
end

local function keep_link(tick)
  local link=storage.fed_link
  if not link.roles or link.session~='migration-030' then connect() end
  link.last_packet=tick
end

local function menu()
  local p=storage.fed_link.pending['operation:front']
  if p and not p.choice and p.expires>=game.tick then return p end
end

local function answer(p,option)
  local link=storage.fed_link
  local console=bridge.console_input()
  local index
  if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
  bridge.receive({tick=game.tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
    v=1,kind='choice',world=link.world,session=link.session,role='operation',group='front',request=p.request,
    generation=p.generation,option=option}},console)
  check(p.choice==option,'the bridge rejected the menu reply',option)
end

-- Answers the menu with the first option matching the pattern; a menu without
-- one is withdrawn, so the planner drafts again.
local function pick(pattern)
  local p=menu()
  if not p then return end
  local ids={}
  for id in pairs(p.options) do if id:match(pattern) then ids[#ids+1]=id end end
  table.sort(ids)
  if ids[1] then
    answer(p,ids[1])
    return ids[1],p
  end
  bridge.cancel('operation','front')
end

-- old -----------------------------------------------------------------------

local old={}

-- Two bases. The first has two stocked scouts and a goal 24 tiles away that a
-- plume leads to. The second stands in smoke until the engine counts it stressed,
-- which offers its colony jobs.
function old.setup(tick)
  local o1,o2={x=816,y=-784},{x=-784,y=816}
  local s=prepare(o1,-64,-64,64,64)
  prepare(o2,-64,-64,64,64)
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  -- Fixture defenders stay at home: plumes never buy native attacks.
  game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1000
  -- One registry for the fixture: only nests built below are Director nests.
  storage.fed_combat=nil
  local q={stocked={},stage='setup',o1=o1,o2=o2}
  q.nest1=build(s,'biter-spawner',o1,'enemy')
  q.nest2=build(s,'biter-spawner',o2,'enemy')
  q.goal=build(s,'solar-panel',at(o1,24,0))
  for _,name in ipairs{'fed-scout-biter','fed-scout-biter'} do stock(q,q.nest1,name,-15,-4) end
  local d=storage.fed_director
  d.grace_until,d.next_wave=0,0
  d.credits,d.recon_credits=12,3
  -- The first base's plume: its chunk and the next one east.
  local c=chunk_of(o1)
  q.cells={{x=c.x,y=c.y,value=20},{x=c.x+1,y=c.y,value=40},{x=c.x+2,y=c.y,value=40}}
  c=chunk_of(o2)
  q.smoke={{x=c.x,y=c.y,value=30}}
  return q
end

-- The raid, the trail scout and the colony job are all in the books at once.
function old.update(q,tick)
  local d=storage.fed_director
  local s=engagements.state()
  local colonies=storage.fed_colonies
  local ground=game.surfaces.nauvis
  plume(ground,q.cells)
  plume(ground,q.smoke)
  if q.stage=='setup' then
    -- The engine spawns each nest's own defenders before the scene starts.
    if defenders(q.nest1)>=5 and defenders(q.nest2)>=3 then q.stage='trail' end
  elseif q.stage=='trail' then
    local id=pick('^trail:'..q.nest1.unit_number..':')
    if id then q.trail,q.stage=id,'trail-out' end
  elseif q.stage=='trail-out' then
    for mid,op in pairs(s.missions or {}) do
      if op.spec.id==q.trail then q.mid,q.stage=mid,'raid' end
    end
  elseif q.stage=='raid' then
    check(s.missions[q.mid],'the scout trip ended before the raid was offered')
    local id=pick('^raid:'..q.nest1.unit_number..':'..q.goal.unit_number..'$')
    if id then q.raid,q.stage,q.chosen=id,'raid-out',tick end
  elseif q.stage=='raid-out' then
    for id,op in pairs(s.operations) do
      if op.objective==q.goal then q.raid_id,q.stage=id,'colony' end
    end
    check(q.stage=='colony' or tick-q.chosen<300,'the chosen raid did not launch')
  elseif q.stage=='colony' then
    check(s.operations[q.raid_id] and s.missions[q.mid],'the raid or the scout ended before the colony job')
    local id=pick('^colony:'..q.nest2.unit_number..':')
    if id then q.colony,q.stage=id,'colony-out' end
  elseif q.stage=='colony-out' then
    for id,m in pairs(colonies and colonies.missions or {}) do
      if m.spec.id==q.colony then q.cid=id end
    end
    if q.cid then
      check(s.operations[q.raid_id] and s.missions[q.mid],'the raid or the scout ended as the colony job left')
      local trip=s.missions[q.mid]
      storage.qa_old_state={mission=q.mid,raid=q.raid_id,colony=q.cid,site=colonies.missions[q.cid].origin,
        scout_kind=trip.spec.kind,booked=table_size(d.booked),recon_booked=table_size(d.recon_booked),tick=tick,
        raid_members=#s.operations[q.raid_id].group.members,colony_members=#colonies.missions[q.cid].group.members}
      storage.qa_old_state.raid_units={}
      for _,u in ipairs(s.operations[q.raid_id].group.members) do
        storage.qa_old_state.raid_units[#storage.qa_old_state.raid_units+1]=u.unit_number
      end
      q.stage='saved'
      -- The old brood spends the units it holds at the start of the trips; the
      -- others are stocked now, so that the save holds them.
      local i=0
      for _,name in ipairs(ordered.keys(RENAMED)) do
        if name~='fed-scout-biter' then
          i=i+1
          stock(q,i%2==0 and q.nest1 or q.nest2,name,-12+2*i,6)
        end
      end
      local numbers={}
      for _,row in ipairs(q.stocked) do numbers[#numbers+1]={number=row.number,old=row.old} end
      storage.qa_old_units=numbers
      q.nest1,q.nest2,q.goal,q.stocked,q.cells,q.smoke=nil,nil,nil,nil,nil,nil
      if checkpoint=='old' then game.server_save('qa-old')
      else pass(storage.qa_old_state) end
    end
  end
end

-- new -----------------------------------------------------------------------

local new={}
local NEST2={x=-784,y=816}

function new.setup(tick)
  local saved=storage.qa_old_state
  check(saved and storage.qa_old_units,'the checkpoint holds no 0.20 fixture')
  local s=engagements.state()
  local d=storage.fed_director
  local alive={}
  for _,u in ipairs(game.surfaces.nauvis.find_entities_filtered{force='enemy',type='unit'}) do alive[u.unit_number]=u end
  check(not s.operations[saved.raid],'the 0.20 raid was not retired')
  check(not d.booked[saved.raid],'the retired raid is still booked',d.booked)
  for _,number in ipairs(saved.raid_units) do
    local unit=alive[number]
    check(unit,'a member of the retired raid is gone')
    check(not unit.commandable.parent_group,'a member of the retired raid is still in a group')
  end
  local trip=s.missions and s.missions[saved.mission]
  check(trip and trip.deadline,'the scout trip was not migrated',trip)
  check(storage.fed_colonies and storage.fed_colonies.missions[saved.colony],'the colony job was lost')
  for _,row in ipairs(storage.qa_old_units) do
    local unit=alive[row.number]
    check(unit,'the unit '..row.old..' is gone')
    check(unit.name==RENAMED[row.old],'the unit '..row.old..' lives as '..unit.name..', not '..RENAMED[row.old])
    local record=storage.fed_brood.stock[row.number]
    check(record and record.unit==unit,'the brood stock lost the unit '..row.old)
  end
  -- The migrated base grows: five nests beside its old nest, in smoke the engine
  -- gathers its first native group from.
  local ground=game.surfaces.nauvis
  game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1
  game.map_settings.unit_group.min_group_gathering_time=1200
  game.map_settings.unit_group.max_group_gathering_time=1800
  local nest=assert(ground.find_entity('biter-spawner',NEST2),'the old nest is gone')
  for _,p in ipairs{{-14,10},{14,10},{0,12},{-14,-6},{14,-6}} do build(ground,'biter-spawner',at(nest.position,p[1],p[2]),'enemy') end
  -- The engine sends a pollution group at what pollutes: four boilers burn wood,
  -- and the nests take a further 100 of smoke a second, so that it gathers soon.
  local boilers={}
  for i=0,3 do
    local b=at(nest.position,-12+i*4,-12)
    boilers[#boilers+1]=build(ground,'boiler',b)
    build(ground,'infinity-pipe',at(b,2,0.5)).set_infinity_pipe_filter{name='water',percentage=1,mode='at-least'}
    build(ground,'infinity-pipe',at(b,0,-1.5)).set_infinity_pipe_filter{name='steam',percentage=0,mode='exactly'}
  end
  local base=assert(bases.of(s,nest),'the old nest has no base')
  return {saved=saved,stage='run',nest=nest,boilers=boilers,base=base.id}
end

function new.update(q,tick)
  local s=engagements.state()
  local saved=q.saved
  if not q.done_scout and not s.missions[saved.mission] then
    q.done_scout=tick-q.start
    check(not storage.fed_director.recon_booked[saved.mission] and not storage.fed_director.booked[saved.mission],
      'the finished scout trip left a booking',{storage.fed_director.booked,storage.fed_director.recon_booked})
  end
  if not q.done_colony and not storage.fed_colonies.missions[saved.colony] then
    q.done_colony=tick-q.start
    check(not storage.fed_colonies.sites[saved.site].mission,'the finished colony job left the site busy')
  end
  if not q.wave then
    for _,id in ipairs(ordered.keys(waves.state().records)) do
      local wave=waves.state().records[id]
      q.wave={id=id,base=wave.base,tick=tick-q.start,script=wave.group.is_script_driven}
      check(wave.base==q.base,'the first native group became a wave of base '..tostring(wave.base)..', not of the migrated base '..q.base)
      check(not wave.group.is_script_driven,'the wave is not a vanilla group')
    end
  end
  -- The group's first attack may reach the boilers, so they are stoked last.
  for _,b in ipairs(q.boilers) do
    if b.valid then
      local fuel=b.get_fuel_inventory()
      if fuel.get_item_count('wood')<30 then fuel.insert{name='wood',count=50} end
    end
  end
  if tick%60==0 then q.nest.surface.pollute(q.nest.position,100) end
  if tick-q.start>=RUN then
    check(q.done_scout,'the migrated scout trip did not end in '..RUN..' ticks')
    check(q.done_colony,'the migrated colony job did not end in '..RUN..' ticks')
    check(q.wave,'no native group became a wave in '..RUN..' ticks')
    pass{scout_ended=q.done_scout,colony_ended=q.done_colony,wave=q.wave,ticks=tick-q.start}
  end
end

local variants={old=old,new=new}

script.on_nth_tick(1,function(event)
  local name=variant()
  if not name or event.tick<600 then return end
  local row=variants[name]
  check(row,'unknown variant')
  local tick=event.tick
  if name=='old' then keep_link(tick) end
  local q=storage.qa_migration
  if q and q.variant~=name then q=nil end
  if not q then
    q=row.setup(tick)
    q.variant,q.start=name,tick
    storage.qa_migration=q
    note('setup',{tick=tick})
    return
  end
  if q.stage=='saved' or q.done then return end
  row.update(q,tick)
  check(tick-q.start<30000,'timed out in stage '..tostring(q.stage))
end)
