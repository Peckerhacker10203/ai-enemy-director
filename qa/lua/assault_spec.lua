-- Ruling R77, assaults: a base whose scouts saw only defended targets breeds
-- a mass attack from the main bank and sends it at its weakest known
-- approach, gathering like a vanilla attack group, and it keeps coming.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local brood=require('campaign.brood')
local intel=require('field.intelligence')
local bases=require('field.bases')
local fronts=require('campaign.front_recruits')
local assault=require('campaign.assault')
local funnel=require('field.funnel')
local function point(x,y) return {x=x,y=y or 0} end
local function equal(v,w,label) assert(v==w,label..' expected '..tostring(w)..' got '..tostring(v)) end
local function counted(key) local f=storage.fed_funnel return f and f[key] or 0 end

local SMALL={unit='small-biter',spawn_points={{evolution_factor=0,weight=.3},{evolution_factor=.6,weight=0}}}
local BIG={unit='big-biter',spawn_points={{evolution_factor=.5,weight=0},{evolution_factor=1,weight=.4}}}
local SPIT={unit='small-spitter',spawn_points={{evolution_factor=0,weight=.3},{evolution_factor=.6,weight=0}}}

-- One base of the given nests (all within 32 tiles), the first with the
-- given free units beyond its reserve, a bank of the given credits at the
-- given maturity, and two delivered cards east and north of the base.
local function world(o)
  local f=fixture()
  f.enemy.index=2
  local evolution=o.evolution or 0
  f.enemy.get_evolution_factor=function() return evolution end
  -- Hatchable units walk at the fixture units' speed of 0.2.
  prototypes={item={},get_entity_filtered=function() return {} end,entity={['small-biter']={collision_mask={layers={player=true}},speed=.2},
    ['big-biter']={speed=.2},['small-spitter']={speed=.2}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  settings=nil
  game.map_settings={unit_group={min_group_gathering_time=3600,max_group_gathering_time=36000,min_group_radius=5,max_group_radius=30}}
  f.map.create_entity=function(q)
    assert(q.raise_built==true,'a hatched unit was created without raising script_raised_built')
    local u=f.entity('unit',q.name,q.position.x,q.position.y,q.force)
    u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    u.destroy=function() u.valid=false end
    return u
  end
  local nests={}
  for i,kind in ipairs(o.nests or {'biter-spawner'}) do
    local n=f.entity('unit-spawner',kind,(i-1)*10,0,f.enemy)
    n.prototype.result_units=o.spawn or (kind=='spitter-spawner' and {SPIT} or {SMALL,BIG})
    n.prototype.spawn_cooldown={min=360,max=150}
    combat.on_spawned{spawner=n}
    nests[i]=n
  end
  local opts={brain='off',difficulty='medium',experience=o.experience or false,
    economy={start_credits=o.credits,credit_cap=180,recruit_max=o.recruit_max or 30,active_limit=180,max_fronts=3}}
  local rules=budget.rules(opts)
  rules.model_missions=true
  local state=budget.new(0,rules)
  state.credits,state.maturity,state.grace_until=o.credits,o.maturity or 0,0
  storage.fed_director=state
  local s=combat.state()
  for _=1,(o.free or 0)+2 do f.guard(nests[1],'small-biter') end
  local book=bases.book(s,nests[1])
  local function card(id,x,y,risk)
    return {id=id,kind='assembling-machine',name='assembling-machine-2',position=point(x,y),origin=nests[1].unit_number,
      seen=100,delivered=100,hops=0,trail={},health=100,max_health=100,force_index=1,purpose_rank=5,
      front='G1L0F0W0T0',risk=risk,guns=1}
  end
  local function sighting(id,x,y) return {id=id,name='gun-turret',type='ammo-turret',position=point(x,y),reach=18,seen=100} end
  -- East: the better-ranked card behind three seen turrets. North: one turret.
  book.cards={card(5001,150,0,1),card(5002,0,150,2)}
  book.defenses={sighting(9001,60,4),sighting(9002,90,4),sighting(9003,120,4),sighting(9004,4,80)}
  local w={f=f,s=s,nests=nests,rules=rules,state=state,book=book,opts=opts,card=card}
  function w.offer(tick) return assert(budget.offer(state,rules,tick,0,false)) end
  -- Trail scouts keep the cards current when asked: each step re-sights them.
  function w.step(tick,resight)
    if resight then for _,c in ipairs(book.cards) do c.seen=tick-60 end end
    game.tick=tick
    state.income_tick=tick
    brood.update(tick,rules,nests[1])
    local offer=w.offer(tick)
    assault.update(s,tick,offer,nests[1])
    assault.consider(s,tick,offer)
    return offer
  end
  function w.assault() return storage.fed_assaults and storage.fed_assaults.bases[bases.of(s,nests[1]).id] end
  function w.lead(tick,id)
    for _,v in ipairs(intel.propose(s,nests[1],tick,rules)) do if v.kind=='lead' and v.contact_id==id then return v end end
  end
  storage.fed_assaults=nil
  return w
end

-- The weakest approach: the north card with one seen turret on its march,
-- not the better-ranked east card behind three.
do
  local w=world{credits=20,free=4}
  local v,exposure=intel.weakest_approach(w.s,w.nests[1],200,w.rules)
  equal(v.contact_id,5002,'weakest approach card')
  equal(exposure,1,'weakest approach exposure')
  w.step(200)
  local a=assert(w.assault(),'no assault started at a base whose leads walk into seen fire')
  equal(a.card,5002,'assault card')
  equal(counted('assaults_started'),1,'assaults started')
end
print('PASS an assault goes for the approach with the least seen fire, not the best-ranked card')

-- Early game: a bank of 20 at maturity 0 fields at most six (the per-group
-- maximum), so the floor is six, not seven. The base has four free units; it
-- hatches two small biters, and the assault is ready only after the minimum
-- gathering time, with six. While it gathers the base sends no lead.
do
  local w=world{credits=20,free=4}
  w.step(200)
  local a=w.assault()
  equal(a.floor,6,'early floor bounded by the per-group maximum')
  w.step(260)
  equal(brood.assault_eggs(a.base),2,'early clutch')
  equal(w.state.credits,18,'early clutch price')
  local job=storage.fed_brood.assault_jobs[w.nests[1].unit_number]
  equal(job.due,260+720,'two units at the evolution-0 spawn cooldown of 360')
  local count,refusal=fronts.lead_capacity(w.s,assert(w.lead(300,5002)),300,w.offer(300),{})
  assert(count==0 and refusal=='assault','a gathering base sent a lead')
  w.step(1020)
  equal(brood.assault_eggs(a.base),0,'the early clutch did not hatch')
  for _,record in pairs(storage.fed_brood.stock) do equal(record.unit.name,'small-biter','early evolution spawn') end
  w.step(3780)
  equal(a.state,'gathering','an assault was ready before the minimum gathering time')
  w.step(3840)
  equal(a.state,'ready','a full early assault after the minimum gathering time')
  equal(a.count,6,'early assault size')
  local v=assert(w.lead(3840,5002),'the ready assault card yielded no lead')
  equal(fronts.lead_capacity(w.s,v,3840,w.offer(3840),{}),6,'the ready assault lead')
  equal(counted('assaults_ready'),1,'assaults ready')
end
print('PASS early: a small bank fields a small assault of six after the minimum gathering time')

-- Late game: at maturity 100 a group may take 30. Ten free units, a bank of
-- 180 and two nests: 14 big biters hatch at the first nest (its room less
-- the scout clutch it keeps as the nursery) and 6 at the second, and the
-- assault is ready at the cap of 30.
do
  local w=world{credits=180,maturity=100,free=10,evolution=.9,nests={'biter-spawner','biter-spawner'}}
  w.step(200)
  local a=w.assault()
  equal(a.floor,7,'late floor')
  w.step(260)
  equal(brood.assault_eggs(a.base),20,'late clutches')
  equal(storage.fed_brood.assault_jobs[w.nests[1].unit_number].remaining,14,'first nest clutch')
  equal(storage.fed_brood.assault_jobs[w.nests[2].unit_number].remaining,6,'second nest clutch')
  -- Six units at the evolution-0.9 cooldown of 171 ticks are due at 1,286,
  -- fourteen at 2,654. Trail scouts keep the card current, so its window
  -- takes the muster and the march throughout.
  w.step(1000,true)
  w.step(3000,true)
  for _,record in pairs(storage.fed_brood.stock) do equal(record.unit.name,'big-biter','late evolution spawn') end
  -- The second nest keeps two of its six home: two more hatch to the cap.
  w.step(6060,true)
  equal(a.state,'gathering','an assault short of its cap was ready')
  w.step(6420,true)
  w.step(6480,true)
  equal(a.state,'ready','a late assault at the cap')
  equal(a.count,30,'late assault size')
end
print('PASS late: a large bank breeds the assault up to the per-group maximum of 30')

-- Gathering ends at the maximum gathering time: an assault that cannot grow
-- further (its nest spawns nothing it can hatch) goes with what it has when it
-- holds its floor, and is cancelled when it does not.
do
  local w=world{credits=180,maturity=100,free=10,spawn={}}
  w.step(200)
  local a=w.assault()
  for tick=9000,36000,9000 do w.step(tick,true) end
  equal(a.state,'gathering','an assault short of its target was ready before the maximum gathering time')
  w.step(36200,true)
  equal(a.state,'ready','an assault holding its floor did not go at the maximum gathering time')
  equal(a.count,10,'assault size at the maximum gathering time')
  w=world{credits=180,maturity=100,free=4,spawn={}}
  w.step(200)
  for tick=9000,36000,9000 do w.step(tick,true) end
  w.step(36200,true)
  assert(not w.assault(),'an assault below its floor outlived the maximum gathering time')
  equal(storage.fed_assaults.cancelled.expired,1,'expired assault')
end
print('PASS gathering ends at the maximum gathering time: with the floor it goes, without it it is cancelled')

-- The lead window stays open while the assault gathers; a card the base no
-- longer holds cancels it; and the next assault comes 1,800 ticks after the
-- previous one ended, however it went.
do
  local w=world{credits=180,maturity=100,free=10,spawn={}}
  w.step(200)
  local a=w.assault()
  w.step(5000)
  local v=assert(w.lead(5000,a.card),'an assault card lost its lead after the 3,600-tick window')
  equal(v.fresh_until,100+9600,'the held window ends with the card current')
  for tick=9000,36000,9000 do w.step(tick,true) end
  w.step(36200,true)
  equal(a.state,'ready','ready')
  -- The lead launches and its party ends.
  w.s.missions=w.s.missions or {}
  local trip={id=777,spec={kind='lead'},base=a.base,group={valid=true,members={}},deaths=0}
  w.s.missions[777]=trip
  assault.launched(w.s,{kind='lead',nest=w.nests[1],contact_id=a.card},777,10)
  equal(a.state,'launched','launched')
  equal(counted('assaults_launched'),1,'assaults launched')
  -- A regrouped party moves to a new id; the assault follows the party (review M4).
  w.s.missions[777],trip.id,w.s.missions[778]=nil,778,trip
  w.step(36230)
  equal(a.state,'launched','an assault lost its regrouped party')
  trip.deaths=4
  w.s.missions[778]=nil
  w.step(36260)
  assert(not w.assault(),'an ended assault was kept')
  equal(counted('assaults_ended'),1,'assaults ended')
  local row=storage.fed_assaults.log[#storage.fed_assaults.log]
  assert(row.outcome=='repelled' and row.size==10 and row.survivors==6 and row.exposure==1,'the outcome row')
  for _,card in ipairs(w.book.cards) do card.seen,card.delivered=36000,36000 end
  w.step(36260+1740)
  assert(not w.assault(),'the next assault started before 1,800 ticks')
  w.step(36260+1800)
  assert(w.assault(),'the next assault did not come 1,800 ticks after the previous one ended')
  -- A card the base no longer holds cancels it.
  w.book.cards={}
  w.step(36260+1860)
  assert(not w.assault(),'an assault without its card was kept')
  equal(storage.fed_assaults.cancelled.target,1,'cancelled for its target')
end
print('PASS an assault holds its lead window, ends with its card, and the next comes 1,800 ticks after the last')

-- Learning: the survivors of a mustered lead who come home record its trial,
-- with no damage at the goal, on the same path an operation's trial takes.
do
  local missions=require('field.missions')
  require('inference.map_session').record=function() end
  local w=world{credits=180,maturity=100,free=12,experience=true}
  local function home(op,tick)
    op.field_notes.stage='home'
    op.destination=require('field.arrival').home_point(op.nest,op.scout)
    for _,u in ipairs(op.group.members) do u.position=point(op.destination.x,op.destination.y) end
    op.group.position=point(op.destination.x,op.destination.y)
    missions.update(w.s,tick,w.rules)
  end
  w.rules.experience=true
  storage.fed_assaults={bases={},next_after={[bases.of(w.s,w.nests[1]).id]=math.huge},log={},cancelled={}}
  w.book.defenses={}
  local v=assert(w.lead(200,5002),'no lead')
  local offer=w.offer(200)
  v.capacity,v.limit=fronts.lead_capacity(w.s,v,200,offer,{}),nil
  v.limit=v.capacity
  assert(v.capacity>6,'the scene needs a muster lead, got '..tostring(v.capacity))
  v.assault=true
  local id=assert(missions.launch(w.s,v,offer,200),'the muster lead did not launch')
  local op=w.s.missions[id]
  assert(op.trial,'a muster lead without a trial')
  -- A unit the engine adds to the gathering muster group leaves it again;
  -- the paid party keeps its group (2.1 megabase: 35 paid, 36 members).
  local stray=w.f.guard(w.nests[1],'small-biter')
  storage.fed_brood=storage.fed_brood or {research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spent=0,research_spent=0,failed=0}
  storage.fed_brood.stock[stray.unit_number]={unit=stray,origin=w.nests[1].unit_number,home=w.nests[1]}
  op.group.add_member(stray)
  missions.update(w.s,250,w.rules)
  assert(w.s.missions[id]==op and stray.commandable.parent_group==nil,'a foreign member ended the muster lead')
  -- A released brood-stock unit waits at its nest again (review M6).
  assert(require('campaign.brood_units').standby(stray,stray.commandable.command),'a released stock unit lost its wait order')
  -- Mustered, an assault fights its way in: it turns on what attacks it.
  local muster=op.battle.muster.point
  for _,u in ipairs(op.group.members) do u.position=point(muster.x,muster.y) end
  missions.update(w.s,300,w.rules)
  assert(not op.battle.muster and op.group.command,'the mustered assault did not advance')
  equal(op.group.command.distraction,defines.distraction.by_enemy,'assault walk distraction')
  -- Home without taking fire: nothing to learn (review M10).
  home(op,400)
  assert(not w.s.missions[id],'the lead did not end at home')
  assert(not storage.fed_brood_trials,'an unengaged homecoming recorded a trial')
  -- Home after losses: the trial is recorded.
  for _=1,12 do w.f.guard(w.nests[1],'small-biter') end
  v=assert(w.lead(500,5002),'no second lead')
  offer=w.offer(500)
  v.capacity=fronts.lead_capacity(w.s,v,500,offer,{})
  v.limit=v.capacity
  local again=assert(missions.launch(w.s,v,offer,500),'the second lead did not launch')
  op=w.s.missions[again]
  op.battle.muster,op.deadline,op.deaths=nil,10000,1
  home(op,600)
  local memory=storage.fed_brood_trials
  assert(memory and #memory.order==1,'the homecoming lead that took fire recorded no trial')
end
print('PASS the survivors of a mustered lead who come home feed the raid trials')

-- A full assault never stops scout hatching (review I1): below the scout
-- minimum the nursery keeps room for one scout clutch, and the brood keeps a
-- clutch slot and a scout batch of its stock.
do
  local w=world{credits=180,maturity=100,free=10}
  w.step(200)
  w.step(260)
  local a=w.assault()
  equal(storage.fed_brood.assault_jobs[w.nests[1].unit_number].remaining,14,'assault clutch at the nursery')
  w.state.recon_credits=2
  assert(brood.ensure_scouts(260,w.rules,w.nests[1]),'an assault filled the nursery and stopped scout hatching')
  equal(brood.assault_room(w.nests[1],w.nests[1]),0,'room left after the scout clutch')
  assert(a.state=='gathering','the scene lost its assault')
end
print('PASS a full assault leaves the nursery room for the next scout clutch')

-- The floor never sits above the reachable target (review I2): a bank that
-- can field only six against seven seen guns gathers until the maximum
-- gathering time and then goes with six.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(200)
  local a=w.assault()
  equal(a.floor,7,'floor')
  w.step(260)
  w.step(1000)
  for tick=3600,36000,3600 do w.step(tick,true) end
  equal(a.state,'gathering','an assault below its floor went before the maximum gathering time')
  w.step(36200,true)
  equal(a.state,'ready','an assault holding all it could reach did not go at the maximum gathering time')
  equal(a.count,6,'reachable assault size')
  equal(a.floor,6,'floor at ready')
end
print('PASS an assault that can reach only six goes with six at the maximum gathering time')

-- Concurrent assaults share one account (review I3): a second base 70 tiles
-- away gathers too. The first assault keeps the credits its army needs for
-- booking and claims its free units; the second neither spends them nor
-- counts the first base's units, which its sources would otherwise include.
do
  local w=world{credits=30,free=4,maturity=100}
  local other=w.f.entity('unit-spawner','biter-spawner',70,0,w.f.enemy)
  other.prototype.result_units={SMALL}
  other.prototype.spawn_cooldown={min=360,max=150}
  combat.on_spawned{spawner=other}
  local book=bases.book(w.s,other)
  assert(book~=w.book,'the scene needs two bases')
  book.cards={{id=6001,kind='assembling-machine',name='assembling-machine-2',position=point(70,150),origin=other.unit_number,
    seen=100,delivered=100,hops=0,trail={},health=100,max_health=100,force_index=1,purpose_rank=5,front='G1L0F0W0T0',risk=1,guns=1}}
  book.defenses={{id=9101,name='gun-turret',type='ammo-turret',position=point(74,80),reach=18,seen=100}}
  w.step(200)
  w.step(260)
  local root=storage.fed_assaults
  local first,second=root.bases[bases.of(w.s,w.nests[1]).id],root.bases[bases.of(w.s,other).id]
  assert(first and second,'the scene needs two gathering assaults')
  local booked=0
  for _,a in pairs(root.bases) do booked=booked+a.count+brood.assault_eggs(a.base) end
  assert(w.state.credits>=booked,'concurrent assaults bred more than the bank can book: '..w.state.credits..' for '..booked)
  equal(second.count,0,'units the first assault claimed counted for the second')
  -- The second assault, ready, offers its own lead without the first's units (review M3).
  second.state,second.floor='ready',1
  local v
  for _,c in ipairs(intel.propose(w.s,other,300,w.rules)) do if c.kind=='lead' and c.contact_id==6001 then v=c end end
  assert(v,'no lead for the second assault card')
  equal(fronts.lead_capacity(w.s,v,300,w.offer(300),{}),0,'the ready assault lead counted units another assault claimed')
  -- The first assault is cancelled in the next pass: it no longer claims its
  -- units for the second in that same pass (review M4).
  second.state='gathering'
  first.state,first.started='ready',360-60000
  w.step(360)
  assert(not storage.fed_assaults.bases[first.base],'the scene needs the first assault cancelled')
  assert(second.count>0,'a cancelled assault kept its units from the next one in the same pass')
end
print('PASS concurrent assaults keep each other\'s booking credits and claimed units')

-- An unguarded lead still goes while the base gathers (review I4); a lead
-- into seen fire waits for the assault.
do
  local w=world{credits=20,free=4}
  w.step(200)
  assert(w.assault(),'no assault')
  w.book.cards[#w.book.cards+1]={id=5003,kind='assembling-machine',name='assembling-machine-2',position=point(-150,0),
    origin=w.nests[1].unit_number,seen=250,delivered=250,hops=0,trail={},health=100,max_health=100,force_index=1,
    purpose_rank=5,front='G0L0F0W0T0',risk=0,guns=0}
  local open=assert(w.lead(300,5003),'the unguarded card yielded no lead')
  assert(fronts.lead_capacity(w.s,open,300,w.offer(300),{})>0,'a gathering assault held back an unguarded lead')
  local exposed=assert(w.lead(300,5002),'the assault card yielded no lead')
  local count,refusal=fronts.lead_capacity(w.s,exposed,300,w.offer(300),{})
  assert(count==0 and refusal=='assault','an exposed lead went while the base gathered')
end
print('PASS a gathering assault holds back only leads into seen fire')

-- Review M2, M3, M6 and M11.
do
  -- M2: no breeding while the colony holds to defense.
  local w=world{credits=20,free=4}
  w.step(200)
  local a=w.assault()
  local offer=w.offer(260)
  offer.defense_only=true
  assault.update(w.s,260,offer,w.nests[1])
  equal(brood.assault_eggs(a.base),0,'an assault bred during defense only')
  -- M11: an assault that the held window could no longer take through its
  -- muster and march does not become ready (the card is not re-sighted).
  w.step(320)
  w.step(1100)
  w.step(8200)
  equal(a.state,'gathering','an assault became ready with no time left for its muster and march')
  -- M3: no clutch at a member whose units the assault cannot count.
  w=world{credits=180,maturity=100,free=10,evolution=.9,nests={'biter-spawner','biter-spawner'}}
  local allowed=intel.report_allowed
  intel.report_allowed=function(s,n,...) if n==w.nests[2] then return false end return allowed(s,n,...) end
  w.step(200)
  w.step(260)
  intel.report_allowed=allowed
  assert(not storage.fed_brood.assault_jobs[w.nests[2].unit_number],'an assault bred at a member it cannot count')
  -- The base's recurrence entry is pruned once it has passed.
  a=w.assault()
  a.state,a.ready='ready',260
  w.s.missions=w.s.missions or {}
  local trip={id=901,spec={kind='lead'},base=a.base,group={valid=true,members={}},deaths=0}
  assault.launched(w.s,{kind='lead',nest=w.nests[1],contact_id=a.card},901,10)
  a.trip=trip
  w.step(320)
  equal(storage.fed_assaults.log[#storage.fed_assaults.log].outcome,'repelled','outcome of a party that ended without a handover')
  assert(storage.fed_assaults.next_after[a.base],'no recurrence entry')
  w.step(320+1800)
  assert(not storage.fed_assaults.next_after[a.base],'a passed recurrence entry was kept')
end
print('PASS assaults hatch nothing in defense, only at countable members, need muster time and prune recurrence')

-- The planner wiring (review M8): the draft updates and offers the ready
-- assault as "Assault with N" within the host contract; chosen, it launches
-- through missions.launch, the assault follows it, and the party marches
-- with the vanilla distraction.
do
  local planner=require('campaign.operation_planner')
  local session=require('inference.map_session')
  local missions=require('field.missions')
  local w=world{credits=20,free=4}
  for _,tick in ipairs{240,300,1080,3900} do
    game.tick=tick
    w.state.income_tick=tick
    brood.update(tick,w.rules,w.nests[1])
    planner.model_operation(w.offer(tick),tick,w.opts)
    storage.fed_link.pending={}
  end
  local a=assert(w.assault(),'the planner started no assault')
  equal(a.state,'ready','the planner did not make the assault ready')
  planner.model_operation(w.offer(3960),3960,w.opts)
  local spec
  for _,v in ipairs(w.s.proposed or {}) do if v.kind=='lead' and v.contact_id==a.card then spec=v end end
  assert(spec and spec.assault and spec.label:find('Assault with 6',1,true),'the ready assault was not offered as an assault')
  dofile('qa/lua/host_contract.lua')(w.s.proposed,'assault draft')
  local pending=storage.fed_link.pending['operation:front']
  session.receive{source_port=10,player_index=1,tick=3906,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=spec.id}}
  local id=planner.model_operation(w.offer(3975),3975,w.opts)
  assert(id and w.s.missions[id],'the chosen assault did not launch')
  equal(a.state,'launched','the assault did not follow its launched lead')
  -- Six march at once, without a muster.
  local op=w.s.missions[id]
  assert(not op.large_lead,'an assault of six mustered')
  equal(op.group.command.distraction,defines.distraction.by_enemy,'the launched assault walk distraction')
end
print('PASS the planner offers a ready assault within the host contract and launches it with the vanilla distraction')

-- R81(c), the 2.1 megabase assault of 19 that stood at its nest until its
-- deadline: its group gathered 9 tiles from where it formed, so fewer than a
-- third counted at the muster point and it was recalled; at home, spread
-- around the nest, it never met the three-quarter quorum. Presence counts
-- around the group, and a finished walk home with the centre at the home
-- point brings it home.
do
  local missions=require('field.missions')
  require('inference.map_session').record=function() end
  local w=world{credits=180,maturity=100,free=12}
  storage.fed_assaults={bases={},next_after={[bases.of(w.s,w.nests[1]).id]=math.huge},log={},cancelled={}}
  w.book.defenses={}
  local function launch(tick)
    local v=assert(w.lead(tick,5002),'no lead')
    local offer=w.offer(tick)
    v.capacity=fronts.lead_capacity(w.s,v,tick,offer,{})
    v.limit=v.capacity
    assert(v.capacity>6,'the scene needs a muster lead')
    local id=assert(missions.launch(w.s,v,offer,tick),'the muster lead did not launch')
    return w.s.missions[id],id
  end
  local op=launch(200)
  local m=op.battle.muster.point
  op.battle.muster.release_after=0
  local centre=point(m.x+9,m.y)
  op.group.position=centre
  for _,u in ipairs(op.group.members) do u.position=point(centre.x,centre.y) end
  local departed=counted('leads_departed')
  missions.update(w.s,200+1200,w.rules)
  assert(not op.battle.muster and op.field_notes.stage=='out','a group gathered 9 tiles from its formation point was recalled')
  equal(counted('leads_departed'),departed+1,'departed')
  -- Home, spread around the nest: the finished walk brings it home.
  local id=op.id
  op.deadline=20000
  op.field_notes.stage='home'
  op.destination=require('field.arrival').home_point(op.nest,op.scout)
  op.command_point=point(op.destination.x,op.destination.y)
  defines.group_state=defines.group_state or {moving=1,finished=4}
  op.group.command,op.group.state,op.walk_completed=nil,defines.group_state.finished,true
  op.group.position=point(op.destination.x,op.destination.y)
  for _,u in ipairs(op.group.members) do u.position=point(op.destination.x+12,op.destination.y) end
  op.scout.position=point(op.destination.x,op.destination.y)
  missions.update(w.s,1600,w.rules)
  assert(not w.s.missions[id],'a large lead spread around its nest after a finished walk home stood until its deadline')
end
print('PASS a muster counts around its group, and a finished walk home brings a spread large lead home')

-- R85: the steady state. The scout stock is at its minimum (two scouts at
-- the nursery), an assault fills the nursery, a scout dies: a scout clutch
-- still starts and the clutch price is still held back.
do
  local w=world{credits=180,maturity=100,free=10}
  w.state.recon_credits=2
  assert(brood.ensure_scouts(100,w.rules,w.nests[1]),'the scene could not start its scout clutch')
  w.state.recon_credits=0
  brood.update(700,w.rules,w.nests[1])
  local scouts={}
  for _,record in pairs(storage.fed_brood.stock) do
    if require('campaign.brood_units').is_scout(record.unit.name) then scouts[#scouts+1]=record.unit end
  end
  equal(#scouts,2,'scouts at the minimum')
  w.step(720)
  w.step(780)
  local job=assert(storage.fed_brood.assault_jobs[w.nests[1].unit_number],'no assault clutch at the nursery')
  equal(job.remaining,12,'the assault clutch at a nursery holding two scouts')
  w.step(780+12*360)
  scouts[1].valid=false
  brood.update(780+12*360+60,w.rules,w.nests[1])
  assert(brood.scout_reserve(w.rules,w.nests[1])>0,'the clutch price was not held back after a scout died')
  w.state.recon_credits=2
  assert(brood.ensure_scouts(780+12*360+60,w.rules,w.nests[1]),'a full nursery stopped the scout clutch after a scout died')
end
print('PASS an assault keeps the scout clutch room at any scout stock')

-- R84: with no re-sighting the card holds 9,600 ticks, long before the
-- 36,000 of the longest gathering. An assault that can reach only six goes
-- at the last update its card still holds for the muster and the march, as
-- the lead times them: a muster of 1,200 ticks and the march deadline of
-- 150 tiles at the group pace of 0.1, ceil(1,500 x 1.4) + 600 = 2,700. The
-- card seen at 100 holds to 9,700, so the last tick is 5,800 and the last
-- update 5,760. Income arriving within a clutch's 360 ticks of it (5,640)
-- starts no clutch that could not hatch in time, and income after it
-- (6,720) changes nothing: the assault goes with the six present (R84').
for _,income in ipairs{false,5640,6720} do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  w.step(300)
  w.step(1080)
  for tick=1140,5700,60 do
    if tick==income then w.state.credits=w.state.credits+2 end
    w.step(tick)
  end
  equal(a.state,'gathering','an assault below its floor went before its card ran short')
  equal(brood.assault_eggs(a.base),0,'a clutch that cannot hatch by the last update')
  -- The held window: start, the longest gathering, the muster, the march
  -- deadline and the model's 1,800 ticks (N1).
  local card
  for _,c in ipairs(w.book.cards) do if c.id==a.card then card=c end end
  equal(card.assault_until,240+36000+1200+2700+1800,'the window the assault holds')
  for tick=5760,7200,60 do
    if tick==income then w.state.credits=w.state.credits+2 end
    w.step(tick)
  end
  equal(a.state,'ready','an assault below its floor was not sent before its card expired')
  equal(a.ready,5760,'the last update the card holds')
  equal(a.count,6,'the reachable assault')
  equal(fronts.lead_capacity(w.s,assert(w.lead(5760,5002)),5760,w.offer(5760),{}),6,'the lead the ready assault offers')
end
print('PASS an assault that cannot reach its floor goes before its card expires, whatever income arrives late')

-- The march an assault times is its lead's planned route: through the gap
-- or approach its card is tied to (125 + 125 tiles here), at the deadline
-- estimate ceil(2,500 x 1.4) + 600 = 4,100. The north card was seen through
-- the scouted gap at (100, 75).
do
  local w=world{credits=8,free=4,maturity=100}
  w.book.weak_points={{id='100,75',position=point(100,75),span=30,seen=100}}
  for _,c in ipairs(w.book.cards) do
    if c.id==5002 then c.weak_point={id='100,75',position=point(100,75),seen=100} end
  end
  w.step(240)
  local a=w.assault()
  equal(a.via and a.via.x,100,'the assault marches through the gap')
  w.step(300)
  local card
  for _,c in ipairs(w.book.cards) do if c.id==a.card then card=c end end
  equal(card.assault_until,240+36000+1200+4100+1800,'the window of an assault through a gap')
end
print('PASS an assault times the march through its gap')

-- R90: an assault aims at its sector, not at one entity. Its target (the
-- north card 5002) is destroyed while it gathers: it turns to the freshest
-- card the base holds in the same 32-tile sector (5004, seen at 900, over
-- 5003 seen at 100) and keeps its units, eggs, clock and accounting. With
-- the sector empty it turns to the base's weakest approach into seen fire
-- (east, 5001); with no card left at all it is cancelled for its target.
do
  local w=world{credits=20,free=4}
  w.step(200)
  local a=w.assault()
  equal(a.card,5002,'the first target')
  w.step(260)
  local eggs,started=brood.assault_eggs(a.base),a.started
  assert(eggs>0,'the scene needs eggs due')
  local north=a.sector
  table.insert(w.book.cards,w.card(5003,6,152,2))
  table.insert(w.book.cards,w.card(5004,20,140,2))
  w.book.cards[#w.book.cards].seen=900
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  w.step(1080)
  assert(storage.fed_assaults.bases[a.base]==a,'the assault ended with its target')
  equal(a.card,5004,'the freshest card of the sector')
  equal(a.sector,north,'the sector')
  equal(a.started,started,'the gathering clock')
  equal(a.state,'gathering','the state')
  equal(a.retargets,1,'retargets')
  equal(storage.fed_brood.born+brood.assault_eggs(a.base),eggs,'the eggs and hatchlings of the clutch')
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id~=5001 then table.remove(w.book.cards,i) end end
  w.step(1140)
  assert(storage.fed_assaults.bases[a.base]==a,'the assault ended with its sector')
  equal(a.card,5001,'the weakest approach')
  equal(a.exposure,3,'its seen fire')
  equal(a.retargets,2,'retargets')
  w.book.cards={}
  w.step(1200)
  assert(not storage.fed_assaults.bases[a.base],'an assault without any card went on')
  equal(storage.fed_assaults.cancelled.target,1,'cancelled for its target')
  local log=storage.fed_assaults.log
  equal(log[#log].retargets,2,'the logged retargets')
end
print('PASS an assault turns to the freshest card of its sector, then to the weakest approach, and ends with neither')

-- R93 (a): on the last update its card holds (5,760, as in the R84 scene)
-- an assault that cannot go yet re-aims at a fresher card of its sector
-- (5003, seen at 4,900; not 5006, whose lead window has closed) and keeps
-- gathering, with its clock and eggs. That
-- card's window holds to 14,500 - 1,200 - 2,700 = 10,600, so it goes with
-- the six present on that card's last update, 10,560.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  for tick=300,4860,60 do w.step(tick) end
  local fresh=w.card(5003,6,152,2)
  fresh.seen,fresh.delivered=4900,4900
  table.insert(w.book.cards,fresh)
  -- A card of the sector whose lead window closed at 4,600 yields no lead.
  local closed=w.card(5006,12,148,2)
  closed.seen,closed.delivered=1000,1000
  table.insert(w.book.cards,closed)
  for tick=4920,5760,60 do w.step(tick) end
  equal(a.state,'gathering','an assault went on its old card while a fresher card of its sector held')
  equal(a.card,5003,'the fresher card of the sector')
  equal(a.reaims,1,'re-aims')
  equal(assault.status().active[1].reaims,1,'the reported re-aims')
  equal(a.started,240,'the gathering clock')
  for tick=5820,10500,60 do w.step(tick) end
  equal(a.state,'gathering','an assault went before its new card ran short')
  w.step(10560)
  equal(a.state,'ready','the re-aimed assault did not go on its new last update')
  equal(a.count,6,'the units present')
end
print('PASS on its last update an assault re-aims at a fresher card of its sector and keeps gathering')

-- R93 (c): with no fresher card, an assault goes on its last update with the
-- units present, even before the minimum gathering time. Its target 5002 is
-- destroyed at 1,080 and it turns (R90) to the only other card of the
-- sector, 5003, seen at -2,000: its window holds to 7,600 - 3,900 = 3,700, so
-- the last update is 3,660, after 3,420 ticks of gathering.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  local old=w.card(5003,6,152,2)
  old.seen,old.delivered=-2000,-2000
  table.insert(w.book.cards,old)
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  for tick=300,3600,60 do w.step(tick) end
  equal(a.card,5003,'the sector card')
  equal(a.state,'gathering','an assault went before its last update')
  w.step(3660)
  equal(a.state,'ready','an assault without a fresher card did not go on its last update')
  equal(a.ready-a.started,3420,'gathered before the minimum gathering time')
  equal(a.count,6,'the units present')
end
print('PASS without a fresher card an assault goes on its last update with the units present, before the minimum gathering')

-- R93 (b): an assault starts only on a card that still holds the minimum
-- gathering time, the muster and the march (3,600 + 1,200 + 2,700 at 200,
-- so seen at -1,900 or later). The north card 5002 seen at -2,000 is too old;
-- the fresher 5003 of the same sector, seen at 100, is taken. With no
-- qualifying card no assault starts.
do
  local w=world{credits=20,free=4}
  for _,c in ipairs(w.book.cards) do if c.id==5002 then c.seen=-2000 end end
  table.insert(w.book.cards,w.card(5003,6,152,2))
  w.step(200)
  local a=assert(w.assault(),'no assault on the qualifying card')
  equal(a.card,5003,'the qualifying card of the weakest sector')
  w=world{credits=20,free=4}
  for _,c in ipairs(w.book.cards) do c.seen=-2000 end
  w.step(200)
  assert(not w.assault(),'an assault started on cards too old for its gathering, muster and march')
  -- A base whose weakest approach is unguarded (west, no seen turret, no
  -- guns at the goal) sends it as an ordinary lead and starts no assault.
  w=world{credits=20,free=4}
  local open=w.card(5005,-150,0,1)
  open.guns=0
  table.insert(w.book.cards,open)
  w.step(200)
  assert(not w.assault(),'an assault started while the weakest approach is unguarded')
end
print('PASS an assault starts only on a card that still holds its gathering, muster and march, the freshest of the sector')

-- R93: before its first unit an assault times the march at the pace of what
-- it hatches (small biters, 0.2: 2,700 ticks for 150 tiles), so its last
-- update does not jump earlier when the hatchlings arrive (megabase 2.0.77:
-- two assaults started with no free unit expired once their units hatched).
do
  local w=world{credits=20,free=-2} -- no unit at the nest, not even its two kept home
  w.step(240)
  local a=assert(w.assault(),'no assault without free units')
  w.step(300)
  equal(a.count,0,'free units')
  local card
  for _,c in ipairs(w.book.cards) do if c.id==a.card then card=c end end
  equal(card.assault_until,240+36000+1200+2700+1800,'the window before the first hatchling')
end
print('PASS an assault times its march by what it hatches before its first unit')

-- R82, R91: a muster counts members within the map's group radius for its
-- size (1.5 * sqrt(size), at least 7 as before R82 and min_group_radius 5,
-- at most max_group_radius 30), and lasts as long as its farthest recruit
-- needs at the group pace.
do
  local battle=require('field.battle')
  local w=world{credits=20,free=0}
  local function party(cost,at)
    local g=w.f.map.create_unit_group{position=point(0,0),force=w.f.enemy}
    local recruits={}
    for i=1,cost do
      local u=w.f.guard(w.nests[1],'small-biter')
      u.position=point(i==1 and at or 0,0)
      g.add_member(u)
      recruits[u.unit_number]=true
    end
    return {cost=cost,group=g,recruits=recruits}
  end
  equal((battle.at_muster(party(4,8),point(0,0))),3,'a member 8 tiles out of a group of 4 (radius 7)')
  equal((battle.at_muster(party(9,6.5),point(0,0))),9,'a member 6.5 tiles out of a group of 9 (radius 7)')
  equal((battle.at_muster(party(100,15),point(0,0))),100,'a member 15 tiles out of a group of 100 (radius 15)')
  equal((battle.at_muster(party(100,16),point(0,0))),99,'a member 16 tiles out of a group of 100 (radius 15)')
  equal((battle.at_muster(party(400,25),point(0,0))),400,'a member 25 tiles out of a group of 400 (radius 30)')
  local far=party(4,200)
  far.group.position=point(0,0)
  battle.begin_muster(far,1000)
  equal(far.battle.muster.deadline,1000+math.ceil(200/require('field.deadlines').pace(far.group.members)),
    'a muster shorter than its farthest recruit walk')
end
print('PASS a muster counts within the map group radius for its size and waits for its farthest recruit')

-- R82, the stuck musters: a clutch searched from the nest's centre hatched on
-- one tile, and units stacked on one tile never moved. Each hatchling now
-- starts from its own point, so no two of a clutch share a tile.
do
  local w=world{credits=20,free=4}
  w.step(240)
  w.step(300)
  w.step(1080)
  local seen,count={},0
  for _,record in pairs(storage.fed_brood.stock) do
    local p=record.unit.position
    local k=p.x..','..p.y
    assert(not seen[k],'two hatchlings of a clutch share the tile '..k)
    seen[k]=true
    count=count+1
  end
  assert(count>=2,'the scene needs a clutch of two or more')
end
print('PASS no two hatchlings of a clutch share a tile')

-- R88: hatchlings are placed as the nest's own spawner places its units:
-- within its prototype's spawning radius of the nest's edge, its spawning
-- spacing apart. A modded spawner with its own area (radius 6, spacing 2,
-- nest radius 3) is read from its prototype; the collision search keeps that
-- area. Clutches of 14 starting where earlier clutches left the spot count
-- cover the nest's whole cycle: 64 distinct spots on rings of 28, 21 and 15
-- at 9, 7 and 5 tiles.
do
  local points={}
  for _,first in ipairs{0,14,28,42,50} do
    local w=world{credits=180,maturity=100,free=10,evolution=.9}
    local nest=w.nests[1]
    nest.prototype.spawning_radius,nest.prototype.spawning_spacing,nest.prototype.radius=6,2,3
    local searches=0
    w.f.map.find_non_colliding_position=function(_,p,radius,precision)
      equal(radius,6,'the collision search radius')
      equal(precision,2,'the collision search step')
      local d=math.sqrt((p.x-nest.position.x)^2+(p.y-nest.position.y)^2)
      assert(d>3 and d<=9+1e-9,'a hatch spot outside the spawning area: '..d)
      points[p.x..','..p.y]=p
      searches=searches+1
      return {x=p.x,y=p.y}
    end
    storage.fed_brood=nil
    w.step(200)
    storage.fed_brood.spots=first
    w.step(260)
    w.step(1000)
    w.step(3000)
    equal(searches,14,'clutch size')
  end
  local list={}
  for _,p in pairs(points) do list[#list+1]=p end
  equal(#list,64,'distinct hatch spots in one cycle')
  for i,a in ipairs(list) do
    for k=i+1,#list do
      local b=list[k]
      local gap=math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
      assert(gap>=2-1e-9,'two hatch spots closer than the spawning spacing: '..gap)
    end
  end
end
print('PASS hatchlings start within the nest prototype spawning area, its spawning spacing apart')

-- R88: an entity without a spawning area (no spawner prototype) is never
-- searched for ground; its clutch waits as on blocked ground and nothing errs.
do
  local w=world{credits=40,free=4}
  local nest=w.nests[1]
  nest.prototype.spawning_radius,nest.prototype.spawning_spacing=nil,nil
  local searched=0
  w.f.map.find_non_colliding_position=function(_,p) searched=searched+1 return {x=p.x,y=p.y} end
  storage.fed_brood=nil
  w.step(240)
  w.step(300)
  w.step(1080)
  equal(searched,0,'ground searches at a nest without a spawning area')
  equal(storage.fed_brood.born,0,'units hatched at a nest without a spawning area')
end
print('PASS a nest without a spawning area hatches nothing and does not fail')

-- R88: a modded spawner area below one tile of spacing (spacing 0, radius
-- 0.5) is raised to one tile, so its hatchlings still start a tile apart.
do
  local w=world{credits=40,free=4}
  local nest=w.nests[1]
  nest.prototype.spawning_radius,nest.prototype.spawning_spacing=0.5,0
  local searches={}
  w.f.map.find_non_colliding_position=function(_,p,radius,precision)
    searches[#searches+1]={p=p,radius=radius,precision=precision}
    return {x=p.x,y=p.y}
  end
  storage.fed_brood=nil
  w.step(240)
  w.step(300)
  w.step(1080)
  assert(#searches>=2,'the scene needs a clutch of two or more')
  for i,a in ipairs(searches) do
    equal(a.radius,1,'the raised search radius')
    equal(a.precision,1,'the raised search step')
    for j=i+1,#searches do
      local b=searches[j]
      assert(math.sqrt((a.p.x-b.p.x)^2+(a.p.y-b.p.y)^2)>=1-1e-9,'two hatch spots closer than one tile')
    end
  end
end
print('PASS a spawning spacing below one tile is raised to one tile')

-- R88 (N2): a found position counts only within the spawning area and on
-- dry ground joined to the nest's edge. A channel of water runs 4 to 5 tiles
-- east of the nest (radius 3.11, area to 5.11): every hatchling stands west
-- of it, within the area. Searches east of the nest find ground beyond the
-- channel; one search finds ground 24 tiles west, beyond the area. Both are
-- skipped for the next spot, and the whole clutch still hatches.
do
  local w=world{credits=40,free=4}
  local nest=w.nests[1]
  local found,across,far=0,0,0
  w.f.map.get_tile=function(x)
    local wet=x-nest.position.x>=4 and x-nest.position.x<5
    return {collides_with=function(layer) return layer=='water_tile' and wet end}
  end
  w.f.map.find_non_colliding_position=function(_,p)
    found=found+1
    if found==1 then far=far+1 return {x=nest.position.x-24,y=p.y} end
    if p.x-nest.position.x>=4 then across=across+1 end
    return {x=p.x,y=p.y}
  end
  storage.fed_brood=nil
  w.step(240)
  w.step(300)
  w.step(1080)
  local hatched=0
  for _,record in pairs(storage.fed_brood.stock) do
    local p=record.unit.position
    local d=math.sqrt((p.x-nest.position.x)^2+(p.y-nest.position.y)^2)
    assert(p.x-nest.position.x<4,'a hatchling stands across the water at x '..p.x)
    assert(d<=5.11+1e-9,'a hatchling stands outside the spawning area: '..d)
    hatched=hatched+1
  end
  assert(hatched>=2 and far==1 and across>=1,'the scene needs an island find, a find across the channel and a clutch')
  local b=storage.fed_brood
  assert(not next(b.jobs) and not next(b.scout_jobs) and not next(b.assault_jobs),'a clutch left unhatched')
end
print('PASS a hatchling never stands outside the spawning area or across water from its nest')

-- Fix round 3, I-1: a ready assault whose target is destroyed returns to
-- gathering on its new card, so the last-update rules judge it against that
-- card and its floor; it is counted ready once and goes on the new card's
-- last update with the units present (5003 at (6, 152), seen at 5,700: march
-- ceil(152.1 / 0.1 x 1.4) + 600 = 2,730, last tick 15,300 - 3,930 = 11,370,
-- last update 11,340). It never stands ready under a floor it cannot meet.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  for tick=300,5760,60 do w.step(tick) end
  equal(a.state,'ready','the scene needs a ready assault below its floor')
  equal(a.floor,6,'the lowered floor')
  local fresh=w.card(5003,6,152,2)
  fresh.seen,fresh.delivered=5700,5700
  table.insert(w.book.cards,fresh)
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  w.step(5820)
  equal(a.card,5003,'the retargeted card')
  equal(a.state,'gathering','a retargeted ready assault was not judged again')
  for tick=5880,11280,60 do w.step(tick) end
  equal(a.state,'gathering','the re-gathering assault went before its new last update')
  w.step(11340)
  equal(a.state,'ready','the re-gathering assault did not go on its new last update')
  equal(a.count,6,'the units present')
  equal(counted('assaults_ready'),1,'assaults counted ready')
  equal(fronts.lead_capacity(w.s,assert(w.lead(11340,5003)),11340,w.offer(11340),{}),6,'the lead the ready assault offers')
end
print('PASS a ready assault whose target is destroyed gathers again on its new card and goes with the units present')

-- Fix round 3, I-2 with M-4: base prototype speeds (data/base/prototypes/
-- entity/enemies.lua): a medium biter walks 0.24, a medium spitter 0.165.
-- The origin biter spawner hatches medium biters, its sibling spitter spawner
-- ten tiles away medium spitters, and no unit is free. The march is timed at
-- the spitters' group pace from the start, ceil(150 / 0.0825 x 1.4) + 600 =
-- 3,146, so the window does not move when the sibling's clutch starts. A
-- card that holds the minimum gathering, the muster and the march only at the
-- biters' pace (2,350) is no start.
local MEDIUM_BITER={unit='medium-biter',spawn_points={{evolution_factor=0,weight=1}}}
local MEDIUM_SPITTER={unit='medium-spitter',spawn_points={{evolution_factor=0,weight=1}}}
local function mixed(credits)
  local w=world{credits=credits,free=-2,maturity=100,nests={'biter-spawner','spitter-spawner'}}
  prototypes.entity['medium-biter']={speed=.24}
  prototypes.entity['medium-spitter']={speed=.165}
  w.nests[1].prototype.result_units={MEDIUM_BITER}
  w.nests[2].prototype.result_units={MEDIUM_SPITTER}
  return w
end
do
  local w=mixed(40)
  w.step(240)
  local a=assert(w.assault(),'no assault on the mixed base')
  w.step(300)
  local card
  for _,c in ipairs(w.book.cards) do if c.id==a.card then card=c end end
  local window=240+36000+1200+3146+1800
  equal(card.assault_until,window,'the window at the slowest pace before any clutch')
  assert(brood.assault_eggs(a.base)>0,'the scene needs clutches')
  local spitters=storage.fed_brood.assault_jobs[w.nests[2].unit_number]
  assert(spitters and spitters.remaining>0,'the scene needs the sibling spitter clutch')
  w.step(360)
  equal(card.assault_until,window,'the window after the sibling clutch started')
  -- Seen at -1,700: at the biters' pace each card holds the minimum
  -- gathering, the muster and the march past 200 + 3,600 (north: 7,900 -
  -- 1,200 - 2,350 = 4,350; east, from the sibling 140 tiles out: 4,466); at
  -- the spitters' pace neither does (3,554 and 3,724).
  w=mixed(40)
  for _,c in ipairs(w.book.cards) do c.seen=-1700 end
  w.step(200)
  assert(not w.assault(),'an assault started on a card that holds only at the faster pace')
end
print('PASS an assault times its card once, at the slowest unit any member may hatch, and starts only where that holds')

-- Fix round 3, M-1: the card an assault re-aims away from no longer holds a
-- lead window for it.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  for tick=300,4860,60 do w.step(tick) end
  local left
  for _,c in ipairs(w.book.cards) do if c.id==5002 then left=c end end
  assert(left.assault_until,'the scene needs the assault holding its card')
  local fresh=w.card(5003,6,152,2)
  fresh.seen,fresh.delivered=4900,4900
  table.insert(w.book.cards,fresh)
  for tick=4920,5760,60 do w.step(tick) end
  equal(a.card,5003,'the re-aimed card')
  equal(left.assault_until,nil,'the window the assault held on the card it left')
end
print('PASS the card an assault leaves no longer holds a lead window for it')

-- Fix round 3, M-2: a clutch must hatch by the last update (5,760), not the
-- last tick (5,800). At evolution 0.1 a unit takes 339 ticks; income at
-- 5,460 would buy one due at 5,799, after the assault went.
do
  local w=world{credits=8,free=4,maturity=100,evolution=.1}
  w.step(240)
  local a=w.assault()
  for tick=300,5400,60 do w.step(tick) end
  equal(brood.assault_eggs(a.base),0,'the scene needs no eggs before the income')
  w.state.credits=w.state.credits+2
  w.step(5460)
  equal(brood.assault_eggs(a.base),0,'a clutch due after the last update')
end
print('PASS no clutch starts that would hatch after the last update')

-- Fix round 3, M-3: an assault full at its floor on its last update goes,
-- even before the minimum gathering time, instead of re-aiming at a fresher
-- card of its sector. Early bank of 20: floor 6, full with six. Its target is
-- destroyed at 1,080 and it turns to 5003 (seen -2,000, last update 3,660);
-- 5004, delivered at 3,000, would hold longer.
do
  local w=world{credits=20,free=4}
  w.step(240)
  local a=w.assault()
  local old=w.card(5003,6,152,2)
  old.seen,old.delivered=-2000,-2000
  table.insert(w.book.cards,old)
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  for tick=300,2940,60 do w.step(tick) end
  local fresh=w.card(5004,20,140,2)
  fresh.seen,fresh.delivered=3000,3000
  table.insert(w.book.cards,fresh)
  for tick=3000,3600,60 do w.step(tick) end
  equal(a.card,5003,'the sector card')
  equal(a.count,6,'the full assault')
  w.step(3660)
  equal(a.state,'ready','a full assault re-aimed instead of going')
  equal(a.card,5003,'the card it goes for')
  equal(a.reaims,nil,'re-aims')
end
print('PASS a full assault goes on its last update instead of re-aiming')

-- Fix round 4, N-1: a full assault whose card's last tick has passed cannot
-- go, so on its last update it re-aims (R93) at a card of its sector that
-- still holds instead of ending 'expired'. Early bank of 20: floor 6, full
-- with six, ready at 3,840. At 7,380 its target 5002 is destroyed and it
-- turns (R90) to the freshest card of the sector, 5003 (seen at 3,000), whose
-- lead runs through the scouted gap at (100, 75): 246.5 tiles, march
-- ceil(246.5 / 0.1 x 1.4) + 600 = 4,052, last tick 12,600 - 1,200 - 4,052 =
-- 7,348, already past. 5004 (seen at 2,000, no gap, 141.4 tiles, march
-- 2,580) holds to 11,600 - 3,780 = 7,820: the assault re-aims there and,
-- full past its minimum gathering, goes on the next update.
do
  local w=world{credits=20,free=4}
  w.book.weak_points={{id='100,75',position=point(100,75),span=30,seen=3000}}
  w.step(240)
  local a=w.assault()
  for tick=300,3960,60 do w.step(tick) end
  equal(a.state,'ready','the scene needs a full assault')
  local far=w.card(5003,6,152,2)
  far.seen,far.delivered=3000,4000
  far.weak_point={id='100,75',position=point(100,75),seen=3000}
  local near=w.card(5004,20,140,2)
  near.seen,near.delivered=2000,4000
  table.insert(w.book.cards,far)
  table.insert(w.book.cards,near)
  for tick=4020,7320,60 do w.step(tick) end
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  w.step(7380)
  assert(storage.fed_assaults.bases[a.base]==a,'a full assault past its card\'s last tick ended although a card of its sector held')
  equal(a.retargets,1,'retargets')
  equal(a.reaims,1,'re-aims')
  equal(a.card,5004,'the card of its sector that holds')
  equal(a.state,'gathering','the state after the re-aim')
  w.step(7440)
  equal(a.state,'ready','the full re-aimed assault did not go on its new card')
  equal(a.card,5004,'the card it goes for')
  equal(counted('assaults_ready'),1,'assaults counted ready')
end
print('PASS a full assault past its card\'s last tick re-aims at a card of its sector that holds')

-- Fix round 4, N-2: an assault cancelled in a pass for its target or for a
-- stale card claims no unit for the rest of that pass, as one cancelled
-- later in the pass does (review M4). Two bases as in the I3 scene: the
-- second assault counts the first base's units once the first is cancelled.
local function two_bases()
  local w=world{credits=30,free=4,maturity=100}
  local other=w.f.entity('unit-spawner','biter-spawner',70,0,w.f.enemy)
  other.prototype.result_units={SMALL}
  other.prototype.spawn_cooldown={min=360,max=150}
  combat.on_spawned{spawner=other}
  local book=bases.book(w.s,other)
  book.cards={{id=6001,kind='assembling-machine',name='assembling-machine-2',position=point(70,150),origin=other.unit_number,
    seen=100,delivered=100,hops=0,trail={},health=100,max_health=100,force_index=1,purpose_rank=5,front='G1L0F0W0T0',risk=1,guns=1}}
  book.defenses={{id=9101,name='gun-turret',type='ammo-turret',position=point(74,80),reach=18,seen=100}}
  w.step(200)
  w.step(260)
  local root=storage.fed_assaults
  local first,second=root.bases[bases.of(w.s,w.nests[1]).id],root.bases[bases.of(w.s,other).id]
  assert(first and second and second.count==0,'the scene needs two gathering assaults, the first claiming its units')
  return w,first,second
end
for _,case in ipairs{'target','stale'} do
  local w,first,second=two_bases()
  if case=='target' then w.book.cards={}
  else for _,c in ipairs(w.book.cards) do c.seen=320-9600-1 end end
  w.step(320)
  assert(not storage.fed_assaults.bases[first.base],'the scene needs the first assault cancelled ('..case..')')
  equal(storage.fed_assaults.cancelled[case],1,'cancelled ('..case..')')
  assert(second.count>0,'an assault cancelled ('..case..') kept its units from the next one in the same pass')
end
print('PASS an assault cancelled for its target or a stale card claims no unit for the rest of the pass')

-- Fix round 4, N-2: a retarget counts the free units for the new card before
-- the update decides on it. A sibling nest 10 tiles from the origin holds
-- two free units; with experience on, its units count for a goal only while
-- that goal has no route problem. The target 5002 has one (two failures), so
-- the assault counts the origin's four. It is destroyed at 360 and the
-- assault turns to 5003 of the same sector, with no problem: in that same
-- update it counts the sibling's two as well.
do
  local w=world{credits=20,free=4,experience=true,nests={'biter-spawner','biter-spawner'}}
  for _=1,4 do w.f.guard(w.nests[2],'small-biter') end
  w.step(240)
  local a=w.assault()
  equal(a.card,5002,'the first target')
  w.book.routes={{target=5002,failures=2,seen=240,side='north'}}
  w.step(300)
  equal(a.count,4,'the units counted for a goal with a route problem')
  table.insert(w.book.cards,w.card(5003,6,152,2))
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  w.step(360)
  equal(a.card,5003,'the retargeted card')
  equal(a.count,6,'the units counted in the retarget\'s update')
  equal(#a.claims,6,'the units claimed in the retarget\'s update')
end
print('PASS a retarget counts its free units for the new card in the same update')

-- Fix round 4, N-3 (M-7 of the final round): an assault saved ready by
-- 46113f4, or by any build at the same version, carries no counted_ready.
-- Being ready counts as counted, so when it is retargeted after the load and
-- goes ready again (the I-1 scene), assaults_ready counts it once, with no
-- migration run.
do
  local w=world{credits=8,free=4,maturity=100}
  w.step(240)
  local a=w.assault()
  for tick=300,5760,60 do w.step(tick) end
  equal(a.state,'ready','the scene needs a ready assault')
  equal(counted('assaults_ready'),1,'assaults counted ready before the save')
  a.counted_ready=nil
  local fresh=w.card(5003,6,152,2)
  fresh.seen,fresh.delivered=5700,5700
  table.insert(w.book.cards,fresh)
  for i=#w.book.cards,1,-1 do if w.book.cards[i].id==5002 then table.remove(w.book.cards,i) end end
  for tick=5820,11340,60 do w.step(tick) end
  equal(a.retargets,1,'retargets')
  equal(a.state,'ready','the retargeted assault did not go ready again')
  equal(counted('assaults_ready'),1,'a ready assault from a 46113f4 save counted ready')
end
print('PASS an assault saved ready before counted_ready is counted ready once after a retarget')

-- Fix round 4, N-4 (a): an assault hatches only at the members its card's
-- estimate saw. With experience on, the target 5002 has a route problem, so
-- the spitter sibling may not report on it and the estimate sees only the
-- biter origin. When the problem is gone the sibling counts again, but the
-- assault does not hatch its slower spitters, which the estimate never saw.
do
  local w=world{credits=40,free=-2,maturity=100,experience=true,nests={'biter-spawner','spitter-spawner'}}
  prototypes.entity['medium-biter']={speed=.24}
  prototypes.entity['medium-spitter']={speed=.165}
  w.nests[1].prototype.result_units={MEDIUM_BITER}
  w.nests[2].prototype.result_units={MEDIUM_SPITTER}
  w.book.routes={{target=5002,failures=2,seen=200,side='north'}}
  w.step(240)
  local a=assert(w.assault(),'no assault on the mixed base')
  equal(a.card,5002,'the target')
  w.book.routes={}
  for tick=300,420,60 do w.step(tick) end
  assert(brood.assault_eggs(a.base)>0,'the scene needs clutches at the origin')
  local spitters=storage.fed_brood.assault_jobs[w.nests[2].unit_number]
  assert(not (spitters and spitters.remaining>0),'the assault hatched at a member its estimate never saw')
end
print('PASS an assault hatches only at the members its card\'s estimate saw')

-- Fix round 4, N-4 (b): when the origin nest dies, the assault takes its
-- card's approach from the sibling, ten tiles east, and the card is estimated
-- again from there: ceil(150.33 / 0.0825 x 1.4) + 600 = 3,152, not the
-- 3,146 of the dead origin's route.
do
  local w=mixed(40)
  w.step(240)
  local a=assert(w.assault(),'no assault on the mixed base')
  equal(a.march,3146,'the march from the origin')
  w.nests[1].active=false
  w.step(300)
  equal(a.nest,w.nests[2],'the new origin')
  equal(a.march,3152,'the march estimated again from the new origin')
  local card
  for _,c in ipairs(w.book.cards) do if c.id==a.card then card=c end end
  equal(card.assault_until,240+36000+a.muster+3152+1800,'the window from the new origin')
end
print('PASS an assault whose origin dies estimates its card again from its new origin')
