-- A save from 0.20.21 loads through the configuration-changed path with
-- everything it still needs and plays on (spec 5.9.7). The storage below has
-- the shape the released 0.20.21 code wrote. The engine has renamed the old
-- brood units by then (mod/migrations/0.30.0.json); only its services are
-- simulated.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
local canonical=dofile('qa/lua/canonical.lua')
local nth,handlers,configure={},{},nil
script={active_mods={base='2.1.25'},on_init=function() end,on_configuration_changed=function(h) configure=h end,
  on_event=function(e,h) for _,name in ipairs(type(e)=='table' and e or {e}) do handlers[name]=h end end,
  on_nth_tick=function(n,h) nth[n]=h end,register_on_object_destroyed=function(object) return object.unique_id end}
defines.events=setmetatable({},{__index=function(_,name) return name end})
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
remote={add_interface=function() end}
commands={add_command=function() end}
package.preload['mod-gui']=function() return {} end
settings={global={},startup={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
helpers.send_udp,helpers.recv_udp=function() end,function() end
game.connected_players={}
f.enemy.name,f.enemy.index,f.player.name='enemy',2,'player'
f.enemy.get_evolution_factor=function() return 0.6 end
f.map.peaceful_mode,f.map.no_enemies_mode=false,false
f.map.get_pollution=function(p) return math.max(0,p.x+400) end
dofile('qa/lua/roles_fixture.lua').install(prototypes)
for name,speed in pairs{['small-biter']=.2,['medium-biter']=.24,['medium-spitter']=.165,['fed-tank-biter-3']=.15,
    ['fed-runner-biter-3']=.3,['fed-scout-biter-1']=.3,['fed-scout-biter-3']=.3} do
  prototypes.entity[name]={speed=speed,collision_mask={layers={player=true}}}
end
prototypes.entity['assembling-machine-1']={}
-- role_fairness_spec runs the fairness rule on a built supply graph.
local fielded={['tank-3']=true,['runner-3']=true}
package.loaded['campaign.brood_technology']={allowed=function() return fielded end,kept=function() return fielded end}

local function at(x,y) return {x=x,y=y or 0} end
local function gap(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function equal(got,want,what)
  if got~=want then error(string.format('%s: got %s, want %s',what,tostring(got),tostring(want)),2) end
end

-- Groups as the engine keeps them: add_member moves a unit, and a destroyed
-- group leaves its members wandering.
local next_group=900
local function group_of(members,x,y,script_driven)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=script_driven or false,force=f.enemy,
    surface=f.map,position=at(x,y),state=defines.group_state.moving,members={},log={}}
  function g.set_command(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  function g.start_moving() end
  function g.add_member(u)
    local old=u.commandable.parent_group
    if old then for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end end
    u.commandable.parent_group,u.commandable.command=g,nil
    g.members[#g.members+1]=u
  end
  function g.destroy()
    for _,u in ipairs(g.members) do
      u.commandable.parent_group=nil
      u.commandable.command={type=defines.command.wander,radius=10,distraction=defines.distraction.by_enemy}
    end
    g.valid,g.members=false,{}
  end
  for _,u in ipairs(members) do g.add_member(u) end
  return g
end
f.map.create_unit_group=function(q) return group_of({},q.position.x,q.position.y,true) end
local function unit(name,x,y,home)
  local u=f.entity('unit',name,x,y,f.enemy)
  u.prototype.vision_distance,u.prototype.speed=name:find('scout',1,true) and 40 or 30,prototypes.entity[name].speed
  u.prototype.attack_parameters=name:find('spitter',1,true) and {cooldown=100,damage_modifier=24,range=14}
    or {cooldown=35,damage_modifier=1,range=1,ammo_type={action={{type='direct',action_delivery={{type='instant',
      target_effects={{type='damage',damage={amount=15,type='physical'}}}}}}}}}
  u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  u.commandable={spawner=home}
  u.commandable.set_command=function(c) u.commandable.command=c end
  u.destroy=function() u.valid=false end
  return u
end
f.map.create_entity=function(q) return unit(q.name,q.position.x,q.position.y) end
local function nest(x,y)
  local n=f.entity('unit-spawner','biter-spawner',x,y or 0,f.enemy)
  n.prototype.result_units={{unit='medium-biter',spawn_points={{evolution_factor=0,weight=1}}}}
  n.prototype.spawn_cooldown={min=360,max=150}
  return n
end

local TICK=90000
game.tick=TICK
-- Base 1: two nests; its assault gathers. Base 2: its assault is on the
-- march. Base 3: its only nest died with the save.
local west,east=nest(0),nest(10,4)
local far=nest(-300)
local gone=nest(-600)

local stock,counts,size={},{},0
local function keep(u,home,base,fields)
  local record={unit=u,origin=home.unit_number,home=home,base=base}
  for k,v in pairs(fields or {}) do record[k]=v end
  stock[u.unit_number]=record
  counts[home.unit_number],size=(counts[home.unit_number] or 0)+1,size+1
  return u
end
local function standing(u)
  u.commandable.command={type=defines.command.stop,distraction=defines.distraction.by_enemy,
    ticks_to_wait=2147480000+u.unit_number%8191}
  return u
end
-- The fighters of base 1 wait at their nests for its assault; one a siege-ii
-- recall held back. One is out with a raid, one died just before the save and
-- one another mod gave to the player. Base 3 has one left.
local tanks={keep(standing(unit('fed-tank-biter-3',2,1)),west,1),keep(standing(unit('fed-tank-biter-3',2,2)),west,1)}
local held=keep(unit('fed-runner-biter-3',12,5),east,1,{quarantined=true})
held.commandable.command={type=defines.command.stop,distraction=defines.distraction.none,ticks_to_wait=2147480000}
local raider=keep(unit('fed-tank-biter-3',150,2),west,1)
local dead=keep(unit('medium-spitter',3,3),west,1)
keep(standing(unit('fed-runner-biter-3',12,6)),east,1).force=f.player
keep(standing(unit('fed-tank-biter-3',-600,2)),gone,3)
-- This nest never joined the registry.
local wild=nest(-900)
keep(standing(unit('fed-runner-biter-3',-900,2)),wild)
-- Scouts: one outbound on a trail, one that probes a defended line, one whose
-- trip lost it, one whose party the engine took apart, one at home.
local scout=keep(unit('fed-scout-biter-1',64,0),west,1)
local guard=keep(unit('fed-runner-biter-3',1,-90),west,1)
local prober=keep(unit('fed-scout-biter-1',0,-90),west,1)
local lost=keep(unit('fed-scout-biter-1',40,-60),west,1)
local stranded=keep(unit('fed-scout-biter-1',5,60),east,1)
keep(standing(unit('fed-scout-biter-1',13,6)),east,1)
-- Base 2's marching assault: stocked fighters and one native guard.
local marchers={keep(unit('medium-spitter',-200,1),far,2),keep(unit('fed-runner-biter-3',-200,2),far,2),
  keep(unit('fed-runner-biter-3',-200,3),far,2)}
local native=unit('medium-biter',-200,4,far)

local factory=f.entity('assembling-machine','assembling-machine-1',130,5,f.player)
factory.unit_number,factory.status,factory.prototype.is_building=5001,defines.entity_status.working,true
local function card(id,x,y,seen,more)
  local c={id=id,kind='assembling-machine',name='assembling-machine-1',position=at(x,y),origin=west.unit_number,seen=seen,
    delivered=seen+600,hops=0,trail={west.unit_number},productive=true,health=300,max_health=300,force_index=1,purpose_rank=3,
    purpose='production',front='open',risk=2,guns=0,approach_guns=1}
  for k,v in pairs(more or {}) do c[k]=v end
  return c
end
local function gun(id,x,y,reach,seen,name,kind)
  return {id=id,name=name or 'gun-turret',type=kind or 'ammo-turret',position=at(x,y),reach=reach,seen=seen}
end

local function party(members,x,y,to)
  local g=group_of(members,x,y,true)
  g.command={type=defines.command.go_to_location,destination=to,radius=2,distraction=defines.distraction.none}
  return g
end
local function trip(g,carrier,home,to,spec,notes)
  spec.source,spec.nest,spec.limit='intel',home,1
  return {id=g.unique_id,group=g,scout=carrier,spec=spec,nest=home,base=1,cost=1,sector='nauvis/0,0',
    origin=at(home.position.x,home.position.y),started=TICK-900,recruits={[carrier.unit_number]=true},deaths=0,
    destination=to,command_point=at(to.x,to.y),deadline=TICK+9000,field_notes=notes}
end
local function trail_notes(legs,goal,more)
  local t={heading=0,legs=legs,turrets={},flat=0,out=#legs+1,walk={kind='leg',flat=0},mean={x=#legs+1,y=0},goal=goal,margin=8,
    sent={heading=0,position=at(32)}}
  for k,v in pairs(more or {}) do t[k]=v end
  return t
end

-- The trail scout has two legs behind it, carries one card and knows a gun
-- turret, a gap in a line and an artillery turret, whose 0.20 reach keeps the
-- scout from every leg.
local carried=card(5002,60,30,TICK-120)
carried.delivered=nil
local scout_group=party({scout},64,0,at(96))
local scout_id=scout_group.unique_id
local trail_trip=trip(scout_group,scout,west,at(96),{kind='trail',id='trail:'..west.unit_number,position=at(32)},
  {stage='out',visits={},cards={carried},pollution=10,bearer=scout.unit_number,
    defenses={gun(5101,300,0,224,TICK-100,'artillery-turret','artillery-turret'),gun(5102,80,-60,18,TICK-200)},
    weak_points={{id='70,-60',position=at(70,-60),span=30,seen=TICK-200}},
    trail=trail_notes({at(32),at(64)},at(96),{turrets={gun(5101,300,0,224),gun(5102,80,-60,18)},
      filed={['70,-60']={ground=true,far=at(0,-1)}}})})
-- The prober and a stocked runner with it have walked one step along a line of
-- two turrets.
local line={gun(5105,0,-116,18,TICK-200),gun(5106,20,-116,18,TICK-200)}
local probe_group=party({prober,guard},0,-90,at(16,-90))
local probe_id=probe_group.unique_id
local probe_trip=trip(probe_group,prober,west,at(16,-90),{kind='trail',id='trail:probe',position=at(0,-32)},
  {stage='out',visits={},cards={},defenses={line[1],line[2]},weak_points={},pollution=0,
    trail=trail_notes({at(0,-32),at(0,-64),at(-16,-90)},at(16,-90),{turrets=line,heading=270,mean=at(0,-3),
      walk={kind='step',dir=at(1)},
      perimeter={steps=2,path={at(-16,-90)},mark=2,side=1,dir=at(1),start_dir=at(1),at=at(0,-90)}})})
probe_trip.recruits[guard.unit_number]=true
local lost_group=party({},40,-60,at(60,-60))
local lost_id=lost_group.unique_id
local lost_trip=trip(lost_group,lost,west,at(60,-60),{kind='trail',id='trail:lost',position=at(32)},
  {stage='out',visits={},cards={},defenses={},pollution=0,trail=trail_notes({at(30,-40)},at(60,-60))})
lost_trip.deaths=1
local broken_group=party({stranded},5,60,at(5,90))
local broken_id=broken_group.unique_id
local broken_trip=trip(broken_group,stranded,east,at(5,90),{kind='survey',id='survey:77',position=at(5,90),
  subject={pole=77,id=78}},{stage='out',visits={},cards={},defenses={},pollution=0,standoff=at(5,66),
    caution={margin=8,turrets={gun(5107,5,298,224)}}})
broken_group.destroy()
local lead_unit=unit('medium-biter',100,50,west)
local lead_group=party({lead_unit},100,50,at(130,50))
local lead_id=lead_group.unique_id
local lead=trip(lead_group,lead_unit,west,at(130,50),{kind='lead',id='lead:5001',position=at(130,5),contact_id=5001},
  {stage='out',visits={},cards={},defenses={},pollution=0})

-- The raid that left base 1 and the launched assault of base 2.
local function raid(g,home,members,more)
  local recruits={}
  for _,u in ipairs(members) do recruits[u.unit_number]='melee' end
  local op={id=g.unique_id,group=g,scout=members[1],nest=home,origin=at(home.position.x,home.position.y),destination=factory.position,
    objective=factory,objective_id=5001,kind='objective',objective_name=factory.name,started=TICK-1200,generation=3,
    samples={},retry_intercept=0,model=true,cost=#members,sector='nauvis/4,0',damage=20,hits=2,nest_hit=false,recruits=recruits,
    deaths=0,phase='objective',choice_id='objective/5001',since=TICK-600,target=factory,target_id=5001,
    trial={sector='nauvis/4,0',front='open',melee=#members,ranged=0},battle={repairs=0,hits={}}}
  for k,v in pairs(more or {}) do op[k]=v end
  return op
end
local raid_group=party({raider},150,2,at(160,2))
local raid_id=raid_group.unique_id
local march_group=party({marchers[1],marchers[2],marchers[3],native},-200,2,at(130,5))
local march_id=march_group.unique_id

local function book(cards,more)
  local b={cards=cards,defenses={gun(5101,300,0,224,TICK-3000),gun(5103,120,-20,18,TICK-3000)},
    visits={{id='1,0',position=at(40),seen=TICK-4000}},radars={},alarms={},
    connections={{origin=far.unit_number,count=2,last=TICK-5000}},
    lost_routes={{heading=90,sector='nauvis/0,2',seen=TICK-2000}},overdue_scouts={},
    routes={{target=5001,side='west',seen=TICK-900,failures=2}},approved={target=5001,seen=TICK-400},opening={target=5001},
    returning_hits={{id=1,seen=TICK-50}},danger={position=at(100),seen=TICK-900,turret_seen=true,source_class='sniper'},
    industry={checks={{pole=5,struck=TICK-600}},effects={},sites={{pole=6,seen=TICK-700}}}}
  for k,v in pairs(more or {}) do b[k]=v end
  return b
end
local witnessed=card(5001,130,5,TICK-3000,{assault_until=TICK+30000,weak_point={id='110,0',position=at(110),seen=TICK-3000}})
local function entry(n,base)
  return {id=n.unit_number,nest=n,base=base,used=false,targets={},readings={observed=TICK-600,inner=false}}
end
local function assault(base,phase,home,more)
  local a={base=base,started=TICK-2000,state=phase,ranged=.5,melee=.5,card=5001,target_name='assembling-machine-1',
    sector='nauvis/4,0',nest=home,front='open',exposure=2,floor=8,claims={},count=5,goal=12,
    report={unit_number=5001,name='assembling-machine-1',position=at(130,5),health=300,max_health=300}}
  for k,v in pairs(more or {}) do a[k]=v end
  return a
end

storage={
  enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0},
  fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false,['fed-host-port']=61344,['fed-game-port']=34199},
  fed_generation=4,fed_sensor_unlocked=true,fed_reference_active=false,
  fed_compatibility={signature='p1-00002021',integrations={},profiles={}},
  fed_director={credits=9,income_tick=TICK-60,grace_until=600,next_wave=0,pressure_count=0,operations=14,spent=90,maturity=100,
    recon_credits=1,booked={[raid_id]=1,[march_id]=4,[lead_id]=1},
    recon_booked={[scout_id]=1,[probe_id]=1,[lost_id]=1,[broken_id]=1},scent={},scent_cursor=1,
    recent_losses=0,local_pollution=0,last_income=2,brood_spent=40},
  fed_combat={nests={entry(west,1),entry(east,1),entry(far,2),entry(gone,3)},
    index={[west.unit_number]=1,[east.unit_number]=2,[far.unit_number]=3,[gone.unit_number]=4},scan=1,offer=1,replace=2,alarms=0,
    next_base=4,
    bases={{id=1,anchor=at(0),surface=1,members={west.unit_number,east.unit_number},
        book=book({witnessed,card(5003,40,40,TICK-9000)},{weak_points={{id='110,0',position=at(110),span=26,seen=TICK-3000}}})},
      {id=2,anchor=at(-300),surface=1,members={far.unit_number},book=book{card(5001,130,5,TICK-5000,{assault_until=TICK+20000})}},
      {id=3,anchor=at(-600),surface=1,members={gone.unit_number},book=book{}}},
    base_cells={['1:0:0']={1},['1:-5:0']={2},['1:-10:0']={3}},
    operations={[raid_id]=raid(raid_group,west,{raider}),
      [march_id]=raid(march_group,far,{marchers[1],marchers[2],marchers[3],native},{assault=2})},
    missions={[scout_id]=trail_trip,[probe_id]=probe_trip,[lost_id]=lost_trip,[broken_id]=broken_trip,
      [lead_id]=lead},
    joint={id=7,legs={}},corridors={counts={found=1},requests={}},rally={fronts={}},repair_windows={},raid_reviews={},
    proposed={{kind='objective',id='objective/5001'}},awaiting_plan={candidates={{kind='lead',id='lead:5001'}}}},
  fed_assaults={bases={assault(1,'gathering',west,{breeders={west.unit_number},due=TICK+600,claims={tanks[1].unit_number}}),
      assault(2,'launched',far,{op=march_id,size=4}),assault(3,'ready',gone)},
    next_after={[4]=TICK+900},log={{base=1,outcome='cancelled'}},cancelled={no_card=1}},
  fed_brood={research=11,research_tick=TICK-60,unlocked={runner=true,armored=true,siege=true,ranged=true,stagger=true},active='armored',
    maneuver='stagger',switch_after=TICK+900,warning=TICK-9000,project={branch='siege-ii',action='research',due=TICK+600,nest=west},
    jobs={[east.unit_number]={nest=east,branch='runner',remaining=3,due=TICK+300,expires=TICK+2100}},scout_jobs={},
    assault_jobs={[west.unit_number]={nest=west,units={'medium-biter','medium-spitter','medium-spitter'},remaining=2,due=TICK+600,expires=TICK+2400,
      assault=1},
      [gone.unit_number]={nest=gone,units={'medium-biter'},remaining=1,due=TICK+600,expires=TICK+2400,assault=3}},
    stock=stock,stock_size=size,local_count=counts,born=31,spots=17,spent=44,research_spent=23,failed=2,retired=1},
  fed_brood_trials={fronts={['nauvis/4,0\nopen']={rows={{ranged=1}}}},order={'nauvis/4,0\nopen'}},
  fed_brood_observations={fronts={},order={}},fed_turret_fire={active={},claims={},counters={}},
  fed_funnel={raids_launched=6,raids_ended=4,leads_mustered=2,assaults_launched=1,recon_launched=9,
    by_kind={raids_launched={objective=6},leads_mustered={lead=2},recon_launched={trail=8,survey=1}}},
  fed_decision_counts={operation={requested=3}},fed_recent_decisions={},fed_campaign_orders={},
  fed_link={world='w1',checkpoint='c9',seq=40,outbox={},pending={['operation:rally']={request=39,expires=TICK+60}},status='connected',
    profiles={},roles={operation='ready',tactic='ready',brain='off'},session='s1',boot='b1',host_port=61344,game_port=34199,
    savings={points=9,area='nauvis/0,0'},mobilization={id=3},plan={id='save',expires=TICK+900}}
}

f.bury(gone)
local dead_id,lost_unit=f.bury(dead),f.bury(lost)
dofile('mod/control.lua')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local ordered=require('field.ordered')
configure()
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
local function waiting(base,n)
  local row=storage.fed_cycle.bases[base]
  local part=row and row.clutch and row.clutch.nests[n.unit_number]
  local list={}
  for i,name in ipairs(part and part.units or {}) do list[i]=name end
  table.sort(list)
  return table.concat(list,' ')
end
equal(waiting(1,west),'fed-tank-biter-3 fed-tank-biter-3 fed-tank-biter-3 medium-biter medium-spitter','the west clutch')
equal(waiting(1,east),'fed-runner-biter-3','the east clutch')
equal(waiting(2,far),'fed-runner-biter-3 fed-runner-biter-3 medium-spitter','the far clutch')
equal(storage.fed_cycle.bases[3],nil,'a clutch without a nest')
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
local function step(tick)
  for t=game.tick+1,tick do
    game.tick=t
    if t%15==0 then nth[15]{tick=t} end
  end
end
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

-- The raider is home and the eggs have hatched: the clutch forms, and the
-- next adopted wave of the base meets it at one staging point.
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
local clutch=assert(wave_of(tanks[1]),'the old fighters formed no wave')
assert(clutch.base==1 and clutch.clutch and clutch.funded,'the old fighters are no Director clutch of their base')
for _,u in ipairs(fighters) do equal(wave_of(u),clutch,'the wave of an old fighter') end
equal(#clutch.group.members,6,'the fighters and their hatched eggs')
local natives={}
for i=1,6 do natives[i]=unit('medium-biter',1,-i,west) end
local group=group_of(natives,1,-3)
handlers.on_unit_group_finished_gathering{group=group,tick=game.tick}
assert(storage.fed_waves.records[group.unique_id],'the native group was not adopted')
for _=1,8 do
  for _,id in ipairs(ordered.keys(storage.fed_waves.records)) do
    local wave=storage.fed_waves.records[id]
    if wave and wave.phase=='staging' then
      local to=wave.group.command.destination or wave.group.command.commands[1].destination
      wave.group.position=at(to.x,to.y)
      for _,u in ipairs(wave.group.members) do u.position=at(to.x,to.y) end
      wave.group.command=nil
      handlers.on_ai_command_completed{unit_number=id,result=defines.behavior_result.success,tick=game.tick}
    end
  end
  step(game.tick+15)
end
local host=wave_of(natives[1])
for _,u in ipairs(fighters) do equal(wave_of(u),host,'the wave of an old fighter after the meeting') end
print('PASS the old fighters join the next wave of their base')
