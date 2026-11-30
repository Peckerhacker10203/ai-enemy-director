-- Delivered sightings become full raids: the lead window opens at delivery,
-- a lead takes the normal raid capacity and confirms its goal on arrival.
package.path='mod/?.lua;'..package.path
local intel=require('field.intelligence')
local bases=require('field.bases')
local funnel=require('field.funnel')
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- The window: a card seen at tick 0 and delivered at 1,500 supports a lead
-- for 3,600 ticks after its delivery. Delivering the same sighting again
-- does not reopen it.
do
  local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
  local player={index=1}
  game={forces={enemy=enemy,neutral={}}}
  prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1,no_power=2},command={attack=1,go_to_location=2}}
  storage={}
  local world={}
  local surface={name='nauvis',index=1,is_chunk_generated=function() return true end,get_pollution=function() return 10 end,
    get_tile=function() return {collides_with=function() return false end} end}
  surface.find_entities_filtered=function(q)
    local kinds={}
    for _,k in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[k]=true end
    local result={}
    for _,e in ipairs(world) do
      if e.valid and kinds[e.type] and dist(e.position,q.position)<=q.radius^2 then result[#result+1]=e end
    end
    return result
  end
  local n={name='biter-spawner',type='unit-spawner',unit_number=40,surface=surface,valid=true,active=true,
    force=enemy,position=point(0),prototype={vision_distance=36}}
  local rules={difficulty='medium',alternate_route=true,experience=true}
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  local u={type='unit',name='small-biter',surface=surface,force=enemy,unit_number=60,position=point(0),
    valid=true,active=true,prototype={vision_distance=28},health=15}
  local spec
  for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=='scout' then spec=v end end
  assert(spec and spec.position.x==48,'Expected an outbound scout waypoint at x=48')
  local machine={type='assembling-machine',name='assembling-machine',surface=surface,force=player,unit_number=101,
    position=point(48,-10),valid=true,active=true,destructible=true,health=300,max_health=300,status=1,
    prototype={is_building=true}}
  world[1]=machine
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,destination=n.position}
  intel.begin(s,op,0)
  u.position=point(48)
  assert(intel.step(s,op,u,0,true).position,'The scout should turn home after its scan')
  u.position=point(0)
  assert(intel.step(s,op,u,1500,true).outcome=='success')
  local function lead(tick)
    for _,v in ipairs(intel.propose(s,n,tick,rules)) do
      if v.kind=='lead' and v.contact_id==machine.unit_number then return v end
    end
  end
  local book=bases.book(s,n)
  assert(book.cards[1].seen==0 and book.cards[1].delivered==1500,'Delivery did not record its tick')
  local offered=lead(4000)
  assert(offered and offered.fresh_until==5100 and offered.report.fresh_until==5100,
    'A card delivered at 1,500 supports a lead at 4,000 until 5,100')
  assert(not lead(5200),'The lead window ends 3,600 ticks after delivery')
  op.field_notes.stage='home'
  assert(intel.step(s,op,u,3000,true).outcome=='success')
  assert(book.cards[1].delivered==1500 and not lead(5200),'A repeated delivery of the same sighting reopened its window')
  -- A newer sighting of the same target is a new delivery.
  op.field_notes={stage='out',visits={},cards={},defenses={}}
  u.position=point(48)
  intel.step(s,op,u,3060,true)
  u.position=point(0)
  assert(intel.step(s,op,u,3100,true).outcome=='success')
  assert(book.cards[1].seen==3060 and book.cards[1].delivered==3100 and lead(5200).fresh_until==6700,
    'A newer sighting did not open its own window')
end
print('PASS a lead window opens at delivery, lasts 3,600 ticks and a repeated delivery keeps it')

-- Full raids through the planner on a front fixture.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local trips=require('field.missions')
local planner=require('campaign.operation_planner')
local budget=require('campaign.wave_budget')
local session=require('inference.map_session')
local fronts=require('campaign.front_recruits')

