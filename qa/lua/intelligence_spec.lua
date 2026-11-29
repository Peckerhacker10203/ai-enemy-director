package.path = 'mod/?.lua;' .. package.path
local loaded, intel = pcall(require, 'field.intelligence')
assert(loaded and type(intel.propose)=='function', 'paid field intelligence is missing')
local enemy = {get_friend=function() return false end, get_cease_fire=function() return false end}
local player = {}
game = {forces={enemy=enemy,neutral={}}}
storage = {}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
defines = {entity_status={working=1},command={attack=1,go_to_location=2}}
local surface = {name='nauvis',index=1,peaceful_mode=false,no_enemies_mode=false}
local entities, pollution = {}, {}
local function point(x,y) return {x=x,y=y or 0} end
local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
surface.is_chunk_generated=function() return true end
surface.get_tile=function() return {collides_with=function() return false end} end
surface.get_pollution=function(p) return pollution[math.floor(p.x/32)..','..math.floor(p.y/32)] or 1 end
surface.find_entities_filtered=function(q)
  local result, types={},{}
  for _,kind in ipairs(type(q.type)=='table' and q.type or {q.type}) do types[kind]=true end
  for _,e in ipairs(entities) do
    if e.valid and types[e.type] and (not q.force or q.force==e.force)
      and distance(e.position,q.position)<=q.radius^2 then result[#result+1]=e end
  end
  return result
end
local function entity(id,kind,p)
  local e={unit_number=id,valid=true,active=true,position=p,surface=surface,force=player,
    destructible=true,prototype={vision_distance=28},health=100,type=kind,name=kind,status=1}
  entities[#entities+1]=e
  return e
end
local function nest(id,x)
  local n=entity(id,'unit-spawner',point(x))
  n.name,n.force='biter-spawner',enemy
  return n
end
local a,b,c,d=nest(10,0),nest(11,96),nest(12,192),nest(13,640)
local unit=entity(30,'unit',point(0)); unit.force=enemy
local rules={reserve=true,alternate_route=true,feint=true,difficulty='nightmare'}
local bases=require('field.bases')
local function state()
  local s={nests={{id=10,nest=a},{id=11,nest=b},{id=12,nest=c},{id=13,nest=d}},index={[10]=1,[11]=2,[12]=3,[13]=4}}
  bases.migrate(s)
  return s
end
do
  local reports=require('field.origin_reports')
  local campaign=state()
  local workshop=entity(989,'assembling-machine',point(17))
  reports.inspect(campaign,campaign.nests[1],100)
  assert(reports.take(campaign,103)==campaign.nests[1])
  assert(not reports.take(campaign,104),'one sighting occupied multiple planning slots')
  reports.inspect(campaign,campaign.nests[1],110)
  assert(not reports.take(campaign,110),'a recently offered sighting monopolized the next menu')
  reports.inspect(campaign,campaign.nests[1],500)
  workshop.valid=false
  assert(not reports.take(campaign,505),'a vanished contact still advertised its nest')
  workshop.valid=true
  reports.inspect(campaign,campaign.nests[1],900)
  assert(not reports.take(campaign,3000),'an expired sighting remained a priority')
  workshop.valid=false
end
do
  local engagements=require('field.engagements')
  local reports=require('field.origin_reports')
  local saved_surfaces,saved_random_chunk=game.surfaces,surface.get_random_chunk
  game.surfaces={nauvis=surface}
  surface.get_random_chunk=function() end
  for _,size in ipairs{4,8} do
    storage={}
    local campaign=engagements.state()
    local homes,seen={},{}
    for i=1,size do
      local x=(size*100+i)*100
      homes[i]=nest(2000+size*100+i,x)
      entity(4000+size*100+i,'assembling-machine',point(x+6))
      -- Existing nests can be registered by a native unit spawn in an old save.
      if i<size then engagements.on_spawned{spawner=homes[i]} end
    end
    for tick=15,60*size+15,15 do
      if tick==30 then engagements.on_spawned{entity=homes[size]} end
      engagements.update(tick,{model_missions=true})
      local report=reports.take(campaign,tick)
      if report then
        assert(tick%60==15,'more than one industry sample per second')
        seen[report.id]=true
      end
      if tick==75 then
        assert(report and report.nest==homes[size],'a newly built nest missed its first priority inspection')
      end
    end
    for _,home in ipairs(homes) do
      assert(seen[home.unit_number],'industry sampler skipped nest '..home.unit_number..' in a registry of '..size)
    end
  end
  storage={}
  game.surfaces,surface.get_random_chunk=saved_surfaces,saved_random_chunk
end
do
  local campaign=state()
  local fighter=entity(990,'unit',point(73)); fighter.force=enemy
  local goal=entity(991,'boiler',point(75))
  local group={unique_id=80,valid=true,is_script_driven=true,members={fighter},
    command={type=defines.command.attack,target=goal}}
  fighter.commandable={parent_group=group}
  local raid={id=80,group=group,nest=a,battle={corridor={gap=point(64)}},phase='interior_attack',
    paid_only=true,target=goal,target_id=goal.unit_number,recruits={[990]=true}}
  intel.report_opening(campaign,raid,fighter,goal,90)
  local book=bases.book(campaign,a)
  intel.deliver_opening(campaign,raid,100)
  assert(not book.opening,'a distant hit reached a planner without a messenger')
  fighter.position=point(6)
  fighter.commandable.parent_group={unique_id=81,members={fighter}}
  group.members={}
  intel.deliver_opening(campaign,raid,106)
  assert(not book.opening,'a fighter in a foreign group delivered its previous report')
  fighter.commandable.parent_group,group.members=group,{fighter}
  group.command={type=defines.command.go_to_location,destination=point(6)}
  intel.deliver_opening(campaign,raid,108)
  assert(not book.opening,'a group under a foreign command delivered its previous report')
  group.command={type=defines.command.attack,target=goal}
  raid.recruits={}
  intel.deliver_opening(campaign,raid,110)
  assert(not book.opening,'an unpaid fighter delivered a paid raid lesson')
  raid.recruits[990]=true
  fighter.health=0
  intel.deliver_opening(campaign,raid,115)
  assert(not book.opening,'a dead fighter delivered a report')
  fighter.health=100
  intel.deliver_opening(campaign,raid,1300)
  assert(not book.opening,'a stale message revived an old opening')
  intel.deliver_opening(campaign,raid,120)
  assert(book.opening.seen==90 and not book.opening.witness)
  goal.position=point(20); raid.battle.corridor.gap=point(12)
  intel.report_opening(campaign,raid,fighter,goal,145)
  assert(book.opening.seen==145 and book.opening.x==20 and not raid.battle.opening_hit)
  fighter.valid,goal.valid=false,false
end
do
  local campaign=state()
  local receiver=bases.book(campaign,a)
  storage={fed_compatibility={signature='p1-test',integrations={bobwarfare='2.1.0'}}}
  local bearer=entity(973,'unit',point(70));bearer.force=enemy
  local target=entity(974,'radar',point(71))
  intel.impact(campaign,a,target,90,bearer)
  assert(#receiver.cards==0,'a distant field hit reached the nest before its witness')
  target.valid=false
  bearer.position=point(2)
  intel.observe(campaign,a,110,{experience=false})
  assert(#receiver.cards==1 and receiver.cards[1].id==974 and receiver.cards[1].seen==90)
  bearer.valid=false
  storage={}
end
local function proposal(s,n,tick,kind)
  for _,v in ipairs(intel.propose(s,n,tick,rules)) do if v.kind==kind then return v end end
end
local serial=0
local function start(s,n,spec,tick)
  serial=serial+1
  -- Intelligence reads the mission's destination on the home leg only. This
  -- surface is free everywhere, so the walked home tile is the nest position.
  local op={id=serial,nest=n,spec=spec,origin=n.position,started=tick,cost=1,scout=unit,destination=n.position}
  assert(intel.eligible(s,spec,tick,rules),'fresh mission invalid')
  intel.begin(s,op,tick)
  return op
end
local s=state()
local scout=assert(proposal(s,a,1,'scout'))
assert(scout.id:match('^[%w_.:%-]+$'),'frontier ID cannot travel over the model protocol')
s.missions={[17]={spec=scout}}
assert(not intel.eligible(s,scout,2,rules),'duplicate live scout was offered to Liquid')
s.missions={}
-- A lost scout marks the waypoint it went to as overdue.
intel.record_loss(s,{spec=scout,scout={valid=false},group={valid=false},base=bases.of(s,a).id,origin=a.position},3601)
assert(proposal(s,a,3602,'scout').id~=scout.id,'the waypoint of a lost scout was offered again at once')
assert(proposal(s,a,7201,'scout').id==scout.id,'the waypoint never reopened after the loss')
s=state()
local op=start(s,a,scout,1)
unit.position=point(scout.position.x,scout.position.y)
local drill=entity(40,'mining-drill',point(unit.position.x+2,unit.position.y))
local home=intel.step(s,op,unit,100,true)
assert(home.position and distance(home.position,a.position)==0)
assert(not proposal(s,a,101,'lead'),'a scout still in the field disclosed a new lead')
assert(not intel.step(s,op,unit,102,false),'group destination was mistaken for member arrival')
local other=entity(31,'unit',a.position); other.force=enemy
assert(intel.step(s,op,other,103,true).outcome=='failure' and not proposal(s,a,104,'lead'),
  'another animal delivered the lost field notebook')
local function report(s,n,target,tick)
  local spec=assert(proposal(s,n,tick,'scout'))
  local flight=start(s,n,spec,tick)
  unit.position=spec.position
  target.position=point(unit.position.x+2,unit.position.y)
  assert(intel.step(s,flight,unit,tick+100,true).position)
  unit.position=n.position
  assert(intel.step(s,flight,unit,tick+180,true).outcome=='success')
  return spec
end
s=state()
report(s,a,drill,300)
local lead=assert(proposal(s,a,500,'lead'))
assert(lead.position.x==drill.position.x and not lead.target,'lead leaks a live entity')
local raid=start(s,a,lead,500)
unit.position=lead.position
assert(intel.step(s,raid,unit,550,true).attack==drill,'confirmed nearby target not acquired')
local old=assert(proposal(s,a,4100,'search'))
local oldId=old.id
drill.valid=false
assert(proposal(s,a,4101,'search').id==oldId and intel.eligible(s,old,4101,rules),'unobserved removal leaked')
local survey=start(s,a,old,4101)
unit.position=old.position
assert(intel.step(s,survey,unit,4150,true).position,'empty site must be reported physically')
assert(proposal(s,a,4160,'search') or not intel.eligible(s,old,4160,rules))
unit.position=a.position
assert(intel.step(s,survey,unit,4200,true).outcome=='success')
assert(not proposal(s,a,4201,'search'),'searched empty contact persisted')

s=state()
drill.valid=true
report(s,a,drill,3000)
local packet=assert(proposal(s,a,3190,'relay'))
local carrier=start(s,a,packet,3190)
assert(not proposal(s,b,3191,'lead') and not proposal(s,d,3191,'lead'))
unit.position=b.position
assert(intel.step(s,carrier,unit,3350,true).outcome=='success')
assert(proposal(s,b,3351,'lead') and not proposal(s,d,3351,'lead'))
local chain=assert(proposal(s,b,3351,'relay'))
assert(chain.position.x==c.position.x,'report echo sent back to origin')
local second=start(s,b,chain,3351)
unit.position=c.position
assert(intel.step(s,second,unit,3500,true).outcome=='success')
assert(not proposal(s,c,3501,'relay') and proposal(s,c,7101,'search'),'chain echoed the report or outlived its delivery window')
assert(not proposal(s,d,3501,'search') and not proposal(s,d,3501,'lead'))
print('PASS scout custody, real homecoming, stale positions, local reacquisition and bounded relay')

-- A second survey of the SAME isolated radar weakens that area only.
s=state()
drill.valid=false
local radar=entity(41,'radar',point(0))
report(s,a,radar,4000)
local inspect_old=assert(proposal(s,a,7800,'search'))
local revisit=start(s,a,inspect_old,7800)
unit.position=inspect_old.position
assert(intel.step(s,revisit,unit,7850,true).position)
unit.position=a.position
assert(intel.step(s,revisit,unit,7950,true).outcome=='success')
assert(not intel.raid_allowed(s,a,radar,7951),'repeated empty radar did not reduce local interest')
assert(intel.raid_allowed(s,a,radar,7951,{difficulty='nightmare',experience=false}),'learning switch did not disable decoy bias')
assert(intel.raid_allowed(s,b,radar,7951),'one nest silently instructed its neighbor')
-- Physically arrange two independent survey runs at this site with unchanged coordinates.
drill.valid=true; drill.position=point(radar.position.x+1,radar.position.y)
intel.observe(s,a,8000)
local newScout=assert(proposal(s,a,8700,'scout'))
-- Carry the scout to a survey point coincident with the real industrial site.
drill.position=point(newScout.position.x+1,newScout.position.y)
local resolved=start(s,a,newScout,8700)
unit.position=newScout.position
assert(intel.step(s,resolved,unit,8760,true).position)
unit.position=a.position
assert(intel.step(s,resolved,unit,8800,true).outcome=='success')
assert(proposal(s,a,8810,'lead').contact_id==drill.unit_number,'productive site suppressed')
drill.valid,radar.valid=false,false

-- Pollution is read only at the nest or at places the scout actually occupies.
s=state()
local homeKey='0,0'
pollution[homeKey]=1; intel.observe(s,a,50)
pollution[homeKey]=6; intel.observe(s,a,120)
local plume=assert(proposal(s,a,121,'scout'))
local position=plume.position
pollution[math.floor(position.x/32)..','..math.floor(position.y/32)]=12
local sweep=start(s,a,plume,121)
unit.position=plume.position
local extra=assert(intel.step(s,sweep,unit,241,true))
assert(extra.position and distance(extra.position,a.position)>distance(plume.position,a.position),'no physical pollution transect')
unit.position=extra.position
local kettle=entity(79,'boiler',point(unit.position.x+1,unit.position.y))
assert(intel.step(s,sweep,unit,401,true).position)
assert(not proposal(s,a,405,'lead'),'pollution movement exposed a hidden target')
unit.position=a.position
assert(intel.step(s,sweep,unit,601,true).outcome=='success' and proposal(s,a,602,'lead').contact_id==79)
kettle.valid=false

-- Known approaches are attached to observed targets. Two distinct operations count,
-- multiple callbacks for one operation and unobserved wall edits do not.
s=state()
local goal=entity(81,'mining-drill',point(75))
local obstruction=entity(82,'wall',point(58))
local function battle(id,x,y,tick,outcome)
  local op={id=id,model=true,kind='objective',nest=a,objective=goal,objective_id=goal.unit_number,
    origin=a.position,destination=point(goal.position.x,goal.position.y),started=tick-60,hits=0,deaths=0}
  unit.position=point(x,y)
  intel.sample_combat(op,unit,tick)
  intel.outcome(s,op,tick+1,outcome)
  intel.outcome(s,op,tick+2,outcome)
end
battle(100,75,13,8300,'success')
battle(101,58,0,8450,'failure')
assert(not proposal(s,a,8452,'probe'),'one loss counted repeatedly')
battle(102,58,0,8700,'failure')
local unlearned={reserve=true,alternate_route=true,difficulty='nightmare',experience=false}
for _,v in ipairs(intel.propose(s,a,8701,unlearned)) do assert(v.kind~='probe','probe offered with learning disabled') end
local alternate=assert(proposal(s,a,8702,'probe'),'known second approach not offered after independent losses')
assert(distance(alternate.position,point(75,13))<1,'unobserved route invented')
assert(not intel.raid_allowed(s,a,goal,8702),'direct raid ignored a repeatedly failed approach')
obstruction.valid=false
assert(not intel.raid_allowed(s,a,goal,8703),'unobserved wall edit disclosed')
local probe=start(s,a,alternate,8720)
unit.position=alternate.position
assert(intel.step(s,probe,unit,8860,true).position)
unit.position=a.position
assert(intel.step(s,probe,unit,9000,true).outcome=='success')
local tested=assert(proposal(s,a,9001,'lead'),'tested alternative was not consumable')
assert(distance(tested.position,alternate.position)<1,'advance forgot physically tested alternate waypoint')
-- A locally revalidated field report is also a selectable normal battle order.
do
  local orders=require("field.squad_orders")
  storage={fed_combat=s}
  surface.entity_prototype_collides=function() return false end
  local op={id=501,model=true,kind="objective",objective=goal,objective_id=goal.unit_number,
    generation=0,scout=unit,origin=a.position,nest=a,destination=goal.position,started=9000,
    route_checked=true,retry_intercept=100000}
  local function route(t)
    for _,choice in ipairs(orders.candidates(op,unit,t,rules)) do
      if choice.learned then return choice end
    end
  end
  unit.position=point(68,16)
  local choice=assert(route(9002),"Laya lacks the actually scouted side approach")
  assert(distance(choice.point,alternate.position)<1 and choice.label:find("south"))
  unit.position=point(-30,0)
  assert(not route(9003),"remote waypoint became a tactical order without a local check")
  unit.position=point(68,16)
  op.nest=b;assert(not route(9004),"different origin silently learned the route");op.nest=a
  local stranger=entity(701,"mining-drill",goal.position)
  op.objective,op.objective_id=stranger,stranger.unit_number
  assert(not route(9005),"other target inherited a tested route")
  op.objective,op.objective_id=goal,goal.unit_number
  local wall=entity(702,"wall",point(74,14))
  assert(not route(9006),"rebuilt entrance still offered")
  wall.valid=false
  surface.entity_prototype_collides=function(_,p) return p.x>71 end
  assert(not route(9007),"approach through occupied terrain still offered")
  surface.entity_prototype_collides=function() return false end
  assert(route(9008))
  local group={unique_id=501,valid=true,is_script_driven=true,force=enemy,surface=surface,
    set_command=function(cmd) op.applied=cmd end,start_moving=function() end}
  defines.command={go_to_location=2,attack=3};defines.distraction={none=0}
  op.group=group
  wall.valid=true
  assert(not orders.apply_order(op,1,{choice},choice.id,9009),"delayed choice overrode a changed passage")
  wall.valid=false
  assert(orders.apply_order(op,1,{choice},choice.id,9010) and distance(op.applied.destination,alternate.position)<1)
  op.group=nil
  unit.position=alternate.position;assert(not route(9011),"kept aiming at reached waypoint")
  unit.position=point(68,16);assert(not route(9012),"U-turn to completed waypoint")
  op.learned_reached=nil;assert(not route(11000),"expired report was reused")
  local denied=start(s,a,tested,9015)
  wall.valid=true;unit.position=a.position
  assert(not intel.step(s,denied,unit,9030,false,rules),"remote demolition or construction leaked to the field group")
  unit.position=point(70,18)
  local turn=assert(intel.step(s,denied,unit,9045,false,rules))
  assert(distance(turn.position,a.position)==0 and proposal(s,a,9046,'lead').approach,
    "locally disproven approach must be brought home")
  unit.position=a.position
  assert(intel.step(s,denied,unit,9075,true,rules).outcome=='success')
  assert(not intel.raid_allowed(s,a,goal,9080),"disproved and delivered route still releases a direct raid")
  wall.valid=false
  storage={}
end
goal.valid=false

-- A fresh look at the very same blocked approach can contradict a route lesson.
s=state()
goal=entity(83,'mining-drill',point(-65))
obstruction=entity(84,'wall',point(-46))
battle(103,-46,0,9200,'failure')
battle(104,-46,0,9350,'failure')
local unrelated=entity(85,'wall',point(25,-22))
unrelated.valid=false
intel.observe(s,a,9400)
assert(not proposal(s,a,9401,'probe'),'unrelated wall changed the diagnosis')
obstruction.valid=false
assert(not proposal(s,a,9402,'probe'),'hidden demolition changed Nest knowledge')
local look=assert(proposal(s,a,9402,'scout'))
local investigator=start(s,a,look,9402)
unit.position=look.position
assert(intel.step(s,investigator,unit,9510,true).position)
assert(not proposal(s,a,9511,'probe'),'unreturned scout prematurely overturned a route lesson')
unit.position=a.position
assert(intel.step(s,investigator,unit,9600,true).outcome=='success')
local changed=assert(proposal(s,a,9601,'probe'),'returned scout failed to reopen a changed approach')
assert(distance(changed.position,point(-46))<1)
goal.valid=false

-- A remote alarm is evidence only after a courier arrives, and a departure must
-- be visible. Losing sight of an idle vehicle gives no positive departure.
s=state()
local car=entity(90,'car',point(b.position.x+6))
car.get_driver=function() return true end
local local_target=entity(91,'radar',point(b.position.x+5))
local function alarm_report(t)
  intel.alarm(s,a,t)
  local alarm=assert(proposal(s,a,t+1,'relay'))
  local courier=start(s,a,alarm,t+1)
  unit.position=b.position
  assert(intel.step(s,courier,unit,t+180,true).outcome=='success')
end
local function leave(t)
  car.position=point(b.position.x+6); intel.observe(s,b,t)
  car.position=point(b.position.x+28); intel.observe(s,b,t+90)
end
alarm_report(10000);leave(10100)
alarm_report(11000);leave(11100)
alarm_report(12000)
car.position=point(b.position.x+4);intel.observe(s,b,12200)
assert(not intel.raid_allowed(s,b,local_target,12200,rules),'learned synchronized raid ignored a defender who stayed')
car.position=point(b.position.x+28);intel.observe(s,b,12290)
assert(intel.raid_allowed(s,b,local_target,12290,rules),'new witnessed withdrawal did not release local raid')
local quiet=state()
settings={global={["fed-experience"]={value=false}}}
for i=1,3 do
  intel.alarm(quiet,a,13000+i*400)
  assert(not proposal(quiet,a,13001+i*400,'relay'),'learning-disabled nest sent a correlation alarm')
end
settings=nil
print('PASS radar decoys, real pollution samples, distinguishing failed approaches, bounded measured two-front reactions')
