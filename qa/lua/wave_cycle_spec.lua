-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7 in-flight
-- assaults): a base's cycle runs from one dispatched wave to the next. At
-- dispatch the base asks the next cycle's composition and buys its clutch at
-- once; the clutch hatches ahead, holds at the base's staging point and joins
-- the next adopted wave, or goes alone when no vanilla group of the base
-- gathers within its hold window, or within three when it is below the target
-- size. The 0.20 assault start rule is gone.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name,f.enemy.index='enemy','player',2
local evolution=0
f.enemy.get_evolution_factor=function() return evolution end
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
-- Vanilla big biters take 2 slots (2.1.25), small biters 1; a clutch pays
-- 1 credit for a small biter and 3 for a big one. The swarm and runner of
-- tier 1 are role units the swarm may field, so a front's Flood can be
-- bought; each costs 1 credit and, in this fixture, takes 1 slot.
-- Fairness is stubbed; role_fairness_spec runs it on a built supply graph.
prototypes.mod_data={['fed-roles']={data={units={['small-biter']={role='biter',tier=1,slots=1,price=1,evolution=0},
  ['big-biter']={role='biter',tier=3,slots=2,price=3,evolution=.5},
  ['fed-swarm-biter-1']={role='swarm',tier=1,chassis='biter',slots=1,price=1,evolution=0},
  ['fed-runner-biter-1']={role='runner',tier=1,chassis='biter',slots=1,price=1,evolution=0}}}}}
local fielded={['swarm-1']=true,['runner-1']=true}
package.loaded['campaign.brood_technology']={allowed=function() return fielded end,kept=function() return fielded end}
prototypes.entity['small-biter'].speed=.2
prototypes.entity['big-biter']={speed=.15}
storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})

local SMALL={unit='small-biter',spawn_points={{evolution_factor=0,weight=.3},{evolution_factor=.6,weight=0}}}
local BIG={unit='big-biter',spawn_points={{evolution_factor=.5,weight=0},{evolution_factor=1,weight=.4}}}

-- Groups as the engine keeps them: every command is logged, add_member moves
-- a unit, destroy() only unlinks. Script groups are made the same way.
local next_group=700
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
  end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    if old then
      for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local made={}
f.map.create_unit_group=function(q)
  local g=group_of({},q.position.x,q.position.y)
  g.is_script_driven=true
  made[#made+1]=g
  return g
end
-- Hatchlings stand at their nest as the brood leaves them.
f.map.create_entity=function(q)
  local u=f.entity('unit',q.name,q.position.x,q.position.y,q.force)
  u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  return u
end

local waves=require('campaign.waves')
local cycle=require('campaign.wave_cycle')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local decisions=require('campaign.wave_decisions')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local born=require('campaign.brood_units')
local session=require('inference.map_session')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
home.prototype.result_units={SMALL,BIG}
home.prototype.spawn_cooldown={min=360,max=150}
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
-- The scout nursery is the first nest of the origin window: the home nest.
s.offer=1
bases.migrate(s)
local base=bases.of(s,home)

local asked=0
local compose=decisions.composition
decisions.composition=function(...) asked=asked+1 return compose(...) end

local function units(x,y,count,name)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x,y,f.enemy)
    u.commandable,u.ai_settings={},{join_attacks=true,allow_try_return_to_spawner=true}
    list[i]=u
  end
  return list
end
local function vanilla(x,y,count,name) return group_of(units(x,y,count,name),x,y) end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
local function rules()
  local r=budget.rules(map_rules.get())
  r.model_missions=true
  return r
end
local function gathered(g,tick)
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return waves.state().records[g.unique_id]
end
local function complete(g,tick)
  local before=#g.log
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
  assert(not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
end
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
-- The 60-tick work as control does it: the brood hatches, then the cycle
-- and the waves decide under the budget's pause.
local function minute(tick)
  game.tick=tick
  storage.fed_director.income_tick=tick
  local r=rules()
  brood.update(tick,r,home)
  local paced=budget.wave_rules(storage.fed_director,r,tick)
  cycle.update(s,tick,paced)
  waves.decide(tick,paced)
end
local function card(id,x,y,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 0,purpose_rank=1}
end
local function gun(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0} end
local function reset(o)
  o=o or {}
  waves.dissolve_all('disabled')
  storage.fed_cycle,storage.fed_brood,storage.fed_assaults=nil,nil,nil
  settings.global['fed-difficulty'].value=o.difficulty or 'medium'
  evolution=o.evolution or 0
  storage.fed_director=budget.new(0,rules())
  -- A mature colony: the bank's cap is the configured one.
  storage.fed_director.credits,storage.fed_director.grace_until,storage.fed_director.maturity=o.credits or 20,0,100
  base.book.cards,base.book.defenses,base.book.deaths=o.cards or {card(60,200,0)},o.defenses or {gun(1,180,0)},{}
  asked=0
  -- The cases take the default composition with the operation model off,
  -- unless they ask it (wave_questions_spec covers the questions).
  -- No plan question either (plan_questions_spec).
  storage.fed_link.roles.operation,storage.fed_link.roles.tactic=o.model and 'ready' or 'off','off'
  storage.fed_link.pending,storage.fed_questions=nil,nil
  storage.fed_link.pending={}
end
-- The host's reply to the group's open question, else to the question closed
-- last, as the game reads it from a synchronized input.
local function answer(group,option,at)
  local p=storage.fed_link.pending['operation:'..group]
  session.receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role='operation',
    group=group,request=p and p.request or storage.fed_link.closed[#storage.fed_link.closed].request,
    generation=1,option=option,tick=p and p.tick,expires=p and p.expires},source_port=10,player_index=1,tick=at}
