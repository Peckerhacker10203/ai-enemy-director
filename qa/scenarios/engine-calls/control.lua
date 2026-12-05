-- The engine calls of the wave layer that only stubs had answered (the lists
-- of the wave-2 gates), each made with real entities and read by the mod's own
-- modules where they expose it.
--
--   reads   lookups and prototype reads that need no time to pass
--   priors  the damage of each turret's prior against the damage it deals
--   groups  a vanilla attack group and its units: orders, members, spawner
--   fight   a commanded wave with its support group against walls and turrets
--   repair  waves that stop attacking a turret repaired as fast as they hit it, and go on
--   walled  a wave whose turret stands behind walls that take it long to tear down
--   holds   a wave that holds in sight of a turret for another one that never comes
--   moves   a holding wave that a new turret reaches
--   lake    a trail march with a lake between the wave and the end of its leg
--   island  the same with water all around, and a turret on the other shore
--   turrets  a wave that kills its target's turrets one by one, each a breach
--   wall    the same with a wall around them
--   islet   a target on an island, and the base's next wave
--   fort    the same with a turret on the island
--   alone   the clutches of a base to which no engine group comes, and an open hole
--   razed   a small wave at an outpost without a defense, and the guarded group beyond it
--   inside  a wave that breaks a wall line, and the buildings behind it
--   trap    a gap with hidden guns that kills two waves, and the waves after them
--   far     a trap near the nest and the target far behind it
--   hole    a wall a wave opens, the next wave, and the one after it is closed
--   behind  waves that stage behind a hole they walked through, one of them merged there
--   held    a wave at a building that takes no harm, and the next wave
--   joined  a Director clutch that joins its base's next wave, over the unit limit
--   returned  a called clutch that loses its wave and waits at its nest again
--   ends    waves whose groups a script takes away, once and twice, and one that dies
--
-- Every variant logs its measured values as ENGINE-CALLS <variant> <json> and
-- passes only when every expectation held.
local NAME='engine-calls'
local engagements=require('field.engagements')
local bases=require('field.bases')
local seen_turret=require('field.seen_turret')
local contacts=require('field.contact_map')
local breach=require('field.breach')
local weapons=require('compat.weapons')
local units=require('campaign.brood_units')
local order=require('campaign.target_order')
local orders=require('campaign.wave_orders')
local notes=require('campaign.wave_notes')
local losses=require('campaign.death_memory')
local traps=require('field.traps')
local intel=require('field.intelligence')
local adoption=require('campaign.wave_adoption')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local waves=require('campaign.waves')
local brood=require('campaign.brood')
local work=require('campaign.work_phases')

local function names_of(values)
  local names={}
  for name,value in pairs(values) do names[value]=name end
  return names
end
local state_names,result_names=names_of(defines.group_state),names_of(defines.behavior_result)

local function at(o,x,y) return {x=o.x+x,y=o.y+y} end
local function round(v) return math.floor(v*1000+0.5)/1000 end

