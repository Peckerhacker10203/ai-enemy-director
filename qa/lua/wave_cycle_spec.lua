-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7 in-flight
-- assaults): a base's cycle runs from one dispatched wave to the next. At
-- dispatch the base chooses the next cycle's composition and buys its clutch at
-- once; the clutch hatches ahead, waits at its nests and joins the wave that waits
-- there, the next adopted one, or one at its staging point. Without a wave it leaves
-- only for an open hole (ruling WS-1), or alone when no native group took it along within
-- 36,000 ticks (ruling WS-6). The 0.20 assault start rule is gone.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={['fed-role-units']={value='on'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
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
-- Fairness is stubbed; role_fairness_spec runs it on a built supply graph. What it
-- does not field now it keeps, as below the evolution of a tier.
prototypes.mod_data={['fed-roles']={data={units={['small-biter']={role='biter',tier=1,slots=1,price=1,evolution=0},
  ['big-biter']={role='biter',tier=3,slots=2,price=3,evolution=.5},
  ['fed-swarm-biter-1']={role='swarm',tier=1,chassis='biter',slots=1,price=1,evolution=0},
  ['fed-runner-biter-1']={role='runner',tier=1,chassis='biter',slots=1,price=1,evolution=0},
  ['fed-scout-biter-1']={role='scout',tier=1,chassis='biter',slots=1,price=1,evolution=0}}}}}
local fielded={['swarm-1']=true,['runner-1']=true}
package.loaded['campaign.brood_technology']={allowed=function() return fielded end,kept=function() return {['swarm-1']=true,['runner-1']=true} end}
prototypes.entity['small-biter'].speed=.2
prototypes.entity['big-biter']={speed=.15}
storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})

local SMALL={unit='small-biter',spawn_points={{evolution_factor=0,weight=.3},{evolution_factor=.6,weight=0}}}
local BIG={unit='big-biter',spawn_points={{evolution_factor=.5,weight=0},{evolution_factor=1,weight=.4}}}

-- Groups as the engine keeps them: every command is logged, add_member moves
-- a unit, destroy() only unlinks and leaves the units without an order. Script groups are made the same way.
local next_group=700
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.start_moving=function() end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group,u.commandable.command=nil,nil end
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
local composition=require('campaign.composition')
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

-- How often a base chose a composition.
local chosen=0
local choose=composition.choose
composition.choose=function(...) chosen=chosen+1 return choose(...) end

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
-- The group is adopted and sets out at once, as after its wait at the base.
local function gathered(g,tick) return f.sets_out(waves,g,tick) end
-- The group is adopted by the rules of mass: it waits at its base below 0.8 of the
-- target size. Nil when it joined another one.
local function musters(g,tick)
  local id=g.unique_id
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return waves.state().records[id]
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
  base.book.unreachable=nil
  chosen=0
  -- The cases take the default decisions with the operation model off,
  -- unless they ask it (wave_questions_spec covers the questions).
  storage.fed_link.roles.operation=o.model and 'ready' or 'off'
  storage.fed_link.pending,storage.fed_questions=nil,nil
  storage.fed_link.pending={}
  -- A wave below the target size of Medium holds in front of the defence until its
  -- deadline, as with another one on its way to it.
  f.awaited(12)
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