end
local function eggs() return brood.assault_eggs(base.id) end
local function clutch_waves()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
    local w=waves.state().records[id]
    if w.clutch then list[#list+1]=w end
  end
  return list
end

-- The first adopted wave of a base asks the composition once and buys the
-- second wave's clutch: min(bank, target - its size) slots within the brood
-- room, here 12 - 5 = 7 small biters from a bank of 20. The wave itself goes
-- with its nests' own mix. The clutch takes the top-ranked preset of the
-- base's front: one seen gun turret on the approach and no losses, a flood.
do
  reset()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  assert(wave.mix=='nests','the first wave did not go with its nests\' mix')
  assert(asked==1,'the first cycle asked its composition '..asked..' times')
  assert(storage.fed_cycle.bases[base.id].clutch.preset=='flood','the clutch did not take the top-ranked preset')
  assert(eggs()==7 and storage.fed_director.credits==13,'the first clutch was not sized to the gap: '..eggs())
  -- The clutch hatches the flood: swarm and runner biters 60/40.
  local hatch={}
  for _,name in ipairs(storage.fed_brood.assault_jobs[home.unit_number].units) do hatch[name]=(hatch[name] or 0)+1 end
  assert(hatch['fed-swarm-biter-1']==4 and hatch['fed-runner-biter-1']==3,'the clutch does not hatch its composition')
  -- A second wave of the same cycle buys nothing.
  gathered(vanilla(5,0,3),10)
  assert(asked==1 and eggs()==7,'a second adopted wave of the first cycle bought again')
  -- A map without a bank buys no clutch, so its base asks no composition:
  -- the question would cost a model answer for nothing.
  reset()
  storage.fed_director=nil
  gathered(vanilla(5,0,5),0)
  assert(asked==0 and eggs()==0,'a base without a bank asked its composition '..asked..' times')
end
print('PASS the first adopted wave asks the composition and buys a clutch sized to the gap')

-- The bank, the brood room (R85: the nursery keeps one scout batch of its
-- own room, 16 - 2) and the target's slots each bound the clutch.
do
  reset{credits=3}
  gathered(vanilla(5,0,5),0)
  assert(eggs()==3,'the bank did not bound the clutch: '..eggs())
  reset{credits=40,difficulty='hard',evolution=.3}
  gathered(vanilla(5,0,5),0)
  assert(eggs()==14,'the brood room did not bound the clutch: '..eggs())
  -- With no fair role unit the base takes its nests' mix. At evolution 0.9
  -- the nest hatches only 2-slot big biters: a gap of 4 slots of a target of 7
  -- takes 2 of them, at 3 credits each.
  local group=game.map_settings.unit_group
  group.max_unit_group_size=7
  fielded['swarm-1'],fielded['runner-1']=nil,nil
  reset{evolution=.9}
  gathered(vanilla(5,0,3),0)
  assert(storage.fed_cycle.bases[base.id].clutch.preset=='nests',"the clutch did not take its nests' own spawn")
  assert(eggs()==2 and storage.fed_director.credits==14,'the clutch overran the slot gap: '..eggs())
  fielded['swarm-1'],fielded['runner-1']=true,true
  -- A flood takes the gap by its own 1-slot units, not the nest's 2-slot
  -- spawn: 4 of them.
  reset{evolution=.9}
  gathered(vanilla(5,0,3),0)
  assert(eggs()==4,"the flood was sized by the nests' spawn: "..eggs())
  group.max_unit_group_size=200
end
print('PASS the bank, the brood room and the slot gap bound a clutch')

-- A clutch is never smaller than half the target size (ruling N-4), so a base
-- whose groups are larger than the target still adds the units it chose: 6 of a
-- target of 12 after a wave of 40 and after one of 10, 4 of 7 (half is 3.5). The
-- bank and the brood room bound it as before.
do
  local group=game.map_settings.unit_group
  for _,case in ipairs{{last=40,size=6},{last=10,size=6},{last=5,size=7},{last=40,max=7,size=4},{last=40,credits=2,size=2}} do
    reset{credits=case.credits}
    group.max_unit_group_size=case.max or 200
    gathered(vanilla(5,0,case.last),0)
    assert(eggs()==case.size,'after a wave of '..case.last..' the clutch holds '..eggs()..' units')
  end
  group.max_unit_group_size=200
  -- The clutch waits at the staging point, where the next large group takes it
  -- in and goes with it.
  reset()
  local first=vanilla(5,0,40)
  local a=gathered(first,0)
  arrive(first,100)
  assert(a.phase=='dispatched','a wave above its target size did not go at once')
  for tick=120,2400,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1],'the clutch did not hatch beside a large group')
  arrive(clutch.group,2430)
  local second=vanilla(5,0,40)
  local b=gathered(second,2460)
  arrive(second,2500)
  assert(b.phase=='dispatched' and b.slots==46 and #second.members==46 and b.mix=='flood' and clutch.phase=='merged',
    'a large wave did not go with its clutch')
end
print('PASS a clutch is at least half the target size, also after a larger wave')

-- The composition question (5.5.3, 5.2.13): with the operation model ready
-- the base asks its menu once per cycle and buys the clutch of the answer,
-- or of the default once the 300-tick window has passed. The clutch counts
-- as bought in the tick the cycle asked. A reply after the purchase buys
-- nothing.
do
  local function reply(option,at) answer('mix:'..base.id,option,at) end
  reset{model=true}
  local wave=gathered(vanilla(5,0,5),0)
  local row=storage.fed_cycle.bases[base.id]
  assert(asked==1 and storage.fed_link.pending['operation:mix:'..base.id],'the first cycle did not ask its composition')
  assert(row.clutch==nil and eggs()==0 and storage.fed_director.credits==20,'the clutch was bought before the answer')
  -- One question per base per cycle: another adopted wave and a dispatch
  -- of the cycle ask nothing more.
  gathered(vanilla(5,0,3),10)
  cycle.on_dispatch(s,wave,20,rules())
  assert(asked==1,'the cycle asked its composition '..asked..' times')
  -- The answer: the nests' mix, bought at the next minute of the cycle.
  reply('mix:'..base.id..':nests',40)
  minute(60)
  assert(row.order==nil and row.clutch and row.clutch.preset=='nests' and row.clutch.bought==0,
    'the answered composition was not bought for the tick the cycle asked')
  assert(eggs()==7,'the clutch was not sized to the gap: '..eggs())
  -- Without an answer the default (the top-ranked preset, a flood) is
  -- bought once the window has passed, and a late reply buys nothing.
  reset{model=true}
  gathered(vanilla(5,0,5),0)
  row=storage.fed_cycle.bases[base.id]
  minute(300)
  assert(row.clutch==nil and row.order,'the composition was decided inside its window')
  minute(360)
  assert(row.order==nil and row.clutch and row.clutch.preset=='flood' and eggs()==7,'the default was not bought')
  local credits=storage.fed_director.credits
  reply('mix:'..base.id..':nests',370)
  minute(420)
  assert(row.clutch.preset=='flood' and eggs()==7 and storage.fed_director.credits==credits,'a late reply bought a clutch')
  assert(require('campaign.wave_decisions').status().late.mix==1,'the late reply was not counted')
  -- A base that leaves the registry while it asks closes its question.
  reset{model=true}
  gathered(vanilla(5,0,5),0)
  s.bases[base.id]=nil
  minute(60)
  s.bases[base.id]=base
  assert(storage.fed_cycle.bases[base.id]==nil and storage.fed_link.pending['operation:mix:'..base.id]==nil,
    'the question of a base that left stayed open')
end
print('PASS the base asks its composition once per cycle and buys the answer, or the default after the window')

