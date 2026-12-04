-- Model questions on waves and compositions within a budget (spec 5.2.9,
-- 5.2.13, 5.5.3, 5.8). Every question has a deterministic default.
-- Pending questions never exceed the host's capacity, the
-- reply window over the median inference time the host reports with its
-- replies (synchronized input), at least 1 and at most the host's lane limit.
-- Waiting waves are asked by slots x witnessed value, ties by
-- unique_id; a wave not asked takes its default.
-- A reply that decides nothing (after the default, for a subject that went,
-- naming an option not offered) is counted late and changes nothing.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={['fed-experience']={value=true}}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
prototypes=dofile('qa/lua/roles_fixture.lua').install(prototypes)
local allowed={}
for _,role in ipairs{'tank','runner','swarm','artillery','spitter','mirror','ceramic'} do allowed[role..'-1']=true end
package.loaded['campaign.brood_technology']={allowed=function() return allowed end}
f.enemy.get_evolution_factor=function() return 0 end
-- The outpost flag (wave_targets) is stubbed: a card the case names is an
-- outpost. wave_cycle_spec asks with the real one.
local targets=require('campaign.wave_targets')
local outposts={}
targets.outpost=function(_,card) return outposts[card.id]==true end
local decisions=require('campaign.wave_decisions')
local session=require('inference.map_session')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')

local function equal(v,w,label) assert(v==w,(label or '')..': expected '..tostring(w)..' got '..tostring(v)) end
local function ids(options)
  local list={}
  for i,o in ipairs(options) do list[i]=o.id end
  return table.concat(list,',')
end

-- One base (id 3) with cards east, north and south of its anchor and a
-- gun turret line on the east approach.
local s={nests={},index={}}
local EAST,NORTH,SOUTH=contacts.sector({x=200,y=0}),contacts.sector({x=0,y=-200}),contacts.sector({x=0,y=300})
local function card(id,x,y,rank)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=0,purpose_rank=rank or 1,
    front='G0L0F0W0'}
end
local function gun(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0} end
local base
local link
local tick
local function world(o)
  o=o or {}
  storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready',brain='off'},session='s',world='w',
    seq=0,pending={},outbox={},host_port=10},fed_waves={records={}}}
  link=storage.fed_link
  base={id=3,anchor={x=0,y=0},surface=1,members={},book={cards=o.cards or {card(60,200,0,3),card(61,0,-200,1)},
    defenses=o.defenses or {gun(1,60,5),gun(2,100,5),gun(3,140,5)},visits={},radars={},alarms={},connections={}}}
  s.bases={[3]=base}
  outposts={}
  tick=1000
end
-- A wave of the base holding at the staging point of its target.
local function wave(id,slots,target_card,o)
  o=o or {}
  local c=target_card or base.book.cards[1]
  local w={id=id,base=3,slots=slots,phase=o.phase or 'holding',target_slots=o.target_slots or 40,
    hold_deadline=o.deadline or 5000,hold_from=0,staging=o.staging or {x=40,y=0},
    target={kind='sector',card=c,sector=contacts.sector(c.position),goal={x=c.position.x,y=c.position.y},
      seen_turrets=0,deaths=0},members={},group={valid=true}}
  storage.fed_waves.records[id]=w
  return w
end
local function corridor() return {{type='go_to',destination={x=1,y=1}}} end
require('campaign.wave_orders').plan_default=function() return corridor() end
-- The host's reply, as the game reads it from a synchronized input.
local function reply(request,option,at,o)
  o=o or {}
  local p=link.pending[(o.role or 'operation')..':'..request.group]
  local m={v=1,kind='choice',world='w',session='s',role=o.role or 'operation',group=request.group,
    request=request.request,generation=1,option=option,medianMs=o.median}
  if p then m.tick,m.expires=p.tick,p.expires end
  session.receive({payload=helpers.table_to_json(m),source_port=10,player_index=1,tick=at})
end
-- The request a question sent: its group and id.
local function asked(kind,key)
  local p=link.pending['operation:'..kind..':'..key]
  return p and {group=kind..':'..key,request=p.request}
end
local function pending(role)
  local n=0
  for key in pairs(link.pending) do if key:find('^'..role..':') then n=n+1 end end
  return n
end
-- The last request packet sent for the group.
local function sent(group)
  local packet
  local i=1
  while true do
    local q=helpers.json_to_table(tostring(i))
    if not q then return packet end
    if q.kind=='observe' and q.group==group then packet=q end
    i=i+1
  end
end
local function menu(n,prefix)
  local list={}
  for i=1,n do list[i]={id=prefix..i,label='option '..i} end
  return list
end

