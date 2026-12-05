-- A save from 0.20.21 (save_020) loads through the configuration-changed path
-- with everything it still needs and plays on (spec 5.9.7).
local canonical=dofile('qa/lua/canonical.lua')
local save=dofile('qa/lua/save_020.lua')
local f,TICK,configure,step=save.f,save.tick,save.configure,save.step
local handlers,at,group_of,unit,nest,west=save.handlers,save.at,save.group_of,save.unit,save.nest,save.west
local east,far,stock,tanks,held,raider=save.east,save.far,save.stock,save.tanks,save.held,save.raider
local scout,prober,marchers,native,factory,card=save.scout,save.prober,save.marchers,save.native,save.factory,save.card
local carried,scout_group,scout_id,trail_trip,line,probe_group=save.carried,save.scout_group,save.scout_id,save.trail_trip,save.line,save.probe_group
local probe_id,probe_trip,lost_id,broken_id,broken_trip,lead_group=save.probe_id,save.probe_trip,save.lost_id,save.broken_id,save.broken_trip,save.lead_group
local raid_group,march_group,party,trip,witnessed=save.raid_group,save.march_group,save.party,save.trip,save.witnessed

local function gap(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function equal(got,want,what)
  if got~=want then error(string.format('%s: got %s, want %s',what,tostring(got),tostring(want)),2) end
end

save.load()
local dead_id,lost_unit=save.dead_id,save.lost_unit
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local ordered=require('field.ordered')
local s,state,brood_state=storage.fed_combat,storage.fed_director,storage.fed_brood
local home=s.bases[1]

-- Every store of 0.30 is there.
equal(canonical(storage.fed_waves),canonical{records={},groups={},cursor=0,registrations={},marked={},released={}},'the wave store')
equal(canonical(storage.fed_breaches),canonical{queue={},called={},next_id=0},'the breach queue')
assert(type(brood_state.spots)=='table' and not next(brood_state.spots),'the hatch spots are no table of cursors')
equal(brood_state.lost,0,'the lost eggs')
deaths.record(s,1,'nauvis/4,0','bullet',2,TICK)
equal(deaths.count(s,1,'nauvis/4,0',TICK),2,'the death memory')
bases.note_lure(home.book,at(130,5),TICK)
equal(#bases.lures(home.book,TICK),1,'the lure marks')
home.book.deaths,home.book.lures=nil,nil
print('PASS a 0.20 save gains the wave store, the breach queue, death memory, lure marks and the role brood')

-- The raids, the lead and the assaults are gone and nothing stays booked for
-- them; no credit moved.
assert(next(s.operations)==nil and not raid_group.valid and not march_group.valid and not lead_group.valid,'a raid or lead stayed')
equal(storage.fed_assaults,nil,'the 0.20 assaults')
equal(canonical(storage.fed_cycle.ended),canonical{migrated=3},'the ends of the assaults')
equal(next(state.booked),nil,'a booking of the retired fronts')
equal(table_size(state.recon_booked),4,'the bookings of the scouts')
equal(state.credits,9,'the main bank')
equal(state.recon_credits,1,'the recon credits')
equal(storage.fed_funnel.raids_ended,6,'the ended raids of the six launched')
assert(not (s.joint or s.corridors or s.rally or s.repair_windows or s.proposed or s.awaiting_plan),'a retired raid plan stayed')
assert(not (storage.fed_link.savings or storage.fed_link.mobilization or storage.fed_link.plan or next(storage.fed_link.pending)),
  'a retired plan or an open question stayed')
equal(storage.fed_reference_active,nil,'the 0.20 reference flag')
print('PASS the raids and assaults end migrated with no stuck credits or slots')

-- The research goes without a refund; the rules revision resets the trials and
-- what was measured with the old weapon reaches once and keeps cards and dates.
for _,key in ipairs{'research','research_tick','research_spent','unlocked','active','maneuver','project','jobs','switch_after','warning'} do
  equal(brood_state[key],nil,'the brood field '..key)
end
equal(brood_state.failed,5,'the failed eggs')
equal(storage.fed_generation,5,'the rules generation')
assert(not (storage.fed_brood_trials or storage.fed_brood_observations or storage.fed_turret_fire),'a trial of the 0.20 units stayed')
for _,base in ipairs(s.bases) do
  local b=base.book
  assert(not next(b.defenses) and not b.weak_points,'a book kept old weapon knowledge')
  assert(not (b.routes or b.approved or b.opening or b.returning_hits or b.industry),'a book kept the notes of the raids')
  assert(not (b.alarms or b.connections),'a book kept the alarms or the connections between places')
end
for _,e in ipairs(s.nests) do
  local own=e.readings
  assert(own.last_alarm==TICK-700 and not (own.cars or own.departures or own.last_departure or own.last_match),
    'a nest kept the cars it saw')
end
equal(#home.book.cards,2,'the cards')
assert(home.book.cards[1]==witnessed and witnessed.seen==TICK-3000 and witnessed.delivered==TICK-2400,'a card lost its dates')
assert(not (witnessed.front or witnessed.risk or witnessed.guns or witnessed.assault_until),
  'a card kept what the old weapons or its assault said of it')
equal(witnessed.weak_point,nil,'the gap the card lay behind')
equal(home.book.lost_routes[1].seen,TICK-2000,'a lost route')
print('PASS the research goes without a refund and the revision keeps cards and dates')

-- A trip under way is a book on foot: it keeps its cards and forgets the same
-- things.
local notes=trail_trip.field_notes
assert(s.missions[scout_id]==trail_trip and notes.cards[1]==carried,'the scout lost its card')
assert(not next(notes.defenses) and not notes.weak_points and not next(notes.trail.turrets) and not notes.trail.filed,
  'the scout kept reaches measured with the old rules')
equal(#notes.trail.legs,2,'the legs behind the scout')
equal(broken_trip.spec.kind,'search','a survey trip')
local probing=probe_trip.field_notes.trail
assert(not next(probing.turrets) and not probing.perimeter and not probing.walk,'the prober kept a line it knows no more')
print('PASS a trip under way keeps its cards and forgets the old weapon reaches')

-- The free fighters of the old brood and its queued eggs are the first clutch
-- of their base; a fighter left in the field walks home.
local function waiting(home)
  local list={}
  for _,record in pairs(stock) do
    if record.clutch and record.home==home then list[#list+1]=record.unit.name end
  end
  table.sort(list)
  return table.concat(list,' ')
end
equal(waiting(west),'fed-tank-biter-3 fed-tank-biter-3 fed-tank-biter-3','the fighters of the west nest')
equal(waiting(east),'fed-runner-biter-3','the fighters of the east nest')
equal(waiting(far),'fed-runner-biter-3 fed-runner-biter-3 medium-spitter','the fighters of the far nest')
equal(brood_state.assault_jobs[west.unit_number].assault,1,'the base whose clutch the eggs of the old brood are')
for id=1,2 do
  equal(canonical(storage.fed_cycle.bases[id]),canonical{clutch={preset='nests',bought=TICK}},'the first clutch')
end
equal(storage.fed_cycle.bases[3],nil,'a clutch of a base without a nest')
for _,u in ipairs(tanks) do equal(u.commandable.command.ticks_to_wait,2147480000+u.unit_number%8191,'the wait of a fighter at its nest') end
equal(held.commandable.command.distraction,defines.distraction.by_enemy,'the wait of a recalled fighter')
for _,u in ipairs{raider,marchers[1],marchers[2],marchers[3]} do
  equal(u.commandable.command.type,defines.command.go_to_location,'the command of a fighter left in the field')
end
assert(gap(raider.commandable.command.destination,west.position)<=20,'the fighter does not walk to its nest')
equal(native.commandable.command.type,defines.command.wander,'the command of a native raider')
print('PASS the fighters and eggs of the old brood wait for the next wave of their base')

-- The same save configured again, as a second mod change does, stays as it is.
local before=canonical(storage)
configure()
equal(canonical(storage),before,'the storage after a second configuration change')
print('PASS a second configuration change changes nothing')

-- The save plays on: the lost scout's trip ends, the party the engine took
-- apart re-forms, and dead units leave the stock.
step(TICK+60)
assert(not s.missions[lost_id] and not state.recon_booked[lost_id],'a trip outlived its scout')
equal(#home.book.lost_routes,2,'the lost routes')
local formed
for id,op in pairs(s.missions) do if op==broken_trip then formed=id end end
assert(formed and formed~=broken_id and state.recon_booked[formed]==1 and not state.recon_booked[broken_id],
  'the party the engine took apart did not go on under its booking')
assert(not broken_trip.field_notes.standoff and broken_trip.group.command.destination.y==90,
  'a party still stands off from an old reach')
assert(not stock[dead_id] and not stock[lost_unit],'a dead unit stayed in the stock')
equal(brood_state.stock_size,table_size(stock),'the stock size')
print('PASS what the engine dropped with the save leaves nothing booked')
before=canonical(storage)
configure()
equal(canonical(storage),before,'the storage after a configuration change a second into play')
print('PASS a configuration change in play takes nothing over again')

-- The prober goes on as a trail from where its step ends.
prober.position,probe_group.position,probe_group.command=at(16,-90),at(16,-90),nil
step(TICK+90)
assert(s.missions[probe_id]==probe_trip and not probing.perimeter and probe_group.command,'the prober did not go on')
print('PASS a probe of a line known by old reaches goes on as a trail')

-- The scout walks its third leg, sees the factory and delivers it with the
-- card it carried.
equal(scout_group.command.destination.x,96,'the leg under way')
while s.missions[scout_id] and game.tick<TICK+1500 do
  local c=scout_group.command
  if c then
    scout.position,scout_group.position,scout_group.command=at(c.destination.x,c.destination.y),at(c.destination.x,c.destination.y),nil
  end
  step(game.tick+15)
end
assert(not s.missions[scout_id],'the scout never came home')
local filed={}
for _,c in ipairs(home.book.cards) do filed[c.id]=c end
assert(filed[5002]==carried and carried.delivered==game.tick,'the scout did not deliver the card it carried')
assert(filed[5001] and filed[5001].seen>TICK,'the scout did not see the factory')
equal(storage.fed_funnel.by_kind.recon_returned.trail,1,'the returned trail')
assert(not state.recon_booked[scout_id],'the returned scout kept its booking')
print('PASS the scout of the save goes on and delivers')

-- The raider is home and the eggs have hatched: the clutch waits at its nests, and
-- the next adopted wave of the base takes it along.
local walk=raider.commandable.command.destination
raider.position=at(walk.x,walk.y)
step(TICK+3720)
assert(stock[raider.unit_number] and not stock[raider.unit_number].homing,'the raider is not back in the stock')
equal(brood_state.assault_jobs[west.unit_number],nil,'the old eggs')
local fighters={tanks[1],tanks[2],raider,held}
local function wave_of(u)
  local parent=u.commandable.parent_group
  return parent and storage.fed_waves.records[storage.fed_waves.groups[parent.unique_id] or parent.unique_id]
end
assert(storage.fed_cycle.bases[1].clutch.ready,'the first clutch is not ready')
for _,u in ipairs(fighters) do equal(wave_of(u),nil,'the wave of an old fighter that waits') end
local natives={}
for i=1,6 do natives[i]=unit('medium-biter',1,-i,west) end
local group=group_of(natives,1,-3)
handlers.on_unit_group_finished_gathering{group=group,tick=game.tick}
local wave=assert(storage.fed_waves.records[group.unique_id],'the native group was not adopted')
for _,u in ipairs(fighters) do equal(wave_of(u),wave,'the wave of an old fighter') end
equal(#group.members,12,'the natives, the fighters and their hatched eggs')
print('PASS the old fighters join the next wave of their base')

-- A save with the questions code decides since 0.30 still open (spec 5.9.3): the menu of
-- an attacked nest, the losses of a convoy and a native group under turret fire. Each
-- ends with the decision of code, and no model is asked again.
do
  save=dofile('qa/lua/save_020.lua')
  f,TICK,west,at=save.f,save.tick,save.west,save.at
  -- The reserve that defends nests belongs to Hard and above.
  settings.global['fed-difficulty'].value='hard'
  local attacker=f.entity('character','character',8,0,f.player)
  for i=1,6 do save.unit('medium-biter',1,2+i,west) end
  -- A lookout of the far nest, its two units below half health.
  local carriers={save.unit('medium-biter',-250,0,save.far),save.unit('medium-biter',-251,0,save.far)}
  for _,u in ipairs(carriers) do u.health=30 u.get_health_ratio=function() return .3 end end
  local convoy=save.group_of(carriers,-250,0,true)
  convoy.set_command{type=defines.command.go_to_location,destination=at(-200),radius=0,distraction=defines.distraction.none}
  local colonies,sites=require('campaign.colonies'),require('campaign.colony_sites')
  colonies.sample(save.far,TICK-60)
  local site=sites.get(save.far)
  local trip={id=convoy.unique_id,group=convoy,origin=site.id,spec={job='lookout',kind='colony',min_count=2,limit=4,destination=at(-200)},
    p=at(-200),commanded=at(-200),phase='out',started=TICK-900,deadline=TICK+6300,cost=2,sector='nauvis/-8,0',
    members={[carriers[1].unit_number]=true,[carriers[2].unit_number]=true},
    casualties='1:2',casualty_answered=false,casualty_retry=TICK+60,generation=3}
  site.mission=trip.id
  sites.state().missions[trip.id]=trip
  storage.fed_director.booked[trip.id]=2
  -- The attack on the west nest, on the menu a second ago.
  local combat=storage.fed_combat
  combat.alarm={nest=west,attacker=attacker,tick=TICK-60,episode=4,burst={started=TICK-90,hits=3,damage=40,remaining=200}}
  combat.alarms=4
  combat.proposed={{id='defend:1',kind='defend',nest=west,target=attacker,label='defend',capacity=4},{id='wait',label='wait'}}
  combat.proposed_order,combat.proposed_wait_key,combat.proposed_alarm={order='operation:4:88'},'alarm',combat.alarm.burst
  combat.awaiting_plan=nil
  combat.liquid_waits={{key='alarm',expires=TICK+300}}
  storage.fed_turret_fire.active['1:33']={owner=1,units={save.native},ids={save.native.unit_number},seen=TICK-30,asked=true,rules=4}
  for _,key in ipairs{'operation:front','tactic:convoy:'..trip.id,'tactic:turret:1:33'} do
    storage.fed_link.pending[key]={request=key,generation=4,expires=TICK+60,options={}}
  end
  save.load()
  local requests={}
  require('inference.map_session').request=function(role,group) requests[#requests+1]=role..':'..group end
  assert(not next(storage.fed_link.pending),'a question of the save stayed open')
  equal(storage.fed_turret_fire,nil,'the fires a model was asked about')
  assert(not (combat.proposed or combat.proposed_order or combat.proposed_wait_key or combat.proposed_alarm or combat.liquid_waits),
    'a menu of the save stayed')
  save.step(TICK+60)
  local defense
  for _,op in pairs(storage.fed_combat.operations) do if op.kind=='defend' and op.nest==west then defense=op end end
  assert(defense and defense.objective==attacker,'the attacked nest of the save is not defended')
  equal(trip.phase,'home','the way of the spent lookout')
  for _,key in ipairs(requests) do
    assert(key:find('^tactic:'..defense.id),'a model was asked about a question of the save again: '..key)
  end
end
print('PASS the questions of a 0.20 save that code decides now end with its decision')