-- The wave question through the wave layer (5.2.9), at a base that knows two
-- sectors: a wave at its staging point holds while its reply may come, even
-- at its target size, and goes on a go answer below it; without a reply the
-- default sends a wave at its target size after the 300-tick window. The
-- answer is spent as the wave goes: regrouped, it holds as a reserve. A hold
-- answer holds the wave only while another wave of the base walks to its
-- staging point, never past its hold deadline.
do
  -- A timing of 1,000 ms leaves room for the composition and the waves.
  local function ask_model(o)
    o=o or {}
    reset{model=true,credits=o.credits or 0,cards={card(60,200,0),card(61,0,-200)}}
    storage.fed_link.median_ms={operation=1000}
  end
  local g,wave
  -- A lone clutch at its staging point is asked in the last 300 ticks of its
  -- hold: every answer but a hold sends it. Returns the tick.
  local function until_asked(clutch,tick)
    local due=clutch.hold_deadline-300
    assert(due==clutch.adopted+10500,'the clutch does not hold three windows')
    for t=tick+60,due-60,60 do minute(t) end
    assert(not storage.fed_link.pending['operation:wave:'..clutch.id],'the clutch was asked with time left for a wave of its base')
    minute(due)
    return due
  end
  -- A wave of the size adopted at the tick stands at its staging point 100
  -- ticks later and is asked.
  local function staged(size,tick)
    g=vanilla(5,0,size)
    wave=gathered(g,tick)
    arrive(g,tick+100)
    assert(wave.phase=='holding' and storage.fed_link.pending['operation:wave:'..wave.id],
      'the wave at its staging point was not asked')
  end
  ask_model()
  staged(5,0)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,120)
  minute(180)
  assert(wave.phase=='dispatched','the go answer did not send the wave below its target size')
  for _=1,3 do
    local u=table.remove(g.members)
    u.valid=false
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=200}
    u.commandable.parent_group=nil
  end
  waves.poll(210,{})
  assert(wave.phase=='regrouping','the wave did not regroup')
  arrive(g,300)
  assert(wave.phase=='holding' and wave.reserve,'the reserve did not hold')
  for tick=360,wave.hold_deadline-60,60 do minute(tick) end
  assert(wave.phase=='holding','the regrouped reserve was sent home by its old answer')
  minute(wave.hold_deadline)
  assert(wave.phase=='home','the reserve did not walk home at its deadline')
  -- The completion of a hold decides as the minute does.
  ask_model()
  staged(5,500)
  complete(g,610)
  assert(wave.phase=='holding','a completed hold sent the wave before its reply')
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,620)
  complete(g,630)
  assert(wave.phase=='dispatched','the completed hold did not send the wave on its go answer')
  -- At its target size (12 slots on Medium at evolution 0) the wave waits
  -- for its reply, then goes by default.
  ask_model()
  staged(12,1000)
  minute(1380)
  assert(wave.phase=='holding','the wave at its target size did not wait for its reply')
  minute(1440)
  assert(wave.phase=='dispatched','the default did not send the wave after the window')
  -- A hold answer while another wave of the base walks to the staging point.
  ask_model()
  g=vanilla(5,0,12)
  wave=gathered(g,2000)
  local walker=gathered(vanilla(5,0,3),2010)
  arrive(g,2100)
  assert(walker.phase=='staging','the second wave does not walk to the staging point')
  answer('wave:'..wave.id,'wave:'..wave.id..':hold',2120)
  minute(2160)
  assert(wave.phase=='holding','the hold answer did not hold the wave')
  for tick=2220,wave.hold_deadline-60,60 do minute(tick) end
  assert(wave.phase=='holding','the hold ended before the deadline while the other wave walks here')
  minute(wave.hold_deadline)
  assert(wave.phase=='dispatched','a hold answer kept the wave past its hold deadline')
  print('PASS through the wave layer an asked wave waits for its reply, goes on its answer and holds no longer than its deadline')

  -- An answer for the other sector, as a sector and as the outpost the base
  -- knows there (the flag of wave_targets): the wave walks to that staging
  -- point and goes as it arrives, below its target size. The default target
  -- is the outpost in the north, which no turret covers; with heavy losses
  -- there it is the sector in the east.
  for _,kind in ipairs{'go','outpost'} do
    ask_model()
    if kind=='outpost' then base.book.deaths[contacts.sector({x=0,y=-200})]={count=20,tick=0,by_type={}} end
    staged(5,3000)
    local from=wave.target.card.id
    assert(from==(kind=='go' and 61 or 60),'the default target is card '..from)
    local other=kind=='go' and 60 or 61
    answer('wave:'..wave.id,'wave:'..wave.id..':'..(kind=='go' and 'go:'..contacts.sector({x=200,y=0}) or 'outpost:61'),3120)
    local orders=#g.log
    minute(3180)
    assert(wave.phase=='staging' and wave.target.card.id==other and #g.log==orders+1,'the answer did not turn the wave to card '..other)
    arrive(g,3400)
    assert(wave.phase=='dispatched' and wave.target.card.id==other,'the turned wave did not go at its new staging point')
  end
  -- The chosen sector has no staging point, so the wave stages elsewhere
  -- again: its answer is spent, and it goes by its hold deadline.
  ask_model()
  staged(5,4000)
  local here=wave.target.card.id
  assert(here==61)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..contacts.sector({x=200,y=0}),4120)
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(name,p,...) if p.x<20 then return find(name,p,...) end end
  minute(4180)
  assert(wave.phase=='staging' and wave.target.card.id==here,'the wave did not fall back to the target it can stage at')
  for tick=4200,wave.hold_deadline-60,60 do
    if wave.phase=='staging' then arrive(g,tick) else minute(tick) end
  end
  assert(wave.phase=='holding','the wave did not hold by default after its turn failed')
  minute(wave.hold_deadline)
  f.map.find_non_colliding_position=find
  assert(wave.phase=='dispatched','an answer without a staging point kept the wave past its hold deadline')
  print('PASS an answer turns a wave to another sector or an outpost once, and without a staging point there the default decides')

  -- What the wave was asked about ends before it went, and no other wave
  -- asks: its answer is spent. Called to a breach on the way to its turn, it
  -- comes back as a reserve, which holds to its deadline.
  local east=contacts.sector({x=200,y=0})
  ask_model()
  staged(5,5000)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..east,5120)
  minute(5180)
  assert(wave.phase=='staging' and wave.target.card.id==60)
  waves.entity_died{entity=f.entity('ammo-turret','gun-turret',10,0,f.player),cause=g.members[1],tick=5190}
  waves.field(5220,rules())
  assert(wave.phase=='breach','the wave was not called to the breach')
  -- It falls back from there, as a chain does whose front died.
  wave.breach=nil
  require('campaign.wave_orders').regroup(wave)
  waves.advance(wave,5240)
  arrive(g,5400)
  assert(wave.phase=='holding' and wave.reserve,'the reserve did not hold')
  for tick=5460,wave.hold_deadline-60,60 do minute(tick) end
  assert(wave.phase=='holding','the wave called to a breach came back with its old answer')
  storage.fed_breaches=nil
  -- Its card left the book, so it turned to another sector: the answer for the
  -- first one closes unread, and the wave holds by default where it arrives.
  ask_model()
  g=vanilla(5,0,5)
  wave=gathered(g,4000)
  local second=vanilla(5,0,3)
  gathered(second,4010)
  arrive(g,4100)
  assert(storage.fed_link.pending['operation:wave:'..wave.id] and wave.target.card.id==61)
  base.book.cards={card(60,200,0)}
  arrive(second,4150)
  assert(wave.phase=='staging' and wave.target.card.id==60 and wave.slots==8,'the merged wave did not turn to the other card')
  assert(not storage.fed_link.pending['operation:wave:'..wave.id],'the question about the card that went stayed open')
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..east,4200)
  arrive(g,4300)
  minute(4380)
  assert(wave.phase=='holding','an answer asked for another card sent the wave')
  -- A clutch called to the staging point of its base's next wave waits there.
  ask_model{credits=20}
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local now=0
  while not clutch_waves()[1] do
    now=now+60
    minute(now)
  end
  local called=clutch_waves()[1]
  arrive(called.group,now+10)
  now=until_asked(called,now)
  assert(storage.fed_link.pending['operation:wave:'..called.id] and called.target.card.id==61)
  answer('wave:'..called.id,'wave:'..called.id..':go:'..east,now+20)
  base.book.cards={card(60,200,0)}
  gathered(vanilla(5,0,2),now+30)
  assert(called.phase=='staging' and called.target.card.id==60,'the clutch was not called to the wave')
  arrive(called.group,now+50)
  assert(called.phase=='holding','the clutch went alone on the answer from its old staging point')
  print('PASS an answer ends with what it was asked about: a breach call, a card that went, a clutch called to a wave')

  -- Commit (5.2.7): both sectors are killing grounds, the north the less bad
  -- one. A wave holds there to its deadline, or goes as a merge fills it, and
  -- a go answer asked for before the losses sends it no earlier. The attacks
  -- never stop: every wave goes.
  local function grounds(at)
    for sector,n in pairs{[contacts.sector({x=200,y=0})]=40,[contacts.sector({x=0,y=-200})]=30} do
      base.book.deaths[sector]={count=n,tick=at,by_type={}}
    end
  end
  for _,case in ipairs{'deadline','merge','answer'} do
    ask_model()
    if case~='answer' then grounds(1900) end
    g=vanilla(5,0,7)
    wave=gathered(g,2000)
    arrive(g,2100)
    assert(wave.phase=='holding' and wave.target.card.id==61,case..': the wave does not hold at the least-bad sector')
    assert((storage.fed_link.pending['operation:wave:'..wave.id]~=nil)==(case=='answer'),case..': the question')
    if case=='answer' then
      grounds(2110)
      answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,2120)
    end
    minute(2180)
    complete(g,2190)
    assert(wave.phase=='holding','an early go sent a small wave into a killing ground')
    if case=='merge' then
      local second=vanilla(5,0,5)
      gathered(second,2200)
      arrive(second,2300)
      assert(wave.slots==12,'the waves did not merge')
      minute(2360)
      answer('wave:'..wave.id,'wave:'..wave.id..':go:'..wave.target.sector,2370)
      minute(2420)
    else
      for tick=2240,wave.hold_deadline-60,60 do minute(tick) end
      assert(wave.phase=='holding',case..': the wave went before its full size and its deadline')
      minute(wave.hold_deadline)
    end
    assert(wave.phase=='dispatched' and wave.target.card.id==61,case..': the wave did not go at the least-bad sector')
  end
  print('PASS in commit mode a wave goes at its full size or deadline to the least-bad sector, not on an early answer')

  -- A lone clutch in the budget's pause renews its hold and goes on its answer
  -- when the pause ends within the reply's window: the one it got where it
  -- holds, and the one it follows to another sector.
  for _,turned in ipairs{false,true} do
    ask_model{credits=20}
    local a=gathered(vanilla(5,0,5),0)
    waves.dissolve(a,'disabled')
    local tick=0
    while not clutch_waves()[1] do
      tick=tick+60
      minute(tick)
    end
    local clutch=clutch_waves()[1]
    local cg=clutch.group
    tick=tick+60
    arrive(cg,tick)
    tick=until_asked(clutch,tick)
    assert(storage.fed_link.pending['operation:wave:'..clutch.id],'the clutch at its staging point was not asked')
    local own=clutch.target.card.id
    local sector=contacts.sector(card(0,turned==(own==61) and 200 or 0,turned==(own==61) and 0 or -200).position)
    answer('wave:'..clutch.id,'wave:'..clutch.id..':go:'..sector,tick+10)
    if turned then
      minute(tick+60)
      assert(clutch.phase=='staging' and clutch.target.card.id~=own,'the answer did not turn the clutch')
    end
    storage.fed_director.grace_until=tick+200
    if turned then arrive(cg,tick+80) else complete(cg,tick+80) end
    assert(clutch.phase=='holding' and cg.command.type==defines.command.stop,'the paused clutch did not hold')
    minute(tick+120)
    assert(clutch.phase=='holding','the clutch went alone in the pause')
    minute(tick+240)
    assert(clutch.phase=='dispatched','the pause spent the go answer of the clutch'..(turned and ' that turned' or ''))
  end
  print('PASS a clutch goes on its answer when the pause ends within the reply window')