-- One nest with the given guards on a front fixture.
local function front(guards)
  local f=fixture()
  local opts={brain='off',difficulty='nightmare',experience=false,economy={start_credits=180,credit_cap=180,
    recruit_max=60,active_limit=180,max_fronts=3}}
  local rules=budget.rules(opts)
  rules.model_missions=true
  local state=budget.new(0,rules)
  state.maturity=100
  storage.fed_director=state
  local s=combat.state()
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=n}
  for _=1,guards do f.guard(n,'small-biter') end
  return f,s,n,rules,opts,state
end

-- An unguarded working assembler 150 tiles east, seen and delivered by a
-- scout of the nest.
local function world(guards)
  local f,s,n,rules,opts,state=front(guards)
  local target=f.entity('assembling-machine','assembling-machine-2',150,0,f.player)
  target.status=defines.entity_status.working
  local scout
  for _,v in ipairs(intel.propose(s,n,600,rules)) do if v.kind=='scout' then scout=v end end
  local id=trips.launch(s,scout,budget.offer(state,rules,600,0,false),600)
  local courier=s.missions[id]
  courier.scout.position=point(146)
  trips.update(s,660,rules)
  assert(courier.field_notes.stage=='home' and courier.field_notes.cards[1].id==target.unit_number,
    'The scout did not turn home with the assembler')
  courier.scout.position=n.position
  budget.release_missing(state,trips.update(s,720,rules))
  assert(not s.missions[id],'The scout did not deliver')
  assert(bases.book(s,n).cards[1].delivered==720)
  return f,s,n,target,rules,opts,state
end