local function expect(q,condition,message)
  if not condition then q.failures[#q.failures+1]=message end
  return condition
end

local variants={}

local function finish(q)
  q.done=true
  local restore=variants[q.variant].restore
  if restore then restore() end
  q.m.failures=q.failures
  log('ENGINE-CALLS '..q.variant..' '..helpers.table_to_json(q.m))
  if #q.failures>0 then error(NAME..' '..q.variant..': '..table.concat(q.failures,'; ')) end
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

-- Fixture ground: generated, cleared of every entity and native enemy, grass only.
local function prepare(o,x1,y1,x2,y2)
  local s=game.surfaces.nauvis
  for x=o.x+x1,o.x+x2+32,32 do
    for y=o.y+y1,o.y+y2+32,32 do s.request_to_generate_chunks({x,y},1) end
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
  return s
end

local function build(s,name,p,force,quality)
  return (assert(s.create_entity{name=name,position=p,force=force or 'player',quality=quality},'could not place '..name))
end

local function place_of(e) return {name=e.name,position={x=e.position.x,y=e.position.y},surface=e.surface.name} end

-- A new enemy group of the named units around the point.
local function group_at(s,p,list)
  local group=s.create_unit_group{position=p,force='enemy'}
  for _,name in ipairs(list) do
    local spot=assert(s.find_non_colliding_position(name,p,16,0.5),'no room for '..name)
    group.add_member(build(s,name,spot,'enemy'))
  end
  return group
end

-- A wave of one unit the wave layer does not command.
local function lone_wave(s,p)
  local group=group_at(s,p,{'small-biter'})
  return {id=-1,group=group,members={[group.members[1].unit_number]=true},steps={}}
end

-- reads ---------------------------------------------------------------------

local reads={limit=600}
variants.reads=reads
local OWN={'laser-turret','flamethrower-turret','tesla-turret','qa-own-turret'}

-- Gate 1, 1: a seen turret is found by name and place, at any quality, and an
-- upgrade in place is another turret.
local function turrets_by_place(q)
  local s,o,m=q.s,q.o,q.m
  local normal=build(s,'gun-turret',at(o,0,0))
  local fine=build(s,'gun-turret',at(o,4,0),nil,'legendary')
  build(s,'gun-turret',at(o,2,0))
  for label,e in pairs{normal=normal,legendary=fine} do
    expect(q,e.quality.name==label,'a turret has quality '..e.quality.name..', not '..label)
    expect(q,seen_turret.find(e.unit_number,place_of(e))==e,'a '..label..' turret is not found at its place')
  end
  local place,old=place_of(normal),normal.unit_number
  local better=s.create_entity{name='gun-turret',position=normal.position,force='player',fast_replace=true,quality='rare',
    spill=false}
  m.upgrade={new_number=better and better.unit_number~=old,old_valid=normal.valid}
  expect(q,better and better.unit_number~=old,'a fast upgrade kept the unit number')
  expect(q,seen_turret.find(old,place)==nil,'the upgraded turret is still found under its old number')
  expect(q,better and seen_turret.find(better.unit_number,place)==better,'the turret built in place is not found')
  q.dying=fine
  -- Gate 2, 3: maximum health by quality.
  local proto=prototypes.entity['gun-turret']
  m.max_health={normal=proto.get_max_health(),legendary=proto.get_max_health(prototypes.quality.legendary)}
  expect(q,proto.get_max_health(nil)==m.max_health.normal,'no quality is not the normal quality')
  expect(q,fine.health==m.max_health.legendary,'a legendary turret has '..fine.health..' health, not '..m.max_health.legendary)
  expect(q,m.max_health.legendary>m.max_health.normal,'the quality does not change the maximum health')
end

-- Gate 1, 6, 7 and 8: the priors, the bonuses a force holds, and an estimate
-- for every turret and every prototype read it makes for a member.
local function prototype_reads(q)
  local s,o,m=q.s,q.o,q.m
  local table_rows=prototypes.mod_data['fed-turret-priors'].data.turrets
  local player=game.forces.player
  m.priors={}
  for name,row in pairs(table_rows) do
    local raw=0
    for _,hit in ipairs(row.hits) do raw=raw+hit.amount end
    m.priors[name]={dps=round(raw*60/row.cooldown),category=row.category,uncertain=row.uncertain}
    expect(q,(not row.category or player.get_ammo_damage_modifier(row.category)==0)
      and player.get_turret_attack_modifier(name)==0,'the force holds a modifier for '..name)
  end
  for _,name in ipairs(OWN) do
    expect(q,table_rows[name] and not table_rows[name].uncertain,'the prior of '..name..' is missing or uncertain')
  end
  local wave=lone_wave(s,at(o,-40,-40))
  local function estimates()
    local found={}
    for name,p in pairs(prototypes.get_entity_filtered{{filter='turret'}}) do
      if not name:find('worm') then
        local t={id=1,name=name,type=p.type,position=at(o,-35,-40),reach=30,quality='normal',seen=game.tick}
        wave.notes={cards={},defenses={t},breaches={},deaths={},repair={}}
        local e=order.estimate(engagements.state(),wave,{path={at(o,-40,-40),at(o,-40,-40),at(o,-30,-40)}},{t},game.tick)
        found[name]={known=e.prior_known,dps=e.killable and round(e.damage_taken/e.time_under_fire*60),ttk=e.ttk[t.id],
          killable=e.killable}
      end
    end
    return found
  end
  m.estimates=estimates()
  expect(q,m.estimates['gun-turret'].known,'the estimate does not know the prior of gun-turret')
  for _,name in ipairs(OWN) do
    expect(q,m.estimates[name] and m.estimates[name].known,'the estimate does not know the prior of '..name)
  end
  player.set_turret_attack_modifier('qa-own-turret',0.5)
  player.set_ammo_damage_modifier('laser',0.5)
  local better=estimates()
  m.with_bonus={own=better['qa-own-turret'].dps,laser=better['laser-turret'].dps}
  expect(q,math.abs(m.with_bonus.own/m.estimates['qa-own-turret'].dps-2.25)<0.01
    and math.abs(m.with_bonus.laser/m.estimates['laser-turret'].dps-1.5)<0.01,'the damage bonuses of the force do not count')
  player.set_turret_attack_modifier('qa-own-turret',0)
  player.set_ammo_damage_modifier('laser',0)
  for _,u in ipairs(wave.group.members) do u.destroy() end
  m.units_read=0
  for name in pairs(prototypes.mod_data['fed-roles'].data.units) do
    local p=prototypes.entity[name]
    local a=p.attack_parameters
    expect(q,type(a.range)=='number' and type(a.cooldown)=='number' and type(p.speed)=='number','no attack parameters of '..name)
    expect(q,units.role(name)~='ranged' or type(a.damage_modifier)=='number','no damage modifier of '..name)
    for _,r in pairs(p.resistances or {}) do
      expect(q,type(r.decrease)=='number' and type(r.percent)=='number','no resistances of '..name)
    end
    m.units_read=m.units_read+1
  end
end

-- A fractional slot size reaches the unit on both engines.
local function slot_sizes(q)
  q.m.size_in_group={}
  for _,name in ipairs{'small-biter','behemoth-biter','fed-swarm-biter-1','fed-tank-biter-1','fed-tank-biter-4'} do
    local p=assert(q.s.find_non_colliding_position(name,at(q.o,-40,40),16,0.5))
    local u=build(q.s,name,p,'enemy')
    local size,slots=u.ai_settings.size_in_group,waves.slots(u)
    q.m.size_in_group[name]={unit=size,catalog=slots}
    expect(q,size==slots,name..' fills '..tostring(size)..' slots, the catalog says '..slots)
    u.destroy()
  end
end

-- Gate 2, 1, 4, 6 and 7: water, the spot of a card, friends and cease fires.
local function ground_reads(q)
  local s,o,m=q.s,q.o,q.m
  local scout=build(s,'small-biter',at(o,20,-20),'enemy')
  local function water_near()
    return s.count_tiles_filtered{position=scout.position,radius=units.sight(scout),collision_mask='water_tile',limit=1}
  end
  m.water={dry=water_near()}
  local pond={}
  for x=30,32 do for y=-20,-18 do pond[#pond+1]={name='water',position=at(o,x,y)} end end
  s.set_tiles(pond)
  m.water.wet=water_near()
  expect(q,m.water.dry==0 and m.water.wet==1,'the water counts are '..m.water.dry..' and '..m.water.wet)
  expect(q,s.is_chunk_generated{x=math.floor((o.x+31)/32),y=math.floor((o.y-19)/32)},'the chunk of the pond is not generated')
  expect(q,s.get_tile(o.x+31,o.y-19).collides_with('water_tile') and not s.get_tile(o.x+20,o.y-20).collides_with('water_tile'),
    'a water tile does not collide with water_tile')
  expect(q,s.entity_prototype_collides('small-biter',at(o,31.5,-18.5),false),'a unit can stand in the pond')

  local panel=build(s,'solar-panel',at(o,16,-24))
  local card={id=panel.unit_number,position={x=panel.position.x,y=panel.position.y}}
  expect(q,contacts.vanished(scout,card)==false,'a standing building counts as vanished')
  panel.destroy()
  expect(q,contacts.vanished(scout,card)==true,'a removed building does not count as vanished')
  local near=s.find_entities_filtered{position=at(o,2,0),radius=3,type=weapons.turrets}
  expect(q,#near==3,'a search by the turret types finds '..#near..' of 3 turrets')

  local gun,enemy=near[1],game.forces.enemy
  expect(q,contacts.player_defense(gun),'a player turret is no player defense')
  enemy.set_cease_fire('player',true)
  expect(q,not contacts.player_defense(gun),'a turret under a cease fire is a player defense')
  enemy.set_cease_fire('player',false)
  enemy.set_friend('player',true)
  expect(q,not contacts.player_defense(gun),"a friend's turret is a player defense")
  enemy.set_friend('player',false)
  expect(q,contacts.player_defense(gun),'a player turret is no player defense any more')
  -- Script cannot kill a turret that has a target in range.
  scout.destroy()
end

function reads.setup(q)
  q.o={x=2000,y=2000}
  q.s=prepare(q.o,-64,-64,64,64)
  turrets_by_place(q)
  prototype_reads(q)
  slot_sizes(q)
  ground_reads(q)
  -- Gate 2, 2: the profiler. Its time only reaches the log.
  work.profile(true)
  work.run(function() q.m.profiled=true end,{tick=game.tick})
  work.profile(false)
  expect(q,q.m.profiled,'the profiled slot did not run')
end

-- The turret's own death: what a search at its place returns in the event.
function reads.died(q,event)
  local e=event.entity
  if e~=q.dying then return end
  q.place,q.number=place_of(e),e.unit_number
  q.m.death={found_in_event=seen_turret.find(q.number,q.place)~=nil}
  for _,x in ipairs(e.surface.find_entities_filtered{position=e.position,radius=1,type=weapons.turrets}) do
    if x==e then q.m.death.search_returns_it=true end
  end
end

function reads.update(q,tick)
  if tick==q.start+5 then
    q.dying.die('enemy')
    expect(q,not q.dying.valid,'the turret did not die')
  elseif tick==q.start+6 then
    expect(q,q.place,'on_entity_died did not report the turret')
    expect(q,q.place and seen_turret.find(q.number,q.place)==nil,'a dead turret is still found')
    finish(q)
  end
end

-- priors --------------------------------------------------------------------

local priors={limit=3000}
variants.priors=priors
local WINDOW=600
local TURRETS={'gun-turret','laser-turret','flamethrower-turret','tesla-turret'}
local MEMBERS={'small-biter','big-biter','fed-tank-biter-1','small-spitter','big-spitter','fed-artillery-spitter-1'}
-- The damage research of the player's force, which the priors count.
local RESEARCH={bullet=0.5,laser=0.4,flamethrower=0.3,tesla=0.2}
local GUN_RESEARCH=0.25

-- The damage per second of the turret alone on a walk inside its reach, as the
-- wave's estimate takes it from its own sighting.
local function estimated(s,turret,tick)
  local p=at(turret.position,0,14)
  local wave=lone_wave(s,p)
  notes.observe(engagements.state(),wave,tick)
  local seen=wave.notes.defenses
  assert(#seen==1 and seen[1].id==turret.unit_number,'the wave does not see '..turret.name)
  local e=order.estimate(engagements.state(),wave,{path={p,p,at(p,0,-6)}},{},tick)
  for _,u in ipairs(wave.group.members) do u.destroy() end
  return {dps=e.damage_taken/e.time_under_fire*60,known=e.prior_known,reach=seen[1].reach}
end

-- The damage per second one member deals to the turret, as the wave's time to
-- kill takes it.
local function estimated_member(wave,turret,tick)
  local t={id=turret.unit_number,name=turret.name,type=turret.type,position=place_of(turret).position,reach=18,quality='normal',
    seen=tick}
  wave.notes={cards={},defenses={t},breaches={},deaths={},repair={}}
  local p=at(turret.position,0,40)
  local e=order.estimate(engagements.state(),wave,{path={p,p,at(p,0,1)}},{t},tick)
  return turret.health*60/e.ttk[t.id]
end

function priors.setup(q)
  local o={x=2000,y=2000}
  local s=prepare(o,-32,-32,608,160)
  q.s,q.rows,q.members=s,{},{}
  for category,bonus in pairs(RESEARCH) do game.forces.player.set_ammo_damage_modifier(category,bonus) end
  game.forces.player.set_turret_attack_modifier('gun-turret',GUN_RESEARCH)
  for i,name in ipairs(MEMBERS) do
    local turret=build(s,'gun-turret',at(o,(i-1)*96,128))
    local group=group_at(s,at(turret.position,0,18),{name})
    local unit=group.members[1]
    local wave={id=-1,group=group,members={[unit.unit_number]=true},steps={}}
    q.members[turret.unit_number]={name=name,turret=turret,unit=unit,total=0,n=0,prior=estimated_member(wave,turret,game.tick)}
    group.set_command{type=defines.command.attack,target=turret,distraction=defines.distraction.none}
  end
  for i,name in ipairs(TURRETS) do
    local p=at(o,(i-1)*128,0)
    local turret=build(s,name,p)
    local row={name=name,turret=turret,by={},total=0,original=0}
    row.prior=estimated(s,turret,game.tick)
    if turret.type=='electric-turret' then
      build(s,'substation',at(p,5,0))
      local source=build(s,'electric-energy-interface',at(p,5,3))
      source.electric_buffer_size,source.power_production,source.energy=1e12,1e10,1e12
    end
    row.dummy=build(s,'qa-dummy',at(p,0,-14),'enemy')
    -- A stop without distraction keeps it where it stands.
    row.dummy.commandable.set_command{type=defines.command.stop,ticks_to_wait=priors.limit,distraction=defines.distraction.none}
    q.rows[row.dummy.unit_number]=row
  end
end

local function member_hit(q,event)
  local row=q.members[event.entity.unit_number]
  if not row then return end
  row.first=row.first or event.tick
  if event.tick-row.first<WINDOW then row.total,row.n=row.total+event.final_damage_amount,row.n+1 end
end

function priors.damaged(q,event)
  member_hit(q,event)
  local row=q.rows[event.entity.unit_number]
  if not row then return end
  row.first=row.first or event.tick
  if event.tick-row.first>=WINDOW then return end
  local key=round(event.final_damage_amount)..' '..event.damage_type.name..' by '
    ..(event.cause and event.cause.valid and event.cause.name or 'none')
  local by=row.by[key] or {n=0,damage=0}
  row.by[key]=by
  by.n,by.damage=by.n+1,by.damage+event.final_damage_amount
  row.total,row.original=row.total+event.final_damage_amount,row.original+event.original_damage_amount
end

function priors.update(q,tick)
  local finished=true
  for _,row in pairs(q.rows) do
    local t=row.turret
    if t.name=='gun-turret' then t.insert{name='firearm-magazine',count=10}
    elseif t.type=='fluid-turret' then t.insert_fluid{name='crude-oil',amount=100} end
    finished=finished and row.first~=nil and tick-row.first>WINDOW
  end
  for _,row in pairs(q.members) do
    row.turret.health=row.turret.max_health
    finished=finished and row.first~=nil and tick-row.first>WINDOW
  end
  if not finished and tick-q.start<priors.limit-1 then return end
  for _,row in pairs(q.members) do
    local dps=row.total*60/WINDOW
    q.m[row.name]={measured=round(dps),prior=round(row.prior),n=row.n}
    expect(q,math.abs(row.prior-dps)<=0.25*dps,
      row.name..' deals '..round(dps)..' damage per second to a turret, the time to kill says '..round(row.prior))
  end
  for _,row in pairs(q.rows) do
    local dps=row.total*60/WINDOW
    q.m[row.name]={measured=round(dps),original=round(row.original*60/WINDOW),prior=round(row.prior.dps),known=row.prior.known,
      reach=row.prior.reach,by=row.by}
    expect(q,row.prior.known,'the prior of '..row.name..' is unknown')
    expect(q,math.abs(row.prior.dps-dps)<=0.25*dps,
      row.name..' deals '..round(dps)..' damage per second, its prior says '..round(row.prior.dps))
  end
  finish(q)
end

-- groups --------------------------------------------------------------------

-- The engine gathers an attack group from a spawner cluster in the smoke of
-- boilers (without a polluter the groups never start). The
-- group is ordered to attack a turret, loses a unit and takes it back, is
-- split, and joined again.
local groups={limit=12000}
variants.groups=groups

function groups.setup(q)
  local o={x=4000,y=4000}
  local s=prepare(o,-96,-64,96,96)
  q.o,q.s,q.stage=o,s,'gather'
  game.map_settings.unit_group.min_group_gathering_time=1200
  game.map_settings.unit_group.max_group_gathering_time=1800
  game.forces.enemy.set_evolution_factor(0.3,s)
  q.spawners={}
  for i,p in ipairs{{4,6},{14,6},{4,16},{14,16},{4,26},{14,26}} do
    q.spawners[i]=build(s,i%2==0 and 'spitter-spawner' or 'biter-spawner',at(o,p[1],p[2]),'enemy')
  end
  q.turret=build(s,'gun-turret',at(o,-64,16))
  -- Each boiler draws water from one infinity pipe and dumps its steam into another.
  q.boilers={}
  for i=0,3 do
    local b=at(o,24.5,4+i*7)
    q.boilers[i+1]=build(s,'boiler',b)
    build(s,'infinity-pipe',at(b,2,0.5)).set_infinity_pipe_filter{name='water',percentage=1,mode='at-least'}
    build(s,'infinity-pipe',at(b,0,-1.5)).set_infinity_pipe_filter{name='steam',percentage=0,mode='exactly'}
  end
end

-- How many of the units report the spawner they came from.
local function homed(list)
  local n=0
  for _,u in ipairs(list) do
    if u.commandable.spawner then n=n+1 end
  end
  return n
end

local function slots_in(group)
  local slots=0
  for _,u in ipairs(group.members) do slots=slots+u.ai_settings.size_in_group end
  return slots
end

function groups.gathered(q,event)
  local g=event.group
  if q.stage~='gather' then return end
  if g.is_script_driven or #g.members<6 then
    q.m.passed=q.m.passed or {}
    q.m.passed[#q.m.passed+1]=#g.members
    return
  end
  q.group,q.stage,q.begin,q.states=g,'attack',event.tick,{}
  -- The spawner of units the engine gathered into an attack group.
  q.m.gathered={members=#g.members,slots=slots_in(g),group_spawner=g.spawner~=nil,homed=homed(g.members),
    state=state_names[g.state]}
  local free={}
  for _,u in ipairs(q.s.find_entities_filtered{force='enemy',type='unit'}) do
    if not u.commandable.parent_group then free[#free+1]=u end
  end
  q.m.gathered.free={units=#free,homed=homed(free)}
  q.group_homed=homed(g.members)
  for _,list in ipairs{q.spawners,q.boilers} do
    for _,e in ipairs(list) do e.destroy() end
  end
  q.s.clear_pollution()
  for _,u in ipairs(q.s.find_entities_filtered{force='enemy',type='unit'}) do
    if u.commandable.parent_group~=g then u.destroy() end
  end
  g.set_command{type=defines.command.attack,target=q.turret,distraction=defines.distraction.none}
end

local function side(q,group) return group.unique_id==q.support_id and 'support' or 'front' end
function groups.added(q,event)
  if q.trace then
    local now=event.unit.commandable.parent_group
    q.trace[#q.trace+1]='added to '..side(q,event.group)..', in '..(now and side(q,now) or 'none')
  end
end
function groups.removed(q,event)
  if q.trace then
    local now=event.unit.commandable.parent_group
    q.trace[#q.trace+1]='removed from '..side(q,event.group)..', in '..(now and side(q,now) or 'none')
  end
end

function groups.completed(q,event)
  if q.support_id and event.unit_number==q.support_id and not q.m.support_completion then
    q.m.support_completion={result=result_names[event.result],ticks=event.tick-q.split,has_command=q.support.has_command}
  end
end

function groups.destroyed(q,event)
  if q.registration and event.registration_number==q.registration then
    q.m.support_destroyed={ticks=q.emptied and event.tick-q.emptied,id=event.useful_id==q.support_id}
  end
end

-- Gate 1, 3: a unit changes to the group; the events it raised in the call,
-- and the group the unit reported in them.
local function move(q,unit,group)
  q.trace={}
  group.add_member(unit)
  local trace=q.trace
  q.trace=nil
  expect(q,unit.commandable.parent_group==group,'add_member did not move a unit to the '..side(q,group))
  return trace
end

-- Gate 1, 2 and gate 2, 8: the state of a group whose attack order hits.
local function attack_stage(q,tick)
  if not expect(q,q.group.valid and q.turret.valid,'the attacking group or its turret is gone') then return finish(q) end
  local state=state_names[q.group.state]
  if state~=q.last_state then
    q.last_state=state
    q.states[#q.states+1]={tick-q.begin,state}
  end
  if q.turret.health<q.turret.max_health then
    q.hits=(q.hits or 0)+1
    q.fighting=(q.fighting or 0)+(state=='attacking_target' and 1 or 0)
    q.turret.health=q.turret.max_health-1
  end
  if (q.hits or 0)<300 then return end
  q.m.states,q.m.attacking_share=q.states,round(q.fighting/q.hits)
  expect(q,q.fighting>=0.9*q.hits,'a group that attacks its target says so in '..q.fighting..' of '..q.hits..' ticks')
  local members=q.group.members
  table.sort(members,function(a,b) return a.unit_number<b.unit_number end)
  q.support=q.s.create_unit_group{position=q.group.position,force='enemy'}
  q.support_id=q.support.unique_id
  q.m.out=move(q,members[1],q.support)
  q.m.back=move(q,members[1],q.group)
  local command=q.group.command
  expect(q,command and command.type==defines.command.attack,'the front lost its attack when a unit changed groups')
  -- Gate 1, 4: the split group gets its first order, then starts.
  q.half={}
  for i=1,math.floor(#members/2) do
    move(q,members[i],q.support)
    q.half[i]=members[i]
  end
  q.registration=script.register_on_object_destroyed(q.support)
  q.support.set_command{type=defines.command.go_to_location,destination=at(q.o,-64,60),radius=4,
    distraction=defines.distraction.by_damage}
  q.m.before_start=state_names[q.support.state]
  q.support.start_moving()
  local now=q.support.command
  q.m.split={support=#q.support.members,front=#q.group.members,state=state_names[q.support.state],script=q.support.is_script_driven,
    homed=homed(q.support.members)}
  expect(q,now and now.type==defines.command.go_to_location,'the split group has no order after it starts')
  q.split,q.stage=tick,'walk'
end

local function walk_stage(q,tick)
  if not expect(q,q.group.valid and q.support.valid,'a group became invalid after the split') then return finish(q) end
  q.turret.health=q.turret.max_health-1
  if not q.m.support_completion and tick-q.split<3000 then return end
  local done=q.m.support_completion
  expect(q,done and done.result=='success','the split group did not report its walk')
  expect(q,done and not done.has_command,'the split group still holds a command when its walk completes')
  local command=q.group.command
  q.m.front_after_walk={state=state_names[q.group.state],attacks=command and command.type==defines.command.attack}
  expect(q,q.m.front_after_walk.attacks,'the front lost its attack while the split group walked')
  -- Gate 1, 5: the units go back and the empty group is destroyed at once.
  for _,u in ipairs(q.half) do q.group.add_member(u) end
  q.m.joined={front=#q.group.members,support_valid=q.support.valid,support_left=q.support.valid and #q.support.members}
  if q.support.valid then q.support.destroy() end
  expect(q,not q.support.valid,'the empty support group is valid after destroy')
  expect(q,#q.group.members==q.m.joined.front,'destroying the empty group took members from the front')
  q.emptied,q.stage=tick,'empty'
end

function groups.update(q,tick)
  if q.stage=='gather' then
    if tick%60==0 then
      q.s.pollute(at(q.o,8,16),60)
      for _,b in ipairs(q.boilers) do b.get_fuel_inventory().insert{name='wood',count=50} end
    end
  elseif q.stage=='attack' then attack_stage(q,tick)
  elseif q.stage=='walk' then walk_stage(q,tick)
  elseif q.m.support_destroyed or tick-q.emptied>=600 then
    expect(q,q.m.support_destroyed and q.m.support_destroyed.id,'on_object_destroyed did not report the support group')
    finish(q)
  end
end

-- The wave's order to attack the turret and nothing else.
local function focus_step(t)
  return {type='attack',target_id=t.unit_number,name=t.name,position={x=t.position.x,y=t.position.y},surface=t.surface.name,
    distraction='none'}
end

-- fight ---------------------------------------------------------------------

-- A wave on the Director's own orders: biters and spitters against two turrets
-- inside a wall with a gate. The product's handlers run; the scenario listens.
local fight={limit=15000}
variants.fight=fight

function fight.setup(q)
  local o={x=4000,y=4000}
  local s=prepare(o,-96,-64,160,64)
  q.o,q.s,q.states=o,s,{}
  q.m.deaths,q.m.hits,q.m.transfers={},{n=0,wave=0},{added=0,removed=0}
  -- A closed ring, so there is no way around it.
  for x=60,70 do
    for _,y in ipairs{-4,9} do build(s,'stone-wall',at(o,x+0.5,y+0.5)) end
  end
  for y=-3,8 do
    if y~=0 and y~=1 then build(s,'stone-wall',at(o,60.5,y+0.5)) end
    build(s,'stone-wall',at(o,70.5,y+0.5))
  end
  for y=0,1 do
    assert(s.create_entity{name='gate',position=at(o,60.5,y+0.5),force='player',direction=defines.direction.north},'no gate')
  end
  q.first,q.second=build(s,'gun-turret',at(o,66,0)),build(s,'gun-turret',at(o,66,5))
  q.second.insert{name='firearm-magazine',count=100}
  -- The armed turret hits without ending the fight.
  game.forces.player.set_ammo_damage_modifier('bullet',-0.9)
  local list={}
  for _=1,10 do list[#list+1]='medium-biter' end
  for _=1,5 do list[#list+1]='medium-spitter' end
  local group=group_at(s,o,list)
  local wave=waves.register(group,nil,game.tick)
  q.wave=wave
  wave.phase,wave.dispatch_slots,wave.sent='dispatched',wave.slots,true
  wave.steps={focus_step(q.first),focus_step(q.second),{type='attack_area',destination=at(o,60,0),radius=8,distraction='by_enemy'}}
  -- Gate 1, 10: ground for the largest unit of the wave.
  local largest=order.largest(wave)
  q.m.largest=largest
  expect(q,s.find_non_colliding_position(largest,at(o,66,0),orders.walk_radius,1),'no ground for the largest unit beside the turret')
  chain.depart(waves.state(),wave,game.tick)
  if not expect(q,wave.support and wave.support.group.valid,'the wave did not split into a chain') then return finish(q) end
  q.m.split={front=#group.members,support=#wave.support.group.members,added=q.m.transfers.added,removed=q.m.transfers.removed}
  waves.advance(wave,game.tick)
end

function fight.added(q) q.m.transfers.added=q.m.transfers.added+1 end
function fight.removed(q) q.m.transfers.removed=q.m.transfers.removed+1 end

local function in_wave(wave,unit)
  local commandable=unit and unit.valid and unit.type=='unit' and unit.commandable
  local group=commandable and commandable.parent_group
  return group and group.valid and roster.wave(group.unique_id)==wave or false
end

-- Gate 1, 9 and gate 2, 9: what the event of a dead wall, gate or turret holds.
function fight.died(q,event)
  local e=event.entity
  local row=q.m.deaths[e.type] or {n=0,cause=0,by_wave=0,search_returns_it=0}
  q.m.deaths[e.type]=row
  row.n=row.n+1
  if e.type=='unit' then return end
  row.cause=row.cause+(event.cause and 1 or 0)
  row.by_wave=row.by_wave+(in_wave(q.wave,event.cause) and 1 or 0)
  for _,x in ipairs(e.surface.find_entities_filtered{position=e.position,radius=8,type=e.type}) do
    if x==e then row.search_returns_it=row.search_returns_it+1 end
  end
end

-- Gate 2, 5: the damage before resistances and the hit unit's group.
function fight.damaged(q,event)
  local e,cause=event.entity,event.cause
  local support=q.wave.support
  if e==(q.first.valid and q.first or q.second) and cause and cause.valid and cause.type=='unit' and support
      and cause.commandable.parent_group==support.group then
    q.m.support_fired=q.m.support_fired or event.tick-q.start
  end
  if e.type~='unit' or not (cause and cause.valid and cause.type=='ammo-turret') then return end
  local row=q.m.hits
  row.n,row.original,row.final=row.n+1,event.original_damage_amount,event.final_damage_amount
  row.wave=row.wave+(in_wave(q.wave,e) and 1 or 0)
end

-- What the living wave shows each tick.
local function follow(q,tick)
  local wave=q.wave
  if wave.group.valid and wave.focus then
    local state=state_names[wave.group.state]
    q.states[state]=(q.states[state] or 0)+1
    if wave.support and wave.support.step and wave.support.step.type=='attack' then
      q.m.support_joined=q.m.support_joined or tick-q.start
    end
  end
  local own=notes.of(wave)
  local fire=own.fire and own.fire.gun
  q.m.notes={breaches=#own.breaches,defenses=#own.defenses,fire=fire and {damage=round(fire.damage),ticks=fire.ticks}}
  q.m.tracked={members=table_size(wave.members),slots=wave.slots,start=wave.dispatch_slots}
end

function fight.update(q,tick)
  local alive=waves.state().records[q.wave.id]==q.wave
  if alive then follow(q,tick) end
  if tick%600==0 then
    q.m.trace=q.m.trace or {}
    q.m.trace[#q.m.trace+1]={tick-q.start,alive and q.wave.phase or 'gone',q.wave.step,
      q.wave.group.valid and state_names[q.wave.group.state] or 'invalid'}
  end
  if alive and tick-q.start<14000 then return end
  q.m.ended,q.m.states,q.m.queued,q.m.released=tick-q.start,q.states,#breach.state().queue,waves.state().released
  expect(q,not alive,'the wave did not end')
  expect(q,not q.first.valid and not q.second.valid,'a turret still stands')
  local deaths=q.m.deaths
  expect(q,deaths['ammo-turret'] and deaths['ammo-turret'].n==2,'on_entity_died did not report both turrets')
  expect(q,deaths.wall or deaths.gate,'on_entity_died reported no wall and no gate')
  for kind,row in pairs(deaths) do
    if kind~='unit' then expect(q,row.by_wave==row.n,row.n-row.by_wave..' of '..row.n..' '..kind..' deaths name no member of the wave') end
  end
  expect(q,q.m.hits.n>0 and q.m.hits.n==q.m.hits.wave,'a hit unit is no member of the wave')
  expect(q,q.m.notes.breaches>=2,'the wave noted '..q.m.notes.breaches..' breaches')
  expect(q,q.m.support_joined and q.m.support_fired,'the support group never fired at the focused turret')
  finish(q)
end

-- repair --------------------------------------------------------------------

-- Waves whose turret is repaired as fast as they hit it, each with its first
-- order a tick later than the one before. A wave whose members have hit a
-- turret for 300 ticks without its health falling stops that attack
-- (waves.poll, watch, abort): it files the repair rate it saw in its notes and
-- takes its next step. With none left it goes on in the same tick and is not
-- sent home (waves.onward): it looks around and takes the next target it knows,
-- in the razing order, as a strike on the way there. Only a wave that knows none
-- walks home, and one without a base, as here, is dissolved. While another wave
-- looks in that tick, it first stands in a stop of a few ticks, so the abort
-- gives each wave exactly one order. Here the turret, still seen, is the one
-- target around, so each wave goes at it once more.
local repair={limit=3000}
variants.repair=repair
local FRONTS,ABORT,AFTER=15,900,30
local issue=orders.issue

-- Every order a wave is given, with its tick, until the scene ends (finish).
function repair.setup(q)
  q.o={x=2000,y=2000}
  q.s=prepare(q.o,-64,-48,448,248)
  q.rows,q.by_turret,q.issued={},{},{}
  orders.issue=function(wave,step)
    local list=q.issued[wave.id] or {}
    q.issued[wave.id]=list
    list[#list+1]={tick=game.tick,type=step.type}
    return issue(wave,step)
  end
end

function repair.restore() orders.issue=issue end

local function open_front(q,i,tick)
  local p=at(q.o,(i-1)%5*96,math.floor((i-1)/5)*96)
  local turret=build(q.s,'gun-turret',p)
  local list={}
  for n=1,12 do list[n]=n>8 and i>10 and 'medium-spitter' or 'medium-biter' end
  local group=group_at(q.s,at(p,-30,0),list)
  local wave=waves.register(group,nil,tick)
  wave.phase,wave.dispatch_slots,wave.sent='dispatched',wave.slots,true
  wave.staging={x=p.x-40,y=p.y}
  wave.steps={focus_step(turret)}
  chain.depart(waves.state(),wave,tick)
  local row={wave=wave,turret=turret,hits={},states={},completed=0}
  q.rows[i],q.by_turret[turret.unit_number]=row,row
  waves.advance(wave,tick)
end

-- The turret gets back what it lost at once.
function repair.damaged(q,event)
  local row=q.by_turret[event.entity.unit_number]
  if not row then return end
  row.first=row.first or event.tick
  if in_wave(row.wave,event.cause) then row.hits[#row.hits+1]={event.tick,event.final_damage_amount} end
  event.entity.health=event.entity.max_health
end

function repair.completed(q,event)
  for _,row in ipairs(q.rows) do
    if not row.gave_up and row.wave.group.valid and row.wave.group.unique_id==event.unit_number then row.completed=row.completed+1 end
  end
end

-- The damage per second the turret took in the 300 ticks before it was given up.
local function taken(row)
  local sum=0
  for _,hit in ipairs(row.hits) do
    if hit[1]>=row.gave_up-300 and hit[1]<row.gave_up then sum=sum+hit[2] end
  end
  return sum/5
end

function repair.update(q,tick)
  local i=tick-q.start
  if i<=FRONTS then open_front(q,i,tick) end
  local open=#q.rows<FRONTS
  for _,row in ipairs(q.rows) do
    local wave=row.wave
    if not row.gave_up then
      open=open or not row.first or tick-row.first<=ABORT
      local own=notes.of(wave).repair.gun
      if own then
        row.gave_up,row.rate=own.tick,own.rate
      elseif row.first and wave.group.valid then
        local state=state_names[wave.group.state]
        row.states[state]=(row.states[state] or 0)+1
      end
    elseif not row.after then
      open=true
      if tick>=row.gave_up+AFTER then
        row.after={alive=waves.state().records[wave.id]==wave,phase=wave.phase,valid=wave.group.valid}
      end
    end
  end
  if open then return end
  q.m.fronts={}
  local filed,got=0,0
  for k,row in ipairs(q.rows) do
    local rate=row.gave_up and taken(row)
    local given={}
    for _,order in ipairs(q.issued[row.wave.id]) do
      if row.gave_up and order.tick>=row.gave_up then given[#given+1]=order.type end
    end
    q.m.fronts[k]={after=row.gave_up and row.gave_up-row.first,rate=row.rate and round(row.rate),taken=rate and round(rate),
      states=row.states,completed=row.completed,orders=given,went_on=row.after}
    expect(q,row.gave_up,'front '..k..' never stopped attacking a repaired turret')
    if row.gave_up then
      local now=0
      for _,order in ipairs(q.issued[row.wave.id]) do now=now+(order.tick==row.gave_up and 1 or 0) end
      expect(q,now==1,'front '..k..' was given '..now..' orders in the tick it stopped')
      expect(q,row.after.alive and row.after.valid and row.after.phase=='dispatched',
        'front '..k..' was '..(row.after.alive and row.after.phase or 'dissolved')..' '..AFTER..' ticks after it stopped, not on to its next target')
    end
    if row.rate then filed,got=filed+row.rate,got+rate end
  end
  expect(q,math.abs(filed-got)<=0.05*got,'the fronts file a repair of '..filed/FRONTS..' a second, the turrets got '..got/FRONTS)
  finish(q)
end

-- walled --------------------------------------------------------------------

-- The group attacks its target from the moment it sees the turret, and while
-- it tears down the walls around it. That is no repair: the wave goes on until
-- the turret is dead.
local walled={limit=12000}
variants.walled=walled

function walled.setup(q)
  local o={x=4000,y=4000}
  local s=prepare(o,-96,-64,64,64)
  q.turret=build(s,'gun-turret',o)
  for x=-7,6 do
    for y=-7,6 do
      if math.max(math.abs(x+0.5),math.abs(y+0.5))>3 then build(s,'stone-wall',at(o,x+0.5,y+0.5)) end
    end
  end
  local list={}
  for i=1,6 do list[i]='medium-biter' end
  local group=group_at(s,at(o,-40,0),list)
  local wave=waves.register(group,nil,game.tick)
  wave.phase,wave.dispatch_slots,wave.sent='dispatched',wave.slots,true
  wave.staging=at(o,-40,0)
  wave.steps={focus_step(q.turret)}
  q.wave=wave
  waves.advance(wave,game.tick)
end

function walled.damaged(q,event)
  if event.entity==q.turret then q.m.hit=q.m.hit or event.tick-q.start end
end

function walled.update(q,tick)
  local wave=q.wave
  if wave.group.valid and wave.group.state==defines.group_state.attacking_target then q.m.attacks=q.m.attacks or tick-q.start end
  local filed=next(notes.of(wave).repair)
  if q.turret.valid and wave.group.valid and not filed then return end
  q.m.ended,q.m.phase,q.m.filed=tick-q.start,wave.phase,filed
  expect(q,not q.turret.valid,'the wave gave up on a turret behind walls')
  expect(q,q.m.hit and q.m.hit-q.m.attacks>300,'the walls held the wave up too short a time to test it')
  expect(q,not q.m.filed,'the wave filed a repair of '..tostring(q.m.filed))
  finish(q)
end

-- A group of the named units beside the nest that the product adopts: it takes
-- the engine's own groups alone, so this one passes for such a group.
local function adopted(q,name,count,tick)
  local list={}
  for i=1,count do list[i]=name end
  local group=group_at(q.s,at(q.o,24,0),list)
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  return assert(waves.state().records[group.unique_id],'the product did not adopt the group')
end

-- A nest at the origin whose base knows an assembler the given tiles east.
local function base_with_card(q,x)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  local base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  local target=build(q.s,'assembling-machine-1',at(q.o,x,0))
  base.book.cards={{id=target.unit_number,name=target.name,kind=target.type,position={x=target.position.x,y=target.position.y},
    seen=game.tick,purpose_rank=1}}
  return base
end

-- Once the scene's wave is well on its way, a second wave of its base sets out to the
-- same staging point: the one thing for which a wave holds there.
local function followed(q,count,tick)
  if not q.other and q.wave.phase=='staging' and q.wave.group.position.x>q.o.x+90 then q.other=adopted(q,'medium-biter',count,tick) end
  return q.other
end

-- holds ---------------------------------------------------------------------

-- A unit sees 30 tiles far, and a wave may hold 30 tiles from a gun turret (reach
-- 18 and 12 more). One turret covers the wave's target; the wave stops 11 tiles
-- before its staging point, beside the other. It holds there for a second wave of its
-- base, to its deadline and without a fight: the scene takes that wave away before it
-- arrives, and the next one sets out in the same tick.
local holds={limit=8000}
variants.holds=holds

function holds.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-64,224,64)
  local base=base_with_card(q,192)
  base.book.defenses={}
  for i,p in ipairs{{176,0},{135,30}} do
    local turret=build(q.s,'gun-turret',at(q.o,p[1],p[2]))
    turret.insert{name='firearm-magazine',count=100}
    base.book.defenses[i]={id=turret.unit_number,name=turret.name,type=turret.type,
      position={x=turret.position.x,y=turret.position.y},reach=18,seen=game.tick}
    q.turret=turret
  end
  q.m.lost,q.m.fights=0,0
  q.wave=adopted(q,'medium-biter',10,game.tick)
end

function holds.died(q,event)
  if event.entity.type=='unit' and q.holding then q.m.lost=q.m.lost+1 end
end

function holds.update(q,tick)
  local wave=q.wave
  local other=followed(q,10,tick)
  if other and other.group.valid and other.group.position.x>q.o.x+90 then
    for _,u in ipairs(other.group.members) do u.destroy() end
    q.other=adopted(q,'medium-biter',10,tick)
    q.m.others=(q.m.others or 1)+1
  end
  if not q.holding then
    if wave.phase~='holding' then return end
    q.holding=tick
    q.m.distance={}
    for i,u in ipairs(wave.group.members) do
      q.m.distance[i]=round(math.sqrt((u.position.x-q.turret.position.x)^2+(u.position.y-q.turret.position.y)^2))
    end
    return
  end
  local state=wave.group.valid and state_names[wave.group.state] or 'invalid'
  if state~='moving' and state~='finished' then q.m.fights=q.m.fights+1 end
  if wave.phase=='holding' and wave.group.valid then return end
  q.m.held,q.m.phase=tick-q.holding,wave.phase
  expect(q,q.other and q.other.phase=='staging','the other wave did not stay on its way')
  expect(q,wave.phase=='dispatched' and tick>=wave.hold_deadline,'the wave held '..q.m.held..' ticks and is '..wave.phase)
  expect(q,q.m.lost==0,q.m.lost..' units died while the wave held')
  expect(q,q.m.fights==0,'the wave fought for '..q.m.fights..' ticks while it held')
  finish(q)
end

-- moves ---------------------------------------------------------------------

-- A turret goes up beside a wave that holds for another one. Its members see it, and the wave
-- takes a staging point out of its reach, without a fight on the way.
local moves={limit=3000}
variants.moves=moves

function moves.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-64,224,64)
  base_with_card(q,192)
  q.wave=adopted(q,'medium-biter',10,game.tick)
end

function moves.update(q,tick)
  local wave,turret=q.wave,q.turret
  followed(q,10,tick)
  if not turret then
    if wave.phase~='holding' then return end
    q.from=wave.staging
    local p=wave.group.position
    turret=build(q.s,'gun-turret',{x=p.x+12,y=p.y+6})
    turret.insert{name='firearm-magazine',count=100}
    q.turret,q.begin=turret,tick
    return
  end
  if not q.m.moved then
    if wave.phase=='staging' then q.m.moved=tick-q.begin end
    return
  end
  if wave.phase=='staging' then return end
  local function away(a,b) return round(math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)) end
  q.m.again,q.m.phase,q.m.members=tick-q.begin,wave.phase,table_size(wave.members)
  q.m.distance,q.m.off=away(wave.staging,turret.position),away(wave.staging,wave.group.position)
  expect(q,wave.phase=='holding' and wave.restaged==1,'the wave is '..wave.phase..' after it moved')
  expect(q,q.from.x~=wave.staging.x,'the wave kept its staging point')
  expect(q,q.m.distance>=30,'the wave stages '..q.m.distance..' tiles from the turret')
  -- The engine stops a group within a tile of where it should.
  expect(q,q.m.off<=2,'the wave holds '..q.m.off..' tiles from its staging point')
  expect(q,turret.valid,'the wave fought the turret')
  finish(q)
end

-- lake, island --------------------------------------------------------------

-- A wave without a target marches toward rising pollution. A leg's end is
-- checked for ground alone, so it may lie across water. Round a lake the wave
-- walks; off an island no walk leads, so the leg fails for good and the march
-- ends at the turret the wave saw on the other shore, which it cannot reach
-- either. Both waves come home whole.
local WET={
  lake=function(x,y) return x>=36 and x<48 and math.abs(y)<40 end,
  island=function(x,y) return x>=-48 and x<48 and math.abs(y)<44 and not (x>=-36 and x<36 and math.abs(y)<32) end,
}
local PLUME=300

-- The pollution rises toward the east as far as 144 tiles out.
local function plume(q)
  for x=48,144,32 do
    for y=-80,80,32 do
      local p=at(q.o,x,y)
      local rest=x-q.s.get_pollution(p)
      if rest>0 then q.s.pollute(p,rest) end
    end
  end
end

local function shore(name)
  local row={limit=20000}
  variants[name]=row

  function row.setup(q)
    q.o={x=4000,y=4000}
    q.s=prepare(q.o,-64,-96,224,96)
    local tiles={}
    for x=-64,63 do
      for y=-64,63 do
        if WET[name](x,y) then tiles[#tiles+1]={name='water',position=at(q.o,x,y)} end
      end
    end
    q.s.set_tiles(tiles)
    game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1000
    local nest=build(q.s,'biter-spawner',q.o,'enemy')
    engagements.on_spawned{entity=nest,tick=game.tick}
    if name=='island' then build(q.s,'gun-turret',at(q.o,52,10)) end
    plume(q)
    q.m.results,q.m.phases,q.m.east={},{},0
    q.wave=adopted(q,'medium-biter',10,game.tick)
    q.units=q.wave.group.members
    expect(q,q.wave.march,'the wave does not march')
    local leg=q.wave.steps[1].destination
    q.m.leg={x=round(leg.x-q.o.x),y=round(leg.y-q.o.y)}
    expect(q,q.m.leg.x>48 and q.m.leg.y==0,'the leg ends at '..q.m.leg.x..','..q.m.leg.y..', not across the water')
  end

  function row.completed(q,event)
    if q.wave and event.unit_number==q.wave.id then
      local result=result_names[event.result]
      q.m.results[result]=(q.m.results[result] or 0)+1
    end
  end

  function row.update(q,tick)
    if tick%PLUME==0 then plume(q) end
    local wave,phases=q.wave,q.m.phases
    if phases[#phases]~=wave.phase then phases[#phases+1]=wave.phase end
    local living=0
    for _,u in ipairs(q.units) do
      if u.valid then
        living=living+1
        q.m.east=math.max(q.m.east,round(u.position.x-q.o.x))
      end
    end
    if waves.state().records[wave.id] then return end
    q.m.ended,q.m.living,q.m.released=tick-q.start,living,waves.status().released
    expect(q,wave.phase=='done','the wave ended as '..wave.phase)
    expect(q,living==#q.units,living..' of '..#q.units..' units live')
    for _,u in ipairs(q.units) do
      local p=u.valid and at(q.o,0,0)
      expect(q,p and (u.position.x-p.x)^2+(u.position.y-p.y)^2<=32^2,'a unit is not at home')
    end
    if name=='lake' then
      expect(q,q.m.east>48 and not q.m.results.fail,'the wave did not walk round the lake')
    else
      expect(q,(q.m.results.fail or 0)>=3,'the leg across the water did not fail')
      expect(q,wave.target.goal and wave.target.goal.x==q.o.x+52,'the march did not end at the turret')
    end
    finish(q)
  end
end
shore('lake')
shore('island')

-- turrets, wall -------------------------------------------------------------

-- A base's wave kills the turrets of its target one by one, on its own plan.
-- Each that falls, and each wall on the way, opens a breach its base calls for;
-- the wave itself stays on its plan until the last of its turrets is dead.
local function focused(name)
  local row={limit=12000}
  variants[name]=row

  function row.setup(q)
    q.o={x=4000,y=4000}
    q.s=prepare(q.o,-64,-64,256,64)
    local base=base_with_card(q,192)
    base.book.defenses={}
    q.turrets,q.falls={},{}
    for i,y in ipairs{-8,0,8} do
      local turret=build(q.s,'gun-turret',at(q.o,176,y))
      q.turrets[i]=turret
      base.book.defenses[i]={id=turret.unit_number,name=turret.name,type=turret.type,
        position={x=turret.position.x,y=turret.position.y},reach=18,seen=game.tick}
    end
    if name=='wall' then
      for x=168,200 do
        for _,y in ipairs{-16,16} do build(q.s,'stone-wall',at(q.o,x+0.5,y+0.5)) end
      end
      for y=-15,15 do
        for _,x in ipairs{168,200} do build(q.s,'stone-wall',at(q.o,x+0.5,y+0.5)) end
      end
    end
    q.wave=adopted(q,'medium-biter',16,game.tick)
  end

  function row.died(q,event)
    local e=event.entity
    if e.type~='unit' then q.falls[#q.falls+1]={kind=e.type,id=e.unit_number,tick=event.tick} end
  end

  function row.update(q,tick)
    local wave,left=q.wave,0
    for _,turret in ipairs(q.turrets) do left=left+(turret.valid and 1 or 0) end
    if not q.plan then
      if wave.phase~='dispatched' then return end
      q.plan,q.m.plan={},wave.plan
      for _,step in ipairs(wave.steps) do
        if step.type=='attack' then q.plan[#q.plan+1]=step.target_id end
      end
    end
    if left>0 and q.falls[1] and (wave.phase~='dispatched' or wave.breach) then
      q.m.left=q.m.left or {after=tick-q.falls[1].tick,phase=wave.phase,turrets=left}
    end
    if left>0 and not q.m.left then return end
    local queue,killed=breach.state().queue,{}
    for _,fall in ipairs(q.falls) do
      if fall.kind=='ammo-turret' then killed[#killed+1]=fall.id end
    end
    q.m.falls,q.m.queued=#q.falls,queue[1] and queue[1].type
    q.m.fought=tick-q.falls[1].tick
    expect(q,not q.m.left,'the wave left its plan with turrets of it standing')
    expect(q,#q.plan==3 and table.concat(q.plan,',')==table.concat(killed,','),
      'planned '..table.concat(q.plan,',')..', killed '..table.concat(killed,','))
    expect(q,q.m.queued==(name=='wall' and 'wall' or 'ammo-turret'),'the first breach is a '..tostring(q.m.queued))
    -- The wave layer reads the queue once per 60 ticks.
    expect(q,q.m.fought>120,'the wave killed the rest within '..q.m.fought..' ticks')
    finish(q)
  end
end
focused('turrets')
focused('wall')

-- islet, fort ---------------------------------------------------------------

-- A card of the base at the point, with so many turrets it knows beside it.
local function card(q,x,y,rank,guns,name)
  local book=q.base.book
  local e=build(q.s,name or 'assembling-machine-1',at(q.o,x,y))
  book.cards[#book.cards+1]={id=e.unit_number,name=e.name,kind=e.type,position={x=e.position.x,y=e.position.y},
    seen=game.tick,purpose_rank=rank}
  for i=1,guns do
    local turret=build(q.s,'gun-turret',at(q.o,x,y+6-4*i))
    book.defenses[#book.defenses+1]={id=turret.unit_number,name=turret.name,type=turret.type,
      position={x=turret.position.x,y=turret.position.y},reach=18,seen=game.tick}
  end
  return e
end

-- A nest at the origin whose base knows two targets: the best on an island, and
-- one it can walk to.
local function island_and_shore(q,guns)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-160,256,64)
  local tiles={}
  for x=106,149 do
    for y=-102,-59 do
      if math.max(math.abs(x-127.5),math.abs(y+80.5))>8 then tiles[#tiles+1]={name='water',position=at(q.o,x,y)} end
    end
  end
  q.s.set_tiles(tiles)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  q.base.book.cards,q.base.book.defenses={},{}
  q.best,q.other=card(q,128,-80,5,guns),card(q,192,0,1,2*guns)
end

-- The best target of a base lies on an island: its first wave finds no way
-- there and comes home whole, and the next takes the target it can walk to. With
-- no turret seen there the wave stages at the target; with one it stages on the
-- shore, and its strike finds no way.
local function cut_off(name)
  local row={limit=30000}
  variants[name]=row

  function row.setup(q)
    island_and_shore(q,name=='fort' and 1 or 0)
    q.m.results,q.m.phases={},{}
    q.wave=adopted(q,'medium-biter',16,game.tick)
    q.units=q.wave.group.members
    expect(q,q.wave.target.card and q.wave.target.card.id==q.best.unit_number,'the first wave goes elsewhere')
  end

  function row.completed(q,event)
    if event.unit_number==q.wave.id then
      local result=result_names[event.result]
      q.m.results[result]=(q.m.results[result] or 0)+1
    end
  end

  function row.update(q,tick)
    local wave,phases=q.wave,q.m.phases
    if phases[#phases]~=wave.phase then phases[#phases+1]=wave.phase end
    if waves.state().records[wave.id] then return end
    local living=0
    for _,u in ipairs(q.units) do living=living+(u.valid and 1 or 0) end
    q.m.ended,q.m.living=tick-q.start,living
    expect(q,living==#q.units and wave.phase=='done',living..' of '..#q.units..' units live, the wave ended as '..wave.phase)
    expect(q,(q.m.results.fail or 0)>=3,'the order to the island did not fail')
    expect(q,(phases[2]=='dispatched')==(name=='fort'),'the wave was '..phases[2]..' after it staged')
    expect(q,q.base.book.unreachable and q.base.book.unreachable[wave.target.sector],'the base does not know that the sector is out of reach')
    local next_card=adopted(q,'medium-biter',16,tick).target.card
    expect(q,next_card and next_card.id==q.other.unit_number,'the next wave does not go for the target it can walk to')
    finish(q)
  end
end
cut_off('islet')
cut_off('fort')

-- alone ---------------------------------------------------------------------

-- A clutch of the base, so many hatchlings around the point, waits at the nest.
local function hatched(q,p,count)
  local s,nest=storage.fed_brood,q.s.find_entity('biter-spawner',q.o)
  for _=1,count do
    local spot=assert(q.s.find_non_colliding_position('small-biter',p,16,0.5),'no room for a hatchling')
    local unit=build(q.s,'small-biter',spot,'enemy')
    s.stock[unit.unit_number]={unit=unit,origin=nest.unit_number,home=nest,base=q.base.id,clutch=true}
    units.wait_at_nest(unit)
  end
  s.stock_size,s.local_count[nest.unit_number]=count,count
  storage.fed_cycle.bases[q.base.id].clutch={preset='nests',bought=game.tick}
end

local function new_cycle(q)
  storage.fed_cycle={bases={[q.base.id]={}},bought=0,alone=0,ended={},outcomes={}}
end

-- No engine group comes to the base. Its first clutch waits at the nests: it never leaves
-- alone. Then a wall falls, and the clutch goes in through the open hole without a wave and
-- destroys what stands behind it. The base buys the next clutch, which waits again, and the
-- first engine group takes it along.
local alone={limit=30000}
variants.alone=alone
local FIRST,WAITS=8,4000
local GATE=120

function alone.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-64,256,64)
  q.base=base_with_card(q,160)
  q.base.book.defenses={}
  q.goal=q.s.find_entities_filtered{name='assembling-machine-1'}[1]
  for y=-40,39 do build(q.s,'stone-wall',at(q.o,GATE+.5,y+.5)) end
  new_cycle(q)
  hatched(q,at(q.o,16,0),FIRST)
  storage.fed_director.maturity,storage.fed_director.credits=100,100
  q.m.farthest=0
end

function alone.update(q,tick)
  local now=tick-q.start
  if now<WAITS then
    expect(q,not next(waves.state().records),'a clutch left alone after '..now..' ticks')
    for _,u in ipairs(brood.free(q.base.id,true)) do
      q.m.farthest=math.max(q.m.farthest,round(((u.position.x-q.o.x)^2+(u.position.y-q.o.y)^2)^.5))
    end
    if #q.failures>0 then finish(q) end
    return
  end
  if not q.m.opened then
    q.m.waited,q.m.opened=#brood.free(q.base.id,true),now
    -- A scout is taken from the hatchlings too, as the base has no other unit.
    expect(q,q.m.waited>=FIRST-2 and q.m.farthest<=32,q.m.waited..' hatchlings wait, '..q.m.farthest..' tiles from the nest')
    -- One unit of a wave is there as the wall falls, and no more.
    local group=group_at(q.s,at(q.o,GATE-4,0),{'small-biter'})
    local witness=waves.register(group,q.base.id,tick)
    witness.phase,witness.dispatch_slots,witness.sent='dispatched',witness.slots,true
    local unit=group.members[1]
    for _,wall in ipairs(q.s.find_entities_filtered{name='stone-wall',area={at(q.o,GATE,-3),at(q.o,GATE+1,3)}}) do
      wall.die('enemy',unit)
    end
    expect(q,#breach.state().queue>0,'the fall of the wall is no breach')
    unit.destroy()
    q.witness=witness.id
    return
  end
  if not q.wave then
    for id,wave in pairs(waves.state().records) do
      if id~=q.witness then q.wave,q.units=wave,wave.group.members end
    end
    if not q.wave and now<q.m.opened+600 then return end
    q.m.went=now
    if not expect(q,q.wave,'the clutch did not go for the open hole') then return finish(q) end
    expect(q,#q.units==q.m.waited,#q.units..' of '..q.m.waited..' units go for the hole')
    -- The hole stays open for 3,600 ticks and would draw the next clutch as well.
    breach.state().queue={}
    return
  end
  if not q.m.ended then
    if q.wave.inside then q.m.inside=q.m.inside or now end
    if waves.state().records[q.wave.id] then return end
    q.m.ended,q.m.phase=now,q.wave.phase
    expect(q,q.m.inside and not q.goal.valid,'the clutch did not get in and destroy the target')
    return
  end
  -- The next clutch hatches and waits.
  local row=storage.fed_cycle.bases[q.base.id]
  expect(q,not next(waves.state().records),'the next clutch left alone')
  if #q.failures>0 then return finish(q) end
  if not (row.clutch and row.clutch.ready) or now<q.m.ended+WAITS then return end
  q.m.next=#brood.free(q.base.id,true)
  card(q,160,0,1,0)
  local wave=adopted(q,'medium-biter',10,tick)
  q.m.taken=#wave.group.members-10
  expect(q,q.m.next>0 and q.m.taken==q.m.next and not row.clutch,'the first engine group took '..q.m.taken..' of '..q.m.next..' hatchlings along')
  finish(q)
end

-- razed ---------------------------------------------------------------------

-- The base knows the assembler of an outpost, and a solar panel 40 tiles off. What
-- else stands there the wave sees itself, and 40 tiles on a second group that nobody
-- reported, with one building in sight of the outpost. It razes all of them: a strike
-- is done when its targets are gone, not when the engine reports it as completed, and
-- a wave does not stop at its first target. A third group stands before turrets it
-- cannot beat. Nobody turns back, so it goes there too, but only once nothing that no
-- turret covers is left.
local razed={limit=12000}
variants.razed=razed
local OUTPOST={{'assembling-machine-1',192,0},{'solar-panel',198,4},{'small-electric-pole',188,-6},{'iron-chest',197,-6},
  {'transport-belt',190,7},{'solar-panel',192,40},{'iron-chest',216,-3},{'assembling-machine-1',232,0},{'stone-furnace',238,5}}
local GUARDED={{'iron-chest',232,-26},{'stone-furnace',236,-27}}

function razed.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-96,288,96)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  q.base.book.cards,q.base.book.defenses,q.outpost,q.guarded={},{},{},{}
  for i,row in ipairs(OUTPOST) do
    local known=i==1 or i==6
    q.outpost[i]=known and card(q,row[2],row[3],i==1 and 5 or 1,0,row[1]) or build(q.s,row[1],at(q.o,row[2],row[3]))
  end
  for i,row in ipairs(GUARDED) do q.guarded[i]=build(q.s,row[1],at(q.o,row[2],row[3])) end
  for i=1,8 do build(q.s,'gun-turret',at(q.o,218+4*i,-36)).insert{name='firearm-magazine',count=50} end
  q.wave=adopted(q,'small-biter',12,game.tick)
  q.units=q.wave.group.members
end

function razed.damaged(q,event)
  for _,e in ipairs(q.guarded) do
    if event.entity==e then q.m.guarded=q.m.guarded or event.tick-q.start end
  end
end

function razed.update(q,tick)
  local wave=q.wave
  if wave.phase=='dispatched' then q.m.sent=q.m.sent or tick-q.start end
  local standing,living={},0
  for i,e in ipairs(q.outpost) do
    if e.valid then standing[#standing+1]=OUTPOST[i][1]..' '..round(e.health) end
  end
  if #standing==0 then q.m.razed=q.m.razed or tick-q.start end
  if waves.state().records[wave.id] then return end
  for _,u in ipairs(q.units) do living=living+(u.valid and 1 or 0) end
  q.m.ended,q.m.living=tick-q.start,living
  q.m.went=wave.aside
  expect(q,#standing==0,'the wave ended with '..table.concat(standing,', ')..' standing')
  expect(q,q.m.guarded and q.m.razed and q.m.guarded>q.m.razed,'the wave went at the guarded group at '..tostring(q.m.guarded)
    ..', the last building without a guard fell at '..tostring(q.m.razed))
  expect(q,wave.phase=='dead' and living==0,living..' of '..#q.units..' units live, the wave ended as '..wave.phase)
  finish(q)
end

-- inside --------------------------------------------------------------------

-- The target stands behind a closed wall with one turret at it. The wave kills the
-- turret, breaks the wall and is inside. Two turrets guard one of the groups there. It
-- razes group after group and never falls back, until nothing is left or it is dead.
local line={limit=18000}
variants.inside=line
local TOWN={{'assembling-machine-1',192,0},{'iron-chest',197,5},{'solar-panel',208,-16},{'small-electric-pole',212,-18},
  {'assembling-machine-1',212,19},{'stone-furnace',218,21},{'iron-chest',236,4},{'solar-panel',240,7}}

function line.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-96,320,96)
  q.base=base_with_card(q,192)
  q.town={q.s.find_entities_filtered{name='assembling-machine-1'}[1]}
  for i=2,#TOWN do q.town[i]=build(q.s,TOWN[i][1],at(q.o,TOWN[i][2],TOWN[i][3])) end
  for x=176,264 do
    for _,y in ipairs{-40,40} do build(q.s,'stone-wall',at(q.o,x+0.5,y+0.5)) end
  end
  for y=-39,39 do
    for _,x in ipairs{176,264} do build(q.s,'stone-wall',at(q.o,x+0.5,y+0.5)) end
  end
  q.base.book.defenses={}
  for i,p in ipairs{{180,0},{222,17},{222,23}} do
    local turret=build(q.s,'gun-turret',at(q.o,p[1],p[2]))
    turret.insert{name='firearm-magazine',count=50}
    if i==1 then
      q.base.book.defenses[1]={id=turret.unit_number,name=turret.name,type=turret.type,
        position={x=turret.position.x,y=turret.position.y},reach=18,seen=game.tick}
    end
  end
  q.wave=adopted(q,'medium-biter',24,game.tick)
  q.units,q.m.phases,q.m.targets=q.wave.group.members,{},{}
end

function line.update(q,tick)
  local wave,m=q.wave,q.m
  if m.phases[#m.phases]~=wave.phase then m.phases[#m.phases+1]=wave.phase end
  local goal=wave.phase=='dispatched' and wave.target.card
  if goal and goal.id~=q.goal then
    q.goal=goal.id
    m.targets[#m.targets+1]=string.format('%s %d,%d',goal.name,goal.position.x-q.o.x,goal.position.y-q.o.y)
  end
  if wave.inside and not m.inside then
    m.inside={tick=tick-q.start,x=round(wave.inside.position.x-q.o.x),y=round(wave.inside.position.y-q.o.y),
      at=round(wave.group.position.x-q.o.x),slots=wave.slots,sent=wave.dispatch_slots}
  end
  if waves.state().records[wave.id] then return end
  local standing,living={},0
  for i,e in ipairs(q.town) do
    if e.valid then standing[#standing+1]=TOWN[i][1]..' '..round(e.health) end
  end
  for _,u in ipairs(q.units) do living=living+(u.valid and 1 or 0) end
  m.ended,m.living,m.razed,m.standing=tick-q.start,living,wave.inside and wave.inside.razed,standing
  expect(q,m.inside,'the wave is not inside behind its own hole')
  expect(q,m.inside and math.abs(m.inside.x-176)<=8 and math.abs(m.inside.y)<=40,'it came in somewhere else')
  expect(q,m.razed,'the wave does not know that it destroyed a building inside')
  expect(q,#standing==0 or living==0,'the wave went home with '..table.concat(standing,', ')..' standing')
  expect(q,wave.phase==(living>0 and 'done' or 'dead'),'the wave ended as '..wave.phase)
  expect(q,#m.targets>=3,'the wave went for '..#m.targets..' targets')
  finish(q)
end

-- trap ----------------------------------------------------------------------

-- The base knows an assembler with one turret, and a gap in the wall on its way there.
-- In the gap stand guns that nobody has seen. Two waves go in and die. The next one
-- takes another way, and so does one 200,000 ticks later, when the gap looks open again
-- and all that the base held of the losses is gone but the trap. Both come home round the guns
-- and tell their base that the target is gone.
local trap={limit=40000}
variants.trap=trap
local GAP,GUNS=152,8
local TRAPPED=4

-- The base learns of the assembler, the turret beside it and the gap as they are now.
local function trap_seen(q)
  local book=q.base.book
  book.cards,book.defenses={},{}
  q.goal=card(q,224,0,1,0)
  local turret=q.s.find_entity('gun-turret',at(q.o,228,8)) or build(q.s,'gun-turret',at(q.o,228,8))
  turret.health=turret.max_health
  book.defenses={{id=turret.unit_number,name=turret.name,type=turret.type,position={x=turret.position.x,y=turret.position.y},
    reach=18,seen=game.tick}}
  book.weak_points={{id='gap',position=at(q.o,GAP,0),span=30,seen=game.tick}}
  q.wave=adopted(q,'small-biter',16,game.tick)
  q.units,q.row=q.wave.group.members,{way=q.wave.way and round(q.wave.way.position.x-q.o.x),near=1000}
  q.m.waves[#q.m.waves+1]=q.row
end

function trap.setup(q)
  q.o,q.m.waves={x=4000,y=4000},{}
  q.s=prepare(q.o,-64,-160,288,160)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  for y=-24,23 do
    if y<-3 or y>2 then build(q.s,'stone-wall',at(q.o,GAP+.5,y+.5)) end
  end
  for x=GAP+1,GAP+15 do
    for _,y in ipairs{-24,23} do build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
  end
  for i=1,GUNS do build(q.s,'gun-turret',at(q.o,GAP+10,4*i-2*GUNS-2)).insert{name='firearm-magazine',count=200} end
  trap_seen(q)
end

function trap.update(q,tick)
  local wave,row,book=q.wave,q.row,q.base.book
  for _,u in ipairs(q.goal.valid and q.units or {}) do
    if u.valid then row.near=math.min(row.near,math.sqrt((u.position.x-q.o.x-GAP)^2+(u.position.y-q.o.y)^2)) end
  end
  if waves.state().records[wave.id] then return end
  local n=#q.m.waves
  row.near,row.ended,row.phase,row.razed,row.traps=round(row.near),tick-q.start,wave.phase,not q.goal.valid,#(book.traps or {})
  expect(q,#(book.traps or {})==(n<2 and 0 or 1),'after wave '..n..' the base knows '..#(book.traps or {})..' traps')
  if n<=2 then expect(q,row.near<4 and row.way==GAP and row.phase=='dead','wave '..n..' did not die in the gap')
  -- The wave holds 24 tiles before the trap, and its units stand some tiles apart.
  else
    expect(q,row.near>traps.radius-8 and not row.way and row.razed,'wave '..n..' came as near as '..row.near..' to the trap')
    expect(q,row.phase=='done' and #book.cards==0,'wave '..n..' did not come home with its notes')
  end
  if n==TRAPPED then
    q.m.trap={lost=round(book.traps[1].lost),old=tick-book.traps[1].seen}
    return finish(q)
  end
  for _,u in ipairs(q.units) do
    if u.valid then u.destroy() end
  end
  if n==3 then
    book.traps[1].seen=book.traps[1].seen-200000
    book.deaths,book.lost_ways={},nil
  end
  trap_seen(q)
end

-- far -----------------------------------------------------------------------

-- A trap 60 tiles from the nest, and the target 300: the way round the trap is one order
-- that takes longer than the 3,600 ticks of a short one. The wave arrives, razes the
-- target and comes home round the trap.
local far={limit=20000}
variants.far=far

function far.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-256,352,256)
  q.base=base_with_card(q,300)
  q.goal=seen_turret.find(q.base.book.cards[1].id,{name='assembling-machine-1',position=at(q.o,300,0),surface='nauvis'})
  traps.file(q.base.book,at(q.o,60,0),8,game.tick)
  q.wave=adopted(q,'fed-artillery-spitter-1',10,game.tick)
  q.units,q.m.near,q.m.slots=q.wave.group.members,1000,q.wave.slots
end

function far.update(q,tick)
  local wave=q.wave
  -- Before it holds, the wave gathers near the nest.
  for _,u in ipairs(wave.phase~='staging' and q.units or {}) do
    if u.valid then q.m.near=math.min(q.m.near,math.sqrt((u.position.x-q.o.x-60)^2+(u.position.y-q.o.y)^2)) end
  end
  if wave.phase=='dispatched' and not q.m.patience then
    q.m.patience,q.m.left,q.m.plan=wave.patience,tick-q.start,wave.plan
    q.m.staging={x=round(wave.corridor.staging.x-q.o.x),y=round(wave.corridor.staging.y-q.o.y)}
  end
  if not q.goal.valid and not q.m.razed then q.m.razed=tick-q.start end
  if waves.state().records[wave.id] then return end
  q.m.near,q.m.ended,q.m.phase,q.m.stale=round(q.m.near),tick-q.start,wave.phase,waves.state().released.stale
  expect(q,q.m.razed and not q.m.stale,'the wave did not get to the target')
  expect(q,q.m.patience and q.m.patience>waves.stale_ticks,'its order had no longer time: '..tostring(q.m.patience))
  -- Its line keeps the 24 tiles. The group cuts the first corner by some 3, and a unit walks
  -- 5 beside it; straight on they would meet the trap itself.
  expect(q,q.m.near>traps.radius/2,'it came as near as '..q.m.near..' to the trap')
  expect(q,q.m.phase=='done' and #q.base.book.cards==0,'it did not come home with its notes: '..q.m.phase)
  finish(q)
end

-- hole ----------------------------------------------------------------------

-- A closed wall with two turrets well behind it. The first wave opens it and comes home. The
-- next one is sent through that hole, comes in there, and destroys what was built
-- inside since. Then the wall is closed again: the third sees it and goes on without it.
local hole={limit=40000}
variants.hole=hole
local LINE=176

local function walls_of(q) return q.s.find_entities_filtered{name='stone-wall'} end

local function hole_next(q)
  local book=q.base.book
  book.cards,book.defenses={},{}
  q.goal=card(q,208,0,1,0)
  -- Nearer than 24 tiles they would stand at the hole again, and it would be none.
  for i,y in ipairs{-16,16} do
    local p=at(q.o,LINE+20,y)
    local turret=q.s.find_entity('gun-turret',p) or build(q.s,'gun-turret',p)
    turret.insert{name='firearm-magazine',count=10}
    book.defenses[i]={id=turret.unit_number,name=turret.name,type=turret.type,position={x=p.x,y=p.y},reach=18,seen=game.tick}
  end
  q.walls=#walls_of(q)
  q.wave=adopted(q,'medium-biter',24,game.tick)
  q.row={breaches=#(book.breaches or {})}
  q.m.waves[#q.m.waves+1]=q.row
end

function hole.setup(q)
  q.o,q.m.waves={x=4000,y=4000},{}
  q.s=prepare(q.o,-64,-96,288,96)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  for x=LINE,264 do
    for _,y in ipairs{-40,40} do build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
  end
  for y=-39,39 do
    for _,x in ipairs{LINE,264} do build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
  end
  q.all={}
  for i,e in ipairs(walls_of(q)) do q.all[i]={x=e.position.x,y=e.position.y} end
  hole_next(q)
end

-- The breaches of the wall that the list holds.
local function holes(list)
  local found={}
  for _,b in ipairs(list or {}) do
    if b.type=='wall' then found[#found+1]=b end
  end
  return found
end

function hole.update(q,tick)
  local wave,row,book=q.wave,q.row,q.base.book
  if wave.inside and not row.inside then
    row.inside={x=round(wave.inside.position.x-q.o.x),y=round(wave.inside.position.y-q.o.y),tick=tick-q.start}
  end
  if wave.way and not row.way then row.way=round(wave.way.position.y-q.o.y) end
  if #q.m.waves==3 and not row.saw then
    local shut=true
    for _,b in ipairs(holes(book.breaches)) do shut=shut and intel.closed(notes.of(wave),b)~=nil end
    if shut then
      row.saw,row.offered=tick-q.start,0
      for _,w in ipairs(order.weak_points(q.base,wave,wave.target,order.seen(storage.fed_combat,wave),tick)) do
        if math.abs(w.x-q.o.x-LINE)<2 then row.offered=row.offered+1 end
      end
    end
  end
  if waves.state().records[wave.id] then return end
  local n=#q.m.waves
  row.ended,row.phase,row.razed,row.fell=tick-q.start,wave.phase,not q.goal.valid,q.walls-#walls_of(q)
  expect(q,row.razed and wave.phase=='done','wave '..n..' ended as '..wave.phase..' with the target '..(row.razed and 'gone' or 'standing'))
  expect(q,#holes(book.breaches)>0,'the base knows no hole after wave '..n)
  if n==1 then
    expect(q,row.fell>0 and not row.way,'the first wave found a way in')
    q.first=holes(book.breaches)[1]
  elseif n==2 then
    expect(q,row.way and math.abs(row.way-(q.first.position.y-q.o.y))<=4,'the second wave was not sent through the hole')
    expect(q,row.inside and math.abs(row.inside.y-(q.first.position.y-q.o.y))<=4,'the second wave did not come in through it')
    for _,p in ipairs(q.all) do
      if not q.s.find_entity('stone-wall',p) then build(q.s,'stone-wall',p) end
    end
    q.closed=tick
  else
    expect(q,row.saw and row.offered==0 and not row.way,'the third wave plans with a hole it saw closed')
    expect(q,row.fell>0,'the third wave came in without a hole')
    for _,b in ipairs(holes(book.breaches)) do expect(q,b.tick>q.closed,'the base still knows the hole that was closed') end
    return finish(q)
  end
  hole_next(q)
end

-- behind --------------------------------------------------------------------

-- The closed wall has a hole its base knows, and the target with one turret lies so far
-- behind it that the waves stage behind the wall. One wave was lost at the hole. The next
-- is inside as it leaves its staging point, and what it destroys counts for the hole. So it
-- is for a small wave that holds there while a larger one is on its way, and goes on with it.
local staged={limit=40000}
variants.behind=staged

local function staged_next(q)
  local book=q.base.book
  book.cards,book.defenses,book.traps,book.lost_ways={},{},nil,nil
  book.breaches={{position=at(q.o,LINE+.5,.5),tick=game.tick,type='wall',near={}}}
  traps.lose(book,book.breaches[1].position,0,5,game.tick)
  -- The turret that the first wave killed calls nobody.
  breach.state().queue={}
  q.goal=card(q,248,0,1,1)
  q.row={phases={}}
  q.m.waves[#q.m.waves+1]=q.row
  q.wave=adopted(q,'medium-biter',#q.m.waves==1 and 24 or 10,game.tick)
end

function staged.setup(q)
  q.o,q.m.waves={x=4000,y=4000},{}
  q.s=prepare(q.o,-64,-96,320,96)
  local nest=build(q.s,'biter-spawner',q.o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base')
  for x=LINE,288 do
    for _,y in ipairs{-40,40} do build(q.s,'stone-wall',at(q.o,x+.5,y+.5)) end
  end
  for y=-39,39 do
    if math.abs(y)>2 then build(q.s,'stone-wall',at(q.o,LINE+.5,y+.5)) end
    build(q.s,'stone-wall',at(q.o,288.5,y+.5))
  end
  q.walls=#walls_of(q)
  staged_next(q)
end

function staged.update(q,tick)
  local wave,row,book,n=q.wave,q.row,q.base.book,#q.m.waves
  if row.phases[#row.phases]~=wave.phase then row.phases[#row.phases+1]=wave.phase end
  if n==2 then followed(q,20,tick) end
  if wave.phase=='holding' and not row.held then
    row.held={tick=tick-q.start,x=round(wave.group.position.x-q.o.x),inside=wave.inside~=nil}
  end
  if wave.phase=='merged' then q.wave,row.merged=q.other,tick-q.start return end
  if wave.phase=='dispatched' and not row.left then
    row.left={tick=tick-q.start,x=round(wave.group.position.x-q.o.x),slots=wave.slots,plan=wave.plan}
    row.inside=wave.inside and {x=round(wave.inside.position.x-q.o.x),y=round(wave.inside.position.y-q.o.y),
      beside=wave.inside.beside,slots=wave.inside.slots}
  end
  if waves.state().records[wave.id] then return end
  row.ended,row.phase,row.razed=tick-q.start,wave.phase,not q.goal.valid
  row.traps,row.lost_ways,row.fell=#(book.traps or {}),#(book.lost_ways or {}),q.walls-#walls_of(q)
  expect(q,row.left and row.left.x>LINE+3,'wave '..n..' did not leave from behind the wall')
  expect(q,row.inside and row.inside.x==LINE+.5 and row.inside.y==.5 and not row.inside.beside and row.inside.slots==row.left.slots,
    'wave '..n..' is not inside by the hole as it leaves')
  expect(q,n==1 or row.held and row.held.x>LINE+3 and not row.held.inside and row.merged,'the second wave did not merge where it held')
  expect(q,row.razed and row.phase=='done','wave '..n..' ended as '..row.phase)
  expect(q,wave.inside and wave.inside.razed and row.traps==0 and row.lost_ways==0,'what wave '..n..' destroyed does not count for the hole')
  if n==2 then return finish(q) end
  staged_next(q)
end

-- held ----------------------------------------------------------------------

-- The wave's target gets back at once what it loses. The wave gives it up and razes the
-- chest beside it. Then nothing else is left, and it goes at the target again and gives it
-- up again, until the player takes it away. The wave comes home, and the next one of its
-- base goes elsewhere, though the target stands again.
local held={limit=12000}
variants.held=held
-- More than the 1,200 ticks after which the wave gives the target up once more.
local AGAIN=1500

function held.setup(q)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-64,224,224)
  q.base=base_with_card(q,128)
  q.base.book.defenses={}
  q.goal=q.s.find_entity('assembling-machine-1',at(q.o,128,0)) or q.s.find_entities_filtered{name='assembling-machine-1'}[1]
  q.chest=build(q.s,'iron-chest',at(q.o,134,4))
  q.other=card(q,0,160,0,0)
  q.wave=adopted(q,'small-biter',12,game.tick)
  q.units=q.wave.group.members
  expect(q,q.wave.target.card.id==q.goal.unit_number,'the wave was sent elsewhere')
end

function held.damaged(q,event)
  if event.entity~=q.goal then return end
  local now=event.tick-q.start
  q.m.first=q.m.first or now
  if not q.chest.valid then q.m.again=q.m.again or now end
  event.entity.health=event.entity.max_health
end

function held.update(q,tick)
  local wave,own=q.wave,next(notes.of(q.wave).unreachable or {})
  if own and not q.m.noted then
    q.m.noted=tick-q.start
    expect(q,not next(q.base.book.unreachable or {}),'the base knew it before the wave was back')
  end
  if q.m.again and not q.m.taken and tick-q.start>=q.m.again+AGAIN then
    q.m.taken=tick-q.start
    expect(q,wave.phase=='dispatched' and q.goal.valid,'the wave is '..wave.phase..' as it fights on at the target')
    q.goal.destroy()
  end
  if waves.state().records[wave.id] then return end
  local living=0
  for _,u in ipairs(q.units) do living=living+(u.valid and 1 or 0) end
  q.m.ended,q.m.phase,q.m.living=tick-q.start,wave.phase,living
  expect(q,q.m.first and q.m.noted and q.m.noted-q.m.first>=1200 and q.m.noted-q.m.first<1500,'the wave did not give up after 1,200 ticks')
  expect(q,q.m.again and q.m.again>q.m.noted and q.m.taken and not q.chest.valid,'the wave did not go on to the chest and then back to the target')
  expect(q,wave.phase=='done' and living==#q.units,living..' of '..#q.units..' units live, the wave ended as '..wave.phase)
  expect(q,next(q.base.book.unreachable or {}),'the base did not learn of it')
  card(q,128,0,1,0)
  local after=adopted(q,'small-biter',12,tick)
  expect(q,after.target.card and after.target.card.id==q.other.unit_number,'the next wave goes for it again')
  finish(q)
end

-- joined, returned ----------------------------------------------------------

-- A base's wave is on its way to its staging point when the base's clutch is
-- ready, and calls the clutch there. All orders are the product's own.
local CLUTCH=20

local function calling(q,native)
  q.o={x=4000,y=4000}
  q.s=prepare(q.o,-64,-64,224,64)
  q.base=base_with_card(q,192)
  new_cycle(q)
  q.native=adopted(q,'fed-swarm-biter-1',native,game.tick)
  -- Its hatchlings stand beside the wave, on the way to the staging point.
  hatched(q,at(q.o,48,0),CLUTCH)
end

-- The called clutch, from the update after its call on.
local function called(q,tick)
  if q.clutch then return q.clutch end
  for _,wave in pairs(waves.state().records) do
    if wave.clutch then q.clutch=wave end
  end
  if q.clutch then
    q.m.called=tick-q.start
    expect(q,q.clutch.phase=='staging' and q.clutch.staging.x==q.native.staging.x,'the clutch does not go to its wave')
  elseif tick-q.start>600 then error('the wave called no clutch') end
end

-- The clutch waits for the wave, and the two become one of more units than
-- max_unit_group_size, which goes as two.
local joined={limit=6000}
variants.joined=joined
local NATIVE=190

function joined.setup(q) calling(q,NATIVE) end

function joined.update(q,tick)
  local clutch,native=called(q,tick),q.native
  if not clutch then return end
  if clutch.phase=='holding' then q.m.clutch_holds=q.m.clutch_holds or tick-q.start end
  if clutch.phase~='merged' and native.phase~='merged' and tick-q.start<5900 then return end
  local rows,units={},0
  for id,wave in pairs(waves.state().records) do
    rows[#rows+1]={id=id,phase=wave.phase,members=table_size(wave.members),group=#wave.group.members,slots=wave.slots}
    units=units+#wave.group.members
    expect(q,wave.phase=='dispatched','a half of the joined wave does not go')
    expect(q,table_size(wave.members)==#wave.group.members,'a half counts other units than its group has')
    expect(q,#wave.group.members<=game.map_settings.unit_group.max_unit_group_size,'a half has '..#wave.group.members..' units')
  end
  q.m.joined,q.m.waves,q.m.limit=tick-q.start,rows,game.map_settings.unit_group.max_unit_group_size
  expect(q,clutch.phase=='merged','the clutch did not join the wave')
  expect(q,not clutch.group.valid,'the clutch left its empty group')
  expect(q,#rows==2 and units==CLUTCH+NATIVE,units..' units go in '..#rows..' waves')
  finish(q)
end

-- The wave, large enough to go at once, is gone when the clutch gets to the staging point. The clutch walks
-- back, its units wait at their nest, and the base's next wave takes them along.
local returned={limit=6000}
variants.returned=returned

function returned.setup(q) calling(q,24) end

function returned.update(q,tick)
  local clutch=called(q,tick)
  if not clutch then return end
  if not q.ready then
    q.ready=clutch.clutch.ready
    for _,unit in ipairs(q.native.group.members) do unit.destroy() end
  end
  local row=storage.fed_cycle.bases[q.base.id]
  if not row.clutch or #brood.free(q.base.id,true)<CLUTCH then return end
  q.m.returned,q.m.farthest=tick-q.start,0
  for _,unit in ipairs(brood.free(q.base.id,true)) do
    local d=((unit.position.x-q.o.x)^2+(unit.position.y-q.o.y)^2)^.5
    q.m.farthest=math.max(q.m.farthest,round(d))
  end
  expect(q,clutch.phase=='done' and not clutch.group.valid and next(waves.state().records)==nil,'the clutch is still a wave')
  expect(q,row.clutch.ready==q.ready,'the wait of the clutch began anew')
  expect(q,q.m.farthest<=32,'a unit of the clutch waits '..q.m.farthest..' tiles from its nest')
  local wave=adopted(q,'fed-swarm-biter-1',5,tick)
  expect(q,#wave.group.members==CLUTCH+5 and not row.clutch,'the next wave goes with '..#wave.group.members..' units')
  finish(q)
end

-- ends ----------------------------------------------------------------------

-- A script takes the group of a living wave away (ruling T37-14): the living units go on
-- in a new one to where the wave was sent, whole or after a death, with a support group
-- too; the second time within 600 ticks they walk home, and all end at their end (done).
-- A wave that dies to the last unit is a loss. Every death counts once for the sector
-- the wave was sent to.
local ends={limit=9000}
variants.ends=ends
local ENDS={{'whole',0,'done'},{'after_a_loss',1,'done'},{'chain',0,'done'},{'twice',0,'done'},{'died',5,'destroyed'}}
local SIZE=5

function ends.setup(q)
  local o={x=4000,y=4000}
  local s=prepare(o,-64,-64,128,64)
  q.o,q.s,q.i=o,s,0
  local nest=build(s,'biter-spawner',o,'enemy')
  engagements.on_spawned{entity=nest,tick=game.tick}
  q.base=assert(bases.of(storage.fed_combat,nest),'the nest has no base').id
end

local function trace(kind)
  return function(q,event)
    local wave=q.wave
    if not wave then return end
    local unit=event.unit or event.entity
    if unit and not q.own[unit.unit_number] then return end
    if not unit and event.registration_number~=q.registration then return end
    q.trace[#q.trace+1]=kind..(event.group and (event.group.valid and ' from the group' or ' from a group gone') or '')
  end
end
ends.removed,ends.died,ends.destroyed=trace('removed'),trace('died'),trace('destroyed')

local function ends_next(q,tick)
  q.i=q.i+1
  local row=ENDS[q.i]
  if not row then return finish(q) end
  local list={}
  for i=1,SIZE do list[i]=row[1]=='chain' and i>3 and 'small-spitter' or 'small-biter' end
  local group=group_at(q.s,at(q.o,32,0),list)
  local wave=waves.register(group,q.base,tick)
  wave.phase,wave.dispatch_slots,wave.sent='dispatched',wave.slots,true
  wave.target={kind='sector',sector='loss:'..row[1],goal=at(q.o,90,0)}
  wave.steps={orders.leg(wave,at(q.o,90,0),'none')}
  q.wave,q.own,q.trace,q.begin,q.registration,q.far=wave,{},{},tick,wave.registration,0
  q.units=group.members
  for _,u in ipairs(q.units) do q.own[u.unit_number]=true end
  if row[1]=='chain' then chain.split(storage.fed_waves,wave,tick) end
  waves.advance(wave,tick)
end

-- The group goes, and the next check forms it anew.
local function ends_take(q,wave,name,deaths)
  if not expect(q,wave.group.valid and table_size(wave.members)==SIZE-deaths,name..': the wave is not whole before its group goes') then return end
  if wave.support then wave.support.group.destroy() end
  wave.group.destroy()
end

function ends.update(q,tick)
  if not q.wave then return ends_next(q,tick) end
  local row,wave,age=ENDS[q.i],q.wave,tick-q.begin
  local name,deaths,outcome=row[1],row[2],row[3]
  for _,u in ipairs(q.units) do
    if u.valid then q.far=math.max(q.far,u.position.x-q.o.x) end
  end
  if age==30 then
    for i=1,deaths do q.units[i].die('player') end
  elseif (age==60 or age==120 and name=='twice') and deaths<SIZE then ends_take(q,wave,name,deaths)
  elseif (age==90 or age==150 and name=='twice') and deaths<SIZE then
    local joined=0
    for _,u in ipairs(q.units) do joined=joined+(u.valid and u.commandable.parent_group==wave.group and 1 or 0) end
    expect(q,waves.state().records[wave.id]==wave and wave.group.valid and joined==SIZE-deaths and wave.slots==SIZE-deaths,
      name..': '..joined..' units stand in the new group')
    expect(q,wave.group.command and wave.group.state==defines.group_state.moving,name..': the new group does not walk')
    expect(q,wave.phase==(age==150 and 'home' or 'dispatched'),name..': the wave is '..wave.phase)
  elseif age>=60 and not waves.state().records[wave.id] or age==1500 then
    local living=0
    for _,u in ipairs(q.units) do living=living+(u.valid and 1 or 0) end
    local outcomes=waves.status().cycle.outcomes
    local loss=losses.count(storage.fed_combat,q.base,'loss:'..name,tick)
    q.m[name]={events=q.trace,living=living,outcomes=outcomes,loss=round(loss),far=round(q.far),ended=age}
    expect(q,not waves.state().records[wave.id],name..': the wave kept its record')
    expect(q,living==SIZE-deaths,name..': '..living..' units live')
    if living>0 then expect(q,(q.far>80)==(name~='twice'),name..': the wave came to '..round(q.far)..' of 90') end
    q.before=q.before or {}
    for _,kind in ipairs{'done','destroyed'} do
      local n=(outcomes[kind] or 0)-(q.before[kind] or 0)
      expect(q,n==(kind==outcome and 1 or 0),name..': '..n..' waves ended as '..kind)
    end
    q.before=outcomes
    -- The memory decays by a few hundredths until here.
    expect(q,math.abs(loss-deaths)<0.1,name..': the base counts '..loss..' of '..deaths..' deaths')
    for _,u in ipairs(q.units) do
      if u.valid then u.destroy() end
    end
    q.wave=nil
  end
end

-- events --------------------------------------------------------------------

local function current()
  local q=storage.qa_engine_calls
  if q and not q.done then return q,variants[q.variant] end
end

-- The product's handler goes on and the scenario listens after it.
for name,key in pairs{on_unit_group_finished_gathering='gathered',on_ai_command_completed='completed',
  on_object_destroyed='destroyed',on_entity_damaged='damaged',on_entity_died='died',on_unit_added_to_group='added',
  on_unit_removed_from_group='removed'} do
  local id=defines.events[name]
  local product,filters=script.get_event_handler(id),script.get_event_filter(id)
  script.on_event(id,function(event)
    product(event)
    local q,row=current()
    if q and row[key] then row[key](q,event) end
  end,filters)
end

script.on_nth_tick(1,function(event)
  local name=script.test_arg
  if not name or event.tick<60 then return end
  local tick=event.tick
  local q=storage.qa_engine_calls
  if not q then
    local row=assert(variants[name],NAME..': unknown variant '..tostring(name))
    q={variant=name,start=tick,m={},failures={}}
    storage.qa_engine_calls=q
    row.setup(q)
    return
  end
  if q.done then return end
  variants[q.variant].update(q,tick)
  if not q.done and tick-q.start>=variants[q.variant].limit then
    expect(q,false,'timed out'..(q.stage and ' in stage '..q.stage or ''))
    finish(q)
  end
end)