end

-- The cycle: the first wave goes without its clutch, and its dispatch buys
-- nothing while that clutch waits. The clutch hatches, walks to the staging
-- point and holds there with finite orders; the next adopted wave walks to
-- it and they merge; that dispatch buys the next cycle's clutch exactly once.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  assert(a.phase=='holding')
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1],'the hatched clutch did not form a wave')
  assert(clutch.slots==7 and clutch.mix=='flood' and clutch.base==base.id,'the clutch wave holds the wrong units')
  local cg=clutch.group
  for _,u in ipairs(cg.members) do
    assert(born.origin(u)==home.unit_number,'the clutch took a unit it did not hatch')
  end
  assert(cg.command.type==defines.command.go_to_location,'the clutch did not walk to the staging point')
  arrive(cg,due+120)
  assert(clutch.phase=='holding' and cg.command.type==defines.command.stop and cg.command.ticks_to_wait<=600,
    'the clutch does not hold with a finite stop')
  assert(waves.state().records[a.id] and a.slots==5,'the clutch merged into the wave of its own cycle')
  complete(cg,due+720)
  assert(cg.command.type==defines.command.stop and cg.command.ticks_to_wait<=600,'the clutch hold was not renewed')
  -- The first wave goes at its deadline with its own units; the waiting
  -- clutch keeps the cycle's purchase.
  minute(3600)
  assert(a.phase=='dispatched' and a.dispatch_slots==5,'the first wave did not go with its own units')
  assert(asked==1 and eggs()==0,'the first dispatch bought while its clutch waited')
  -- The clutch joins the next vanilla group, never the other way round
  -- (T10 M3): the wave keeps its own default target, now in another sector,
  -- and the clutch walks to the wave's staging point. The merged wave keeps
  -- the earlier hold deadline, here the wave's, as the clutch would wait three
  -- windows, and goes with 10 of its 12 slots, so its dispatch buys a clutch of
  -- half the target size, once.
  base.book.cards[2]=card(66,0,-200)
  local bg=vanilla(5,0,3)
  local b=gathered(bg,3700)
  assert(b.target.card.id==66,'the next wave dropped its own target for the clutch')
  assert(clutch.phase=='staging' and clutch.staging.x==b.staging.x and clutch.staging.y==b.staging.y
    and cg.command.type==defines.command.go_to_location and cg.command.destination.y==b.staging.y,
    'the clutch did not walk to the next wave')
  arrive(bg,3800)
  arrive(cg,3820)
  assert(waves.state().records[clutch.id] and not waves.state().records[b.id],'the clutch did not take in the next wave')
  assert(clutch.target.card.id==66,'the merged wave did not keep the next wave\'s target')
  assert(clutch.slots==10 and clutch.phase=='holding' and clutch.mix=='flood' and not clutch.clutch,
    'the merged wave does not hold as a wave with the mix of the clutch')
  for tick=3840,7260,60 do minute(tick) end
  assert(clutch.phase=='holding' and asked==1,'the merged wave went before the hold deadline of the next wave')
  minute(7320)
  assert(clutch.phase=='dispatched' and clutch.dispatch_slots==10,'the merged wave did not go at its deadline')
  assert(asked==2 and eggs()==6 and storage.fed_cycle.bought==2,'the second dispatch did not buy the next clutch')
  for tick=7380,7920,60 do minute(tick) end
  assert(asked==2 and storage.fed_cycle.bought==2,'the next clutch was bought more than once')
  assert(waves.status().cycle.alone==0,'a merged clutch counted as going alone')
end
print('PASS the clutch holds at staging, joins the next wave, and each dispatch buys once')

-- The base's clutch has formed and holds at its staging point; returns it and
-- the tick it was ready.
local function waiting(size)
  local ag=vanilla(5,0,size or 5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local tick=0
  while not clutch_waves()[1] do
    tick=tick+60
    minute(tick)
  end
  local clutch=clutch_waves()[1]
  arrive(clutch.group,tick+60)
  return clutch,tick,a
end

-- Fallback: with no vanilla group of the base after the clutch is ready, the
-- clutch goes as its own wave through staging and the dispatch order, and its
-- dispatch buys the next clutch. It goes after one hold window with the base's
-- target size, after three below it (ruling N-6). Its living slots count: a
-- full clutch that lost units waits as a small one.
for _,case in ipairs{'small','full','thinned'} do
  -- Bought for the 16 slots of Hard, 14 slots are more than the 12 of Medium.
  reset{difficulty=case~='small' and 'hard' or nil}
  local clutch,ready,a=waiting(case=='small' and 5 or 2)
  settings.global['fed-difficulty'].value='medium'
  assert(clutch.phase=='holding' and clutch.slots==(case=='small' and 7 or 14),case..': a clutch of '..clutch.slots..' slots')
  if case=='thinned' then
    for _=1,3 do
      local u=table.remove(clutch.group.members)
      u.valid=false
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=ready+100}
    end
  end
  local deadline=ready+(case=='full' and 3600 or 10800)
  for tick=ready+120,deadline-60,60 do minute(tick) end
  assert(clutch.phase=='holding' and asked==1,case..': the clutch went before its hold ended')
  minute(deadline)
  local c=clutch.group.command
  -- Its default plan (5.2.14): the seen turret covers the goal, so it walks
  -- to its corridor's staging point first and ends at the goal.
  local last=clutch.steps[#clutch.steps]
  assert(clutch.phase=='dispatched' and c.type==defines.command.go_to_location,case..': the clutch did not go alone')
  assert(c.destination.x==clutch.corridor.staging.x and last.type=='attack_area' and last.destination.x==200,
    'the clutch did not go through its staging point to the goal')
  -- A nest with 14 living fighters has no room for more.
  assert(asked==2 and (eggs()>0)==(case~='full'),case..': the dispatch of the clutch did not buy the next one')
  assert(waves.status().cycle.alone==1,'the lone clutch was not counted')
  assert(a.phase=='dispatched')
end
print('PASS a clutch without a vanilla group goes alone after one hold window, after three below the target size')

-- A clutch meets the base's next wave whatever their sectors: a wave adopted
-- after the purchase already stages elsewhere, so the clutch walks to it and
-- not to the wave of its own cycle.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(60,200,0),card(67,0,-200)}
  local ng=vanilla(5,0,2)
  local n=gathered(ng,10)
  assert(n.target.card.id==67 and n.staging.y<0)
  base.book.cards={card(60,200,0)}
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1])
  assert(clutch.staging.x==n.staging.x and clutch.staging.y==n.staging.y and clutch.target.card.id==67,
    'the clutch did not walk to the next wave of its base')
  assert(a.staging.y==0)