-- Travel time counts against the delivery-based window: 150 tiles at speed
-- 0.2 take 750 ticks, which fit after a delivery at 720 long after the
-- sighting's own 1,800 ticks have passed, and no longer fit near its end.
do
  local _,s,n,target,rules,opts=world(12)
  local spec
  for _,v in ipairs(intel.propose(s,n,2700,rules)) do if v.kind=='lead' and v.contact_id==target.unit_number then spec=v end end
  assert(spec and spec.report and spec.fresh_until==720+3600,'A delivered card did not yield a lead with a report')
  local offer=budget.offer(storage.fed_director,rules,2700,0,false)
  assert(fronts.lead_capacity(s,spec,2700,offer,{})>0,'A 150-tile lead at speed 0.2 did not fit its window')
  assert(fronts.lead_capacity(s,spec,4320-839,offer,{})==0,'A lead that cannot arrive within its window was sized')
  planner.model_operation(budget.offer(storage.fed_director,rules,3540,0,false),3540,opts)
  local row=s.raid_reviews[#s.raid_reviews]
  assert(row.lead_no_capacity==1,'A drafted lead without capacity was not counted as a review reason')
end
print('PASS lead capacity checks a 150-tile march at speed 0.2 against the delivery-based window')

-- A lead takes the normal raid capacity. Five recruits launch five without
-- a muster, and confirmation on arrival still decides the lead.
local function lead_raid(moved)
  local f,s,n,target,rules,opts,state=world(8)
  local offer=assert(budget.offer(state,rules,900,0,false))
  local garrison=(offer.reserve and 3 or 2)+require('campaign.colonies').garrison(n)
  for _=1,5+garrison-8 do f.guard(n,'small-biter') end
  planner.model_operation(offer,900,opts)
  local spec
  for _,v in ipairs(s.proposed or {}) do if v.kind=='lead' then spec=v end end
  assert(spec and spec.capacity==5 and spec.limit==5,'A lead did not take the normal raid capacity of 5')
  assert(funnel.status().by_kind.leads_offered.lead>=1,'An offered lead was not counted')
  local pending=storage.fed_link.pending['operation:front']
  session.receive{source_port=10,player_index=1,tick=906,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=spec.id}}
  local gid,size=planner.model_operation(offer,915,opts)
  assert(size==5 and budget.book(state,gid,size,915,offer),'A lead with capacity 5 did not launch 5')
  local trip=s.missions[gid]
  assert(trip and not trip.large_lead and not trip.battle and trip.group.command.destination.x==target.position.x,
    'A small lead mustered instead of marching')
  local counts=funnel.status()
  assert(counts.leads_chosen>=1 and counts.leads_mustered>=1 and counts.leads_departed>=1,'Lead funnel steps not counted')
  local confirmed=counts.leads_confirmed
  -- R81: a lead fights its way in like a vanilla attack group.
  local command=trip.group.command
  assert(command.type==defines.command.attack_area and command.distraction==defines.distraction.by_enemy
    and command.radius==trips.fight_radius,'a lead marched without fighting')
  if moved=='fight' then
    -- Its walk ended short of the goal: it does not stand without a command.
    trip.group.command,trip.approaches=nil,3
    for _,u in ipairs(trip.group.members) do u.position=point(100) end
    trips.update(s,1020,rules)
    assert(s.missions[gid]==trip and trip.group.command and trip.group.command.type==defines.command.attack_area,
      'a launched lead stood without a command')
    -- Wherever the fight took it, the lead confirms its goal once it sees it.
    for _,u in ipairs(trip.group.members) do u.position=point(120) end
    trips.update(s,1050,rules)
    assert(s.operations[gid] and s.operations[gid].objective==target,'a lead that saw its goal 30 tiles away did not attack it')
    return
  end
  if moved=='stuck' then
    -- Review M5: its re-issues run out twice without the lead moving: it ends.
    local function exhaust(tick)
      local p=trip.command_point
      trip.retry={point={x=p.x,y=p.y},reissues=2,failed_at=tick-100,kind='lead'}
      trip.group.command=nil
      trips.update(s,tick,rules)
    end
    for _,u in ipairs(trip.group.members) do u.position=point(60) end
    exhaust(1000)
    assert(s.missions[gid]==trip,'a lead ended at its first exhausted re-issues')
    exhaust(1200)
    assert(not s.missions[gid],'a lead that cannot move kept cycling its walk')
    return
  end
  if moved=='carrier' then
    -- The carrier dies on the march: the next paid member carries the lead on.
    local carrier=trip.scout
    carrier.valid=false
    for i,u in ipairs(trip.group.members) do if u==carrier then table.remove(trip.group.members,i) break end end
    trips.update(s,1000,rules)
    assert(s.missions[gid]==trip and trip.scout~=carrier and trip.scout.commandable.parent_group==trip.group,
      'A small lead ended when its carrier died while four paid recruits marched on')
    moved=false
  end
  if moved then target.position=point(target.position.x+60) end
  for _,u in ipairs(trip.group.members) do u.position=point(150) end
  trips.update(s,1140,rules)
  if not moved then
    assert(s.operations[gid] and not s.missions[gid] and s.operations[gid].objective==target,
      'A present target was not confirmed and attacked on arrival')
    assert(funnel.status().leads_confirmed==confirmed+1)
    return
  end
  assert(not s.operations[gid] and trip.field_notes.stage=='home' and trip.field_notes.missing==target.unit_number,
    'A lead attacked a target it did not find at the reported position')
  assert(trip.group.command.destination.x==n.position.x and funnel.status().leads_confirmed==confirmed,
    'A lead whose target moved did not turn home')
  for _,u in ipairs(trip.group.members) do u.position=point(trip.destination.x,trip.destination.y) end
  trips.update(s,1200,rules)
  assert(not s.missions[gid],'The lead did not end at home')
  counts=funnel.status()
  assert(counts.leads_failed==1 and counts.leads_mustered==counts.leads_confirmed+counts.leads_failed,
    'A lead that ended at home was not counted as failed')
  for _,card in ipairs(bases.book(s,n).cards) do
    assert(card.id~=target.unit_number,'The notebook kept a card its lead did not confirm')
  end
end
lead_raid(false)
lead_raid(true)
lead_raid('carrier')
lead_raid('fight')
lead_raid('stuck')
print('PASS a lead takes the normal raid capacity, launches 5 without a muster, outlives its carrier and confirms its goal on arrival')

