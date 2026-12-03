-- Adoption (spec 5.2.1): which gathered groups become waves, the recon guard,
-- the wave's base and least-recently-witnessed eviction. Vanilla groups are
-- stubs whose native command destination errors when read.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,finished=4}
defines.compound_command={return_last=2}
f.enemy.name='enemy'
f.map.peaceful_mode=false
-- Waves read the evolution for their target size.
f.enemy.get_evolution_factor=function() return 0 end
-- An adopted wave gets its first order at once; a flat field gives its trail march a first leg.
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
dofile('qa/lua/roles_fixture.lua').install(prototypes)
local waves=require('campaign.waves')
local adoption=require('campaign.wave_adoption')
local engagements=require('field.engagements')
local registry=require('field.nest_registry')
local bases=require('field.bases')
local s=engagements.state()

local function nest(x,y)
  local n=f.entity('unit-spawner','biter-spawner',x,y or 0,f.enemy)
  return n
end

-- A unit leaves its group when it is given a command; a group command joins it.
-- As in the engine, a vanilla group's members read back as a fresh array.
local function unit(home,name)
  local u=f.guard(home,name or 'small-biter')
  u.commandable.set_command=function(c)
    local old=u.commandable.parent_group
    if old then
      local list=rawget(old,'list') or old.members
      for i,e in ipairs(list) do if e==u then table.remove(list,i) break end end
      u.commandable.parent_group=nil
    end
    u.commandable.command=c
    if c.type==defines.command.group then c.group.add_member(u) end
  end
  return u
end