end
print('PASS a clutch walks to the next wave of its base in any sector')

-- So it is when the wave stages at the very point where the clutch holds, for a
-- target in another sector: the clutch takes the wave's target there, and they
-- merge as the wave arrives, whichever is the larger. A turret that reaches the
-- point before that moves both for the wave's target, and the base's first wave,
-- which holds there as well, for its own.
for _,case in ipairs{'larger','smaller','moved'} do
  reset()
  local clutch,ready,first=waiting()
  base.book.cards={card(67,190,0)}
  local g=vanilla(5,0,case=='smaller' and 3 or 9)
  local wave=gathered(g,ready+120)
  local host,donor=wave,clutch
  if case=='smaller' then host,donor=clutch,wave end
  assert(wave.staging.x==150 and clutch.staging.x==150 and first.staging.x==150,case..': the waves do not share a staging point')
  assert(wave.target.card.id==67 and clutch.target.card.id==67,case..': the clutch kept a target of its own')
  arrive(clutch.group,ready+180)
  assert(clutch.phase=='holding',case..': the clutch does not hold for the wave')
  if case=='moved' then
    base.book.defenses[2]=gun(2,150,10)
    minute(ready+240)
    assert(first.phase=='staging' and first.staging.x<150 and first.target.card.id==60,'the first wave did not stage again for its target')
    assert(clutch.phase=='staging' and clutch.staging.x<150 and clutch.target.card.id==67,'the clutch did not stage again for the wave')
    assert(wave.staging.x==clutch.staging.x and wave.target.card.id==67,'the wave does not come along for its own target')
    arrive(clutch.group,ready+300)
  end
  arrive(g,ready+360)
  assert(donor.phase=='merged' and host.slots==(case=='smaller' and 10 or 16) and not host.clutch,case..': the clutch and the wave did not merge')
  assert(waves.status().cycle.alone==0,case..': the clutch went alone')
end
-- A clutch that holds at another point for the wave's own sector is called, too.
do
  reset()
  local clutch,ready,first=waiting()
  clutch.staging={x=100,y=0}
  local wave=gathered(vanilla(5,0,3),ready+120)
  assert(wave.staging.x==first.staging.x and clutch.phase=='staging' and clutch.staging.x==wave.staging.x,
    'the clutch was not called to the wave of its own sector')
end
print('PASS a clutch merges with the next wave of its base that comes to its own staging point for another sector')

-- Fix round 1 (I1, the 0.20 pause): while the budget holds to defense (the
-- grace period, or the pause after a heavy attack of its own) no clutch is
-- bought and no ready clutch goes alone; the clutch waits and goes once the
-- pause ends.
do
  reset()
  storage.fed_director.grace_until=1000
  gathered(vanilla(5,0,5),0)
  assert(eggs()==0 and asked==0 and not storage.fed_cycle.bases[base.id],'a clutch was bought in the grace period')
  gathered(vanilla(5,0,3),1100)
  assert(eggs()==9 and asked==1,'the first wave after the pause did not start the cycle')
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local ready
  for tick=60,due+60,60 do
    minute(tick)
    if not ready and clutch_waves()[1] then ready=tick end
  end
  local clutch=clutch_waves()[1]
  arrive(clutch.group,ready+60)
  storage.fed_director.grace_until=ready+12200
  for tick=ready+120,ready+10740,60 do minute(tick) end
  -- Past its three hold windows in the pause the clutch keeps holding: the
  -- minute gives it no order, its completion renews the stop.
  local orders=#clutch.group.log
  for tick=ready+10800,ready+12180,60 do minute(tick) end
  assert(clutch.phase=='holding' and #clutch.group.log==orders,'a ready clutch went alone during the pause')
  assert(a.phase=='dispatched','the pause held back a vanilla wave at its deadline')
  complete(clutch.group,ready+12190)
  assert(clutch.phase=='holding' and clutch.group.command.type==defines.command.stop and clutch.group.command.ticks_to_wait<=600,
    'the paused clutch did not renew its hold')
  minute(ready+12240)
  assert(clutch.phase=='dispatched','the clutch did not go once the pause ended')
end
print('PASS no clutch is bought and none goes alone while the budget holds to defense')

-- Fix round 1 (M1): a ready clutch whose base knows no target joins the next
-- adopted wave of its base whatever its order, here a pollution-trail
-- march, and that wave's dispatch buys the next clutch.
do
  reset()
  local a=gathered(vanilla(5,0,5),0)
  waves.dissolve(a,'disabled')
  base.book.cards,base.book.defenses={},{}
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  assert(not clutch_waves()[1] and eggs()==0)
  local tg=vanilla(5,0,3)
  local trail=gathered(tg,due+120)
  assert(trail.march and trail.phase=='dispatched','the wave did not march the trail')
  assert(trail.slots==10 and #tg.members==10 and trail.mix=='flood','the trail wave did not take the waiting clutch')
  assert(trail.mix_front==contacts.sector({x=200,y=0}),'the wave did not take the front the clutch was chosen for')
  for _,u in ipairs(tg.members) do assert(u.commandable.parent_group==tg) end
  assert(asked==2 and eggs()==6,'the trail wave\'s dispatch did not buy the next clutch')
end
print('PASS a clutch without a target joins the next adopted wave, trail marches included')

-- Only the first leg of a trail march is the wave's dispatch: later legs
-- ask nothing (no bank here, so every question would show).
do
  reset{credits=0,cards={},defenses={}}
  local sent=require('field.funnel').status().waves_dispatched
  local g=vanilla(5,0,3)
  local w=gathered(g,0)
  assert(w.march and asked==2,'the trail march did not start the next cycle at its first leg')
  arrive(g,500)
  assert(w.march and w.phase=='dispatched' and asked==2,'a later trail leg asked again')
  -- The march finds a witnessed target, stages and goes at its deadline: the
  -- wave still counts as dispatched once.
  base.book.cards={card(60,200,0)}
  arrive(g,560)
  assert(w.phase=='staging' and not w.march,'the trail wave did not stage at the witnessed target')
  arrive(g,620)
  for tick=660,3600,60 do minute(tick) end
  assert(w.phase=='dispatched' and require('field.funnel').status().waves_dispatched==sent+1,
    'a trail wave was not counted dispatched once')
end
print('PASS only the first leg of a trail march starts the next cycle')

-- Fix round 1 (M2): a wave adopted in the tick its base buys a clutch is a
-- wave of the next cycle; only the buyer itself is not.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(60,200,0),card(67,0,-200)}
  local same=gathered(vanilla(5,0,2),0)
  assert(same.target.card.id==67)
  base.book.cards={card(60,200,0)}
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1])
  assert(clutch.staging.x==same.staging.x and clutch.staging.y==same.staging.y,
    'the clutch did not meet the wave adopted in its purchase tick')
  assert(a.slots==5)
end
print('PASS a wave adopted in the purchase tick meets the clutch; the buyer does not')

-- Fix round 1 (M6): a clutch takes only its own hatchlings, never an older
-- stocked unit of the same name at the same nest.
do
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local old=f.entity('unit','fed-swarm-biter-1',1,1,f.enemy)
  old.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  old.commandable={set_command=function(c) old.commandable.command=c end}
  born.wait_at_nest(old)
  stock.stock[old.unit_number]={unit=old,origin=home.unit_number,home=home,base=base.id}
  stock.stock_size=stock.stock_size+1
  stock.local_count[home.unit_number]=(stock.local_count[home.unit_number] or 0)+1
  gathered(vanilla(5,0,5),0)
  local due=stock.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1])
  for _,u in ipairs(clutch.group.members) do assert(u~=old,'the clutch took an older stocked unit') end
  assert(clutch.slots==7 and not old.commandable.parent_group)
end
print('PASS a clutch takes only its own hatchlings')