-- The capacity is the reply window over the median inference time the host last
-- reported for the operation role, at least 1; 1 before any timing. The window of
-- 300 ticks is 5,000 ms.
do
  world()
  local function timing(median,at) reply({group='mix:1',request='none'},'x',tick+at,{median=median}) end
  equal(decisions.capacity(),1,'no timing')
  assert(decisions.ask('mix',7,menu(2,'mix:7:'),'mix:7:1',tick),'the first question was not asked')
  reply(asked('mix',7),'mix:7:2',tick+10,{median=1000})
  equal(decisions.capacity(),5,'5,000 ms over 1,000 ms')
  reply({group='plan:1',request='none'},'x',tick+11,{role='tactic',median=450})
  equal(decisions.capacity(),5,'the other role keeps its own timing')
  timing(1100,12)
  equal(decisions.capacity(),4,'5,000 ms over 1,100 ms, rounded down')
  timing(7000,13)
  equal(decisions.capacity(),1,'a slow host is asked one question at a time')
  -- A malformed timing changes nothing.
  timing(1100,14)
  for _,bad in ipairs{0,-5,'40',1/0,0/0,600000} do
    timing(bad,15)
    equal(decisions.capacity(),4,'timing '..tostring(bad))
  end
  -- The host keeps at most so many questions of a map open per role and
  -- drops the rest unanswered (its lane limits, in the host contract): a
  -- fast host is asked no more.
  timing(1,16)
  equal(decisions.capacity(),dofile('qa/lua/host_contract.lua').lanes.operation,'5,000 ms over 1 ms, within the host lane')
  -- A new host session starts without timing.
  session.reset(false)
  equal(decisions.capacity(),1,'a new session kept the old timing')
end
print('PASS the capacity is the reply window over the reported median inference time, at least 1 and within the host lane')

-- Pending questions never exceed the capacity, which wave and composition
-- questions share. A question not asked returns nil: its subject takes the
-- default.
do
  world()
  assert(decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick),'the first composition question')
  assert(not decisions.ask('wave',900,menu(2,'wave:900:'),'wave:900:1',tick),'a second question at capacity 1')
  equal(pending('operation'),1,'operation questions') equal(pending('tactic'),0,'tactic questions')
  -- The answer frees the place; with a timing of 2,000 ms two fit.
  reply(asked('mix',3),'mix:3:2',tick+20,{median=2000})
  equal(decisions.answer('mix',3,tick+30),'mix:3:2','the answer')
  assert(decisions.ask('wave',900,menu(2,'wave:900:'),'wave:900:1',tick+30))
  assert(decisions.ask('wave',901,menu(2,'wave:901:'),'wave:901:1',tick+30))
  assert(not decisions.ask('wave',902,menu(2,'wave:902:'),'wave:902:1',tick+30),'a third at capacity 2')
  equal(pending('operation'),2,'operation questions at capacity 2')
  -- A question past its window no longer counts as pending.
  assert(decisions.ask('wave',902,menu(2,'wave:902:'),'wave:902:1',tick+331),'an expired question kept its place')
  -- One question per subject, and no question without a choice.
  assert(not decisions.ask('wave',902,menu(2,'wave:902:'),'wave:902:1',tick+332),'a subject asked twice')
  assert(not decisions.ask('mix',4,menu(1,'mix:4:'),'mix:4:1',tick+400),'a menu of one option was asked')
  -- With the operation model off nothing is asked.
  world()
  link.roles.operation='off'
  assert(not decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick),'asked with the model off')
  storage.fed_link=nil
  assert(not decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick),'asked without a host link')
end
print('PASS pending questions never exceed the capacity')

-- The answer: the option chosen in time; the default once the window has
-- passed (300 ticks for waves and compositions) or the request left the
-- host link (a map rule change, a new session); nil while the reply may
-- still come.
do
  world()
  decisions.ask('mix',3,menu(3,'mix:3:'),'mix:3:1',tick)
  equal(decisions.answer('mix',3,tick+100),nil,'no reply yet')
  equal(decisions.answer('mix',3,tick+300),nil,'the window is still open')
  local choice,how=decisions.answer('mix',3,tick+301)
  assert(choice=='mix:3:1' and how=='default','the default after the window: '..tostring(choice))
  equal(decisions.answer('mix',3,tick+302),nil,'a question decided twice')
  -- A map rule change drops the request; the subject takes its default.
  decisions.ask('mix',3,menu(3,'mix:3:'),'mix:3:1',tick)
  session.rules_changed()
  -- Until its default decides, the subject is not asked again, even with
  -- room for another question.
  link.median_ms={operation=1000}
  assert(not decisions.ask('mix',3,menu(3,'mix:3:'),'mix:3:1',tick+1),'a subject was asked again before its decision')
  choice,how=decisions.answer('mix',3,tick+1)
  assert(choice=='mix:3:1' and how=='default','the default after a map rule change')
  local status=decisions.status()
  equal(status.asked.mix,2,'asked') equal(status.defaulted.mix,2,'defaulted') equal(status.answered.mix,0,'answered')
  -- A composition not asked (the operation model off) is decided by default.
  link.roles.operation='off'
  equal(decisions.composition(s,3,tick+2),'flood','the default composition at the unguarded north front')
  equal(decisions.status().defaulted.mix,3,'an unasked composition counts decided by default')
end
print('PASS the default decides a question past its 300-tick window or without its request')

-- A map rule change abandons every pending request and forgets the plan,
-- its sector and its purchases (map_session.rules_changed).
do
  world()
  link.pending['operation:front']={request='s:1',expires=tick+180,options={}}
  link.pending['tactic:7']={request='s:2',expires=tick+75,options={}}
  link.plan,link.last_plan,link.plan_sector,link.plan_purchases={id='reserve'},{id='reserve'},'nauvis/0,0',{reserve={}}
  link.assessments,link.front_changes,link.plan_reference={{}},{},'ref'
  session.rules_changed()
  assert(next(link.pending)==nil,'a request survived the map rule change')
  assert(link.plan==nil and link.last_plan==nil and link.plan_sector==nil and link.plan_purchases==nil
    and link.assessments==nil and link.front_changes==nil and link.plan_reference==nil,'the plan survived the map rule change')
  local counts=storage.fed_decision_counts
  equal(counts.operation.cancelled,1,'the operation request counts cancelled')
  equal(counts.tactic.cancelled,1,'the tactic request counts cancelled')