-- The 2.1 megabase: every lead marched one to four recruits through 20 or
-- more seen turrets to a goal seen under 4 to 10 guns and died at the first
-- turret's reach. A lead counts the base's current defense sightings whose
-- reach covers its straight march, and never fewer than the card's own guns
-- at the goal; walking into seen fire it musters at least seven and one
-- recruit for every such turret, or it is not offered.
do
  local function equal(v,w,label) assert(v==w,label..' expected '..tostring(w)..' got '..tostring(v)) end
  local function sighting(id,x,y,seen) return {id=id,name='gun-turret',type='ammo-turret',position=point(x,y),reach=18,seen=seen} end
  local f,s,n,target,rules,opts,state=world(8)
  local garrison=(rules.reserve and 3 or 2)+require('campaign.colonies').garrison(n)
  for _=1,5+garrison-8 do f.guard(n,'small-biter') end
  local function lead_at(tick)
    for _,v in ipairs(intel.propose(s,n,tick,rules)) do if v.kind=='lead' and v.contact_id==target.unit_number then return v end end
  end
  local spec=assert(lead_at(900),'the delivered assembler yielded no lead')
  local offer=budget.offer(state,rules,900,0,false)
  local open=fronts.lead_capacity(s,spec,900,offer,{})
  assert(open>0 and open<7,'the scene needs an open lead below a muster, got '..open)
  local book=bases.book(s,n)
  equal(intel.lead_exposure(s,spec,900),0,'exposure of an unguarded march')
  -- Off the march, out of date, or on it: only the current sighting on the march counts.
  book.defenses={sighting(9001,80,40,800),sighting(9002,80,5,900-9601),sighting(9003,80,5,800)}
  equal(intel.lead_exposure(s,spec,900),1,'exposure of a march past one current turret')
  local count,refusal=fronts.lead_capacity(s,spec,900,offer,{})
  assert(count==0 and refusal=='exposed','a lead of '..open..' was sized into seen fire')
  -- The base's next assault (R77) is not due yet, so the draft shows R76 alone.
  storage.fed_assaults={bases={},next_after={[bases.of(s,n).id]=math.huge},log={},cancelled={}}
  planner.model_operation(offer,900,opts)
  for _,v in ipairs(s.proposed or {}) do assert(v.kind~='lead','an exposed lead below a muster was offered') end
  storage.fed_assaults=nil
  equal(s.raid_reviews[#s.raid_reviews].lead_exposed,1,'exposed lead review reason')
  -- The card's own guns at the goal count when the book has fewer sightings.
  book.defenses={}
  local card
  for _,c in ipairs(book.cards) do if c.id==target.unit_number then card=c end end
  card.guns=3
  equal(intel.lead_exposure(s,spec,900),3,'exposure from the guns the card saw at its goal')
  card.guns=0
  -- Enough recruits for a muster and every turret on the way: the lead is sized.
  for _=1,8 do f.guard(n,'small-biter') end
  book.defenses={sighting(9003,80,5,800)}
  count=fronts.lead_capacity(s,spec,900,offer,{})
  assert(count>=7,'a muster-sized lead into one seen turret was refused, got '..count)
  for i=1,count do book.defenses[i]=sighting(9100+i,i*150/(count+1),2,800) end
  equal(intel.lead_exposure(s,spec,900),count,'exposure of a march past every placed turret')
  assert(fronts.lead_capacity(s,spec,900,offer,{})==count,'a lead with one recruit per seen turret was refused')
  book.defenses[count+1]=sighting(9200,140,3,800)
  assert(fronts.lead_capacity(s,spec,900,offer,{})==0,'a lead with fewer recruits than seen turrets was sized')
end
print('PASS a lead into seen fire musters at least seven and one recruit for every seen turret on its march, or is not offered')

-- Every launched party ends in exactly one counted outcome: a scout that
-- returns, a lead handed over to an operation, a second scout and the
-- operation both ended when the mode changes. Control counts a launched
-- reconnaissance party when it books it; the scene books as control does.
do
  local f,s,n,target,rules,opts,state=world(8)
  funnel.count('recon_launched',1,'scout')
  local offer=assert(budget.offer(state,rules,900,0,false))
  local garrison=(offer.reserve and 3 or 2)+require('campaign.colonies').garrison(n)
  for _=1,5+garrison-8 do f.guard(n,'small-biter') end
  planner.model_operation(offer,900,opts)
  local spec
  for _,v in ipairs(s.proposed or {}) do if v.kind=='lead' then spec=v end end
  local pending=storage.fed_link.pending['operation:front']
  session.receive{source_port=10,player_index=1,tick=906,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=spec.id}}
  local gid=assert(planner.model_operation(offer,915,opts),'The lead did not launch')
  for _,u in ipairs(s.missions[gid].group.members) do u.position=point(150) end
  trips.update(s,1140,rules)
  local op=assert(s.operations[gid],'The lead was not handed over')
  assert(combat.hit(op.group.members[1],target,10,290),'The adopted lead could not hit its goal')
  local hits=funnel.status()
  assert(hits.paid_objective_hits==1 and hits.by_kind.paid_objective_hits.lead==1,
    'A paid hit of an adopted lead did not count under its source kind')
  f.guard(n,'small-biter')
  local second
  for _,v in ipairs(intel.propose(s,n,1200,rules)) do if v.kind=='scout' then second=v end end
  assert(second and trips.launch(s,second,budget.offer(state,rules,1200,0,false),1200),'The second scout did not launch')
  funnel.count('recon_launched',1,'scout')
  trips.suspend(s,1260)
  combat.suspend()
  local c=funnel.status()
  assert(c.recon_returned==1 and c.recon_failed==1 and c.leads_confirmed==1 and c.raids_launched==1,'The scene missed a stage')
  assert(c.recon_launched==c.recon_returned+c.recon_lost+c.recon_timeout+c.recon_failed,'A reconnaissance party ended uncounted')
  assert(c.leads_mustered==c.leads_confirmed+c.leads_failed,'A lead ended uncounted')
  assert(c.raids_launched==c.raids_ended,'An operation ended uncounted')
  assert(c.by_kind.recon_failed.scout==1 and c.by_kind.raids_ended.objective==1,'An outcome lost its kind')
end
print('PASS every launched party ends in one counted outcome')

-- A chosen lead that cannot launch, here because every front is taken when
-- the reply arrives, is counted as unlaunched.
do
  local f,s,n,target,rules,opts,state=world(8)
  local offer=assert(budget.offer(state,rules,900,0,false))
  local garrison=(offer.reserve and 3 or 2)+require('campaign.colonies').garrison(n)
  for _=1,5+garrison-8 do f.guard(n,'small-biter') end
  planner.model_operation(offer,900,opts)
  local spec
  for _,v in ipairs(s.proposed or {}) do if v.kind=='lead' then spec=v end end
  local pending=storage.fed_link.pending['operation:front']
  session.receive{source_port=10,player_index=1,tick=906,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=spec.id}}
  offer.front_gate='fronts_full'
  assert(not planner.model_operation(offer,915,opts),'A lead launched without a free front')
  local c=funnel.status()
  assert(c.leads_chosen==1 and c.leads_unlaunched==1 and c.by_kind.leads_unlaunched.lead==1,
    'A chosen lead that did not launch was not counted')
