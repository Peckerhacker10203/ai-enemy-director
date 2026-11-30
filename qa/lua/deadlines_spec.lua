package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={moving=1,finished=4}
local combat=require('field.engagements')
local orders=require('field.squad_orders')
local retry=require('field.command_retry')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local s=combat.state()
local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
combat.on_spawned{entity=nest}
local function walker(x,y)
  local u=f.guard(nest,'small-biter')
  u.position={x=x,y=y or 0}
  local g=f.map.create_unit_group{position=u.position,force=f.enemy}
  g.add_member(u)
  return u,g
end
local notes={}
local record=bridge.record
bridge.record=function(_,_,_,note) notes[#notes+1]=note end

local real_groups=require('field.recruitment')
local courier,party_group
local courier_speed=.2
local function party()
  courier,party_group=walker(1)
  courier.prototype.speed=courier_speed
  return party_group,courier,1
end
package.loaded['field.recruitment']=setmetatable({recruit=party},{__index=real_groups})
-- A lead recruits as a raid through the front recruits.
package.loaded['campaign.front_recruits']=setmetatable({recruit=party},{__index=require('campaign.front_recruits')})
package.loaded['field.intelligence']=setmetatable({eligible=function() return true end},{__index=intel})
package.loaded['campaign.colonies']={observe=function() end,deliver=function() end,raid_allowed=function() return true end}
local missions=require('field.missions')

-- The formula: a 300-tile round trip at a pace of 0.2 takes 1,500 ticks, with
-- 40% slack and a 600-tick margin 2,700. No trip gets more than 18,000.
assert(missions.deadline(300,.2,0)==2700)
assert(missions.deadline(300,.2,1000)==3700)
assert(missions.deadline(5000,.1,100)==18100,'a very long trip is capped at 18,000 ticks')
-- The engine walks a group at half its slowest member's speed (measured), so
-- a party's pace is half that speed: a lone 0.30 scout walks 0.15 tiles/tick.
local deadlines=require('field.deadlines')
assert(deadlines.group_pace(.3)==.15,'the group pace of a 0.30 scout is not 0.15')
assert(deadlines.pace{{prototype={speed=.3}},{prototype={speed=.2}}}==.1,'a party walks at the group pace of its slowest member')

-- A mission's deadline covers its planned straight legs, out and home, at
-- the group pace of its slowest member; it replaces the fixed 3,600-tick
-- limit. A living scout that runs out of time no longer marks its frontier
-- overdue.
do
  local rules={recruit_limit=1,difficulty='medium'}
  local spec={source='intel',kind='scout',id='far',nest=nest,position={x=300,y=0},limit=1}
  local id=missions.launch(s,spec,rules,1000)
  local op=s.missions[id]
  assert(op.deadline==1000+math.ceil(600/.1*1.4)+600,'a 600-tile round trip of a 0.2 unit gets 9,000 ticks')
  courier.position={x=150,y=0}
  assert(missions.update(s,1000+3600,rules)[id],'a long trip outlives the old fixed 3,600 ticks')
  assert(missions.update(s,op.deadline-1,rules)[id])
  -- R83: out of time, the trip walks home under a deadline for that walk;
  -- only a second deadline away ends it.
  local first=op.deadline
  assert(missions.update(s,first,rules)[id] and op.overtime and op.field_notes.stage=='home' and op.deadline>first,
    'a trip out of time did not walk home')
  assert(not missions.update(s,op.deadline,rules)[id] and not s.missions[id],'the trip ends at its second deadline away')
  assert(notes[#notes]:find('mission deadline',1,true),'the deadline keeps its reason')
  local book=require('field.bases').book(s,nest)
  assert(not book.overdue_scouts,'a living scout that ran out of time marked its frontier overdue')
  assert(storage.fed_funnel.by_kind.recon_timeout.scout==1 and #book.lost_routes==1,'the timeout left no lost route')
  -- Out of time but home after all: a timeout, no loss and no lost route.
  spec={source='intel',kind='scout',id='late',nest=nest,position={x=300,y=0},limit=1}
  id=missions.launch(s,spec,rules,1500)
  op=s.missions[id]
  courier.position={x=150,y=0}
  assert(missions.update(s,op.deadline,rules)[id] and op.overtime,'the second trip did not walk home')
  courier.position={x=op.destination.x,y=op.destination.y}
  party_group.position=courier.position
  missions.update(s,op.deadline-1,rules)
  assert(not s.missions[id],'the late trip did not end at home')
  assert(storage.fed_funnel.by_kind.recon_timeout.scout==2 and not (storage.fed_funnel.by_kind.recon_lost or {}).scout
    and #book.lost_routes==1,'a late trip that came home counted as a loss or left a lost route')
  courier_speed=.3
  spec={source='intel',kind='lead',id='via',nest=nest,position={x=100,y=0},final_position={x=100,y=100},limit=1}
  id=missions.launch(s,spec,rules,2000)
  assert(s.missions[id].deadline==2000+math.ceil((200+math.sqrt(20000))/.15*1.4)+600,
    'an approach leg to the final position counts toward the planned path')
  -- R86: the leg to the approach point fights only outside seen turret
  -- reach (a gun 30 tiles from it, reach 18: radius 12); the goal gets 16.
  local book=require('field.bases').book(s,nest)
  book.defenses={{id=7001,name='gun-turret',type='ammo-turret',position={x=100,y=-30},reach=18,seen=2000}}
  missions.suspend(s,2010)
  spec.id='via2'
  id=missions.launch(s,spec,rules,2020)
  local via=s.missions[id]
  assert(via.group.command.type==defines.command.attack_area and via.group.command.radius==12,
    'the approach leg fought into seen turret reach: radius '..tostring(via.group.command.radius))
  assert(via.command_radius==12,'the party does not name its fighting area for arrival')
  book.defenses={}
  missions.suspend(s,2100)
  -- A mission saved before deadlines were planned has none. The migration
  -- gives it the old fixed limit, and the trip then ends cleanly there.
  courier_speed=.2
  spec={source='intel',kind='scout',id='saved',nest=nest,position={x=300,y=0},limit=1}
  id=missions.launch(s,spec,rules,2200)
  local saved=s.missions[id]
  saved.deadline=nil
  missions.migrate(s)
  missions.migrate(nil)
  assert(saved.deadline==2200+3600,'a saved mission keeps the old 3,600-tick limit')
  courier.position={x=150,y=0}
  assert(missions.update(s,5799,rules)[id])
  -- At its migrated deadline it walks home (R83); the deadline of that walk ends it.
  assert(missions.update(s,5800,rules)[id] and saved.overtime,'a migrated mission did not walk home at its migrated deadline')
  assert(not missions.update(s,saved.deadline,rules)[id] and not s.missions[id] and notes[#notes]:find('mission deadline',1,true),
    'a migrated mission does not end at the deadline of its walk home')
end

-- A large lead's muster keeps its own window: the march is scheduled when the
-- muster ends, from the muster point out and home.
do
  local member=f.guard(nest,'small-biter')
  member.position={x=-60,y=40}
  local g=f.map.create_unit_group{position={x=1,y=40},force=f.enemy}
  g.add_member(member)
  -- The reported radar is gone by the time the lead arrives.
  local report={id=4040,unit_number=4040,name='radar',type='radar',position={x=81,y=40},seen=0}
  local v={source='intel',kind='lead',id='muster',nest=nest,position={x=81,y=40},contact_id=report.id,report=report,
    seen=0,fresh_until=20000,limit=1}
  local op={id=g.unique_id,group=g,scout=member,spec=v,nest=nest,cost=1,origin=nest.position,started=0,
    recruits={[member.unit_number]='melee'},deaths=0,large_lead=true}
  intel.begin(s,op,0)
  require('field.battle').begin_muster(op,0)
  op.destination,op.first_leg=op.battle.muster.point,v.position
  s.missions={[op.id]=op}
  local rules={recruit_limit=1,difficulty='medium'}
  for _,tick in ipairs{60,600,1100} do
    assert(missions.update(s,tick,rules)[op.id] and op.battle.muster and not op.deadline,
      'a mustering lead waits under its muster window')
  end
  member.position={x=1,y=40}
  assert(missions.update(s,1150,rules)[op.id] and not op.battle.muster and g.command.destination.x==81)
  assert(op.deadline==1150+math.ceil((80+math.sqrt(81^2+40^2))/.1*1.4)+600,
    'the march is scheduled from the muster point when the muster ends')
  member.position={x=40,y=40}
  assert(missions.update(s,2000,rules)[op.id],'the lead still marches past a deadline that counted the muster')
  member.position={x=81,y=40}
  assert(missions.update(s,2400,rules)[op.id] and op.field_notes.stage=='home','the lead reaches its objective and turns home')
  member.position={x=op.destination.x,y=op.destination.y}
  assert(not missions.update(s,2500,rules)[op.id] and notes[#notes]:find('delivered field survey',1,true),
    'the lead completes its march home with a success')
  s.missions={}
end

local rules={reserve=false,alternate_route=false,chase_ticks=180,difficulty='medium',front_limit=1}

-- A large lead adopted after a 3,000-tick trip gets its full attack window
-- from the attack command; it no longer inherits the trip's start.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',20,0,f.player)
  local member,g=walker(1)
  local trip={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,started=0,large_lead=true,
    recruits={[member.unit_number]='melee'},cost=1,deaths=0,destination={x=1,y=0},spec={kind='lead'}}
  g.set_command{type=defines.command.go_to_location,destination=trip.destination}
  s.missions={[trip.id]=trip}
  assert(combat.adopt(s,rules,3000,trip,factory)==trip.id)
  s.missions[trip.id]=nil
  local op=s.operations[trip.id]
  assert(op.started==0 and op.attack_started==3000 and g.command.target==factory)
  combat.update(6000,rules)
  assert(s.operations[op.id],'the adopted lead is still attacking 3,000 ticks after its attack command')
  combat.update(6600,rules)
  assert(s.operations[op.id])
  combat.update(6601,rules)
  assert(not s.operations[op.id] and notes[#notes]:find('End: deadline reached.',1,true),
    'the attack window ends 3,600 ticks after the attack command')
end

-- The window opens with the turn to attacking: a re-issue of the same attack
-- and a switch between attack targets keep it; an attack after a walk opens
-- a new one.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',20,6,f.player)
  local radar=f.entity('radar','radar',22,6,f.player)
  local member,g=walker(1,6)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  local base={phase='objective',entity=factory,id='objective/'..factory.unit_number}
  local other={phase='intercept',entity=radar,id='intercept/'..radar.unit_number}
  local side={phase='detour',entity=factory,id='detour/'..factory.unit_number,point={x=5,y=5}}
  local menu={side,other,base}
  assert(orders.apply_order(op,1,menu,base.id,100) and op.attack_started==100)
  s.operations[op.id]=op
  g.command=nil
  retry.on_completed{unit_number=op.id,result=defines.behavior_result.fail,tick=110,was_distracted=false}
  assert(retry.update(op,170,orders.reissue)=='reissued' and g.command.target==factory)
  assert(op.attack_started==100,'a re-issue of the same attack keeps its window')
  assert(orders.apply_order(op,op.generation+1,menu,other.id,200) and g.command.target==radar)
  assert(op.attack_started==100,'a switch to another attack target keeps the window')
  assert(orders.apply_order(op,op.generation+1,menu,side.id,300) and g.command.destination.x==5)
  assert(op.attack_started==100,'a walk does not open an attack window')
  assert(orders.apply_order(op,op.generation+1,menu,base.id,400) and op.attack_started==400,
    'an attack after a walk opens a new window')
  s.operations[op.id]=nil
end

-- Before its first attack command an operation walks under a travel window:
-- the outbound distance at the group pace of its slowest member, with the
-- mission slack and margin.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',61,0,f.player)
  local member,g=walker(1,0)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=false,
    recruits={[member.unit_number]=true},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  local base={phase='objective',entity=factory,id='objective/'..factory.unit_number}
  local side={phase='detour',entity=factory,id='detour/'..factory.unit_number,point={x=5,y=5}}
  assert(orders.apply_order(op,1,{side,base},side.id,0) and not op.attack_started)
  s.operations[op.id]=op
  combat.update(10,rules)
  assert(op.travel_deadline==10+math.ceil(60/.1*1.4)+600,'the travel window covers the outbound distance')
  assert(op.attack_started==10 and g.command.target==factory,'the attack command then opens the attack window')
  local late=f.entity('assembling-machine','assembling-machine-2',61,8,f.player)
  local member2,g2=walker(1,8)
  local walking={id=g2.unique_id,group=g2,scout=member2,nest=nest,origin=nest.position,model=true,
    recruits={[member2.unit_number]=true},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=late,objective_id=late.unit_number,destination=late.position,
    samples={},retry_intercept=0}
  local detour={phase='detour',entity=late,id='detour/'..late.unit_number,point={x=5,y=8}}
  assert(orders.apply_order(walking,1,{detour},detour.id,0))
  walking.travel_deadline=500
  s.operations[walking.id]=walking
  combat.update(501,rules)
  assert(not s.operations[walking.id] and notes[#notes]:find('End: deadline reached.',1,true),
    'a walk past its travel window ends with the deadline reason')
  s.operations[op.id]=nil
end
-- A recall is judged by its own return window: from where the group stands to
-- its home tile at the group pace of its slowest member. A raid 250 tiles out
-- that retreats walks home past 900 ticks and past its attack window, and
-- fails its return only when that window ends.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',254,0,f.player)
  local member,g=walker(250,0)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  local base={phase='objective',entity=factory,id='objective/'..factory.unit_number}
  assert(orders.apply_order(op,1,{base},base.id,100) and op.attack_started==100)
  s.operations[op.id]=op
  local back={phase='retreat',id='retreat',point={x=0,y=0}}
  assert(orders.apply_order(op,op.generation+1,{back},back.id,3000))
  assert(op.battle.return_by==3000+math.ceil(250/.1*1.4)+600,'the return window does not cover the walk home')
  for _,tick in ipairs{3800,3901,5350,7099} do
    combat.update(tick,rules)
    assert(s.operations[op.id],'the retreat ended before its return window at tick '..tick)
  end
  combat.update(7100,rules)
  assert(not s.operations[op.id] and notes[#notes]:find('End: return failed.',1,true),
    'a recall past its return window did not end as a failed return')
end
-- An unanswered muster question, or one the host cannot take, resolves as an
-- advance would: on with a third of the paid animals present, else home.
-- Only an explicit recall brings a group home that could advance.
do
  local battle=require('field.battle')
  local request,take=bridge.request,bridge.take
  local function mustered(present,accepts,reply)
    local first,g=walker(1,60)
    for _=2,3 do
      local u=f.guard(nest,'small-biter')
      u.position={x=1,y=60}
      g.add_member(u)
    end
    local op={id=g.unique_id,group=g,scout=first,nest=nest,cost=3,origin=nest.position,started=0,recruits={},deaths=0}
    for _,u in ipairs(g.members) do op.recruits[u.unit_number]='melee' end
    battle.begin_muster(op,0)
    for i,u in ipairs(g.members) do if i>present then u.position={x=60,y=60} end end
    bridge.request=function() return accepts end
    bridge.take=function() return reply end
    return op
  end
  local op=mustered(1,true)
  assert(battle.muster_decision(op,1200,true)=='gather' and op.battle.muster.asked==1200,'the muster deadline asked nothing')
  assert(battle.muster_decision(op,1349,true)=='gather','the muster question ended before it expired')
  assert(battle.muster_decision(op,1350,true)=='advance' and not op.battle.recall,
    'an unanswered muster question with a third present recalled the group')
  op=mustered(1,false)
  assert(battle.muster_decision(op,1200,true)=='advance','a muster question the host could not take recalled the group')
  op=mustered(0,true)
  assert(battle.muster_decision(op,1200,true)=='recall' and op.battle.recall,'a muster below a third did not recall')
  op=mustered(1,true)
  battle.muster_decision(op,1200,true)
  bridge.take=function() return 'recall' end
  assert(battle.muster_decision(op,1215,true)=='recall' and op.battle.recall,'an explicit recall did not recall')
  bridge.request,bridge.take=request,take
end
-- Walks reopen the attack window, but no operation outlasts 18,000 ticks
-- from its start. A 0.11 raid already on an attack order keeps its window
-- from its start; a mustering or walking one gets none.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',20,12,f.player)
  local member,g=walker(1,12)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  local base={phase='objective',entity=factory,id='objective/'..factory.unit_number}
  assert(orders.apply_order(op,1,{base},base.id,17000) and op.attack_started==17000)
  s.operations[op.id]=op
  combat.update(17999,rules)
  assert(s.operations[op.id],'the operation ended before its total cap')
  combat.update(18000,rules)
  assert(not s.operations[op.id] and notes[#notes]:find('End: deadline reached.',1,true),
    'an operation outlasted 18,000 ticks from its start')
  local battle=require('field.battle')
  local attacking={started=100,battle={}}
  local walking={started=100,command_point={x=1,y=1}}
  local mustering={started=100,battle={muster={point={x=0,y=0},deadline=1300}}}
  battle.migrate{operations={attacking,walking,mustering}}
  assert(attacking.attack_started==100 and not walking.attack_started and not mustering.attack_started,
    'a 0.11 raid on an attack order lost its window from its start')
end
-- A survivor's danger note belongs to the base: a raid from another member
-- of the same base starts with it.
do
  local sister=f.entity('unit-spawner','biter-spawner',12,0,f.enemy)
  combat.on_spawned{entity=sister}
  local bases=require('field.bases')
  assert(bases.of(s,sister)==bases.of(s,nest),'the sister nest joined another base')
  bases.book(s,nest).danger={position={x=40,y=0},seen=20000,turret_seen=true}
  for _=1,6 do f.guard(sister,'small-biter') end
  local factory=f.entity('assembling-machine','assembling-machine-2',45,0,f.player)
  local id=combat.launch(s,{recruit_limit=4,garrison=2,front_limit=1},20100,sister,factory,'objective',false)
  assert(id and s.operations[id].known_danger and s.operations[id].known_danger.turret_seen,
    'a raid from another member of the base lacked the danger note')
  s.operations[id]=nil
end
-- R83, the lost 2.0 scout trip: the engine dropped the carrier from its
-- party (it fell behind) and gave it a wander order. The trip takes its
-- living carrier back in and goes on; it is not lost.
do
  local rules={recruit_limit=1,difficulty='medium'}
  local spec={source='intel',kind='scout',id='dropped',nest=nest,position={x=120,y=0},limit=1}
  local id=missions.launch(s,spec,rules,40000)
  local op=s.missions[id]
  courier.position={x=60,y=0}
  for i,u in ipairs(party_group.members) do if u==courier then table.remove(party_group.members,i) break end end
  courier.commandable.parent_group=nil
  courier.commandable.command={type=defines.command.wander,radius=10}
  missions.update(s,40060,rules)
  assert(s.missions[id]==op and courier.commandable.parent_group==party_group,'a living carrier dropped from its party was lost')
  missions.suspend(s,40100)
end
bridge.record=record
print('PASS deadlines per phase: missions by planned path, operations by travel and attack window')

-- N1: a muster lasts 1,200 ticks, or as long as its farthest unit needs at
-- the group pace; the assault's readiness and the lead's muster use this one
-- estimate.
do
  local function unit(x,speed) return {position={x=x,y=0},prototype={speed=speed}} end
  local p={x=0,y=0}
  assert(deadlines.muster({},p)==1200,'an empty muster')
  assert(deadlines.muster({unit(30,.2),unit(5,.2)},p)==1200,'a near muster')
  assert(deadlines.muster({unit(300,.2),unit(5,.2)},p)==3000,'a muster shorter than its farthest unit walk')
  assert(deadlines.muster({unit(30,.2),unit(5,.04)},p)==1500,'a muster not at its slowest unit pace')
end
print('PASS a muster lasts 1,200 ticks or the farthest unit walk at the group pace')