end
print('PASS a map rule change abandons the pending requests and the plan')

-- The wave menu (5.2.9), at most four options: go at the default target's
-- sector (the default), at most one alternative sector, an outpost of the
-- base, and hold only while another wave of the base walks to the same
-- staging point before the hold deadline. Labels name the seen turrets on
-- the approach, the sector's recent losses and the wave's slots now, first in
-- words and then in numbers.
do
  world{cards={card(60,200,0,3),card(61,0,-200,1),card(62,0,300,1),card(63,0,-210,1)}}
  deaths.record(s,3,EAST,'physical',12,tick)
  local w=wave(900,34)
  decisions.at_staging(s,w,tick)
  assert(link.pending['operation:wave:900'],'the wave at its staging point was not asked')
  -- The menu and its labels as the host reads them, from the request packet.
  local packet=sent('wave:900')
  equal(ids(packet.options),'wave:900:go:'..EAST..',wave:900:go:'..NORTH,'menu without outpost or hold')
  equal(packet.options[1].id,'wave:900:go:'..EAST,'the default leads')
  equal(packet.options[1].label,'Attack the sector (turrets: some; losses: some; large wave): 3 seen gun turrets, 12 recent losses, 34 slots now','default label')
  equal(packet.options[2].label,'Attack the sector (turrets: none; losses: none; large wave): no seen turrets, no recent losses, 34 slots now','alternative label')
  -- An outpost of the base and a wave on its way to the same staging point
  -- complete the menu.
  world{cards={card(60,200,0,3),card(61,0,-200,1),card(62,0,300,1)}}
  outposts[62]=true
  local holding=wave(901,10)
  wave(902,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,holding,tick)
  packet=sent('wave:901')
  equal(ids(packet.options),'wave:901:go:'..EAST..',wave:901:go:'..NORTH..',wave:901:outpost:62,wave:901:hold','full menu')
  equal(packet.options[3].label,'Attack the outpost (turrets: none; losses: none; small wave): no seen turrets, no recent losses, 10 slots now','outpost label')
  equal(packet.options[4].label,'Hold for the wave of this base on its way here: 66 s left (long)','hold label')
  -- A target near a lure is no choice, whether a sector or an outpost, nor is
  -- one that became it while the reply was on its way.
  world{cards={card(60,200,0,3),card(61,0,-200,1),card(62,0,300,1)}}
  outposts[62]=true
  local wary=wave(910,10)
  decisions.at_staging(s,wary,tick)
  equal(ids(sent('wave:910').options),'wave:910:go:'..EAST..',wave:910:go:'..NORTH..',wave:910:outpost:62','menu before the lures')
  for i=2,3 do base.book.cards[i].guns=0 end
  base.book.lures={{position={x=0,y=-190},seen=0},{position={x=0,y=310},seen=0}}
  reply(asked('wave',910),'wave:910:go:'..NORTH,tick+20)
  decisions.hold(s,wary,tick+60)
  assert(not decisions.turn(wary),'the wave turned to a target that is a lure by now')
  -- The lure is filed between the decision that took the answer and the one
  -- that would give the turn.
  world{cards={card(60,200,0,3),card(61,0,-200,1)}}
  local misled=wave(913,10)
  decisions.at_staging(s,misled,tick)
  reply(asked('wave',913),'wave:913:go:'..NORTH,tick+20)
  equal(decisions.hold(s,misled,tick+60),false,'the wave does not go to its turn')
  base.book.cards[2].guns=0
  base.book.lures={{position={x=0,y=-190},seen=0}}
  equal(decisions.hold(s,misled,tick+120),true,'the wave goes at a target that is a lure by now')
  assert(not decisions.turn(misled),'the turn of the decision before outlived the lure')
  world{cards={card(60,200,0,3),card(61,0,-200,1),card(62,0,300,1)}}
  outposts[62]=true
  for i=2,3 do base.book.cards[i].guns=0 end
  base.book.lures={{position={x=0,y=-190},seen=0},{position={x=0,y=310},seen=0}}
  local wiser=wave(911,10)
  wave(912,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,wiser,tick)
  equal(ids(sent('wave:911').options),'wave:911:go:'..EAST..',wave:911:hold','menu with lures')
  base.book.lures=nil
  -- The ids and labels keep the host's contract (ids of [A-Za-z0-9-_.:/,]
  -- within 96 bytes, no retired prefix), and the menu offers only wave
  -- options, so the host asks its wave question.
  dofile('qa/lua/host_contract.lua')(packet.options,'wave menu','wave')
  -- Past the deadline a wave is not asked, so no hold is offered; a queued
  -- wave whose deadline passed while it waited for room is not asked either.
  world()
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  local late=wave(903,10,nil,{deadline=tick+30})
  wave(904,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,late,tick)
  reply(asked('mix',3),'mix:3:2',tick+20)
  decisions.mix(3,tick+40)
  decisions.hold(s,wave(908,10,nil,{phase='dispatched'}),tick+40)
  assert(not link.pending['operation:wave:903'],'a wave past its deadline was asked')
  world()
  local alone=wave(905,10)
  wave(906,6,nil,{phase='staging',staging={x=200,y=200}})
  wave(907,6,nil,{phase='holding',staging={x=40,y=0}})
  decisions.at_staging(s,alone,tick)
  assert(not link.pending['operation:wave:905'].options['wave:905:hold'],'hold offered with no wave on its way here')