-- The base's cycle.
local function row() return storage.fed_cycle.bases[base.id] end
-- All waves.
local function units_out()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do list[#list+1]=waves.state().records[id] end
  return list
end
-- A hole in the defence that opened at the tick, which was called out already.
local function hole(x,tick)
  local st=require('field.breach').state()
  st.next_id=st.next_id+1
  st.queue[#st.queue+1]={id=st.next_id,position={x=x,y=0},tick=tick,type='wall',dead=9000,wave=0,turrets={},near={},assigned={},called=tick}
end
-- The living units hatched for the base, by unit number.
local function hatchlings()
  local list={}
  for _,id in ipairs(require('field.ordered').keys(storage.fed_brood.stock)) do
    local u=storage.fed_brood.stock[id].unit
    if u.valid and not born.is_scout(u.name) then list[#list+1]=u end
  end
  return list
end
-- The tick by which all eggs of the base are due, 0 without any.
local function due()
  local last=0
  for _,job in pairs(storage.fed_brood.assault_jobs) do
    if job.assault==base.id then last=math.max(last,job.due) end
  end
  return last
end
-- The minutes go by until the base's clutch is ready and waits, or was called at
-- once. Returns that tick; with before, the minute before it is the last to go by.
local function hatch(before)
  local tick=60*math.floor(game.tick/60)
  while true do
    tick=tick+60
    local clutch=row().clutch
    if before and clutch and tick>=due() then return tick end
    minute(tick)
    if not row().clutch or row().clutch.ready then return tick end
  end
end
-- The next wave of the base (o.wave, or one of o.size units adopted 600 ticks
-- before the clutch is due) is out when the clutch is ready, and calls it: the wave
-- holds at its staging point, or walks there (o.walks). Returns the clutch on its way and the wave.
local function called(o)
  o=o or {}
  local wave=o.wave
  if not wave then
    while game.tick+660<due() do minute(60*math.floor(game.tick/60)+60) end
    local g=vanilla(5,0,o.size or 3)
    wave=gathered(g,game.tick+10)
    if not o.walks then arrive(g,game.tick+10) end
    -- The wave holds for a strike at another sector than the one it came for.
    if o.peripheral then wave.target={kind='sector',card=card(68,-60,-200),sector=contacts.sector({x=-60,y=-200}),goal={x=-60,y=-200}} end
  end
  hatch()
  return clutch_waves()[1],wave
end

-- A second nest at the position, of the same base when that is near. Returns it and
-- what takes it off the map again.
local function another_nest(x,y)
  -- The registry lines its nests up anew (nest_registry).
  local function relist()
    s.queues=nil
    for _,e in ipairs(s.nests) do e.older,e.newer=nil,nil end
  end
  local nest=f.entity('unit-spawner','biter-spawner',x,y,f.enemy)
  local number=nest.unit_number
  nest.prototype=home.prototype
  s.nests[2]={id=number,nest=nest}
  s.index[number]=2
  relist()
  bases.migrate(s)
  return nest,function()
    bases.remove(s,number)
    s.nests[2],s.index[number]=nil,nil
    relist()
  end
end

-- The first adopted wave of a base chooses the composition once and buys the
-- second wave's clutch: min(bank, target - its size) slots within the brood
-- room, here 12 - 5 = 7 small biters from a bank of 20. The wave itself goes
-- with its nests' own mix. The clutch takes the top-ranked preset of the
-- base's front: one seen gun turret on the approach and no losses, a flood.
do
  reset()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  assert(wave.mix=='nests','the first wave did not go with its nests\' mix')
  assert(chosen==1,'the first cycle chose its composition '..chosen..' times')
  assert(storage.fed_cycle.bases[base.id].clutch.preset=='flood','the clutch did not take the top-ranked preset')
  assert(eggs()==7 and storage.fed_director.credits==13,'the first clutch was not sized to the gap: '..eggs())
  -- The clutch hatches the flood: swarm and runner biters 60/40.
  local hatch={}
  for _,name in ipairs(storage.fed_brood.assault_jobs[home.unit_number].units) do hatch[name]=(hatch[name] or 0)+1 end
  assert(hatch['fed-swarm-biter-1']==4 and hatch['fed-runner-biter-1']==3,'the clutch does not hatch its composition')
  -- A second wave of the same cycle buys nothing.
  gathered(vanilla(5,0,3),10)
  assert(chosen==1 and eggs()==7,'a second adopted wave of the first cycle bought again')
  -- A map without a bank buys no clutch, so its base chooses no composition.
  reset()
  storage.fed_director=nil
  gathered(vanilla(5,0,5),0)
  assert(chosen==0 and eggs()==0,'a base without a bank chose its composition '..chosen..' times')
end
print('PASS the first adopted wave chooses the composition and buys a clutch sized to the gap')

-- The bank, the brood room (R85: the nursery keeps one scout batch of its
-- own room, 16 - 2) and the target's slots each bound the clutch.
do
  reset{credits=6}
  gathered(vanilla(5,0,5),0)
  assert(eggs()==6,'the bank did not bound the clutch: '..eggs())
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
  for _,case in ipairs{{last=40,size=6},{last=10,size=6},{last=5,size=7},{last=40,max=7,size=4},{last=3,credits=8,size=8}} do
    reset{credits=case.credits}
    group.max_unit_group_size=case.max or 200
    gathered(vanilla(5,0,case.last),0)
    assert(eggs()==case.size,'after a wave of '..case.last..' the clutch holds '..eggs()..' units')
  end
  group.max_unit_group_size=200
  -- The next large group takes the clutch in and goes with it.
  reset()
  local first=vanilla(5,0,40)
  local a=gathered(first,0)
  arrive(first,100)
  assert(a.phase=='dispatched','a wave above its target size did not go at once')
  local second=vanilla(5,0,40)
  local b=gathered(second,hatch()+10)
  arrive(second,game.tick+1500)
  assert(b.phase=='dispatched' and b.slots==46 and #second.members==46 and b.mix=='flood','a large wave did not go with its clutch')
end
print('PASS a clutch is at least half the target size, also after a larger wave')

-- Code chooses the composition (5.9.3): with the operation model ready the base buys at
-- once as it does without a host, and asks nothing.
do
  reset{model=true}
  gathered(vanilla(5,0,5),0)
  assert(row().clutch and row().clutch.preset=='flood' and row().clutch.bought==0 and eggs()==7,
    'a base with a host did not buy its clutch at once')
  assert(next(storage.fed_link.pending)==nil,'a base asked a model for its composition')
end
print('PASS a base with a host buys its clutch at once and asks nothing')

-- The wave question through the wave layer (5.2.9), at a base that knows two
-- sectors: a wave at its staging point holds while its reply may come, even
-- at its target size, and goes on a go answer below it; without a reply the
-- default sends a wave at its target size after the 300-tick window. A hold
-- answer holds the wave only while another wave of the base walks to its
-- staging point, never past its hold deadline.
do
  -- A timing of 1,000 ms leaves room for several waves. No turret covers the way to either
  -- sector, so each is a choice for a wave that came for the other; the gun beside the one
  -- in the east leaves only the one in the north an outpost.
  local function ask_model(defenses)
    reset{model=true,credits=0,cards={card(60,200,0),card(61,0,-200)},defenses=defenses or {gun(1,200,40)}}
    storage.fed_link.median_ms={operation=1000}
  end
  local g,wave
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
  -- is the outpost in the north, which no turret covers; with losses of more than half
  -- the wave there it is the sector in the east, whose guns weigh as much as those losses.
  for _,kind in ipairs{'go','outpost'} do
    ask_model(kind=='outpost' and {gun(1,180,0),gun(2,180,8)} or nil)
    if kind=='outpost' then base.book.deaths[contacts.sector({x=0,y=-200})]={count=4,tick=3000,by_type={}} end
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
  -- asks: its answer is spent.
  local east=contacts.sector({x=200,y=0})
  ask_model()
  staged(5,5000)
  answer('wave:'..wave.id,'wave:'..wave.id..':go:'..east,5120)
  minute(5180)
  assert(wave.phase=='staging' and wave.target.card.id==60)
  waves.entity_died{entity=f.entity('ammo-turret','gun-turret',10,0,f.player),cause=g.members[1],tick=5190}
  waves.field(5220,rules())
  assert(wave.phase=='breach','the wave was not called to the breach')
  local q=storage.fed_questions.waves[wave.id]
  assert(not (q and (q.choice or q.turn or q.turned)),'the wave called to a breach keeps its answer')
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
  print('PASS an answer ends with what it was asked about: a breach call, a card that went')
end

-- The cycle: the first wave goes without its clutch, and its dispatch buys
-- nothing while that clutch waits. The clutch hatches and waits at its nests; the
-- next adopted wave takes it along as it is adopted, whatever their sectors, and
-- that dispatch buys the next cycle's clutch exactly once.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  assert(a.phase=='holding')
  local ready=hatch()
  for tick=ready+60,3540,60 do minute(tick) end
  local clutch=hatchlings()
  assert(#clutch==7 and not clutch_waves()[1],'the clutch left its nests')
  for _,u in ipairs(clutch) do
    assert(not u.commandable.parent_group and born.standby(u,u.commandable.command),'a hatchling does not wait at its nest')
  end
  -- The first wave goes at its deadline with its own units; the waiting
  -- clutch keeps the cycle's purchase.
  minute(3600)
  assert(a.phase=='dispatched' and a.dispatch_slots==5,'the first wave did not go with its own units')
  assert(chosen==1 and eggs()==0 and row().clutch,'the first dispatch bought while its clutch waited')
  -- The wave keeps its own default target, now in another sector. It goes with 10
  -- of its 12 slots at its own deadline, so its dispatch buys a clutch of half the
  -- target size, once.
  base.book.cards[2]=card(66,0,-200)
  local bg=vanilla(5,0,3)
  local b=gathered(bg,3700)
  assert(b.target.card.id==66 and b.slots==10 and b.mix=='flood' and not row().clutch,'the next wave did not take the clutch along')
  for _,u in ipairs(clutch) do assert(u.commandable.parent_group==bg) end
  arrive(bg,3800)
  for tick=3840,7260,60 do minute(tick) end
  assert(b.phase=='holding' and chosen==1,'the wave went before its hold deadline')
  minute(7320)
  assert(b.phase=='dispatched' and b.dispatch_slots==10,'the wave did not go at its deadline')
  assert(chosen==2 and eggs()==6 and storage.fed_cycle.bought==2,'the second dispatch did not buy the next clutch')
  for tick=7380,7920,60 do minute(tick) end
  assert(chosen==2 and storage.fed_cycle.bought==2,'the next clutch was bought more than once')
  assert(waves.status().cycle.alone==0,'a clutch that joined counted as going alone')
end
print('PASS the clutch waits at its nests, joins the next wave, and each dispatch buys once')

-- Mass (ruling WS-1): a clutch never leaves alone, but for ruling WS-6 below. Without a wave
-- it waits at its nests and the next wave of its base takes it along: whole, or what is left of it.
for _,case in ipairs{'whole','thinned'} do
  reset()
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  local list=hatchlings()
  assert(#list==7)
  if case=='thinned' then for i=1,3 do list[i].valid=false end end
  for tick=ready+60,ready+21600,60 do minute(tick) end
  assert(row().clutch and #units_out()==0 and waves.status().cycle.alone==0 and chosen==1,case..': a clutch left its nests alone')
  local wave=gathered(vanilla(5,0,3),ready+21610)
  assert(wave.slots==(case=='whole' and 10 or 7) and wave.mix=='flood' and not row().clutch,case..': the next wave did not take the clutch')
end
print('PASS a clutch never leaves alone')

-- The one exception (ruling WS-6): a ready clutch that no native group of its base took along
-- within 36,000 ticks goes alone, as a wave of its own with one order, and frees its places in
-- the brood's stock, which all bases share. Until then it waits. It goes only when its base
-- knows a target and the budget does not pause (the grace period, the rest after a heavy
-- attack), and a save made while it waits goes on: the wait counts from the tick it was ready.
local ALONE=36000
for _,case in ipairs{'plain','saved','grace','rest','unknown'} do
  reset()
  -- In front of the defence nobody is on its way to wait for.
  f.awaited()
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local ready=hatch()
  assert(#hatchlings()==7 and brood.status().stock==7)
  local director,paced=storage.fed_director,rules()
  local goes=ready+ALONE
  if case=='grace' then director.grace_until=goes+6000 end
  if case=='rest' then director.peak_tick=goes-30 end
  if case=='unknown' then goes=goes+600 end
  while budget.defense_only(director,paced,goes) do goes=goes+60 end
  assert((goes>ready+ALONE)==(case~='plain' and case~='saved'),case..': the pause or the wait did not reach the limit')
  for tick=ready+60,goes-60,60 do
    -- The book sees its card at every minute, except in the case of no target.
    base.book.cards=case=='unknown' and {} or {card(60,200,0,tick)}
    minute(tick)
    if case=='saved' and tick==ready+19980 then
      local function reloaded(v)
        if type(v)~='table' then return v end
        local copy={}
        for key,value in pairs(v) do copy[key]=reloaded(value) end
        return copy
      end
      storage.fed_cycle=reloaded(storage.fed_cycle)
    end
  end
  assert(row().clutch and #units_out()==0 and waves.status().cycle.alone==0 and chosen==1,case..': a clutch left its nests before its time')
  base.book.cards={card(60,200,0,goes)}
  local clutch=hatchlings()
  minute(goes)
  local out=units_out()
  assert(#out==1 and out[1].slots==7 and out[1].mix=='flood' and not out[1].clutch and waves.status().cycle.alone==1,
    case..': the clutch did not go alone at its limit')
  assert(#out[1].group.log==1,case..': the lone wave was given '..#out[1].group.log..' orders')
  -- It walks to its staging point and goes on there, and its base buys the next clutch.
  arrive(out[1].group,goes+600)
  assert(out[1].phase=='dispatched' and chosen==2 and eggs()>0,case..': the lone wave did not go on')
  for tick=goes+660,goes+3000,60 do
    base.book.cards={card(60,200,0,tick)}
    minute(tick)
  end
  assert(#units_out()==1 and waves.status().cycle.alone==1,case..': the clutch went more than once')
  -- Its units are its wave's: they hold no place in the stock once they are spent.
  local held=brood.status().stock
  for _,u in ipairs(clutch) do u.valid=false end
  minute(goes+3060)
  assert(#clutch==7 and brood.status().stock==held-7,case..': the places of the clutch stay held')
end
print('PASS a clutch that no native group took along goes alone after 36,000 ticks')

-- Only an open hole in reach lets a clutch go without a wave: as soon as it is open, or
-- as soon as the clutch has hatched, and in the budget's pause too. It goes to the hole
-- with the composition it was chosen for, and its base buys the next one.
for _,case in ipairs{'waits','hatches','pause','far','old','rebuilt'} do
  reset()
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local tick=hatch(case=='hatches')
  hole(case=='far' and 150 or 100,tick-(case=='old' and 3600 or 0))
  if case=='rebuilt' then
    base.book.defenses[2]=gun(2,100,0)
    base.book.defenses[2].seen=tick+10
  end
  if case=='pause' then storage.fed_director.grace_until=tick+6000 end
  if case~='hatches' then tick=tick+60 end
  minute(tick)
  local wave=units_out()[1]
  local goes=case=='waits' or case=='hatches' or case=='pause'
  assert((wave~=nil)==goes and #units_out()==(goes and 1 or 0) and (row().clutch and row().clutch.ready)==(not goes and tick-60 or nil),
    case..': the clutch and the hole')
  if goes then
    assert(wave.phase=='breach' and wave.slots==7 and wave.mix=='flood' and wave.mix_front and not wave.clutch
      and waves.status().cycle.alone==1,case..': the clutch did not go to the hole')
    assert(chosen==(case=='pause' and 1 or 2) and (row().owed~=nil)==(case=='pause'),case..': the next clutch')
  end
  storage.fed_breaches=nil
end
print('PASS an open hole lets a clutch go at once and without a wave')

-- A clutch meets the base's next wave whatever their sectors (5.2.11): the wave was
-- adopted after the purchase and set out before the clutch was ready, so it calls
-- the clutch to its staging point; the wave of the clutch's own cycle does not. They
-- merge there, whichever is the larger, for the wave's target, and the merged
-- wave keeps the wave's hold.
for _,case in ipairs{'larger','smaller','first','peripheral'} do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  base.book.cards={card(67,0,-200)}
  local clutch,wave=called{size=case=='larger' and 9 or 3,walks=case=='first',peripheral=case=='peripheral'}
  base.book.cards[2]=card(60,200,0)
  assert(clutch.slots==7 and clutch.staging.y==wave.staging.y and wave.staging.y<0 and clutch.target.card.id==67 and a.staging.y==0,
    case..': the clutch was not called to the next wave of its base')
  assert(not row().clutch and waves.status().cycle.waiting==1)
  local g,tick=wave.group,game.tick
  arrive(clutch.group,tick+600)
  if case=='first' then
    -- The clutch is there first: it holds while the wave is on its way.
    local c=clutch.group.command
    assert(clutch.phase=='holding' and c.type==defines.command.stop and c.ticks_to_wait<=600,'the clutch does not hold for its wave')
    complete(clutch.group,tick+1200)
    minute(tick+1260)
    assert(clutch.phase=='holding' and clutch.group.command.type==defines.command.stop,'the clutch did not renew its hold')
    arrive(g,tick+1300)
  end
  local host,donor=wave,clutch
  if case~='larger' then host,donor=clutch,wave end
  assert(donor.phase=='merged' and host.phase~='merged' and not host.clutch and host.slots==(case=='larger' and 16 or 10),
    case..': the clutch and the wave did not merge')
  assert(host.target.card.id==67 and host.hold_from==wave.adopted and host.mix=='flood' and waves.status().cycle.alone==0,
    case..': the merged wave does not go on as the wave')
end
print('PASS a clutch that was ready late is called to the next wave of its base')

-- A clutch is called only to a wave it reaches before the hold deadline of that one. One
-- that went, is due for its release or lost its group calls none.
do
  for _,o in ipairs{{left=1900,goes=true},{left=1400},{left=1900,release_due='bound'},{left=1900,phase='dispatched'},
      {left=1900,gone=true}} do
    reset()
    gathered(vanilla(5,0,5),0)
    local g=vanilla(5,0,3)
    local wave=gathered(g,10)
    local ready=hatch(true)
    arrive(g,ready-30)
    wave.hold_from=ready+o.left-3600
    minute(ready-30)
    wave.release_due,wave.phase=o.release_due,o.phase or wave.phase
    if o.gone then
      for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
      g.valid=false
    end
    -- 145 tiles to the staging point, at half the speed of a swarm biter.
    minute(ready)
    assert((clutch_waves()[1]~=nil)==(o.goes or false) and (row().clutch==nil)==(o.goes or false),
      'a wave '..o.left..' ticks before it leaves')
  end
end
print('PASS a clutch is called only where it arrives in time')

-- A called clutch whose wave leaves without it does not wait at the staging point
-- (ruling N-10): it walks back, waits at its nests as before, and the next
-- adopted wave takes it. Nothing is bought meanwhile. One whose wave moved, or
-- which another wave can take, walks there.
for _,case in ipairs{'leaves','arrives late','moves','turns','another','gone'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called{walks=case=='turns'}
  local record,ready,cg,tick=clutch.clutch,clutch.clutch.ready,clutch.group,game.tick
  local function back()
    assert(clutch.phase=='home' and cycle.called(base.id)==clutch and cg.command.distraction==defines.distraction.none,
      case..': the clutch does not walk back')
  end
  if case=='moves' then
    base.book.defenses[2]=gun(2,150,10)
    minute(tick+60)
    assert(wave.phase=='staging' and wave.staging.x<150 and clutch.phase=='staging' and clutch.staging.x==wave.staging.x,
      'the clutch did not follow its wave to another staging point')
  elseif case=='turns' then
    base.book.cards={card(67,0,-200)}
    arrive(wave.group,tick+50)
    minute(tick+60)
    assert(wave.phase=='staging' and wave.staging.y<0 and clutch.phase=='staging' and clutch.staging.y==wave.staging.y
      and clutch.target.card.id==67,'the clutch did not follow its wave to another target')
  elseif case=='another' then
    local g=vanilla(5,0,2)
    base.book.cards[2]=card(67,0,-200)
    base.book.deaths[contacts.sector({x=200,y=0})]={count=20,tick=0,by_type={}}
    local other=gathered(g,tick+10)
    assert(other.staging.y<0 and other.slots==2,'the second wave stages at the same point')
    waves.dissolve(wave,'disabled')
    clutch.restaged=1
    minute(tick+60)
    assert(clutch.phase=='staging' and clutch.staging.y==other.staging.y and clutch.target.card.id==67 and not clutch.restaged,
      'the clutch was not called to the other wave')
  else
    if case=='gone' then waves.dissolve(wave,'disabled')
    else
      wave.hold_from,wave.hold_deadline=tick+60-3600,tick+60
      if case=='leaves' then minute(tick+60) else
        complete(wave.group,tick+60)
        arrive(cg,tick+70)
      end
      assert(wave.phase=='dispatched')
    end
    if case=='gone' then minute(tick+60) end
    back()
    assert(storage.fed_cycle.bought==1 and chosen==1 and waves.status().cycle.waiting==1,case..': the base bought beside its clutch')
    local orders=#cg.log
    minute(game.tick+60)
    assert(#cg.log==orders,case..': the clutch got another order on its way back')
    for _,u in ipairs(cg.members) do u.commandable.command=nil end
    while clutch.phase=='home' do arrive(cg,game.tick+100) end
    assert(row().clutch==record and record.ready==ready and not cg.valid and not waves.status().cycle.outcomes.done,
      case..': the clutch does not wait again')
    for _,u in ipairs(hatchlings()) do assert(born.standby(u,u.commandable.command),'a hatchling does not wait at its nest') end
    local next_wave=gathered(vanilla(5,0,3),game.tick+10)
    assert(next_wave.slots==10 and next_wave.mix=='flood',case..': the next wave did not take the clutch')
  end
end
print('PASS a called clutch follows its wave, or returns to its nests without one')

-- They also meet when the wave comes to a point beside the clutch for another sector,
-- whichever stands there first: the wave turned, or it is another wave of the base.
-- The two go for the wave's target.
for _,case in ipairs{'turned, clutch first','turned, wave first','another'} do
  for _,size in ipairs{2,9} do
    reset()
    gathered(vanilla(5,0,5),0)
    local clutch,wave=called{size=size,walks=case=='another'}
    local tick=game.tick
    local point={x=clutch.staging.x,y=clutch.staging.y}
    if case=='another' then arrive(clutch.group,tick+10) end
    base.book.cards={card(61,200,-5)}
    if case=='another' then
      waves.dissolve(wave,'disabled')
      wave=gathered(vanilla(5,0,size),tick+20)
    else
      wave.hold_deadline=tick
      complete(wave.group,tick+10)
    end
    assert(wave.phase=='staging' and wave.target.card.id==61 and wave.target.sector~=clutch.target.sector
      and (wave.staging.x-point.x)^2+(wave.staging.y-point.y)^2<=16^2,case..': the wave does not come for a neighbouring sector')
    -- Both sectors are known again, so neither turns by itself.
    base.book.cards[2]=card(60,200,0)
    if case=='turned, wave first' then arrive(wave.group,tick+20) end
    if case~='another' then arrive(clutch.group,tick+30) end
    if case~='turned, wave first' then arrive(wave.group,tick+40) end
    local host,donor=wave,clutch
    if size<7 then host,donor=clutch,wave end
    assert(donor.phase=='merged' and not host.clutch and host.slots==7+size,case..': the wave and the clutch beside it did not merge')
    assert(host.target.card.id==61 and host.phase==(size<7 and 'holding' or 'dispatched'),
      case..': the merged wave does not go on for the target of the wave')
  end
end
print('PASS a clutch and a wave that stand side by side merge whatever their sectors')

-- A called clutch that died, or whose group the engine deleted, waits for its check,
-- which forms the group of a living one anew: it goes on.
for _,case in ipairs{'died','taken apart'} do
  reset()
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local clutch,wave=called()
  waves.dissolve(wave,'disabled')
  local tick,clutch_slots=game.tick,clutch.slots
  if case=='died' then
    for _,u in ipairs{table.unpack(clutch.group.members)} do
      u.valid=false
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=tick+10}
      u.commandable.parent_group=nil
    end
    clutch.group.members={}
  else
    for _,u in ipairs(clutch.group.members) do u.commandable.parent_group=nil end
    clutch.group.valid=false
  end
  minute(tick+60)
  assert(cycle.called(base.id)==clutch and clutch.phase=='staging',case..': the clutch got an order')
  waves.poll(tick+75,{})
  if case=='died' then assert(waves.status().cycle.outcomes.destroyed==1 and not cycle.called(base.id),'the dead clutch was not reported')
  else assert(clutch.group.valid and clutch.slots==clutch_slots and cycle.called(base.id)==clutch,'the living clutch was given up') end
end
print('PASS a called clutch that is gone gets no order')

-- A called clutch that cannot get to the staging point, or is released as stale,
-- returns to its nests and waits on for the next wave. Its wave stands there, so the sector of that wave is not out of reach.
for _,case in ipairs{'fails','stale'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local record,ready,tick=clutch.clutch,clutch.clutch.ready,game.tick
  if case=='stale' then waves.release(clutch,'stale') else
    while clutch.phase=='staging' do
      tick=tick+60
      if clutch.waiting then complete(clutch.group,tick) else
        clutch.group.command,game.tick=nil,tick
        waves.on_command_completed{unit_number=clutch.id,result=defines.behavior_result.fail,tick=tick}
      end
    end
  end
  assert(clutch.phase=='home' and cycle.called(base.id)==clutch,case..': the clutch does not return to its nests')
  waves.dissolve(wave,'disabled')
  while clutch.phase=='home' do arrive(clutch.group,game.tick+100) end
  assert(row().clutch==record and not waves.status().cycle.outcomes.done,case..': the clutch does not wait again')
  assert(not base.book.unreachable,case..': a clutch that could not get to its wave put the sector of that out of reach')
  assert(record.ready==ready and gathered(vanilla(5,0,3),game.tick+10).slots==10,case..': the next wave did not take the clutch')
end
print('PASS a called clutch that cannot get to its wave waits at its nests again')

-- One whose group cannot get home either stays the clutch of its base: its units walk
-- home singly, the next wave takes them once all are there, and nothing is bought
-- meanwhile. A map that takes the waves back still takes it apart.
for _,case in ipairs{'fails','stale','switched off'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local record,cg,tick=clutch.clutch,clutch.group,game.tick
  local unreachable=waves.state().released.home_unreachable or 0
  waves.dissolve(wave,'disabled')
  minute(tick+60)
  assert(clutch.phase=='home')
  move(cg,{x=100,y=0})
  if case=='switched off' then
    waves.dissolve_all('disabled')
    assert(not row().clutch and waves.status().cycle.outcomes.dissolved==3,'a switched-off map kept a called clutch')
  else
    if case=='stale' then
      clutch.left=0
      waves.poll(tick+60+3615,{})
    else
      for at=tick+120,tick+1200,60 do
        if clutch.phase~='home' then break end
        if clutch.waiting then complete(cg,at) else
          cg.command,game.tick=nil,at
          waves.on_command_completed{unit_number=clutch.id,result=defines.behavior_result.fail,tick=at}
        end
      end
    end
    assert(not cg.valid and row().clutch==record and not waves.status().cycle.outcomes.done and waves.status().cycle.outcomes.dissolved==1,
      case..': the clutch that could not get home is none any more')
    assert(waves.state().released.home_unreachable==unreachable+1,case)
    tick=60*math.ceil(game.tick/60)
    minute(tick)
    local early=gathered(vanilla(5,0,3),tick+10)
    assert(early.slots==3,case..': a wave took a clutch that is on its way')
    waves.dissolve(early,'disabled')
    for _,u in ipairs(hatchlings()) do
      local c=u.commandable.command
      assert(c.type==defines.command.go_to_location,case..': a unit of the clutch does not walk home')
      u.position={x=c.destination.x,y=c.destination.y}
    end
    minute(tick+60)
    assert(chosen==1 and gathered(vanilla(5,0,3),tick+70).slots==10,case..': the next wave did not take the clutch')
  end
end
print('PASS a called clutch whose group cannot get home walks home singly and stays the clutch')

-- A clutch of which nobody lives is none any more, though its base's scouts live.
-- One that is in a fight joins the wave at its base after it. The fighters of a
-- clutch whose base left the registry go with a later wave.
do
  reset()
  storage.fed_director.recon_credits=2
  gathered(vanilla(5,0,5),0)
  local ready=hatch()
  local scouts=0
  for _,r in pairs(storage.fed_brood.stock) do scouts=scouts+(born.is_scout(r.unit.name) and 1 or 0) end
  assert(scouts>0)
  for _,u in ipairs(hatchlings()) do u.valid=false end
  minute(ready+60)
  assert(not row().clutch,'a dead clutch waits')
  reset()
  gathered(vanilla(5,0,5),0)
  ready=hatch()
  local fighters=hatchlings()
  for _,u in ipairs(fighters) do u.commandable.distraction_command={type=defines.command.attack} end
  local muster=musters(vanilla(5,0,2),ready+10)
  minute(ready+60)
  assert(row().clutch and muster.slots==2,'a clutch in a fight joined the wave at its base')
  for _,u in ipairs(fighters) do u.commandable.distraction_command=nil end
  minute(ready+120)
  assert(not row().clutch and muster.phase=='gathering' and muster.slots==9 and muster.mix=='flood','the clutch did not join the wave after its fight')
  reset()
  gathered(vanilla(5,0,5),0)
  ready=hatch()
  s.bases[base.id]=nil
  minute(ready+10860)
  s.bases[base.id]=base
  assert(not row(),'the cycle of a base that left goes on')
  storage.fed_director.credits=0
  gathered(vanilla(5,0,3),ready+10870)
  local wave=gathered(vanilla(5,0,3),ready+10880)
  assert(wave.slots==10 and wave.mix=='nests','the fighters of a clutch that is none any more did not join a wave')
end
print('PASS a clutch without a living fighter is none any more, and one in a fight waits on')

-- The 0.20 pause: while the budget holds to defense (the grace period, or the pause
-- after a heavy attack of its own) no clutch is bought. One that was bought before joins
-- the wave at its base, and a vanilla wave goes at its deadline.
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  local ready=hatch()
  storage.fed_director.grace_until=ready+12200
  for tick=ready+60,ready+7200,60 do minute(tick) end
  assert(row().clutch and a.phase=='dispatched','the pause held back a vanilla wave at its deadline')
  local muster=musters(vanilla(5,0,3),ready+7210)
  assert(muster.slots==10 and not row().clutch,'a clutch bought before the pause did not join the wave')
  minute(ready+7260)
  assert(chosen==1 and eggs()==0,'a clutch was bought in the pause')
end
print('PASS in the pause of the budget nothing is bought, and a clutch goes with its wave')

-- The owed clutch (ruling N-9): a base that could not buy in that pause chooses its
-- composition and buys once the pause ends, for the last wave that ordered it, and
-- once only.
do
  -- The first wave, adopted in the grace period and still at its staging point.
  reset()
  storage.fed_director.grace_until=1000
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  for tick=120,960,60 do minute(tick) end
  assert(eggs()==0 and chosen==0 and storage.fed_director.credits==20,'a clutch was bought in the grace period')
  minute(1020)
  assert(eggs()==7 and chosen==1 and storage.fed_cycle.bought==1,'the owed clutch was not bought once the pause ended')
  for tick=1080,1200,60 do minute(tick) end
  assert(chosen==1 and storage.fed_cycle.bought==1 and storage.fed_director.credits==13,'the owed clutch was bought again')
  -- Its buyer is the wave that ordered it, so it serves the next one.
  assert(row().clutch.buyer==a.id and row().clutch.bought==0,'the owed clutch lost its purchase')
  -- Two dispatches in one pause owe one clutch, the last one's: 12 - 5 slots, not
  -- 12 - 3. The target is near, so the clutch gets to a wave in time.
  reset{cards={card(60,100,0)},defenses={gun(1,90,0)}}
  storage.fed_director.grace_until=8000
  local bg=vanilla(5,0,3)
  local b=gathered(bg,0)
  arrive(bg,100)
  minute(3600)
  local cg=vanilla(5,0,5)
  local c=gathered(cg,3700)
  arrive(cg,3800)
  minute(7320)
  assert(b.phase=='dispatched' and c.phase=='dispatched' and chosen==0,'the pause held a wave back or a composition was chosen in it')
  -- The next wave gathers in the pause too: it takes nothing, and the clutch may
  -- still serve it.
  local dg=vanilla(5,0,3)
  local d=gathered(dg,7900)
  arrive(dg,7980)
  assert(d.slots==3 and d.mix=='nests')
  minute(8040)
  assert(chosen==1 and eggs()==7 and row().clutch.buyer==c.id and row().clutch.bought==7320,
    'the owed clutches were added up, or the wrong one was bought: '..eggs())
  assert(called{wave=d}==clutch_waves()[1] and clutch_waves()[1],'the owed clutch does not serve the wave adopted since')
  -- The base's next dispatch comes first, before a minute has passed: it buys its own
  -- clutch and nothing stays owed.
  reset()
  storage.fed_director.grace_until=3650
  local eg=vanilla(5,0,3)
  gathered(eg,0)
  arrive(eg,100)
  minute(3600)
  local fg=vanilla(5,0,14)
  local e=gathered(fg,3640)
  arrive(fg,3655)
  assert(e.phase=='dispatched' and chosen==1 and eggs()==6,'the next dispatch did not buy its own clutch')
  minute(3660)
  assert(chosen==1 and storage.fed_cycle.bought==1,'the dispatch left a clutch owed beside its own')
  -- A dispatch that meets the base's clutch leaves nothing owed.
  reset()
  local hg=vanilla(5,0,5)
  local h=gathered(hg,0)
  arrive(hg,100)
  local ready=hatch()
  storage.fed_director.grace_until=4000
  for tick=ready+60,3660,60 do minute(tick) end
  assert(h.phase=='dispatched' and row().clutch,'the clutch did not wait')
  local ig=vanilla(5,0,3)
  assert(gathered(ig,3700).slots==10)
  minute(4020)
  assert(chosen==1 and storage.fed_cycle.bought==1,'a dispatch beside a waiting clutch left one owed')
  -- A base that is gone when the pause ends buys nothing.
  reset()
  storage.fed_director.grace_until=1000
  gathered(vanilla(5,0,5),0)
  s.bases[base.id]=nil
  minute(1020)
  s.bases[base.id]=base
  assert(not row() and chosen==0,'a base that left keeps its owed clutch')
end
print('PASS a clutch that the pause held back is owed and bought once when the pause ends')

-- An order the bank could not pay is owed as well (ruling N-11): the base
-- buys once the bank holds a credit for each slot of half its target size, here 6.
do
  local bank
  local function credits(n) storage.fed_director.credits=n end
  -- With an empty bank nothing is chosen, whether the order is new or the pause held it.
  for _,pause in ipairs{false,true} do
    reset{credits=0}
    bank=storage.fed_director
    if pause then bank.grace_until=600 end
    gathered(vanilla(5,0,5),0)
    for tick=60,720,60 do minute(tick) end
    assert(chosen==0 and row().owed,'a base chose with an empty bank')
    credits(5)
    minute(780)
    assert(chosen==0 and eggs()==0,'a base chose with too little in the bank')
    credits(6)
    minute(840)
    assert(chosen==1 and eggs()==6 and row().clutch.bought==0 and not row().owed,'the owed clutch was not bought with enough in the bank: '..eggs())
    credits(20)
    for tick=900,1020,60 do minute(tick) end
    assert(chosen==1 and storage.fed_cycle.bought==1,'the owed clutch was bought again')
  end
  -- The pause holds it as any other.
  reset{credits=0}
  gathered(vanilla(5,0,5),0)
  storage.fed_director.grace_until=600
  credits(20)
  minute(60)
  assert(chosen==0 and row().owed,'an owed clutch was bought in the pause')
  minute(600)
  assert(eggs()==7 and not row().waits,'the owed clutch was not bought after the pause')
  -- The next dispatch buys nothing below it either (ruling N-12).
  reset{credits=0}
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  arrive(ag,100)
  credits(5)
  a.hold_from=120-3600
  minute(120)
  assert(a.phase=='dispatched' and chosen==0 and eggs()==0 and row().owed.tick==120 and row().waits==0,'the next dispatch bought with too little in the bank')
  credits(6)
  minute(180)
  assert(chosen==1 and eggs()==6 and not row().owed and not row().waits,'the order of the next dispatch was not bought')
  -- A bank that can never hold half the target size pays what it holds: 12 credits of
  -- a young colony, for 15 of 30 slots.
  reset{credits=0,difficulty='hard',evolution=.3}
  storage.fed_director.maturity=0
  gathered(vanilla(5,0,40),0)
  credits(11)
  minute(60)
  assert(eggs()==0)
  credits(12)
  minute(120)
  assert(eggs()==12,'a base waits for more than the bank can hold')
  -- Half of 23 slots are 12.
  reset{credits=0,evolution=.3}
  gathered(vanilla(5,0,40),0)
  credits(11)
  minute(60)
  assert(chosen==0)
  credits(12)
  minute(120)
  assert(chosen==1 and eggs()==12)
end
print('PASS an order the bank could not pay is bought once the bank holds enough')

-- Bases that share the bank buy what they owe in the order they began to wait for it,
-- so none waits for ever behind another that orders more often.
do
  reset{credits=0}
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  assert(other.id>base.id)
  local function row_of(b) return storage.fed_cycle.bases[b.id] end
  gathered(vanilla(0,605,5),0)
  minute(60)
  gathered(vanilla(5,0,5),70)
  minute(120)
  assert(row_of(other).owed and row().owed and chosen==0)
  -- It orders again, and keeps its place.
  cycle.on_dispatch(s,{id=1,base=other.id,slots=5},130,rules())
  -- A dispatch does not pass it.
  storage.fed_director.credits=7
  cycle.on_dispatch(s,{id=2,base=base.id,slots=5},140,rules())
  assert(row().owed.tick==140 and chosen==0,'a dispatch bought before the base that has waited longer')
  minute(180)
  assert(row_of(other).clutch and row().owed and chosen==1,'the base that has waited longest was passed over')
  storage.fed_director.credits=7
  minute(240)
  assert(row().clutch and chosen==2,'the second base did not buy next')
  -- Of two that wait since the same tick the one with the lower id buys first.
  reset{credits=0}
  gathered(vanilla(0,605,5),0)
  gathered(vanilla(5,0,5),0)
  storage.fed_director.credits=7
  minute(60)
  assert(row().clutch and row_of(other).owed,'two bases that wait since the same tick hold each other up')
  -- One that finds no room any more is out of the line.
  reset{credits=0}
  gathered(vanilla(0,605,5),0)
  gathered(vanilla(5,0,5),10)
  brood.update(10,rules(),home)
  storage.fed_brood.local_count[far.unit_number]=16
  minute(60)
  storage.fed_director.credits=7
  minute(120)
  assert(row().clutch and row_of(other).owed and not row_of(other).waits,'a base that lost its room holds up the line')
  remove()
end
print('PASS the base that has waited longest for the bank buys first')

-- A full bank that cannot pay one unit of the composition, here 6 credits of a young
-- colony for units of 10, pays the nests' mix. Where it cannot pay that either the
-- order stays owed, without another choice and without a place in the line.
do
  local prices=prototypes.mod_data['fed-roles'].data.units
  local start=settings.global['fed-wave-start'].value
  local old={}
  local function price(name,n)
    old[name]=old[name] or prices[name].price
    prices[name].price=n
  end
  local function opening(n)
    settings.global['fed-wave-start'].value=n
    map_rules.accept_change('fed-wave-start')
  end
  opening(0)
  price('fed-swarm-biter-1',10)
  price('fed-runner-biter-1',10)
  local function young()
    reset{evolution=.9,credits=6}
    storage.fed_director.maturity=0
    assert(budget.cap(storage.fed_director,rules())==6)
  end
  young()
  gathered(vanilla(5,0,5),0)
  local clutch=row().clutch
  assert(clutch and clutch.preset=='nests' and not clutch.front and eggs()==2 and chosen==1 and not row().owed and not row().waits,
    "a base that cannot pay its composition did not buy its nests' mix: "..eggs())
  price('big-biter',10)
  young()
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  gathered(vanilla(5,0,5),0)
  for tick=60,600,60 do minute(tick) end
  assert(row().owed and not row().clutch and not row().waits and chosen==1 and eggs()==0,'an order that the bank cannot pay was dropped or chosen again')
  price('big-biter',3)
  gathered(vanilla(0,605,5),610)
  assert(storage.fed_cycle.bases[other.id].clutch and chosen==2,'an order that the bank cannot pay holds up the line')
  -- A pause ends the choice. The colony grew, and the bank pays the composition that is
  -- chosen after it, for the defense that was seen meanwhile.
  storage.fed_director.maturity,storage.fed_director.credits,storage.fed_director.grace_until=100,40,720
  minute(660)
  assert(row().owed and chosen==2,'a base chose in the pause')
  base.book.defenses={gun(1,180,0),gun(2,170,0)}
  minute(720)
  clutch=row().clutch
  assert(clutch and clutch.preset=='nests' and clutch.front and clutch.bought==0 and chosen==3 and not row().owed,
    'the owed composition was not bought once the bank held its price: '..eggs())
  remove()
  for name,n in pairs(old) do prices[name].price=n end
  opening(start)
end
print('PASS a bank that cannot pay the composition pays the mix of the nests')

-- An order that finds no room at the nests is owed too (ruling T37-8), until they
-- have room for half the target size, here 6 of 12, or for all they can ever hold.
do
  -- Fighters of the base that hatched at the nest and went with a wave.
  local function out(nest,count)
    storage.fed_director.credits=100
    assert(brood.start_assault(nest,count,0,rules(),base.id,home,100000)==count)
    for _,job in pairs(storage.fed_brood.assault_jobs) do job.due=0 end
    brood.update(0,rules(),home)
    local g=group_of({},200,0)
    for _,u in ipairs(brood.take(base.id,true)) do g.add_member(u) end
    assert(#g.members==count)
    storage.fed_director.credits=20
    return g
  end
  local function die(g,count)
    for _=1,count do
      local u=table.remove(g.members)
      u.valid,u.commandable.parent_group=false,nil
    end
  end
  local function homeward(g)
    for _,u in ipairs(g.members) do u.position={x=5,y=0} end
    g.destroy()
  end
  reset()
  local g=out(home,14)
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and not row().waits and chosen==0 and eggs()==0,'a base without room did not owe its clutch, or chose for it')
  -- It does not hold up the line for the bank.
  local far,remove=another_nest(0,600)
  local other=bases.of(s,far)
  gathered(vanilla(0,605,5),70)
  assert(storage.fed_cycle.bases[other.id].clutch and chosen==1,'a base without room held another up')
  remove()
  die(g,5)
  minute(120)
  assert(row().owed and chosen==1 and eggs()==0,'a clutch below half the target size was bought')
  -- The sixth place. The order is the one of then: 12 - 5 slots, 6 of them with room.
  storage.fed_director.credits=20
  die(g,1)
  minute(180)
  assert(not row().owed and chosen==2 and eggs()==6 and row().clutch.bought==0,'the owed clutch was not bought with room for it: '..eggs())
  -- Fighters that stand at the nests count: 3 of them and 5 places.
  reset()
  g=out(home,14)
  gathered(vanilla(5,0,5),0)
  die(g,5)
  local rest=group_of({},200,0)
  for _=1,6 do rest.add_member(g.members[1]) end
  homeward(g)
  minute(60)
  minute(120)
  assert(chosen==1 and eggs()==5 and #brood.free(base.id)==3,'the fighters at the nests do not count with the room: '..eggs())
  -- Nests that can never hold half the target size (30 on Hard) buy all they can
  -- hold, less a scout and a fighter of a tier that is not fielded now.
  reset{difficulty='hard',evolution=.3}
  g=out(home,14)
  gathered(vanilla(5,0,5),0)
  die(g,12)
  minute(60)
  assert(row().owed and chosen==0,'a base bought with fighters out')
  storage.fed_brood.stock[g.members[1].unit_number].unit.name='fed-swarm-biter-1'
  storage.fed_brood.stock[g.members[2].unit_number].unit.name='fed-scout-biter-1'
  fielded['swarm-1']=nil
  minute(120)
  assert(row().clutch and eggs()==12,'the places that stay taken hold a clutch back: '..eggs())
  fielded['swarm-1']=true
  -- No nest of the base can hatch now.
  reset()
  home.active=false
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and chosen==0,'a base without a nest that hatches dropped its order')
  home.active=true
  minute(120)
  assert(eggs()==7,'the owed clutch was not bought once a nest could hatch')
  -- With two nests the base waits for half the target size, not for both to be empty.
  reset{difficulty='hard',evolution=.3}
  local near
  near,remove=another_nest(0,12)
  local a,b=out(home,14),out(near,16)
  gathered(vanilla(5,0,5),0)
  die(a,14)
  minute(60)
  assert(row().owed and chosen==0,'a clutch of 14 slots was bought for a target of 30')
  die(b,1)
  minute(120)
  assert(row().clutch and eggs()==15,'two nests did not buy half the target size: '..eggs())
  remove()
end
print('PASS an order without brood room is owed and bought once the nests have room')

-- The limits of the map hold an order back in the same way: 8 clutches and 96 animals,
-- a clutch and 2 animals of them for scouts. Fighters of another base that are out
-- come back or die; those at their nests hold their places for longer, so the 10
-- fighters here are all this base can have.
do
  local far,remove=another_nest(0,600)
  reset{difficulty='hard',evolution=.3}
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  local function stocked(nest,count)
    local list={}
    for i=1,count do
      local u=f.map.create_entity{name='small-biter',position={x=nest.position.x+1,y=nest.position.y},force=f.enemy}
      stock.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest,base=bases.of(s,nest).id,inherited=true}
      born.wait_at_nest(u)
      list[i]=u
    end
    stock.stock_size=stock.stock_size+count
    stock.local_count[nest.unit_number]=count
    return list
  end
  local others=stocked(far,84)
  stocked(home,10)
  local g=group_of({},0,600)
  g.add_member(others[1])
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and not row().clutch,'a base did not wait for a fighter of another base that is out')
  g.destroy()
  minute(120)
  assert(row().clutch and row().clutch.preset=='nests' and chosen==0,'a full map holds the fighters of a base at home for ever')
  assert(#brood.free(base.id,true)==10 and #brood.free(base.id)==0,'the fighters of the clutch still go with any wave')
  remove()
  -- Seven clutches hatch elsewhere.
  reset()
  brood.update(0,rules(),home)
  local jobs=storage.fed_brood.assault_jobs
  for i=1,7 do jobs[-i]={nest=home,units={'small-biter'},prices={1},remaining=1,due=1e6,expires=1e6,assault=-1} end
  gathered(vanilla(5,0,5),0)
  minute(60)
  assert(row().owed and chosen==0,'a base chose while no nest of the map may hatch another clutch')
  jobs[-1]=nil
  minute(120)
  assert(eggs()==7 and chosen==1,'the owed clutch was not bought with a clutch free')
end
print('PASS an order that the limits of the map hold back is owed')

-- What each nest can start now, and the most they can ever have: 16 places, less 2 at
-- the nursery and the queued scouts, no more than hatch in the time (360 ticks an egg),
-- in 7 clutches and the 94 places of the map.
do
  local nests={home}
  for i=2,9 do
    nests[i]=f.entity('unit-spawner','biter-spawner',0,600+20*i,f.enemy)
    nests[i].prototype=home.prototype
  end
  local function expect(label,count,ticks,room,most)
    local list={}
    for i=1,count do list[i]=nests[i] end
    local got,all=brood.places(list,home,ticks)
    got=table.concat(got,' ')
    assert(got==room and all==most,string.format('%s: %s, %d',label,got,all))
  end
  reset()
  brood.update(0,rules(),home)
  local stock=storage.fed_brood
  stock.scout_jobs={}
  expect('empty',2,100000,'14 16',30)
  expect('the time',2,1800,'5 5',10)
  expect('the clutches',9,1800,'5 5 5 5 5 5 5 0 0',35)
  expect('the animals',9,100000,'14 16 16 16 16 16 0 0 0',94)
  stock.assault_jobs[-1]={nest=nests[9],remaining=3}
  expect('a clutch elsewhere',9,1800,'5 5 5 5 5 5 0 0 0',35)
  stock.assault_jobs[-1]=nil
  stock.scout_jobs[home.unit_number]={nest=home,remaining=2}
  expect('scout eggs',1,100000,'12',12)
  -- 80 fighters of other bases at their nests and 3 eggs there.
  for i=1,80 do stock.stock[-i]={unit={valid=true,name='small-biter',commandable={}},origin=-1} end
  stock.stock_size=80
  stock.assault_jobs[-1]={nest=nests[9],remaining=3}
  expect('other bases',1,100000,'9',9)
  expect('other bases, two nests',2,100000,'9 0',9)
  storage.fed_brood=nil
end
print('PASS the brood tells the room of the nests now and the most they can have')

-- Fighters that stand at their nests and leave no room are the base's clutch, which
-- nobody asks or pays for. So the waves of a base with one nest and a small native group
-- every 12,000 ticks go with a clutch, whether they die or come home.
for _,dies in ipairs{true,false} do
  for _,o in ipairs{{difficulty='hard',evolution=.3},{}} do
    reset(o)
    f.awaited()
    storage.fed_director.credits=180
    local went,with={},0
    musters(vanilla(5,0,5),0)
    for tick=60,90000,60 do
      storage.fed_director.credits,base.book.cards[1].seen=180,tick
      minute(tick)
      if tick%12000==0 then musters(vanilla(5,0,3),tick) end
      for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
        local w=waves.state().records[id]
        local g=w.group
        if w.sent and not went[id] then
          went[id]=true
          with=with+(w.dispatch_slots>3 and 1 or 0)
        end
        if tick%600==0 and g.valid and g.command then
          if w.phase=='dispatched' and dies then
            for _,u in ipairs{table.unpack(g.members)} do
              waves.entity_died{entity=u,tick=tick}
              u.valid=false
            end
            g.members={}
          else arrive(g,tick) end
        end
      end
      waves.poll(tick,budget.wave_rules(storage.fed_director,rules(),tick))
    end
    local status=cycle.status()
assert(with>=4 and status.alone==0,string.format('%s: %d waves of a base with one nest went with a clutch',dies and 'dies' or 'comes home',with))
    if o.evolution and not dies then assert(status.bought==1 and chosen==1,'the base paid for fighters that stood at its nest') end
  end
end
print('PASS the waves of a base with one nest go with its fighters')

-- A clutch that ends before it was sent leaves an order owed, so the waves of its base
-- go on with one: killed at its nest, on its way to its staging point or on
-- its way home one by one, back home because it found no way there, or unlinked as
-- the map's rules took the waves back. The second target can be reached all the time.
for _,case in ipairs{'sent','killed at its nest','killed on its way','killed on its way home','no way','switched off'} do
  reset{cards={card(60,200,0),card(70,-200,0)},defenses={}}
  f.awaited()
  musters(vanilla(5,0,5),0)
  local sent,over={},case=='sent'
  local function kill(list,tick)
    for _,u in ipairs{table.unpack(list)} do
      waves.entity_died{entity=u,tick=tick,damage_type={name='bullet'}}
      u.valid=false
    end
  end
  for tick=60,90000,60 do
    storage.fed_director.credits=180
    for _,c in ipairs(base.book.cards) do c.seen=tick end
    minute(tick)
    if tick%12000==0 then musters(vanilla(5,0,3),tick) end
    if case=='killed at its nest' and not over and row().clutch and row().clutch.ready
        and not next(waves.state().records) then
      kill(hatchlings(),tick)
      over=true
    end
    for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
      local w=waves.state().records[id]
      local g=w.group
      local carries=w.mix_front~=nil or w.slots>5
      if w.sent and carries and not sent[id] then
        sent[id]=true
        sent[#sent+1]=tick
      end
      if tick%600==0 and g.valid and g.command then
        if carries and not w.sent and not over then
          if case=='killed on its way' then
            kill(g.members,tick)
            g.members,over={},true
          elseif case=='switched off' then
            waves.dissolve_all('disabled')
            over=true
          elseif case=='killed on its way home' and w.phase=='home' then
            local units=g.members
            waves.dissolve(w,'home_unreachable')
            kill(units,tick)
            over=true
          else
            g.command,game.tick=nil,tick
            waves.on_command_completed{unit_number=id,result=defines.behavior_result.fail,tick=tick}
            over=case=='no way' and w.phase=='home'
          end
        elseif w.phase=='dispatched' then
          kill(g.members,tick)
          g.members={}
        else arrive(g,tick) end
      end
    end
    waves.poll(tick,budget.wave_rules(storage.fed_director,rules(),tick))
    local now=row()
    assert((now.clutch and 1 or 0)+(now.owed and 1 or 0)<=1,case..': a base has two clutches or orders')
  end
  assert(over,case..': the clutch did not end so')
  assert(#sent>=4,string.format('%s: %d waves went with a clutch',case,#sent))
end
-- The order of a clutch that died at its nests is the one it had, for a wave of no
-- slots. A wave that came home with one counts as the base's last wave: 9 of 12 slots. A
-- base that has or ordered another clutch owes none, nor does one that left the
-- registry or has no bank.
do
  reset()
  local first=gathered(vanilla(5,0,5),0)
  local ready=hatch()
  for _,u in ipairs(hatchlings()) do u.valid=false end
  minute(ready+60)
  local owed=row().owed
  assert(not row().clutch and owed.buyer==first.id and owed.tick==0 and owed.last==0,'the order of a dead clutch is another one')
  storage.fed_director.credits=20
  minute(ready+120)
  -- Ten hatch in one hold window.
  assert(eggs()==10 and chosen==2,'the order of a dead clutch was not bought: '..eggs())
  -- The last unsent wave goes down while that clutch hatches.
  waves.dissolve(first,'small')
  assert(row().clutch and not row().owed,'a base that has a clutch owes another')
  reset()
  waves.dissolve(gathered(vanilla(5,0,5),0),'disabled')
  local taker=gathered(vanilla(5,0,2),hatch()+10)
  waves.release(taker,'stale')
  storage.fed_director.credits=0
  while taker.phase=='home' do arrive(taker.group,game.tick+100) end
  owed=row().owed
  assert(taker.phase=='done' and owed.last==9 and owed.tick==game.tick and not owed.buyer,'a clutch back home left no order')
  -- Another one that ends meanwhile changes nothing.
  gathered(vanilla(5,0,3),game.tick+10)
  for _,w in pairs(waves.state().records) do waves.dissolve(w,'small') end
  assert(row().owed==owed,'an owed order was replaced by a lost wave')
  reset()
  local wave=gathered(vanilla(5,0,5),0)
  row().clutch=nil
  s.bases[base.id]=nil
  waves.dissolve(wave,'small')
  s.bases[base.id]=base
  assert(not row().owed)
  wave=gathered(vanilla(5,0,5),10)
  storage.fed_director=nil
  waves.dissolve(wave,'small')
  assert(not row().owed,'a map without a bank owes a clutch')
  -- A wave that was sent ordered its clutch then.
  reset()
  wave=gathered(vanilla(5,0,5),0)
  row().clutch,wave.sent=nil,true
  waves.dissolve(wave,'small')
  assert(not row().owed,'a wave that was sent left an order')
end
print('PASS a clutch that ends before it was sent leaves an order owed')

-- A wave that was not sent yet and one that was, on its trail, make one that was not: it
-- orders the next clutch as it goes, also to a breach, or owes it when it ends before. Two
-- that were sent have ordered theirs.
for _,ends in ipairs{'lost','lost in the larger one','called away','both sent'} do
  reset()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  arrive(g,100)
  wave.sent,wave.dispatch_slots=true,5
  local other=vanilla(5,0,ends=='lost in the larger one' and 6 or 3)
  local second=gathered(other,310)
  second.sent=ends=='both sent' or nil
  -- The clutch went along with another wave.
  row().clutch=nil
  arrive(other,400)
  if wave.phase=='merged' then g,wave=other,second end
  assert(wave.phase=='holding' and wave.slots==(g==other and 11 or 8))
  if ends=='called away' then
    storage.fed_director.credits=0
    waves.entity_died{entity=f.entity('ammo-turret','gun-turret',10,0,f.player),cause=g.members[1],tick=410}
    waves.field(420,rules())
    assert(wave.phase=='breach')
  else
    for _,u in ipairs{table.unpack(g.members)} do
      waves.entity_died{entity=u,tick=420}
      u.valid=false
    end
    g.members={}
    waves.poll(435,{})
  end
  storage.fed_breaches=nil
  assert((row().owed~=nil)==(ends~='both sent'),ends..': a merged wave ordered no clutch, or one too many')
end
print('PASS a sent wave that merged with one not sent yet orders its clutch')

-- An order that is due while the clutch is called is owed until the clutch is gone,
-- and is its clutch again when it comes back.
for _,case in ipairs{'back','died'} do
  reset()
  gathered(vanilla(5,0,5),0)
  local clutch,wave=called()
  local tick=game.tick
  wave.hold_from,wave.hold_deadline=tick+60-3600,tick+60
  minute(tick+60)
  minute(tick+120)
  assert(wave.phase=='dispatched' and clutch.phase=='home' and row().owed.buyer==wave.id and chosen==1 and eggs()==0,
    case..': the order of the dispatch is not owed')
  if case=='back' then
    while clutch.phase=='home' do arrive(clutch.group,game.tick+100) end
    assert(row().clutch and not row().owed,'the base owes a clutch beside its own')
  else
    for _,u in ipairs{table.unpack(clutch.group.members)} do
      u.valid=false
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=tick+130}
    end
    clutch.group.members={}
    waves.poll(tick+135,{})
    minute(tick+180)
    assert(chosen==2 and eggs()==9 and row().clutch.buyer==wave.id,'the owed clutch was not bought once the called one was gone: '..eggs())
  end
end
print('PASS an order is owed while the clutch is called')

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
  assert(chosen==2 and eggs()==6,'the trail wave\'s dispatch did not buy the next clutch')
end
print('PASS a clutch without a target joins the next adopted wave, trail marches included')

-- Only the first leg of a trail march is the wave's dispatch: later legs
-- order nothing (the bank is empty here, so every order would stay owed).
do
  reset{credits=0,cards={},defenses={}}
  local sent=require('field.funnel').status().waves_dispatched
  local g=vanilla(5,0,3)
  local w=gathered(g,0)
  local ordered=row().owed
  assert(w.march and ordered.last==3,'the trail march did not start the next cycle at its first leg')
  arrive(g,500)
  assert(w.march and w.phase=='dispatched' and row().owed==ordered,'a later trail leg ordered again')
  -- The march finds a witnessed target, stages and goes at its deadline: the
  -- wave still counts as dispatched once.
  base.book.cards={card(60,200,0)}
  arrive(g,560)
  assert(w.phase=='staging' and not w.march,'the trail wave did not stage at the witnessed target')
  arrive(g,620)
  for tick=660,4200,60 do minute(tick) end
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
  same.hold_deadline=1e6
  local clutch=assert(called{wave=same},'the wave adopted in the purchase tick did not call the clutch')
  assert(clutch.staging.x==same.staging.x and clutch.staging.y==same.staging.y and a.slots==5,
    'the clutch did not meet the wave adopted in its purchase tick')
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
  local wave=gathered(vanilla(5,0,3),hatch()+10)
  assert(wave.slots==10 and not old.commandable.parent_group,'the clutch took an older stocked unit')
end
print('PASS a clutch takes only its own hatchlings')

-- A hatchling whose nest falls before its clutch went walks to another nest of
-- its base and stays in its clutch: no wave takes a part of the clutch before it
-- is there, not the one at a nest that stands nor one whose defense ended, and the
-- next wave takes all of it. A clutch in a fight goes with the wave after it.
do
  reset()
  local second,remove=another_nest(20,0)
  local number=second.unit_number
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
  remove()
end
print('PASS a hatchling whose nest falls stays in its clutch')

-- One whose nest falls while it walks there, with another nest of the base next to
-- it, is at its nest at once.
do
  reset()
  local second,remove=another_nest(20,0)
  gathered(vanilla(5,0,5),0)
  local tick=hatch()
  local count=storage.fed_brood.local_count
  local clutch=hatchlings()
  for _,u in ipairs(clutch) do
    local record=storage.fed_brood.stock[u.unit_number]
    record.home,record.origin=second,second.unit_number
    u.position,u.commandable.command={x=-5,y=-6},{type=defines.command.wander}
  end
  count[home.unit_number],count[second.unit_number]=nil,#clutch
  minute(tick+60)
  for _,u in ipairs(clutch) do assert(storage.fed_brood.stock[u.unit_number].homing,'a hatchling does not walk to its nest') end
  f.bury(second)
  minute(tick+120)
  for _,u in ipairs(clutch) do assert(born.standby(u,u.commandable.command),'a hatchling does not wait at the nest beside it') end
  local wave=gathered(vanilla(5,0,3),tick+130)
  assert(wave.slots==10 and wave.mix=='flood','the wave took '..wave.slots-3 ..' hatchlings that stand at a nest')
  remove()
end
print('PASS a hatchling beside a nest of its base has no way home left')

-- A clutch whose nest falls before one of it hatched is none any more, and the base
-- buys another for the wave that ordered it. One that hatched in part is ready with
-- its last egg.
for _,part in ipairs{false,true} do
  reset()
  local second,remove=another_nest(20,0)
  local anchor=base.anchor
  base.anchor={x=20,y=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  base.anchor=anchor
  arrive(g,100)
  local jobs=storage.fed_brood.assault_jobs
  local last=jobs[second.unit_number].due
  if part then
    brood.start_assault(home,2,0,rules(),base.id,nil,1e6)
    jobs[home.unit_number].due=600
  end
  f.bury(second)
  minute(120)
  if part then
    minute(600)
    assert(last>600 and row().clutch.ready==600 and #hatchlings()==2,'the clutch waits for eggs that fell with their nest')
  else
    minute(180)
    assert(storage.fed_cycle.bought==2 and eggs()>0 and row().clutch.buyer==wave.id and row().clutch.bought==0,
      'a clutch that never hatched kept the base from buying')
  end
  remove()
end
print('PASS a clutch that never hatched is bought again')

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
  local last=due()
  local ready=hatch()
  assert(ready==60*math.ceil(last/60),'the clutch waits for a survivor')
  local g=vanilla(5,0,5)
  local wave=gathered(g,ready+10)
  local taken=0
  for _,u in ipairs(g.members) do taken=taken+(u==survivor and 1 or 0) end
  assert(taken==(late and 0 or 1) and wave.slots==(late and 12 or 13),
    'the wave has '..wave.slots..' slots and the survivor '..taken..' times')
  if late then
    survivor.position=homing.tile
    minute(ready+60)
    local h=vanilla(5,0,5)
    local next_wave=gathered(h,ready+70)
    assert(survivor.commandable.parent_group==h and next_wave.slots==6,'the next wave did not take the survivor')
  end
end
print('PASS a survivor that comes home goes with a clutch or wave and keeps none waiting')

-- The larger wave that calls a clutch keeps its own hold deadline. The hits of the
-- clutch's units start the budget's rest there as well, those of the wave's own
-- and of the buyer do not (control_spec).
do
  reset()
  local ag=vanilla(5,0,5)
  local a=gathered(ag,0)
  local buyer=ag.members[1]
  base.book.cards={card(67,0,-200)}
  local clutch,b=called{size=11}
  local bought,native=clutch.group.members[1],b.group.members[1]
  assert(a.slots==5)
  local wall=f.entity('wall','stone-wall',150,0,f.player)
  assert(cycle.strikes(bought,wall) and not cycle.strikes(buyer,wall),'the clutch strikes not, or its buyer does')
  arrive(clutch.group,game.tick+60)
  assert(waves.state().records[b.id] and clutch.phase=='merged','the wave did not take the clutch in')
  assert(b.hold_from==b.adopted and b.slots==18,'the larger wave took the deadline of the small clutch')
  assert(cycle.strikes(bought,wall) and not cycle.strikes(native,wall),'a hit counts by the wave and not by the unit')
end
print('PASS a larger wave takes a clutch in with its own deadline, and the units of the clutch alone strike')

-- T10 re-review (split-half edge): the half a buyer above 150 slots splits
-- off in its purchase tick is the buyer; the clutch never meets it.
do
  reset{difficulty='nightmare',evolution=1,credits=100}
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
  -- The half holds at the staging point again.
  half.phase='holding'
  half.hold_deadline=1e6
  local ready=hatch()
  for tick=ready+60,ready+600,60 do minute(tick) end
  assert(row().clutch and not clutch_waves()[1],'the split half of its buyer called the clutch')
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
  base.book.cards={card(67,0,-200)}
  local clutch=called()
  base.book.cards[2]=card(60,200,0)
  arrive(clutch.group,game.tick+60)
  minute(3600)
  assert(a.phase=='dispatched')
  waves.dissolve(clutch,'disabled')
  local counts=require('field.funnel').status()
  assert(counts.waves_adopted==2 and counts.waves_dispatched==1 and counts.waves_merged==1 and counts.waves_released==1
    and counts.clutches_bought==2 and counts.clutch_waves==1,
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

-- A clutch is ready only with no egg left, and waits at its nests whether its base knows
-- a witnessed target or not.
do
  reset()
  gathered(vanilla(5,0,5),0)
  local due=storage.fed_brood.assault_jobs[home.unit_number].due
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function() end
  for tick=60,due+120,60 do minute(tick) end
  local status=waves.status().cycle
  assert(eggs()==7 and not row().clutch.ready and status.hatching==1 and status.waiting==0,'a clutch was ready before it hatched')
  f.map.find_non_colliding_position=find
  base.book.cards={}
  for tick=due+180,due+11040,60 do minute(tick) end
  status=waves.status().cycle
  assert(eggs()==0 and row().clutch.ready==due+180 and status.hatching==0 and status.waiting==1 and #units_out()==1,
    'a clutch left without a witnessed target')
  for _,r in pairs(storage.fed_brood.stock) do
    assert(not r.unit.commandable.parent_group,'a waiting clutch unit left its nest')
  end
  base.book.cards={card(60,200,0)}
  minute(due+11100)
  assert(row().clutch and #units_out()==1,'a clutch went alone once a target was known')
end
print('PASS a clutch is ready once hatched and waits at its nests')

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

-- Outcomes reach the cycle: a wave destroyed or back home.
do
  reset()
  local g=vanilla(5,0,1)
  local wave=gathered(g,0)
  local u=g.members[1]
  u.valid=false
  waves.entity_died{entity=u,damage_type={name='bullet'},tick=10}
  waves.poll(15,{})
  assert(not waves.state().records[wave.id] and waves.status().cycle.outcomes.destroyed==1,'a destroyed wave was not reported')
  -- A released wave walks home and is back.
  local rg=vanilla(5,0,6)
  local reg=gathered(rg,100)
  arrive(rg,200)
  minute(3720)
  assert(reg.phase=='dispatched')
  waves.release(reg,'stale')
  local tick=3900
  while waves.state().records[reg.id] do
    tick=tick+100
    arrive(rg,tick)
  end
  assert(waves.status().cycle.outcomes.done==1,'a wave back home was not reported')
end
print('PASS a destroyed or returned wave reports its outcome to the cycle')

-- Trials (5.5.5): a wave that carries a chosen composition records its
-- outcome once, at the front the composition was chosen for (the target's
-- front at purchase), whatever the wave's later target: a failure when it is
-- destroyed, a success when it comes home after destroying one. A wave with the nests' mix by default records
-- nothing.
do
  reset()
  local trials=require('campaign.brood_trials')
  local wave_notes=require('campaign.wave_notes')
  storage.fed_brood_trials=nil
  local front=contacts.sector({x=200,y=0})
  local a=gathered(vanilla(5,0,5),0)
  assert(storage.fed_cycle.bases[base.id].clutch.front==front,'the clutch did not keep the front it was chosen for')
  local due=hatch()
  local cw=gathered(vanilla(5,0,3),due+10)
  assert(cw.mix=='flood' and cw.mix_front==front,'the wave with the clutch does not carry its composition and front')
  -- The base's default target now lies in another sector.
  base.book.cards={card(66,0,-200)}
  local other=contacts.sector({x=0,y=-200})
  local function evidence(sector,tick) return trials.evidence(base.id,sector,tick) end
  cycle.on_outcome(s,a,'destroyed',due+100)
  assert(evidence(front,due+100).samples==0,'a wave with the nests\' mix by default recorded a trial')
  -- Destroyed, whatever its members saw gone: a failure, at the menu front, once.
  wave_notes.of(cw).defenses[1]={id=1,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0,
    destroyed=due+90}
  for _,u in ipairs(cw.group.members) do
    u.valid=false
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=due+110}
  end
  waves.poll(due+120,{})
  local e=evidence(front,due+120)
  assert(not waves.state().records[cw.id] and e.samples==1 and e.failures.flood==1,'the destroyed wave recorded no failure')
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
  assert(chosen==1 and eggs()==7,'the migrated base did not start its cycle')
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

-- Mass (ruling WS-1): a wave below 0.8 of its target size, 9.6 of 12 slots, waits at its
-- base in stops, and the next native group of its base leaves with it. A group of that
-- size leaves at once, and so does one whose base is gone.
do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,9)
  local wave=musters(g,0)
  local c=g.command
  assert(wave.phase=='gathering' and wave.gathers==0 and c.type==defines.command.stop and c.ticks_to_wait<=600
    and c.distraction==defines.distraction.by_enemy,'a wave below the mass does not wait at its base')
  assert(not storage.fed_link.pending['operation:wave:'..wave.id] and not wave.sent and row().owed.buyer==wave.id,'a waiting wave was counted as sent')
  complete(g,600)
  assert(wave.phase=='gathering' and g.command.type==defines.command.stop,'the wait was not renewed')
  local orders=#g.log
  minute(660)
  assert(#g.log==orders,'the minute gave a waiting wave an order')
  assert(musters(vanilla(5,0,1),670)==nil and wave.phase=='staging' and wave.slots==10 and #g.members==10,'the next group did not leave with the waiting wave')
  assert(wave.hold_from==670 and wave.hold_deadline==4270,'the hold does not count from the tick the wave set out')
  reset{credits=0}
  f.awaited()
  assert(musters(vanilla(5,0,10),0).phase=='staging','a group of the mass did not leave at once')
  local group=game.map_settings.unit_group
  group.max_unit_group_size=5
  assert(musters(vanilla(5,0,4),10).phase=='staging','the mass is more than the engine lets a group have')
  group.max_unit_group_size=200
  s.bases[base.id]=nil
  local stray=musters(vanilla(5,0,3),20)
  s.bases[base.id]=base
  assert(not stray or stray.phase~='gathering','a wave without a base waits')
end
print('PASS a wave waits at its base for the next group, which leaves with it')

-- It waits for three hold windows at the most, then goes as it is, in the minute and in
-- a completion, on every difficulty and whatever the size it would need by then. One
-- that another joined keeps the longer wait.
for _,case in ipairs{'minute','completion','joined','nightmare'} do
  reset{credits=0,difficulty=case=='nightmare' and 'nightmare' or nil}
  f.awaited()
  local g=vanilla(5,0,2)
  local wave=musters(g,100)
  local window=case=='nightmare' and 7200 or 3600
  if case=='joined' then
    local other=vanilla(5,0,4)
    assert(musters(other,5000) and not waves.state().records[wave.id],'the smaller wave did not join the larger one')
    g,wave=other,units_out()[1]
    assert(wave.gathers==100 and wave.slots==6 and #units_out()==1,'the wait began anew')
  end
  evolution=.5
  for tick=600,100+3*window-1,600 do
    complete(g,tick)
    waves.poll(tick+15,{})
    minute(tick+60>100+3*window-1 and tick or tick+60)
  end
  assert(wave.phase=='gathering',case..': the wave left before its wait was over')
  if case=='completion' then complete(g,100+3*window) else minute(60*math.ceil((100+3*window)/60)) end
  assert(wave.phase=='staging' and wave.slots==(case=='joined' and 6 or 2),case..': the wave waits for ever')
  -- In front of the defence nobody is on the way to it: it goes as it arrives.
  arrive(g,game.tick+600)
  assert(wave.phase=='dispatched',case..': the wave waits again in front of the defence')
  evolution=0
end
-- A turn to another target on the way does not begin the hold in front of it anew.
do
  reset{credits=0}
  local g=vanilla(5,0,5)
  local wave=gathered(g,60)
  base.book.cards={card(67,0,-200)}
  arrive(g,2000)
  assert(wave.phase=='staging' and wave.target.card.id==67 and wave.hold_from==60 and wave.hold_deadline==3660,'a turn began the hold anew')
end
print('PASS no wave waits at its base for longer than three hold windows')

-- The clutch of the base joins the wave that waits there when it is ready, also the wave
-- that bought it, and the wave leaves with it. The wave carries its composition.
do
  reset()
  f.awaited()
  local g=vanilla(5,0,5)
  local wave=musters(g,0)
  assert(wave.phase=='gathering' and eggs()==7)
  hatch()
  assert(wave.slots==12 and wave.mix=='flood' and wave.mix_front and waves.status().cycle.alone==0,
    'the clutch did not join the wave that waits at its base')
  assert(wave.phase=='staging' and #units_out()==1,'the wave did not leave with its clutch')
  -- A wave that carries a clutch and waits on passes its composition to the larger one
  -- it joins.
  reset{difficulty='hard',evolution=.3}
  f.awaited()
  local carrier=musters(vanilla(5,0,1),0)
  hatch()
  local front=carrier.mix_front
  assert(carrier.phase=='gathering' and carrier.slots==15 and carrier.mix=='flood' and front)
  local other=vanilla(5,0,16)
  wave=musters(other,game.tick+10)
  assert(wave and carrier.phase=='merged' and wave.slots==31 and wave.mix=='flood' and wave.mix_front==front,'the composition did not go along')
end
-- A wave that carries a composition keeps its front when another clutch joins it.
do
  reset{credits=6}
  f.awaited()
  local carrier=musters(vanilla(5,0,1),0)
  hatch()
  assert(carrier.phase=='gathering' and carrier.slots==7 and carrier.mix=='flood')
  carrier.mix,carrier.mix_front,storage.fed_director.credits='artillery','nauvis/9,9',20
  cycle.on_dispatch(s,{id=1,base=base.id,slots=5},game.tick,rules())
  hatch()
  assert(carrier.slots==14 and not row().clutch and carrier.mix=='artillery' and carrier.mix_front=='nauvis/9,9','the wave gave up its front')
end
print('PASS a clutch leaves with the wave that waits at its base')

-- An open hole in reach ends the wait at once: the call reaches a waiting wave, and a
-- hole that was called out before lets one leave that gathers after it.
for _,case in ipairs{'called','open before','renewal'} do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,3)
  if case=='open before' then hole(100,0) end
  local wave=musters(g,10)
  if case=='called' then
    hole(100,30)
    storage.fed_breaches.queue[1].called=nil
    waves.field(60,rules())
  elseif case=='renewal' then
    hole(100,30)
    complete(g,40)
  end
  assert(wave.phase=='breach' and wave.slots==3,case..': an open hole did not end the wait')
  storage.fed_breaches=nil
end
print('PASS an open hole ends the wait of a wave at its base')

-- What can happen to a wave while it waits: its base goes, all its members die, the
-- engine deletes its group once or twice or gives it an order of its own, its release
-- falls due, a second wave waits beside it, and the map's rules change.
do
  local g,wave
  local function waits(size,tick)
    g=vanilla(5,0,size or 3)
    wave=musters(g,tick or 0)
    assert(wave.phase=='gathering')
  end
  local function fresh()
    reset{credits=0}
    f.awaited()
  end
  local function deleted(tick)
    for _,u in ipairs(wave.group.members) do u.commandable.parent_group=nil end
    wave.group.valid=false
    waves.poll(tick,{})
  end
  fresh()
  waits()
  s.bases[base.id]=nil
  minute(60)
  s.bases[base.id]=base
  assert(wave.phase~='gathering' and (wave.phase=='released' or wave.group.command),'a wave whose base is gone waits on')
  fresh()
  waits()
  for _,u in ipairs{table.unpack(g.members)} do
    waves.entity_died{entity=u,damage_type={name='bullet'},tick=10}
    u.valid=false
  end
  g.members={}
  waves.poll(15,{})
  assert(#units_out()==0 and waves.status().cycle.outcomes.destroyed==1,'a dead wave waits')
  fresh()
  waits()
  deleted(15)
  assert(wave.phase=='gathering' and wave.group~=g and wave.group.valid and wave.group.command.type==defines.command.stop
    and wave.slots==3,'a wave whose group the engine deleted does not wait on')
  assert(musters(vanilla(5,0,8),30) and #units_out()==1 and units_out()[1].slots==11,'the next group did not take it along')
  -- A group that gathers before the check meets no group: the two join after it.
  fresh()
  waits()
  for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
  g.valid=false
  local late=musters(vanilla(5,0,2),10)
  assert(late and late.phase=='gathering' and late.slots==2,'a group joined one that is gone')
  minute(60)
  assert(wave.phase=='gathering' and late.slots==2,'the minute decided for a wave whose group is gone')
  waves.poll(75,{})
  minute(120)
  assert(#units_out()==1 and units_out()[1].slots==5 and units_out()[1].phase=='gathering','the two did not join after the check')
  -- A group of another base waits at its own.
  fresh()
  waits()
  local far,remove=another_nest(0,600)
  local there=musters(vanilla(0,605,3),10)
  assert(there and there.base==bases.of(s,far).id and there.base~=wave.base and there.phase=='gathering' and there.slots==3 and wave.slots==3,
    'two bases wait together')
  minute(60)
  assert(there.slots==3 and wave.slots==3)
  waves.dissolve(there,'disabled')
  remove()
  fresh()
  waits()
  deleted(15)
  deleted(30)
  assert(wave.phase=='home' and wave.group.command,'a wave whose group was deleted twice waits on')
  -- The engine took the group back and gave it another order: the wave gets its stop again.
  fresh()
  waits()
  g.command={type=defines.command.attack_area}
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=20}
  assert(wave.phase=='gathering' and g.command.type==defines.command.stop,'the engine keeps the group of a waiting wave')
  -- A due release ends the wait at the next completion, and no group or clutch joins it.
  fresh()
  waits()
  wave.release_due='bound'
  local other=musters(vanilla(5,0,2),20)
  assert(other and other.phase=='gathering' and other.slots==2,'a group joined a wave that goes home')
  hole(100,30)
  minute(60)
  assert(wave.phase=='gathering','a wave that goes home left for a hole')
  complete(g,600)
  assert(wave.phase=='home')
  storage.fed_breaches=nil
  -- Two that wait at one base, as after a release that was taken back, join in the minute.
  fresh()
  waits()
  wave.release_due='bound'
  local second=vanilla(5,0,4)
  local larger=musters(second,20)
  wave.release_due=nil
  minute(60)
  assert(#units_out()==1 and units_out()[1]==larger and larger.slots==7 and larger.gathers==0 and larger.phase=='gathering'
    and second.command.type==defines.command.stop,'two waves wait at one base')
  -- The budget's pause changes nothing, peaceful mode and a switched-off map unlink the
  -- wave where it stands.
  fresh()
  waits()
  storage.fed_director.grace_until=20000
  minute(60)
  assert(wave.phase=='gathering','the pause ended the wait')
  for tick=600,10800,600 do complete(g,tick) end
  minute(10800)
  assert(wave.phase=='staging','the pause prolonged the wait')
  for _,case in ipairs{'peaceful','disabled'} do
    fresh()
    waits()
    if case=='peaceful' then f.map.peaceful_mode=true else storage.enemy_director.enabled=false end
    local on=waves.switch(map_rules.get())
    f.map.peaceful_mode,storage.enemy_director.enabled=false,true
    assert(not on and #units_out()==0 and not g.valid,case..': a waiting wave stays commanded')
  end
end
print('PASS a waiting wave that loses its base, members or group goes on or ends')

-- In front of the defence a wave waits only for another that is on its way to it.
do
  reset{credits=0}
  f.awaited()
  local g=vanilla(5,0,5)
  local wave=gathered(g,0)
  local walker=vanilla(5,0,3)
  gathered(walker,10)
  arrive(g,100)
  assert(wave.phase=='holding','the wave did not wait for the one on its way')
  arrive(walker,400)
  assert(wave.phase=='dispatched' and wave.slots==8,'the two did not go on together at once')
  reset{credits=0}
  f.awaited()
  g=vanilla(5,0,5)
  wave=gathered(g,0)
  arrive(g,100)
  assert(wave.phase=='dispatched','a wave for which nobody comes waits in front of the defence')
end
print('PASS in front of the defence a wave waits only for one on its way')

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

-- Bases that owe a clutch look for it in turns, four in an update, and none is passed
-- over. One whose clutch is called owes on and takes no turn, and a save goes on with
-- the next ones.
do
  reset{}
  local looked={}
  local get,members,places=bases.get,bases.members,brood.places
  bases.get=function(_,id) return id<=6 and {id=id,anchor={x=0,y=0}} or nil end
  bases.members=function(_,known) looked[#looked+1]=known.id return {} end
  brood.places=function() return {},0 end
  local rows={}
  for id=1,7 do rows[id]={owed={buyer=1,from={x=0,y=0},last=0,tick=0}} end
  storage.fed_cycle={bases=rows,bought=0,alone=0,ended={},outcomes={}}
  local function update() looked={} cycle.update(s,60,rules()) return table.concat(looked,' ') end
  assert(update()=='1 2 3 4','not four bases in an update')
  assert(not rows[7],'a base that left the registry goes on')
  assert(update()=='1 2 5 6','a base in the line is passed over')
  assert(update()=='3 4 5 6','the turns stop')
  rows[3].wave=90
  waves.state().records[90]={clutch={}}
  for _=1,3 do assert(not (' '..update()..' '):find(' 3 '),'a base looks for a clutch while its own is called') end
  waves.state().records[90]=nil
  bases.get,bases.members,brood.places=get,members,places
end
print('PASS bases that owe a clutch take turns')