local next_group=500
local function vanilla(members,options)
  next_group=next_group+1
  options=options or {}
  local command=setmetatable({type=options.command or defines.command.attack_area},
    {__index=function(_,k) if k=='destination' then error('the native command destination was read') end end})
  local g=setmetatable({unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,
    surface=f.map,position=options.position or {x=0,y=0},command=command,spawner=options.spawner,list={table.unpack(members)}},
    {__index=function(t,k) if k=='members' then return {table.unpack(rawget(t,'list'))} end end})
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid=false end
  g.add_member=function(u) u.commandable.parent_group=g g.list[#g.list+1]=u end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end

local function gathered(g,tick)
  game.tick=tick or game.tick
  waves.on_gathered{group=g,tick=game.tick}
  return waves.state().records[g.unique_id]
end

local home=nest(0,0)
local options={enabled=true,recruitment='free-units',reference=false}

-- Adopted: valid, a unit group, force enemy, on Nauvis, not script-driven, no
-- expansion command, the Director on with free units, not reference, not
-- peaceful, not a simulation. Each condition alone keeps the group vanilla.
do
  local g=vanilla{unit(home),unit(home)}
  assert(adoption.eligible(g,options)==true)
  local cases={
    {'invalid',function(x) x.valid=false end},
    {'not_group',function(x) x.is_unit_group=false end},
    {'force',function(x) x.force={name='player'} end},
    {'surface',function(x) x.surface={name='vulcanus',index=2,peaceful_mode=false} end},
    {'script',function(x) x.is_script_driven=true end},
    {'expansion',function(x) x.command={type=defines.command.build_base} end},
    {'disabled',nil,{enabled=false,recruitment='free-units'}},
    {'disabled',nil,{enabled=true,recruitment='none'}},
    {'reference',nil,{enabled=true,recruitment='free-units',reference=true}},
    {'peaceful',function() f.map.peaceful_mode=true end},
    {'simulation',function() game.simulation={} end},
  }
  for _,case in ipairs(cases) do
    local x=vanilla{unit(home)}
    if case[2] then case[2](x) end
    local ok,reason=adoption.eligible(x,case[3] or options)
    assert(ok==false and reason==case[1],'expected '..case[1]..', got '..tostring(reason))
    f.map.peaceful_mode,game.simulation=false,nil
  end
  local wave=gathered(g,10)
  assert(wave and wave.group==g and table_size(wave.members)==2 and wave.adopted==10,'an eligible group was not adopted')
  settings.global['fed-reference-mode'].value=true
  assert(not gathered(vanilla{unit(home)},11),'reference mode adopted a group')
  settings.global['fed-reference-mode'].value=false
  assert(not gathered(vanilla({unit(home)},{command=defines.command.build_base}),12),'an expansion party was adopted')
end
print('PASS a gathered vanilla group is adopted only when every condition holds')

-- Every scout tier is recon by its fed-roles row, the one scout predicate the
-- Director shares, and never joins a wave; a group of scouts alone is not
-- adopted, while vanilla and role fighters stay in the wave.
do
  local scouts={}
  for tier=1,5 do scouts[tier]=unit(home,'fed-scout-biter-'..tier) end
  local ok,reason=adoption.eligible(vanilla(scouts),options)
  assert(not ok and reason=='recon','a group of scouts was eligible')
  local fighter,tank=unit(home),unit(home,'fed-tank-biter-3')
  local mixed={fighter,tank}
  for tier=1,5 do mixed[#mixed+1]=unit(home,'fed-scout-biter-'..tier) end
  local g=vanilla(mixed)
  local wave=gathered(g,20)
  assert(wave and table_size(wave.members)==2 and wave.members[fighter.unit_number] and wave.members[tank.unit_number],
    'a scout joined a wave or a fighter was kept out')
  for i=3,7 do
    assert(mixed[i].commandable.parent_group==nil and mixed[i].commandable.command,'a scout stayed in the wave')
  end
end
print('PASS every scout tier is kept out of waves')

-- Recon guard: a pledged escort, a relay member holding a script command and a
-- unit of a script-driven party are kept out; the pledged ones get a group
-- command back to their party's group in the same tick, also when the engine
-- adds them to a vanilla group later.
do
  local escort,relay,fighter=unit(home),unit(home),unit(home)
  local party=f.map.create_unit_group{position={x=5,y=0},force=f.enemy}
  local raid=f.map.create_unit_group{position={x=9,y=0},force=f.enemy}
  s.missions={[party.unique_id]={id=party.unique_id,group=party,recruits={[escort.unit_number]=true}}}
  s.operations={[raid.unique_id]={id=raid.unique_id,group=raid,recruits={[relay.unit_number]=true}}}
  relay.commandable.command={type=defines.command.go_to_location,destination={x=40,y=0}}
  local g=vanilla{escort,relay,fighter}
  local wave=gathered(g,30)
  assert(wave and table_size(wave.members)==1 and wave.members[fighter.unit_number],'a recon unit joined the wave')
  assert(escort.commandable.parent_group==party and escort.commandable.command.type==defines.command.group
    and escort.commandable.command.group==party,'the pledged escort was not returned to its party')
  assert(relay.commandable.parent_group==raid and relay.commandable.command.group==raid,'the relay member was not returned')
  -- A unit already in a script-driven party group stays there untouched.
  local member=unit(home)
  party.add_member(member)
  local before=member.commandable.command
  assert(adoption.guard(member,31,waves.is_wave)==true and member.commandable.command==before and member.commandable.parent_group==party)
  -- The engine adds a pledged unit to a gathering vanilla group.
  local gathering=vanilla{unit(home)}
  gathering.add_member(escort)
  waves.unit_added{group=gathering,unit=escort,tick=32}
  assert(escort.commandable.parent_group==party,'unit_added left a pledged unit in a vanilla group')
  -- An ordinary unit joining a wave is tracked.
  local extra=unit(home)
  g.add_member(extra)
  waves.unit_added{group=g,unit=extra,tick=33}
  assert(wave.members[extra.unit_number] and not adoption.guard(extra,33,waves.is_wave))
  s.missions,s.operations={},{}
end
print('PASS recon units go back to their party in the same tick and never join a wave')

-- A pledged unit whose party group is gone leaves as a free unit: a scout is
-- released to its nest, another unit stands briefly and is then idle; neither
-- joins the wave.
do
  local orphan,scout,fighter=unit(home),unit(home,'fed-scout-biter-2'),unit(home)
  local lost=f.map.create_unit_group{position={x=5,y=0},force=f.enemy}
  local id=lost.unique_id
  lost.destroy()
  s.missions={[id]={id=id,group=lost,
    recruits={[orphan.unit_number]=true,[scout.unit_number]=true}}}
  local wave=gathered(vanilla{orphan,scout,fighter},34)
  assert(wave and table_size(wave.members)==1 and wave.members[fighter.unit_number],'an orphaned recruit joined the wave')
  local c=orphan.commandable.command
  assert(not orphan.commandable.parent_group and c.type==defines.command.stop and c.ticks_to_wait==adoption.free_ticks,
    'an orphaned recruit was not freed')
  assert(not scout.commandable.parent_group and scout.commandable.command.type==defines.command.stop,
    'an orphaned scout was not released to its nest')
  -- The freed recruit is no longer pledged to the vanished party: the next
  -- gathering group takes it as an ordinary unit.
  local recruitment=require('field.recruitment')
  assert(not recruitment.pledged(orphan.unit_number) and not recruitment.pledged(scout.unit_number),
    'a freed recruit stayed pledged to its vanished party')
  local next_wave=gathered(vanilla{orphan,unit(home)},35)
  assert(next_wave and next_wave.members[orphan.unit_number],'a freed recruit was freed again at the next gathering')
  s.missions={}
end
print('PASS a recruit whose party is gone leaves the gathered group as a free unit')

-- Outside Director command (reference mode here) the guard leaves the units
-- the engine adds to vanilla groups alone.
do
  local escort,scout=unit(home),unit(home,'fed-scout-biter-1')
  local party=f.map.create_unit_group{position={x=5,y=0},force=f.enemy}
  s.missions={[party.unique_id]={id=party.unique_id,group=party,recruits={[escort.unit_number]=true}}}
  settings.global['fed-reference-mode'].value=true
  local gathering=vanilla{unit(home)}
  for _,u in ipairs{escort,scout} do
    gathering.add_member(u)
    waves.unit_added{group=gathering,unit=u,tick=35}
    assert(u.commandable.parent_group==gathering and u.commandable.command==nil,'reference mode moved a unit')
  end
  settings.global['fed-reference-mode'].value=false
  s.missions={}
end
print('PASS the recon guard stays off while the Director does not command')

-- Base: the group's spawner is registered; with none, the nearest spawner
-- within 32 tiles of the gathering position; the wave's base is the nearest
-- anchor within 64 tiles, or none.
do
  local west,east=nest(1000,0),nest(1040,0)
  local wave=gathered(vanilla({unit(west)},{spawner=west,position={x=1030,y=0}}),40)
  local west_base=assert(bases.of(s,west),'the group spawner was not registered')
  assert(not s.index[east.unit_number],'a spawner other than the group spawner was registered')
  registry.remember(s,east,40)
  local east_base=bases.of(s,east)
  assert(east_base~=west_base)
  wave=gathered(vanilla({unit(west)},{spawner=west,position={x=1030,y=0}}),41)
  assert(wave.base==east_base.id,'the wave did not take the nearest anchor')
  local near,far=nest(2010,0),nest(2020,0)
  local outside=nest(2040,0)
  wave=gathered(vanilla({unit(near)},{position={x=2000,y=0}}),42)
  assert(s.index[near.unit_number] and not s.index[far.unit_number] and not s.index[outside.unit_number],
    'the nearest spawner within 32 tiles was not the one registered')
  assert(wave.base==bases.of(s,near).id)
  wave=gathered(vanilla({unit(home)},{position={x=5000,y=0}}),43)
  assert(wave and wave.base==nil,'a wave 64 tiles from every anchor kept a base')
end
print('PASS the wave registers its spawner and takes the nearest base within 64 tiles')

-- Eviction on a full registry removes the least recently witnessed entry and
-- skips members of a base with a live wave, an active mission or a card
-- younger than report_ticks.
do
  storage.fed_combat=nil
  storage.fed_waves=nil
  s=engagements.state()
  local nests={}
  for i=1,registry.limit do
    nests[i]=nest(10000+100*i,0)
    registry.remember(s,nests[i],0)
    registry.witness(s,nests[i].unit_number,i)
  end
  local function base_id(i) return bases.of(s,nests[i]).id end
  game.tick=20000
  gathered(vanilla({unit(nests[1])},{spawner=nests[1],position=nests[1].position}),game.tick)
  assert(waves.state().records[next_group].base==base_id(1))
  s.missions={[1]={base=base_id(2)}}
  table.insert(bases.get(s,base_id(3)).book.cards,{id=77,seen=game.tick-100})
  local function arrive(x)
    local n=nest(x,0)
    registry.remember(s,n,game.tick)
    registry.witness(s,n.unit_number,game.tick)
    return n
  end
  arrive(90000)
  for i=1,3 do assert(s.index[nests[i].unit_number],'protected entry '..i..' was evicted') end
  assert(not s.index[nests[4].unit_number],'the least recently witnessed unprotected entry stayed')
  arrive(90100)
  assert(not s.index[nests[5].unit_number] and s.index[nests[1].unit_number])
  -- The protected entries the walk passed moved behind the newest entry, so
  -- the wave's base goes in its turn, within one pass over the queue.
  waves.dissolve_all('disabled')
  s.missions={}
  local inserts=0
  while s.index[nests[1].unit_number] and inserts<registry.limit do
    inserts=inserts+1
    arrive(90200+100*inserts)
  end
  assert(not s.index[nests[1].unit_number],'a base kept its protection after its wave went')
  s.missions={}
end
print('PASS eviction removes the least recently witnessed entry outside live waves, missions and fresh cards')