-- A hatchling whose nest falls before its clutch went walks to another nest of
-- its base and stays in its clutch: no wave takes a part of the clutch before it
-- is there, not the one at a nest that stands nor one whose defense ended, and the
-- next wave takes all of it. A clutch in a fight goes with the wave after it.
do
  reset()
  local second=f.entity('unit-spawner','biter-spawner',20,0,f.enemy)
  local number=second.unit_number
  second.prototype=home.prototype
  s.nests[2]={id=second.unit_number,nest=second}
  s.index[second.unit_number]=2
  bases.migrate(s)
  local anchor=base.anchor
  base.anchor={x=20,y=0}
  gathered(vanilla(5,0,5),0)
  base.anchor=anchor
  local due=assert(storage.fed_brood.assault_jobs[second.unit_number],'the second nest does not hatch the clutch').due
  base.book.cards={}
  for tick=60,due+60,60 do minute(tick) end
  assert(eggs()==0)
  local clutch={}
  for _,id in ipairs(require('field.ordered').keys(storage.fed_brood.stock)) do
    local record=storage.fed_brood.stock[id]
    if not born.is_scout(record.unit.name) then clutch[#clutch+1]=record end
  end
  assert(#clutch==7)
  -- One defended the other nest, where its party ended.
  local guard=clutch[1]
  guard.home,guard.origin=home,home.unit_number
  storage.fed_brood.local_count[number],storage.fed_brood.local_count[home.unit_number]=6,1
  guard.unit.position,guard.unit.commandable.command={x=60,y=0},{type=defines.command.wander}
  minute(due+120)
  local function arrives(record) record.unit.position=assert(record.homing,'a hatchling does not walk to a nest').tile end
  arrives(guard)
  minute(due+180)
  assert(not guard.homing)
  f.bury(second)
  local function none(tick,why)
    local wave=gathered(vanilla(5,0,3),tick)
    assert(wave.slots==3 and wave.mix=='nests','a wave took '..wave.slots-3 ..' hatchlings '..why)
  end
  none(due+190,'of a clutch whose nest just fell')
  for i=2,7 do clutch[i].unit.position={x=60,y=0} end
  minute(due+240)
  none(due+250,'of a clutch on its way to another nest')
  for i=2,7 do arrives(clutch[i]) end
  minute(due+300)
  for _,record in ipairs(clutch) do record.unit.commandable.distraction_command={type=defines.command.attack} end
  none(due+310,'in a fight')
  for _,record in ipairs(clutch) do record.unit.commandable.distraction_command=nil end
  local g=vanilla(5,0,3)
  local wave=gathered(g,due+320)
  assert(wave.slots==10 and wave.mix=='flood','the wave took '..wave.slots-3 ..' hatchlings of a nest that fell')
  for _,record in ipairs(clutch) do assert(record.unit.commandable.parent_group==g) end
  s.nests[2],s.index[number]=nil,nil
  table.remove(base.members)
end
print('PASS a hatchling whose nest falls stays in its clutch')

-- T10 re-review (M6 rest): the survivor of an earlier clutch, of the same name,
-- walks home after the purchase. Home before the clutch forms it goes with all its
-- hatchlings, once. The clutch does not wait for it: still on its way, or home
-- later, it goes with the next adopted wave.
for _,late in ipairs{false,true} do
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local survivor=f.entity('unit','fed-swarm-biter-1',300,300,f.enemy)
  survivor.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  survivor.commandable={set_command=function(c) survivor.commandable.command=c end}
  stock.stock[survivor.unit_number]={unit=survivor,origin=home.unit_number,home=home,base=base.id}
  stock.stock_size=stock.stock_size+1
  stock.local_count[home.unit_number]=(stock.local_count[home.unit_number] or 0)+1
  gathered(vanilla(5,0,5),0)
  minute(60)
  local homing=assert(stock.stock[survivor.unit_number].homing,'the survivor does not walk home')
  if not late then survivor.position=homing.tile end
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=120,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1],'the clutch waits for a survivor')
  local taken=0
  for _,u in ipairs(clutch.group.members) do taken=taken+(u==survivor and 1 or 0) end
  assert(taken==(late and 0 or 1) and #clutch.group.members==(late and 7 or 8),
    'the clutch has '..#clutch.group.members..' members and the survivor '..taken..' times')
  if late then
    survivor.position=homing.tile
    minute(due+120)
    local g=vanilla(5,0,5)
    local wave=gathered(g,due+130)
    assert(survivor.commandable.parent_group==g and wave.slots==6,'the next wave did not take the survivor')
  end
end
print('PASS a survivor that comes home goes with a clutch or wave and keeps none waiting')

-- T10 re-review (pause bypass): a clutch that reaches its staging point in
-- the budget's pause or before its hold deadline holds there, even when its card
-- left the book and its base knows no other target; it does not march the trail
-- alone.
for _,case in ipairs{'pause','late in the pause','before its deadline'} do
  local pause=case~='before its deadline'
  reset()
  local ag=vanilla(5,0,5)
  gathered(ag,0)
  arrive(ag,100)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local ready
  for tick=60,due+60,60 do
    minute(tick)
    if not ready and clutch_waves()[1] then ready=tick end
  end
  local clutch=clutch_waves()[1]
  if pause then storage.fed_director.grace_until=ready+5000 end
  if case=='late in the pause' then clutch.hold_from=ready-3*3600 end
  base.book.cards={}
  arrive(clutch.group,ready+60)
  assert(clutch.phase=='holding' and not clutch.march and clutch.group.command.type==defines.command.stop,
    'a clutch marched the trail alone from its staging point')
  if case=='late in the pause' then goto next end
  for tick=ready+120,ready+10740,60 do minute(tick) end
  assert(clutch.phase=='holding','the clutch went before its hold deadline')
  minute(ready+10800)
  assert(clutch.phase~='holding','the clutch without a target holds on')
  ::next::
end
print('PASS a clutch at its staging point holds in the pause and before its deadline whatever its card')

-- A turret over its staging point moves a clutch in the pause twice as it
-- moves any wave (ruling N-3); after that the clutch stays until the pause ends.
for _,called in ipairs{false,true} do
  reset()
  gathered(vanilla(5,0,5),0)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local ready
  for tick=60,due+60,60 do
    minute(tick)
    if not ready and clutch_waves()[1] then ready=tick end
  end
  local clutch=clutch_waves()[1]
  storage.fed_director.grace_until=ready+5000
  arrive(clutch.group,ready+60)
  for i=1,3 do
    assert(clutch.phase=='holding')
    local from=clutch.staging.x
    base.book.defenses[#base.book.defenses+1]=gun(10+i,from,10)
    minute(ready+i*240)
    if i<3 then
      assert(clutch.phase=='staging' and clutch.staging.x<from,'the paused clutch did not stage again')
      arrive(clutch.group,ready+i*240+120)
    end
  end
  assert(clutch.phase=='holding','the clutch under a turret went alone in the pause')
  -- Called to another wave's staging point it counts anew.
  if called then
    base.book.cards={card(61,0,200)}
    gathered(vanilla(5,0,3),ready+960)
    assert(clutch.phase=='staging' and clutch.staging.y==200 and not clutch.restaged,'the called clutch keeps its count')
    goto next
  end
  complete(clutch.group,ready+1200)
  assert(clutch.phase=='holding' and clutch.group.command.type==defines.command.stop,'the paused clutch did not renew its hold')
  minute(ready+5040)
  assert(clutch.phase=='dispatched','the clutch did not go once the pause ended')
  ::next::
end
print('PASS a clutch under a turret in the pause moves twice, then stays')

-- The larger wave that takes a clutch in keeps its own, earlier hold deadline. The
-- hits of the clutch's units start the budget's rest there as well, those of the
-- wave's own and of the buyer do not (control_spec).
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=clutch_waves()[1]
  local bought,buyer=clutch.group.members[1],ag.members[1]
  arrive(clutch.group,due+120)
  local wall=f.entity('wall','stone-wall',150,0,f.player)
  assert(cycle.strikes(bought,wall) and not cycle.strikes(buyer,wall),'the clutch strikes not, or its buyer does')
  waves.dissolve(a,'disabled')
  local bg=vanilla(5,0,11)
  local native=bg.members[1]
  local b=gathered(bg,due+200)
  arrive(clutch.group,due+300)
  arrive(bg,due+320)
  assert(waves.state().records[b.id] and not waves.state().records[clutch.id],'the wave did not take the clutch in')
  assert(b.hold_from==due+200,'the larger wave took the later deadline of the small clutch')
  assert(cycle.strikes(bought,wall) and not cycle.strikes(native,wall),'a hit counts by the wave and not by the unit')
end
print('PASS a larger wave takes a clutch in with its own deadline, and the units of the clutch alone strike')

-- T10 re-review (split-half edge): the half a buyer above 150 slots splits
-- off in its purchase tick is the buyer; the clutch never meets it.
do
  reset{difficulty='nightmare',evolution=1}
  local wg=vanilla(5,0,76,'big-biter')
  local w=gathered(wg,0)
  arrive(wg,100)
  local half
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
    local other=waves.state().records[id]
    if other~=w and not other.clutch then half=other end
  end
  assert(w.phase=='dispatched' and half and half.adopted==100,'the wave did not split in its dispatch')
  assert(w.sent and half.sent,'a split half was not counted dispatched')
  -- The half regrouped and holds at the staging point.
  half.phase='holding'
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=160,due+160,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1],'the buyer did not buy a clutch')
  arrive(clutch.group,due+220)
  assert(waves.state().records[clutch.id] and waves.state().records[half.id] and clutch.clutch,
    'the clutch met the split half of its buyer')