end
print('PASS a chosen lead that does not launch is counted as unlaunched')

-- A draft memo keeps each nest's proposals, spare checks and base links for
-- one draft. The drafted menu is the same with and without it; the memo only
-- saves the repeated work.
do
  local function drafted(memoized)
    local f,s,n,target,rules,opts,state=world(12)
    local neighbor=f.entity('unit-spawner','biter-spawner',110,0,f.enemy)
    combat.on_spawned{spawner=neighbor}
    for _=1,6 do f.guard(neighbor,'small-biter') end
    local make,links=intel.draft_memo,bases.links
    local built=0
    if not memoized then intel.draft_memo=function() end end
    bases.links=function(...) built=built+1 return links(...) end
    state.recon_credits=2
    planner.model_operation(assert(budget.offer(state,rules,900,0,false)),900,opts)
    intel.draft_memo,bases.links=make,links
    local menu={}
    for i,v in ipairs(s.proposed or {}) do menu[i]=v.id..'|'..v.label..'|'..tostring(v.capacity) end
    return table.concat(menu,'\n'),built
  end
  local plain,plain_links=drafted(false)
  -- The drafted lead, relay and their labels keep the released host's contract.
  dofile('qa/lua/host_contract.lua')(storage.fed_combat.proposed,'base-knowledge draft')
  local kept,kept_links=drafted(true)
  assert(plain:find('lead:',1,true) and plain:find('relay:',1,true),'the scene drafts no lead or relay:\n'..plain)
  assert(kept==plain,'the memo changed the drafted menu:\n'..kept..'\nvs\n'..plain)
  assert(kept_links<plain_links,'the memo did not save repeated base links')
