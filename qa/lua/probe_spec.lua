-- A probe after a lost wave (spec 5.2.7): one scout looks where a wave was
-- lost, from outside every known reach, and brings back what stands there.
-- Offered for the sector of the freshest loss that has a known card and that no
-- scout has looked at since; the look or the loss of the probe ends the offer,
-- a later loss opens it again. A Mother Brain plan that links the probe holds
-- main-bank credits while it is out (5.9.2).
package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local directives=require('campaign.directives')
local missions=require('field.missions')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')
local colonies=require('campaign.colonies')
local brood=require('campaign.brood')
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end

local function equal(v,w,label) assert(v==w,(label or '')..': expected '..tostring(w)..' got '..tostring(v)) end
local function point(x,y) return {x=x,y=y or 0} end
local EAST,NORTH=contacts.sector(point(200)),contacts.sector(point(0,-200))

-- One base with idle units at its nest and cards in the east and the north.
local function scene(difficulty)
  local f=fixture()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  settings={global={['fed-experience']={value=false}}}
  storage.fed_compatibility=require('compat.rules').describe({base='2.1.25'},{})
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
  for _=1,14 do f.guard(nest,'small-biter') end
  local options={brain='on',difficulty=difficulty or 'hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  local rules=budget.rules(options)
  rules.model_missions=true
  local account=budget.new(0,rules)
  account.maturity=100
  storage.fed_director=account
  local s=combat.state()
  local book,base=bases.book(s,nest)
  local w={f=f,s=s,nest=nest,book=book,base=base,account=account,options=options}
  local function card(id,p,seen)
    return {id=id,name='assembling-machine-1',kind='assembling-machine',position=p,seen=seen or 0,delivered=seen or 0,
      purpose_rank=1,front='G0L0F0W0',guns=1,risk=0,hops=0,trail={}}
  end
  w.card=card
  book.cards={card(60,point(200)),card(61,point(0,-200))}
  -- The base files a wave that was lost in the sector.
  function w.lost(sector,tick,slots) deaths.record(s,base.id,sector,nil,slots or 12,tick) end
  function w.offer(tick)
    account.recon_credits,account.income_tick=2,tick
    local open=assert(budget.offer(account,rules,tick,0,false,0))
    return open
  end
  function w.probes(tick,open)
    local list={}
    for _,v in ipairs(intel.propose(s,nest,tick,open or w.offer(tick))) do
      if v.kind=='probe' then list[#list+1]=v end
    end
    assert(#list<2,'more than one probe on offer')
    return list[1]
  end
  -- Launches the mission and books it, as the runtime does.
  function w.launch(v,tick)
    budget.release_missing(account,{},s.missions or {})
    local open=w.offer(tick)
    open.garrison=3
    local id,count=missions.launch(s,v,open,tick)
    assert(id and budget.book_recon(account,id,1,open,count-1),'the trip did not leave')
    return s.missions[id]
  end
  -- The party arrives where it was sent.
  function w.walk(op,tick)
    local p=op.group.command.destination
    for _,u in ipairs(op.group.members) do u.position=point(p.x,p.y) end
    op.group.command=nil
    game.tick=tick
    missions.update(s,tick,w.offer(tick))
  end
  return w
end

-- The offer.
do
  local w=scene()
  assert(not w.probes(100),'a probe without a loss')
  w.lost(EAST,200)
  local v=assert(w.probes(260),'no probe after a lost wave')
  equal(v.id,'probe:'..w.nest.unit_number..':'..EAST..':200','id')
  assert(v.contact_id==60 and v.seen==0 and v.position.x==200 and v.position.y==0 and v.front=='G0L0F0W0','the probe does not name its card')
  -- The freshest loss first, whatever it cost; a sector without a card is none.
  w.lost(NORTH,300,1)
  equal(w.probes(360).contact_id,61,'the freshest loss')
  w.lost(contacts.sector(point(-200)),400,30)
  equal(w.probes(460).contact_id,61,'a sector the base knows no card in')
  w.book.cards={w.card(60,point(200))}
  equal(w.probes(460).contact_id,60,'the next loss once the card is gone')
  -- Of two losses in one tick the lower sector key.
  w=scene()
  w.lost(EAST,200) w.lost(NORTH,200)
  equal(w.probes(260).contact_id,NORTH<EAST and 61 or 60,'a tie')
  -- A loss that decayed below half a loss, or a card older than 36,000 ticks,
  -- calls for none, and neither does Easy, which searches nothing.
  w=scene()
  w.lost(EAST,200,1)
  assert(w.probes(18200),'a loss of one half-life')
  assert(not w.probes(18300),'a decayed loss called for a probe')
  w=scene()
  w.lost(EAST,30000)
  assert(w.probes(36000),'a card of 36,000 ticks')
  assert(not w.probes(36001),'a forgotten card called for a probe')
  w=scene('easy')
  w.lost(EAST,200)
  assert(not w.probes(260),'a probe on Easy')
  -- The card that leads the sector is looked at: the best sighting.
  w=scene()
  w.book.cards={w.card(70,point(201)),w.card(60,point(200))}
  w.book.cards[1].risk=5
  w.lost(EAST,200)
  equal(w.probes(260).contact_id,60,'the card of the sector')
end
print('PASS one probe is offered for the freshest loss with a known card')

-- The trip: it stands off outside the known reach, sees what stands there and
-- brings it home. Only then the base knows it and the offer ends; a later loss
-- opens it again.
do
  local w=scene()
  local building=w.f.entity('assembling-machine','assembling-machine-1',200,0,w.f.player)
  building.prototype={is_building=true}
  w.book.cards={w.card(building.unit_number,point(200))}
  w.book.defenses={{id=900,name='gun-turret',type='ammo-turret',position=point(205),reach=18,seen=10}}
  w.lost(EAST,200)
  local v=w.probes(260)
  local op=w.launch(v,300)
  assert(not w.probes(360),'a second probe while one is out')
  local goal=op.group.command.destination
  assert(goal.x<=205-18-8 and goal.x>150,'the probe does not stand off outside the known reach: '..goal.x)
  local turret=w.f.entity('ammo-turret','gun-turret',198,6,w.f.player)
  turret.prototype={is_building=true,attack_parameters={range=18}}
  w.walk(op,900)
  assert(op.field_notes.stage=='home' and w.probes(960)==nil and not deaths.open(w.book,{},960),'the probe did not turn home')
  equal(#w.book.defenses,1,'turrets known before the probe is back')
  w.walk(op,1500)
  assert(next(w.s.missions)==nil,'the probe is not back')
  local known={}
  for _,d in ipairs(w.book.defenses) do known[d.id]=true end
  assert(known[turret.unit_number],'the probe brought no turret home')
  assert(not w.probes(1560),'the offer outlived the look')
  w.lost(EAST,1600)
  equal(w.probes(1660).id,'probe:'..w.nest.unit_number..':'..EAST..':1600','a later loss')
  -- A loss the base learned of after the look, while the probe was on its way
  -- home, was not looked at.
  op=w.launch(w.probes(1660),1700)
  w.walk(op,2300)
  w.lost(EAST,2400)
  w.walk(op,2900)
  assert(w.probes(2960),'a loss after the look counted as looked at')
  -- One it learned of while the probe was still on its way there was.
  op=w.launch(w.probes(2960),3000)
  w.lost(EAST,3300)
  w.walk(op,3600)
  w.walk(op,4200)
  assert(not w.probes(4260),'a loss before the look counted as open')
end
print('PASS a probe stands off outside the known reach, reports what it saw, and a later loss calls for another')

-- A probe that finds the building gone takes its card from the book.
do
  local w=scene()
  w.lost(NORTH,200)
  local op=w.launch(w.probes(260),300)
  w.walk(op,900)
  w.walk(op,1500)
  equal(#w.book.cards,1,'cards after the probe found nothing')
  equal(w.book.cards[1].id,60,'the card left')
  assert(not w.probes(1560),'an offer for the place it looked at')
  w.book.cards[2]=w.card(61,point(0,-200),1600)
  assert(not w.probes(1660),'the look did not count once the place has a card again')
end
print('PASS a probe that finds the building gone ends its card and the offer')

-- A lost probe ends the offer for that loss alone.
do
  local w=scene()
  w.lost(EAST,200)
  local op=w.launch(w.probes(260),300)
  op.scout.valid=false
  missions.update(w.s,600,w.offer(600))
  assert(next(w.s.missions)==nil and not w.probes(660),'the lost probe is sent again for the same loss')
  w.lost(EAST,700)
  assert(w.probes(760),'a later loss did not open the offer again')
  -- So it is when the loss is of the tick the probe left in.
  w.lost(NORTH,800)
  op=w.launch(w.probes(800),800)
  op.scout.valid=false
  missions.update(w.s,860,w.offer(860))
  equal(w.probes(920).contact_id,60,'the loss of the tick')
  -- A probe that ends for another reason looked at nothing.
  op=w.launch(w.probes(920),940)
  missions.suspend(w.s,960)
  assert(w.probes(980),'a called off probe ended the offer')
end
print('PASS a lost probe ends the offer until a later loss')

-- Any scout that brings the card home has looked; a wave has not.
do
  local w=scene()
  w.lost(EAST,200)
  intel.file_sightings(w.s,w.nest,{w.card(60,point(200),250)},{},300)
  assert(w.probes(360),'the report of a wave ended the offer')
  local building=w.f.entity('assembling-machine','assembling-machine-1',200,0,w.f.player)
  building.prototype={is_building=true}
  w.book.cards={w.card(building.unit_number,point(200),0)}
  w.lost(EAST,9000)
  local search
  for _,v in ipairs(intel.propose(w.s,w.nest,9060,w.offer(9060))) do if v.kind=='search' then search=search or v end end
  assert(search and search.contact_id==building.unit_number)
  -- A search that is lost has not looked.
  local op=w.launch(search,9060)
  op.scout.valid=false
  missions.update(w.s,9300,w.offer(9300))
  assert(w.probes(9360),'a lost search ended the offer')
  op=w.launch(search,9400)
  w.walk(op,9600)
  assert(deaths.open(w.book,{[EAST]=true},9620),'the base knows a look before the scout is back')
  w.walk(op,10200)
  assert(not w.probes(10260),'the look of another scout did not end the offer')
end
print('PASS the look of any scout ends the offer, a wave has not looked')

-- A probe and a search never leave for the same card at the same time: neither
-- is offered, nor still valid when chosen, while the other is out. The trips to
-- other cards are, and so are those of another base to the same card.
do
  local function offered(w,kind,id,tick)
    for _,v in ipairs(intel.propose(w.s,w.nest,tick,w.offer(tick))) do
      if v.kind==kind and v.contact_id==id then return v end
    end
  end
  for _,first in ipairs{'search','probe'} do
    local second=first=='search' and 'probe' or 'search'
    local w=scene()
    w.lost(EAST,9000)
    local trip,other=offered(w,first,60,9060),offered(w,second,60,9060)
    assert(trip and other and offered(w,'search',61,9060),'the base does not offer both trips')
    local op=w.launch(trip,9060)
    assert(not offered(w,second,60,9120),'a '..second..' is offered for the card of a '..first)
    assert(not intel.eligible(w.s,other,9120,w.offer(9120)),'a chosen '..second..' is valid while a '..first..' is out')
    assert(offered(w,'search',61,9120),'the search of another card ended')
    local base=op.base
    op.base='another'
    assert(offered(w,second,60,9120),'the '..first..' of another base ended the offer')
    op.base=base
    op.scout.valid=false
    missions.update(w.s,9300,w.offer(9300))
    equal(offered(w,'search',60,9360)~=nil,true,'the search once the '..first..' is lost')
    equal(offered(w,'probe',60,9360)~=nil,first=='search','the probe once the '..first..' is lost')
  end
end
print('PASS a probe and a search never leave for the same card at the same time')

-- The planner: one colony job makes a front to plan for.
colonies.propose=function(_,n)
  return {{id='colony:'..n.unit_number..':expand:1',nest=n,kind='colony',job='expand',min_count=1}}
end
colonies.valid=function() return true end
-- What the planner tried to start, by its id. The colony jobs stay at home.
local tried={}
colonies.launch=function(v) tried[#tried+1]=v.id end
local launch=missions.launch
missions.launch=function(s,v,...)
  tried[#tried+1]=v.id
  return launch(s,v,...)
end
local plan_menu,queued
local request,take=bridge.request,bridge.take
bridge.request=function(role,_,_,_,_,_,options)
  assert(role=='plan','the '..role..' model was asked for a mission')
  plan_menu=options
  storage.fed_link.pending['plan:front']={request='plan:hold'}
  return 'plan:hold'
end
bridge.take=function(role)
  if role~='plan' or not queued then return end
  local reply=queued
  queued,storage.fed_link.pending['plan:front']=nil,nil
  return reply
end
local function find(prefix)
  for _,id in ipairs(tried) do if id:sub(1,#prefix)==prefix then return id end end
end
local function ask(w,tick)
  tried,plan_menu={},nil
  return planner.launch(w.offer(tick),tick,w.options)
end
local function counted(key) return storage.fed_funnel and storage.fed_funnel[key] or 0 end

-- From the offered probe to the released hold (5.9.2): the probe the Mother Brain is
-- asked about waits for the answer, the other missions do not.
for _,case in ipairs{'back','nothing seen','lost'} do
  local w=scene()
  local building=w.f.entity('assembling-machine','assembling-machine-1',200,0,w.f.player)
  building.prototype={is_building=true}
  w.book.cards={w.card(building.unit_number,point(200),9000)}
  w.lost(EAST,9300)
  -- It is the probe's turn for the place (the last case of this file).
  w.s.nests[1].draft_round=1
  assert(ask(w,9330)==nil and not find('probe:') and find('colony:'),'the probe left before its answer, or the colony job waited for it')
  assert(counted('recon_unlaunched')==0,'a probe that waits for its answer counts as one that could not leave')
  local link=storage.fed_link
  local plan
  for _,v in ipairs(assert(plan_menu,'no plan was asked for')) do if v.id=='test-route' then plan=v end end
  equal(assert(plan,'the plan question offers no probe').label,
    'Hold reserve while one scout looks where the last wave was lost; release it when the scout is back or lost.','plan label')
  queued='test-route'
  w.s.nests[1].draft_round=2
  local id,count,class=ask(w,9390)
  assert(id and class=='recon' and find('probe:')==tried[1] and budget.book_recon(w.account,id,1,w.offer(9390),count-1),
    'the probe did not leave first once its plan was chosen')
  assert(link.plan and link.plan.stage=='recon' and link.plan.goal==building.unit_number,'the plan did not link the probe')
  equal(link.plan.reserve_floor,34,'credits held of a bank of 40')
  assert(link.plan.enforced_until<=9390+3600,'the hold outlasts its limit')
  local order=storage.fed_campaign_orders[#storage.fed_campaign_orders]
  assert(order.plan=='plan:hold' and order.source=='mother-brain' and order.followed,'the order does not follow the plan')
  ask(w,9450)
  assert(link.plan and link.plan.reserve_floor==34,'a later draft ended the hold of a probe that is out')
  local op=w.s.missions[id]
  if case=='lost' then
    op.scout.valid=false
    missions.update(w.s,10005,w.offer(10005))
  else
    if case=='nothing seen' then
      building.valid=false
      w.f.entity('lab','lab',204,0,w.f.player).prototype={is_building=true}
    end
    w.walk(op,10005)
    assert(link.plan.reserve_floor,'the hold ended before the probe')
    w.walk(op,10605)
  end
  assert(not w.s.missions[id] and not link.plan,case..': the probe ended and its plan with the hold did not')
end
print('PASS a Mother Brain plan holds credits for an offered probe until it is back or lost')

-- Another answer, or none within the window, lets the probe go without a plan.
for _,case in ipairs{'reserve','none'} do
  local w=scene()
  w.book.cards={w.card(60,point(200),9000)}
  w.lost(EAST,9300)
  w.s.nests[1].draft_round=1
  ask(w,9330)
  assert(not find('probe:'),'the probe did not wait')
  if case=='reserve' then queued='reserve' else storage.fed_link.pending['plan:front']=nil end
  w.s.nests[1].draft_round=1
  local id,_,class=ask(w,9390)
  assert(id and class=='recon' and find('probe:'),'the probe stayed at home after its answer: '..case)
  assert((storage.fed_link.plan~=nil)==(case=='reserve') and not (storage.fed_link.plan or {}).stage,'the plan of the answer: '..case)
end
print('PASS the probe leaves without a plan when the Mother Brain chooses otherwise or stays silent')

-- An answer that chose the probe makes no plan once that probe may not leave: its card is
-- gone, or its deadline passed.
for _,case in ipairs{'gone','late'} do
  local w=scene()
  w.book.cards={w.card(60,point(200),9000)}
  w.lost(EAST,9300)
  w.s.nests[1].draft_round=1
  ask(w,9330)
  assert(not find('probe:') and storage.fed_link.plan_purchases['test-route'],'no plan was asked for with the probe')
  queued='test-route'
  local tick=case=='late' and 9330+1800 or 9390
  if case=='gone' then w.book.cards={} end
  local accept,accepted=directives.accept,false
  directives.accept=function(...) accepted=true return accept(...) end
  ask(w,tick)
  directives.accept=accept
  assert(not accepted and not storage.fed_link.plan,case..': a plan holds credits for a probe that may not leave')
end
print('PASS an answer that comes too late for its probe makes no plan')

-- A search of the same card is not the probe the plan linked: no probe is out, so the
-- hold ends at once (5.9.2).
do
  local w=scene()
  w.book.cards={w.card(60,point(200),5000)}
  local link=storage.fed_link
  directives.accept(link,'test-route',storage.fed_generation,9330,'nauvis/0,0',
    {goal=60,origin=w.nest.unit_number,deadline=11130},'plan:hold')
  assert(ask(w,9390) and find('search:'),'no search left')
  assert(link.plan==nil,'a search kept the hold of the linked probe')
  equal(storage.fed_campaign_orders[#storage.fed_campaign_orders].followed,false,'a search was taken for the linked probe')
end
print('PASS the plan holds for its probe alone, not for a search of the same card')

-- Trails take the one reconnaissance place of a draft; a probe takes turns with
-- them, and with the other trips while there is no trail.
do
  local w=scene()
  w.options.brain='off'
  w.lost(EAST,9300)
  local scent=budget.scent_origins
  local stocked=brood.take_scout
  missions.launch=function(_,v) tried[#tried+1]=v.id return 90,1 end
  for _,trails in ipairs{true,false} do
    if trails then
      budget.scent_origins=function() return {w.s.nests[1]} end
      brood.take_scout=function() return {} end
    end
    local seen={}
    for i=1,6 do
      ask(w,9330+60*i)
      seen[assert(tried[1],'no mission'):match('^[^:]+')]=true
    end
    assert(seen.probe,'the probe never gets the reconnaissance place')
    assert(seen.trail==(trails or nil),'the trail')
    assert(trails~=(seen.search or seen.scout or false),'the other trips beside a '..(trails and 'trail' or 'probe'))
    budget.scent_origins,brood.take_scout=scent,stocked
  end
end
print('PASS a probe takes turns with the trails for the place of a draft')
missions.launch,bridge.request,bridge.take=launch,request,take

-- Trips of a 0.20 save: a supply check and a route test in flight bring home
-- what they see, under the rules of every trip, and end their booking.
do
  for _,kind in ipairs{'survey','probe'} do
    for _,stage in ipairs{'out','home'} do
      local w=scene()
      local building=w.f.entity('assembling-machine','assembling-machine-1',60,0,w.f.player)
      building.prototype={is_building=true}
      w.book.cards={w.card(61,point(0,-200)),w.card(60,point(95))}
      local goal=kind=='survey' and building.unit_number or 60
      local search
      w.book.cards[2].delivered=-9000
      for _,v in ipairs(intel.propose(w.s,w.nest,100,w.offer(100))) do if v.kind=='search' and v.contact_id==60 then search=v end end
      local op=w.launch(search,100)
      local v=op.spec
      v.kind,v.contact_id,v.position=kind,goal,point(60)
      v.id,v.pursuit=kind..':1:old',kind..':old'
      op.destination=point(60)
      op.group.command.destination=point(60)
      if kind=='survey' then v.subject={id=goal,name=building.name,force_index=1,position=point(60),pole=5,struck=50}
      else v.route_side='west' end
      if stage=='home' then
        op.field_notes.stage,op.field_notes.bearer='home',op.scout.unit_number
        op.field_notes.verdict,op.field_notes.approach=kind=='survey' and 'working' or nil,kind=='probe' and {target=60,seen=90} or nil
        op.group.command.destination,op.destination=point(4),point(4)
      end
      missions.migrate(w.s)
      missions.migrate(w.s)
      assert(op.spec.kind==(kind=='survey' and 'search' or 'probe') and not op.spec.subject and not op.spec.route_side,'the old trip stayed one')
      if stage=='out' then w.walk(op,300) end
      w.walk(op,700)
      assert(next(w.s.missions)==nil,'the old '..kind..' did not come home')
      local kept={}
      for _,card in ipairs(w.book.cards) do kept[card.id]=true end
      assert(kept[60],'a route test took the card it never looked at for gone')
      equal(kept[building.unit_number]==true,stage=='out','what it saw')
      budget.release_missing(w.account,{},missions.update(w.s,760,w.offer(760)))
      equal(next(w.account.booked),nil,'a booking left')
    end
  end
end
print('PASS supply checks and route tests of an old save in flight come home as every trip')