end
print('PASS the split half of the buyer does not meet the clutch')

-- The funnel counts waves and clutches (the lead counts became wave counts,
-- spec 5.2.12): adopted, dispatched, merged and released waves, bought
-- clutches and the clutch waves they formed.
do
  reset()
  storage.fed_funnel=nil
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local clutch=assert(clutch_waves()[1])
  arrive(clutch.group,due+120)
  minute(3600)
  assert(a.phase=='dispatched')
  local bg=vanilla(5,0,3)
  gathered(bg,3700)
  arrive(bg,3800)
  waves.dissolve(clutch,'disabled')
  local counts=require('field.funnel').status()
  assert(counts.waves_adopted==2 and counts.waves_dispatched==1 and counts.waves_merged==1 and counts.waves_released==1
    and counts.clutches_bought==1 and counts.clutch_waves==1,
    string.format('wave counts: adopted %d dispatched %d merged %d released %d bought %d clutch waves %d',
      counts.waves_adopted,counts.waves_dispatched,counts.waves_merged,counts.waves_released,counts.clutches_bought,counts.clutch_waves))
end
print('PASS the funnel counts adopted, dispatched, merged and released waves and Director clutches')

-- Fix round 1 (M9): a wave that goes from its staging point checks its card
-- once.
do
  reset{credits=0}
  local g=vanilla(5,0,5)
  gathered(g,0)
  local calls,retarget=0,cycle.retarget
  cycle.retarget=function(...) calls=calls+1 return retarget(...) end
  arrive(g,3700)
  cycle.retarget=retarget
  assert(calls==1,'the wave checked its card '..calls..' times on its way out')
end
print('PASS a wave going from its staging point checks its card once')

-- A hatched clutch forms only with no egg left and while its base knows a
-- witnessed target; until then its units wait at their nests. A clutch
-- walking home is no longer waiting: the next wave stages on its own.
do
  reset()
  local first=gathered(vanilla(5,0,5),0)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function() end
  for tick=60,due+120,60 do minute(tick) end
  assert(eggs()==7 and not clutch_waves()[1],'a clutch formed before it hatched')
  f.map.find_non_colliding_position=find
  base.book.cards={}
  for tick=due+180,due+300,60 do minute(tick) end
  assert(eggs()==0 and not clutch_waves()[1],'a clutch formed without a witnessed target')
  for _,r in pairs(storage.fed_brood.stock) do
    assert(not r.unit.commandable.parent_group,'a waiting clutch unit left its nest')
  end
  base.book.cards={card(60,200,0)}
  minute(due+360)
  local clutch=assert(clutch_waves()[1],'the waiting clutch did not form once a target was known')
  assert(clutch.slots==7)
  waves.dissolve(first,'disabled')
  clutch.phase,clutch.staging='home',{x=-500,y=-500}
  local g=vanilla(5,0,3)
  local w=gathered(g,due+400)
  assert(w.phase=='staging' and w.staging.x>0,'a wave walked to a clutch on its way home')
end
print('PASS a clutch forms once hatched and its base knows a target; a clutch walking home waits for no wave')