end
print('PASS a draft memo changes no drafted option')

-- A field hit gets the same window from its filing at the base. A hit that
-- names its target beyond the nest's sight gets a dated report, and with
-- capacity 20 it becomes a muster lead of 20.
do
  local f,s,n,rules,opts,state=front(0)
  local offer=assert(budget.offer(state,rules,900,0,false))
  local garrison=(offer.reserve and 3 or 2)+require('campaign.colonies').garrison(n)
  for _=1,20+garrison do f.guard(n,'small-biter') end
  local radar=f.entity('radar','radar',150,0,f.player)
  intel.impact(s,n,radar,600)
  local card=bases.book(s,n).cards[1]
  assert(card.impact and card.seen==600 and card.delivered==600,'A field hit was not delivered when filed')
  local function lead(tick)
    for _,v in ipairs(intel.propose(s,n,tick,rules)) do
      if v.kind=='lead' and v.contact_id==radar.unit_number then return v end
    end
  end
  assert(lead(4200) and lead(4200).fresh_until==4200 and not lead(4201),'A field hit lost the common 3,600-tick window')
  local reported=lead(900)
  assert(reported.report and reported.report.name=='radar' and reported.report.type=='radar',
    'A hit that names its target beyond sight got no dated report')
  planner.model_operation(offer,900,opts)
  local spec
  for _,v in ipairs(s.proposed or {}) do if v.kind=='lead' then spec=v end end
  assert(spec and spec.report and spec.capacity==20 and spec.label:find('Muster 20',1,true),
    'A reported hit with capacity 20 did not become a muster lead of 20')
  local pending=storage.fed_link.pending['operation:front']
  session.receive{source_port=10,player_index=1,tick=906,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=spec.id}}
  local gid,size=planner.model_operation(offer,915,opts)
  assert(size==20 and s.missions[gid].large_lead and s.missions[gid].battle.muster,'The reported hit did not muster 20')
  -- Arrival still confirms it: the radar stands where it was hit.
  local trip=s.missions[gid]
  for _,u in ipairs(trip.group.members) do u.position=trip.battle.muster.point end
  trips.update(s,1020,rules)
  for _,u in ipairs(trip.group.members) do u.position=point(138) end
  trips.update(s,1140,rules)
  assert(s.operations[gid] and s.operations[gid].objective==radar,'The muster lead did not confirm its hit on arrival')
end
-- A hit within the nest's own sight stays on the nest's objective raid path.
do
  local f,s,n,rules=front(12)
  local near=f.entity('radar','radar',20,0,f.player)
  intel.impact(s,n,near,600)
  for _,v in ipairs(intel.propose(s,n,900,rules)) do
    assert(not (v.contact_id==near.unit_number and v.report),'A hit within the nest sight got a remote report')
  end
end
print('PASS field hits share the 3,600-tick window; a named hit beyond sight musters a full lead of 20')