end
print('PASS the wave menu: default target, one alternative, an outpost, hold while a wave walks here before the deadline')

-- Waiting waves are asked by slots x witnessed value (the target card's
-- purpose rank), largest first, ties by unique_id; the others wait their
-- turn and take the default if they go before it.
do
  world{cards={card(60,200,0,3),card(61,0,-200,1)}}
  -- A composition question fills the capacity of 1 while three waves
  -- arrive; they wait.
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  local low=wave(910,30,base.book.cards[2])      -- 30 x 1
  local high=wave(911,12,base.book.cards[1])     -- 12 x 3 = 36
  local tie=wave(909,30,base.book.cards[2])      -- 30 x 1, lower unique_id
  for _,w in ipairs{low,high,tie} do decisions.at_staging(s,w,tick) end
  equal(pending('operation'),1,'a wave was asked beyond the capacity')
  -- The answer reports a timing of 2,500 ms: capacity 2, both places free.
  reply(asked('mix',3),'mix:3:2',tick+10,{median=2500})
  equal(decisions.mix(3,tick+20),'2','the composition')
  decisions.hold(s,low,tick+20)
  assert(link.pending['operation:wave:911'] and link.pending['operation:wave:909'],'the two best waves were not asked')
  assert(not link.pending['operation:wave:910'],'a third wave was asked beyond the capacity')
  -- The wave not asked takes its default: below its target size before the
  -- deadline it holds; at its target size it goes, decided by default.
  assert(decisions.hold(s,low,tick+60)==true,'the unasked wave below size did not hold')
  low.slots=40
  assert(decisions.hold(s,low,tick+120)==false,'the unasked wave at its target size did not go')
  -- Gone by its default, it is never asked later, not even with room.
  reply(asked('wave',911),'wave:911:go:'..EAST,tick+130)
  decisions.hold(s,high,tick+180)
  decisions.hold(s,high,tick+240)
  assert(not link.pending['operation:wave:910'],'a wave that went by its default was asked')
  equal(decisions.status().defaulted.wave,1,'the unasked wave counts decided by default')
  -- Below its target size the unasked wave holds until its deadline, not
  -- in the deadline tick.
  world()
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  local waiting=wave(912,10,nil,{deadline=tick+100})
  decisions.at_staging(s,waiting,tick)
  assert(decisions.hold(s,waiting,tick+99)==true,'the unasked wave left before its deadline')
  assert(decisions.hold(s,waiting,tick+100)==false,'the unasked wave held in its deadline tick')
end
print('PASS waiting waves are asked by slots x witnessed value, ties by unique_id; an unasked wave takes its default')