-- R90, moved from the assault: a wave whose card left the base book turns to
-- the freshest card of its sector, else to the base's weakest target, and
-- keeps its units; with no card left it marches the pollution trail.
do
  -- No bank: no clutch takes part.
  reset{cards={card(61,200,0)},credits=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  arrive(g,100)
  local sector=wave.target.sector
  base.book.cards={card(62,205,4,50),card(63,200,10,80),card(64,0,-200,90)}
  assert(contacts.sector(base.book.cards[2].position)==sector)
  assert(cycle.retarget(s,wave,200)=='turned' and wave.target.card.id==63,'the wave did not turn to the freshest card of its sector')
  assert(cycle.retarget(s,wave,210)=='kept','a standing card was replaced')
  -- A card near a lure is not the freshest one of the sector, and the wave
  -- goes to it only when nothing else is left.
  local decoy=card(65,200,12,90)
  decoy.guns=0
  base.book.cards,base.book.lures={decoy,card(64,0,-200,90)},{{position={x=190,y=12},seen=80}}
  assert(cycle.retarget(s,wave,212)=='turned' and wave.target.card.id==64,'the wave turned to a lured card')
  base.book.cards={decoy}
  assert(cycle.retarget(s,wave,214)=='turned' and wave.target.card.id==65,'the last card left was no target')
  assert(cycle.retarget(s,wave,216)=='kept','a wave on its way to its last target turned')
  wave.target,base.book.lures={kind='sector',card=card(61,200,0),sector=sector,goal={x=200,y=0}},nil
  base.book.cards={card(64,0,-200,90)}
  -- The turn goes to the base's first candidate for the wave's own slots
  -- (an outpost keeps first place only against a wave of enough slots).
  local targets=require('campaign.wave_targets')
  local candidates,asked=targets.candidates,nil
  targets.candidates=function(...) asked=select(4,...) return candidates(...) end
  assert(cycle.retarget(s,wave,220)=='turned' and wave.target.card.id==64,'the wave did not turn to the weakest target')
  targets.candidates=candidates
  assert(asked==wave.slots,'the turn chose its target without the wave\'s slots: '..tostring(asked))
  base.book.cards={}
  assert(cycle.retarget(s,wave,230)==nil,'a wave without a card kept a target')
  -- A card the wave found on its own trail march is its own witness.
  wave.target={kind='trail',card=card(68,150,150),sector='nauvis/4,4',goal={x=150,y=150}}
  assert(cycle.retarget(s,wave,240)=='kept' and wave.target.card.id==68,'a trail target was dropped')
  -- At its deadline the holding wave finds its card gone and walks to the
  -- staging point of the new one, keeping its units.
  base.book.cards={card(64,0,-200,90)}
  wave.target={kind='sector',card=card(61,200,0),sector=sector,goal={x=200,y=0}}
  minute(3600)
  assert(wave.phase=='staging' and wave.target.card.id==64 and wave.slots==5,'the holding wave did not turn at its deadline')
  assert(g.command.type==defines.command.go_to_location and g.command.destination.y<0,'the wave did not walk to its new staging point')
  -- A wave whose card goes while it walks turns when it arrives.
  base.book.cards={card(69,200,0)}
  local h=vanilla(5,0,3)
  local walker=gathered(h,4000)
  assert(walker.target.card.id==69)
  base.book.cards={card(64,0,-200,90)}
  arrive(h,4100)
  assert(walker.phase=='staging' and walker.target.card.id==64 and h.command.destination.y<0,
    'the wave did not turn when it arrived')
end
print('PASS a wave whose card goes turns within its sector, else to the weakest target')

-- Outcomes reach the cycle: a wave destroyed, regrouped or back home.
do
  reset()
  local g=vanilla(5,0,1)
  local wave=gathered(g,0)
  local u=g.members[1]
  u.valid=false
  waves.entity_died{entity=u,damage_type={name='bullet'},tick=10}
  waves.poll(15,{})
  assert(not waves.state().records[wave.id] and waves.status().cycle.outcomes.destroyed==1,'a destroyed wave was not reported')
  -- Half the dispatch slots die within 1,200 ticks: the wave regroups.
  local rg=vanilla(5,0,6)
  local reg=gathered(rg,100)
  arrive(rg,200)
  minute(3720)
  assert(reg.phase=='dispatched')
  for _,tick in ipairs{3800,3810,3820} do
    local v=table.remove(rg.members)
    v.valid=false
    waves.entity_died{entity=v,damage_type={name='bullet'},tick=tick}
    v.commandable.parent_group=nil
  end
  waves.poll(3835,{})
  assert(waves.status().cycle.outcomes.regrouped==1,'a regrouped wave was not reported')
  -- A released wave walks home and is back.
  waves.release(reg,'stale')
  local tick=3900
  while waves.state().records[reg.id] do
    tick=tick+100
    arrive(rg,tick)
  end
  assert(waves.status().cycle.outcomes.done==1,'a wave back home was not reported')
end
print('PASS a destroyed, regrouped or returned wave reports its outcome to the cycle')

-- Trials (5.5.5): a wave that carries a chosen composition records its
-- outcome once, at the front the composition was chosen for (the menu's
-- front at purchase), whatever the wave's later target: a failure when it is
-- destroyed or regroups without a destroyed target, a success when it comes
-- home after destroying one. A wave with the nests' mix by default records
-- nothing.
do
  reset()
  local trials=require('campaign.brood_trials')
  local wave_notes=require('campaign.wave_notes')
  storage.fed_brood_trials=nil
  local front=contacts.sector({x=200,y=0})
  local a=gathered(vanilla(5,0,5),0)
  assert(storage.fed_cycle.bases[base.id].clutch.front==front,'the clutch did not keep the front it was chosen for')
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  for tick=60,due+60,60 do minute(tick) end
  local cw=assert(clutch_waves()[1])
  assert(cw.mix=='flood' and cw.mix_front==front,'the clutch wave does not carry its composition and front')
  -- The base's default target now lies in another sector.
  base.book.cards={card(66,0,-200)}
  local other=contacts.sector({x=0,y=-200})
  local function evidence(sector,tick) return trials.evidence(base.id,sector,tick) end
  cycle.on_outcome(s,a,'destroyed',due+100)
  assert(evidence(front,due+100).samples==0,'a wave with the nests\' mix by default recorded a trial')
  -- Regrouped after its survivors saw a turret gone: no trial yet.
  wave_notes.of(cw).defenses[1]={id=1,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0,
    destroyed=due+90}
  cycle.on_outcome(s,cw,'regrouped',due+100)
  assert(evidence(front,due+100).samples==0,'a regroup after a destroyed target recorded a trial')
  -- Destroyed later: a failure, at the menu front, once.
  for _,u in ipairs(cw.group.members) do
    u.valid=false
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=due+110}
  end
  waves.poll(due+120,{})
  local e=evidence(front,due+120)
  assert(not waves.state().records[cw.id] and e.samples==1 and e.failures.flood==1,'the destroyed clutch wave recorded no failure')
  assert(evidence(other,due+120).samples==0,'the trial went to the wave\'s later target')
  cycle.on_outcome(s,cw,'destroyed',due+130)
  assert(evidence(front,due+130).samples==1,'a wave recorded its trial twice')
  -- Back home after destroying a target: a success; without one, nothing.
  local function carrier(hit)
    local w={base=base.id,mix='flood',mix_front=front}
    -- A turret seen standing, and one seen gone after a hit.
    wave_notes.of(w).defenses[1]={id=2,seen=due}
    if hit then wave_notes.of(w).defenses[2]={id=3,seen=due,destroyed=due} end
    return w
  end
  cycle.on_outcome(s,carrier(false),'done',due+140)
  assert(evidence(front,due+140).samples==1,'a wave home without a destroyed target recorded a trial')
  cycle.on_outcome(s,carrier(true),'done',due+150)
  e=evidence(front,due+150)
  assert(e.samples==2 and e.successes.flood==1,'a wave home after destroying a target recorded no success')
  -- Regrouped without a destroyed target: a failure.
  cycle.on_outcome(s,carrier(false),'regrouped',due+160)
  e=evidence(front,due+160)
  assert(e.samples==3 and e.failures.flood==2 and e.streaks.flood==1,'a regroup without a destroyed target recorded no failure')
end
print('PASS a wave with a chosen composition records its trial once at the front it was chosen for')

-- A 0.20 save with in-flight assaults: each ends with reason migrated, the
-- card windows they held open close, no credit stays booked or reserved, and
-- their units stay at their nests untouched.
do
  reset()
  local c=card(65,200,0,100)
  c.assault_until=9000
  base.book.cards={c}
  local waiting=units(2,0,3)
  for _,u in ipairs(waiting) do u.commandable.command={type=defines.command.stop,ticks_to_wait=2147480000} end
  storage.fed_assaults={bases={[base.id]={base=base.id,state='gathering',card=65,started=50,claims={waiting[1].unit_number}},
    [base.id+1]={base=base.id+1,state='launched',op=77,size=9}},next_after={},log={},cancelled={}}
  local credits,booked=storage.fed_director.credits,table_size(storage.fed_director.booked)
  cycle.migrate()
  assert(storage.fed_assaults==nil,'the 0.20 assaults stayed')
  assert(storage.fed_cycle.ended.migrated==2,'the in-flight assaults did not end with reason migrated')
  assert(c.assault_until==nil,'a migrated assault kept its card window open')
  assert(storage.fed_director.credits==credits and table_size(storage.fed_director.booked)==booked,'credits moved in migration')
  for _,u in ipairs(waiting) do
    assert(u.commandable.command.ticks_to_wait==2147480000 and not u.commandable.parent_group,'a gathered unit left its nest')
  end
  -- The migrated base starts its cycle with its next adopted wave.
  gathered(vanilla(5,0,5),200)
  assert(asked==1 and eggs()==7,'the migrated base did not start its cycle')
  cycle.migrate()
  assert(storage.fed_cycle.ended.migrated==2,'migration counted twice')
end
print('PASS 0.20 in-flight assaults end migrated with no stuck credits')

-- The assault start rule is gone: no consider, no R93 card filter, no
-- last_tick / reaim / R84 arithmetic and no 30-second cooldown.
do
  assert(not pcall(require,'campaign.assault'),'campaign.assault still loads')
  local file=assert(io.open('mod/campaign/wave_cycle.lua','r'))
  local source=file:read('*a')
  file:close()
  for _,word in ipairs{'consider','last_tick','reaim','R84','R93','recur','next_after','min_group_gathering_time'} do
    assert(not source:find(word,1,true),'wave_cycle still holds '..word)
  end
  assert(cycle.consider==nil and cycle.recur_ticks==nil)
  -- Ruling T10-I2: the march estimate is gone too.
  assert(cycle.estimate==nil and not source:find('estimate_for',1,true) and not source:find('muster',1,true),'the march estimate stayed')
end
print('PASS the assault start rule, its card arithmetic and its cooldown are gone')

-- The cycle never requires the wave layer: waves hands in its services.
do
  local builtin={}
  for name in pairs(package.loaded) do builtin[name]=true end
  for name in pairs(package.loaded) do
    if name:match('^campaign%.') or name:match('^field%.') then package.loaded[name]=nil end
  end
  local real,loading,crossing=require,{},nil
  require=function(name)
    for _,outer in ipairs(loading) do
      if outer=='campaign.wave_cycle' and name=='campaign.waves' then crossing=table.concat(loading,' > ') end
    end
    if package.loaded[name]~=nil then return package.loaded[name] end
    loading[#loading+1]=name
    local module=real(name)
    loading[#loading]=nil
    return module
  end
  require('campaign.wave_cycle')
  require=real
  assert(not crossing,'wave_cycle requires campaign.waves: '..tostring(crossing))
end
print('PASS the cycle requires the wave layer one way')