-- An asked wave holds while its reply may come; on timeout the default
-- decides: hold only below its target size and before the deadline.
-- A go answer sends it now, an answer for another sector turns it there
-- (cycle.retarget takes the turn), and a hold answer holds it only while
-- another wave of the base walks to its staging point, never past the hold
-- deadline.
do
  world()
  local w=wave(920,40)                            -- at its target size
  local d=decisions.at_staging(s,w,tick)
  assert(d.hold==true,'an asked wave at its target size did not wait for its reply')
  assert(decisions.hold(s,w,tick+300)==true,'the wave did not wait the whole window')
  assert(decisions.hold(s,w,tick+301)==false,'the default did not send the wave at its target size')
  equal(decisions.status().defaulted.wave,1,'timeout counts decided by default')
  -- Go now, below the target size.
  world()
  w=wave(921,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',921),'wave:921:go:'..EAST,tick+20)
  assert(decisions.hold(s,w,tick+60)==false,'a go answer did not send the wave below its size')
  equal(decisions.turn(w),nil,'a go at its own sector is no turn')
  equal(decisions.status().answered.wave,1,'answered in time')
  -- Another sector: the wave goes there, through the turn.
  world()
  w=wave(922,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',922),'wave:922:go:'..NORTH,tick+20)
  assert(decisions.hold(s,w,tick+60)==false,'the wave did not go to its new sector')
  local cycle=require('campaign.wave_cycle')
  assert(cycle.retarget(s,w,tick+60)=='turned','the wave layer did not take the turn')
  local turn=w.target
  assert(turn.sector==NORTH and turn.card.id==61,'the turn is not the chosen sector')
  equal(decisions.turn(w),nil,'a turn taken twice')
  -- Once there (its target is the chosen sector) it goes at once.
  assert(decisions.at_staging(s,w,tick+900).hold==false,'the turned wave held at its new staging point')
  -- A wave whose answer turns it while it arrives at a staging point (the
  -- wave staying after a merge) holds there until its next decision takes
  -- the turn.
  world()
  w=wave(928,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',928),'wave:928:go:'..NORTH,tick+20)
  assert(decisions.at_staging(s,w,tick+30).hold==true,'a wave with a turn waiting went at its staging point')
  assert(decisions.turn(w).sector==NORTH,'the waiting turn')
  -- A hold answer: only while the other wave walks here, never past the
  -- deadline; then the default decides.
  world()
  w=wave(923,40,nil,{deadline=tick+600})
  local walker=wave(924,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,w,tick)
  reply(asked('wave',923),'wave:923:hold',tick+20)
  assert(decisions.hold(s,w,tick+60)==true,'the hold answer did not hold')
  assert(decisions.hold(s,w,tick+599)==true,'the hold answer ended before the deadline')
  assert(decisions.hold(s,w,tick+600)==false,'a hold answer kept the wave past its hold deadline')
  -- With the other wave arrived the hold is no longer valid: the default.
  world()
  w=wave(925,40,nil,{deadline=tick+600})
  walker=wave(926,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,w,tick)
  reply(asked('wave',925),'wave:925:hold',tick+20)
  walker.phase='holding'
  assert(decisions.hold(s,w,tick+60)==false,'the hold outlived the wave it waited for')
  -- A chosen sector the base no longer knows: the default.
  world()
  w=wave(927,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',927),'wave:927:go:'..NORTH,tick+20)
  base.book.cards={base.book.cards[1]}
  assert(decisions.hold(s,w,tick+60)==true and decisions.turn(w)==nil,'an invalid choice did not take the default')
end
print('PASS an asked wave waits for its reply, then takes the default; go, turn and a hold never past the deadline')

-- Late replies (Review Focus 5) are counted and change nothing: after the
-- default, for a merged, released or dead wave, for a composition already
-- bought by default, or naming an option not offered.
do
  world()
  local w=wave(930,10)
  decisions.at_staging(s,w,tick)
  local q=asked('wave',930)
  assert(decisions.hold(s,w,tick+301)==true,'the default holds the wave below its size')
  reply(q,'wave:930:go:'..NORTH,tick+302)
  assert(decisions.hold(s,w,tick+360)==true and decisions.turn(w)==nil,'a reply after the default moved the wave')
  equal(decisions.status().late.wave,1,'a reply after the default counts late')
  -- A merged wave: its record went, its question closes.
  w=wave(931,10)
  decisions.at_staging(s,w,tick+400)
  q=asked('wave',931)
  storage.fed_waves.records[931]=nil
  decisions.hold(s,wave(932,10),tick+460)
  assert(link.pending['operation:wave:931']==nil,'the merged wave\'s question stayed pending')
  reply(q,'wave:931:go:'..EAST,tick+470)
  equal(decisions.status().late.wave,2,'a reply for a merged wave counts late')
  -- A released wave walking home: its question closes too.
  world()
  w=wave(933,10)
  decisions.at_staging(s,w,tick)
  q=asked('wave',933)
  w.phase='home'
  decisions.hold(s,wave(934,10),tick+60)
  reply(q,'wave:933:hold',tick+70)
  equal(decisions.status().late.wave,1,'a reply for a released wave counts late')
  -- A composition bought by default.
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  q=asked('mix',3)
  equal(decisions.mix(3,tick+301),'1','the default composition')
  reply(q,'mix:3:2',tick+302)
  equal(decisions.status().late.mix,1,'a reply for a bought composition counts late')
  equal(decisions.mix(3,tick+303),nil,'the late reply decided the composition')
  -- An option the menu did not offer.
  world()
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  q=asked('mix',3)
  reply(q,'mix:3:9',tick+10)
  equal(decisions.status().late.mix,1,'an option not offered counts late')
  equal(decisions.mix(3,tick+20),nil,'an option not offered decided the composition')
  reply(q,'mix:3:2',tick+30)
  equal(decisions.mix(3,tick+40),'2','the valid reply after an invalid one')
  -- A reply nobody asked is rejected, not late.
  reply({group='wave:999',request='s:99'},'wave:999:hold',tick+50)
  equal(decisions.status().late.wave,0,'a reply nobody asked counts late')
  equal(storage.fed_decision_counts.operation.rejected_reply,1,'a reply nobody asked is rejected')
end
print('PASS a late reply counts late and moves no wave and buys nothing')

-- An answer decides only the wave's staging decision. Once the wave goes,
-- or leaves its staging point before it went, its answer and turn are
-- spent: a wave answered go that later regroups holds as a reserve until
-- its hold deadline (5.2.7), and a wave called away before it took its
-- turn takes the default when it holds again.
do
  world()
  local w=wave(940,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',940),'wave:940:go:'..EAST,tick+20)
  assert(decisions.hold(s,w,tick+60)==false,'the go answer did not send the wave')
  -- Dispatched, then regrouped at its staging point as a reserve.
  w.phase='dispatched'
  w.phase,w.reserve,w.target_slots='holding',true,nil
  assert(decisions.hold(s,w,tick+600)==true,'a regrouped reserve was sent home by its old answer')
  assert(decisions.hold(s,w,w.hold_deadline)==false,'the reserve held past its deadline')
  -- A wave answered with another sector, called away before its turn.
  world()
  w=wave(941,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',941),'wave:941:go:'..NORTH,tick+20)
  assert(decisions.hold(s,w,tick+30)==false,'the answer did not send the wave')
  w.phase='breach'
  decisions.hold(s,wave(942,10),tick+60)
  w.phase='holding'
  assert(decisions.hold(s,w,tick+120)==true and decisions.turn(w)==nil,
    'a wave that left its staging point kept its answer')
end
print('PASS an answer decides only the staging decision it was asked for')

-- A wave that leaves its staging point before its question was asked is
-- asked where it stages next; one that was asked is not asked again.
do
  world()
  local first,second=wave(947,20),wave(948,10)
  decisions.at_staging(s,first,tick)
  decisions.at_staging(s,second,tick)
  assert(asked('wave',947) and not asked('wave',948),'one place asked both waves')
  decisions.leave(first)
  decisions.leave(second)
  assert(not asked('wave',947),'the question of a wave that left stayed open')
  decisions.at_staging(s,first,tick+60)
  assert(not asked('wave',947),'a wave was asked twice')
  decisions.at_staging(s,second,tick+60)
  assert(asked('wave',948),'the wave that left unasked was not asked at its next staging point')
end
print('PASS a wave that left its staging point unasked is asked at the next, an asked one is not asked again')

-- A turned wave that stands at the sector it chose goes, also when its plan
-- strikes a peripheral target from there. Its answer is spent with that, or
-- when it is called away: later it holds by the default.
do
  local orders=require('campaign.wave_orders')
  local plan=orders.plan_default
  local function turned(id)
    world()
    local w=wave(id,10)
    decisions.at_staging(s,w,tick)
    reply(asked('wave',id),'wave:'..id..':go:'..NORTH,tick+20)
    assert(decisions.hold(s,w,tick+60)==false)
    w.target=decisions.turn(w)
    return w
  end
  local w=turned(943)
  orders.plan_default=function(_,x)
    local c=base.book.cards[1]
    x.target={kind='sector',card=c,sector=EAST,goal={x=200,y=0}}
    return corridor()
  end
  assert(decisions.at_staging(s,w,tick+900).hold==false,'a wave at its chosen sector held for its peripheral plan')
  orders.plan_default=plan
  w.phase,w.reserve,w.target_slots='holding',true,nil
  assert(decisions.hold(s,w,tick+1200)==true,'a regrouped reserve was sent home by the answer that turned it')
  -- Called away on its way.
  w=turned(944)
  w.phase='breach'
  decisions.hold(s,wave(946,10),tick+960)
  w.phase='holding'
  assert(decisions.at_staging(s,w,tick+1020).hold==true,'a wave called away kept the answer that turned it')
end
print('PASS the answer that turned a wave sends it from the sector it chose, once')

-- Every adopted wave has one wave question (5.2.13): a pollution-trail wave
-- whose trail found a card stages for it and is asked too, ranked with a
-- witnessed value of 1 whatever the card.
do
  world()
  decisions.ask('mix',3,menu(2,'mix:3:'),'mix:3:1',tick)
  local c=base.book.cards[1]
  local trail=wave(950,30)
  trail.target={kind='trail',card=c,sector=EAST,goal={x=c.position.x,y=c.position.y}}
  local sector=wave(951,11,base.book.cards[1])      -- 11 x 3 = 33 > 30 x 1
  decisions.at_staging(s,trail,tick)
  decisions.at_staging(s,sector,tick)
  reply(asked('mix',3),'mix:3:2',tick+10)
  decisions.mix(3,tick+20)
  decisions.hold(s,trail,tick+20)
  assert(link.pending['operation:wave:951'] and not link.pending['operation:wave:950'],
    'the trail wave did not rank with a value of 1')
  reply(asked('wave',951),'wave:951:go:'..EAST,tick+30)
  decisions.hold(s,sector,tick+40)
  decisions.hold(s,trail,tick+41)
  assert(link.pending['operation:wave:950'],'the staged trail wave was never asked')
  local packet=sent('wave:950')
  equal(packet.options[1].id,'wave:950:go:'..EAST,'the trail wave\'s default')
end
print('PASS a trail wave at its staging point is asked, with a witnessed value of 1')

-- So is a wave whose march ended at a turret (ruling N-1): its target names a
-- place and no card.
do
  world()
  local w=wave(955,30)
  w.target={kind='trail',sector=EAST,goal={x=200,y=0}}
  base.book.cards,base.book.defenses={base.book.cards[2]},{}
  w.notes={defenses={gun(8,200,0),gun(9,190,-10)}}
  decisions.at_staging(s,w,tick)
  assert(link.pending['operation:wave:955'],'the wave at a turret was not asked')
  local packet=sent('wave:955')
  equal(packet.options[1].id,'wave:955:go:'..EAST,'the default of the wave at a turret')
  equal(packet.options[1].label,'Attack the sector (turrets: few; losses: none; large wave): 2 seen gun turrets, no recent losses, 30 slots now','the label at a turret')
end
print('PASS a wave whose march ended at a turret is asked too')

-- A label says in a few words what its base knows of the way there (rulings T37-12 and
-- T37-13): a trap, else an open hole that a corridor may lead through.
do
  local traps=require('field.traps')
  world{cards={card(60,200,0,3),card(61,0,-200,1)}}
  base.book.breaches={{position={x=100,y=5},tick=tick,type='wall',near={}},{position={x=5,y=-100},tick=tick,type='wall',near={}}}
  traps.file(base.book,{x=5,y=-150},4,tick)
  local w=wave(956,30)
  w.notes={defenses={}}
  decisions.at_staging(s,w,tick)
  local packet=sent('wave:956')
  equal(packet.options[1].label,'Attack the sector (turrets: some; losses: none; large wave): 3 seen gun turrets, no recent losses, an open hole on the way, 30 slots now',
    'the label with a hole')
  equal(packet.options[2].label,'Attack the sector (turrets: none; losses: none; large wave): no seen turrets, no recent losses, a known trap on the way, 30 slots now',
    'the label with a trap')
  base.book.traps=nil
  local other=wave(957,30)
  other.notes={defenses={},closed={['100,5']=tick+1,['5,-100']=tick+1}}
  storage.fed_link.pending,storage.fed_questions.open={},{}
  decisions.at_staging(s,other,tick)
  equal(sent('wave:957').options[1].label,'Attack the sector (turrets: some; losses: none; large wave): 3 seen gun turrets, no recent losses, 30 slots now',
    'the label with a closed hole')
end
print('PASS a wave question names a known trap or an open hole on the way')

-- The largest menu fits the datagram, and when its labels are cut to fit, the words that
-- decide stay: they lead each label.
do
  local lines={}
  for class,name in ipairs{'gun-turret','laser-turret','flamethrower-turret','railgun-turret','tesla-turret'} do
    for i=1,12 do
      for n,at in ipairs{{60+i,5},{5,-60-i},{5,60+i}} do
        lines[#lines+1]={id=class*1000+n*100+i,name=name,type=class==1 and 'ammo-turret' or class==3 and 'fluid-turret' or 'electric-turret',
          position={x=at[1],y=at[2]},reach=18,seen=0}
      end
    end
  end
  world{cards={card(60,200,0,3),card(61,0,-200,1),card(62,0,300,1)},defenses=lines}
  outposts[62]=true
  for _,sector in ipairs{EAST,NORTH,SOUTH} do deaths.record(s,3,sector,'physical',120,tick) end
  local w=wave(99999901,24)
  wave(99999902,6,nil,{phase='staging',staging={x=45,y=3}})
  link.world,link.session=string.rep('w',36),string.rep('s',32)
  decisions.at_staging(s,w,tick)
  local packet=sent('wave:99999901')
  equal(#packet.options,4,'the largest menu')
  assert(#helpers.table_to_json(packet)<=1200,'the largest menu does not fit the datagram')
  for i,noun in ipairs{'sector','sector','outpost'} do
    local label=packet.options[i].label
    equal(label:match('^(.-%))'),'Attack the '..noun..' (turrets: very many; losses: very many; medium wave)','label '..i)
  end
  equal(packet.options[4].label,'Hold for the wave of this base on its way here: 66 s left (long)','the hold label of the largest menu')
end
print('PASS the largest wave menu fits the datagram with the words that decide')

-- The hold deadline bounds the wait for a reply: a wave reaching its
-- staging point at or after its deadline is not asked and takes the default
-- at once; a wave whose deadline comes while its reply is pending takes the
-- default then, and a later reply counts late.
do
  world()
  local w=wave(960,10,nil,{deadline=tick})
  local d=decisions.at_staging(s,w,tick)
  assert(d.hold==false and not link.pending['operation:wave:960'],'a wave past its deadline was asked or held')
  equal(decisions.status().defaulted.wave,1,'it is decided by default')
  world()
  w=wave(961,40,nil,{deadline=tick+100})
  local q
  assert(decisions.at_staging(s,w,tick).hold==true,'the asked wave did not wait')
  q=asked('wave',961)
  assert(decisions.hold(s,w,tick+99)==true,'the wave left before its deadline')
  assert(decisions.hold(s,w,tick+100)==false,'the wait for a reply ran past the hold deadline')
  reply(q,'wave:961:go:'..NORTH,tick+120)
  equal(decisions.status().late.wave,1,'the reply after the deadline counts late')
  equal(decisions.turn(w),nil,'the reply after the deadline turned the wave')
end
print('PASS the hold deadline bounds the wait for a reply')

-- A wave whose menu offers no choice (one known sector, no outpost, no wave
-- on its way) takes its default at once and is never asked later.
do
  world{cards={card(60,200,0,3)}}
  local w=wave(970,10)
  decisions.at_staging(s,w,tick)
  equal(decisions.status().defaulted.wave,1,'the wave without a choice was not decided by default')
  wave(971,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.hold(s,w,tick+60)
  assert(not link.pending['operation:wave:970'],'the wave was asked once a hold option appeared')
end
print('PASS a wave without a choice takes its default at once')

-- The default option names an outpost when the wave's own target is one.
do
  world()
  outposts[61]=true
  local w=wave(980,10,base.book.cards[2])
  decisions.at_staging(s,w,tick)
  equal(sent('wave:980').options[1].label,'Attack the outpost (turrets: none; losses: none; small wave): no seen turrets, no recent losses, 10 slots now',
    'the default label of an outpost target')
end
print('PASS the default option names an outpost target as an outpost')

-- Commit (5.2.7): a wave of a base whose every candidate is a killing ground
-- holds to its full size or its hold deadline, whatever the model says. Its
-- question would offer no go, so it is not asked; an answer that came before
-- is spent. At full size it goes, or is asked as any wave.
do
  local function ground()
    for _,sector in ipairs{EAST,NORTH} do deaths.record(s,3,sector,'physical',20,tick) end
  end
  world()
  ground()
  local w=wave(990,10)
  wave(991,6,nil,{phase='staging',staging={x=45,y=3}})
  equal(decisions.at_staging(s,w,tick).hold,true,'below its size')
  assert(not link.pending['operation:wave:990'],'a wave in commit mode was asked to go')
  equal(decisions.status().defaulted.wave,1,'it is decided by default')
  equal(decisions.hold(s,w,w.hold_deadline-1),true,'before its deadline')
  equal(decisions.hold(s,w,w.hold_deadline),false,'at its deadline')
  -- At its full size the hold is over: the wave has its question.
  world()
  ground()
  w=wave(992,40)
  decisions.at_staging(s,w,tick)
  equal(ids(sent('wave:992').options),'wave:992:go:'..EAST..',wave:992:go:'..NORTH,'the menu of a full wave')
  reply(asked('wave',992),'wave:992:go:'..EAST,tick+20)
  equal(decisions.hold(s,w,tick+60),false,'a full wave on its go answer')
  -- The losses came after the question: neither a go at its own sector nor a
  -- turn sends it before that point, and it does not come back after it.
  for _,sector in ipairs{EAST,NORTH} do
    world()
    w=wave(993,10)
    decisions.at_staging(s,w,tick)
    ground()
    reply(asked('wave',993),'wave:993:go:'..sector,tick+20)
    equal(decisions.hold(s,w,tick+60),true,'an early go')
    assert(not decisions.turn(w),'an early turn')
    base.book.deaths={}
    equal(decisions.hold(s,w,tick+120),true,'the spent answer')
  end
  -- A hold answer stands: the wave that gets full in the meantime waits for
  -- the one on its way.
  world()
  w=wave(998,10)
  wave(999,6,nil,{phase='staging',staging={x=45,y=3}})
  decisions.at_staging(s,w,tick)
  ground()
  reply(asked('wave',998),'wave:998:hold',tick+20)
  equal(decisions.hold(s,w,tick+60),true,'the hold answer')
  w.slots=40
  equal(decisions.hold(s,w,tick+120),true,'the hold answer of a full wave')
  -- A turn the wave walked for is spent too, and one it waited to take.
  world()
  w=wave(994,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',994),'wave:994:go:'..NORTH,tick+20)
  equal(decisions.hold(s,w,tick+60),false,'the turn')
  w.target=decisions.turn(w)
  ground()
  equal(decisions.at_staging(s,w,tick+900).hold,true,'the turned wave at a killing ground')
  world()
  w=wave(995,10)
  decisions.at_staging(s,w,tick)
  reply(asked('wave',995),'wave:995:go:'..NORTH,tick+20)
  equal(decisions.hold(s,w,tick+60),false,'the turn')
  ground()
  equal(decisions.hold(s,w,tick+120),true,'the turn not taken yet')
  assert(not decisions.turn(w),'the turn outlived the commit')
  -- An outpost with few losses for the wave is no killing ground.
  world()
  ground()
  outposts[61]=true
  decisions.at_staging(s,wave(996,40,nil,{target_slots=60}),tick)
  assert(not link.pending['operation:wave:996'],'an outpost with half the wave in losses freed it')
  world()
  ground()
  outposts[61]=true
  decisions.at_staging(s,wave(997,41,nil,{target_slots=60}),tick)
  assert(link.pending['operation:wave:997'],'a wave with an open outpost was not asked')
  -- One look at the candidates per base and pass, none when size or deadline
  -- decide.
  local candidates,looks=targets.candidates,0
  targets.candidates=function(...) looks=looks+1 return candidates(...) end
  world()
  ground()
  link.median_ms={operation=100}
  for id=1001,1004 do decisions.at_staging(s,wave(id,10),tick) end
  equal(looks,1,'looks of four waves')
  for id=1001,1004 do equal(decisions.hold(s,storage.fed_waves.records[id],tick+60),true,'a wave of four') end
  equal(looks,1,'looks of waves the default holds')
  -- The commit is judged anew at the next tick.
  base.book.deaths={}
  decisions.at_staging(s,wave(1005,10),tick+61)
  assert(link.pending['operation:wave:1005'],'the commit outlived its tick')
  targets.candidates=candidates
end
print('PASS in commit mode a wave holds to its full size or deadline, whatever it was answered')


-- The status: per question kind the asked, answered, late and defaulted
-- counts, and per role the reply latency at the 50th and 95th percentile
-- from the recorded round trips in game ticks (never a local clock).
do
  world()
  local status=decisions.status()
  for _,kind in ipairs{'wave','mix'} do
    for _,field in ipairs{'asked','answered','late','defaulted'} do equal(status[field][kind],0,kind..' '..field) end
  end
  equal(next(status.latency),nil,'latency without a reply')
  storage.fed_decision_counts={operation={round_trip_ticks={6,3,12,3,30,6,6,9,3,60}}}
  status=decisions.status()
  equal(status.latency.operation.p50,100,'p50: 6 ticks')
  equal(status.latency.operation.p95,1000,'p95: 60 ticks')
  equal(status.latency.tactic,nil,'a role without replies')
end
print('PASS the status counts each question kind and the reply latency per role')
