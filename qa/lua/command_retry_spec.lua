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
local function counts() return storage.fed_funnel or {} end
local function complete(party,result,tick)
  retry.on_completed{unit_number=party.id,result=defines.behavior_result[result],tick=tick,was_distracted=false}
end
local function walker(x,y)
  local u=f.guard(nest,'small-biter')
  u.position={x=x,y=y or 0}
  local g=f.map.create_unit_group{position=u.position,force=f.enemy}
  g.add_member(u)
  return u,g
end

-- The re-issue cycle: a failed order is given again 60 ticks after each
-- failure, at most twice. The third failure exhausts it.
do
  local u,g=walker(5)
  local party={id=g.unique_id,group=g,scout=u,command_point={x=40,y=0}}
  s.missions={[party.id]={id=party.id,group=g,scout=u,command_point=party.command_point,spec={kind='scout'}}}
  party=s.missions[party.id]
  local given=0
  local function again(p) given=given+1 p.group.set_command{type=defines.command.go_to_location,destination=p.command_point} return true end
  g.command={type=defines.command.go_to_location,destination={x=99,y=0}}
  complete(party,'fail',100)
  assert(not party.retry,'a command the group replaced with a newer one is not its own failure')
  g.command=nil
  party.walk_completed=true
  complete(party,'fail',100)
  assert(party.retry.failed_at==100 and not party.walk_completed,'a failed walk is not a completed walk')
  assert(counts().command_failures==1)
  assert(retry.pending(party))
  assert(retry.update(party,159,again)==nil and given==0,'re-issues wait 60 ticks after the failure')
  assert(retry.update(party,160,again)=='reissued' and given==1 and counts().command_reissues==1)
  assert(not retry.pending(party) and retry.update(party,175,again)==nil,'a re-issued order waits for its next result')
  g.command=nil
  complete(party,'deleted',200)
  assert(retry.update(party,230,again)==nil and retry.update(party,260,again)=='reissued' and given==2)
  g.command=nil
  complete(party,'fail',300)
  assert(retry.update(party,300,again)=='exhausted' and given==2,'the third failure exhausts the order')
  assert(retry.update(party,400,again)==nil and not party.retry,'an exhausted order is reported once')
  assert(counts().command_failures==3 and counts().command_reissues==2)
  complete(party,'fail',500)
  party.command_point={x=50,y=0}
  assert(retry.update(party,600,again)==nil and not party.retry and given==2,'a new order discards the old failure')
  complete(party,'success',700)
  assert(party.walk_completed and not party.retry,'success of its own walk credits the party')
  s.missions=nil
end

-- Stagger reserves are indexed nowhere and escorts by their parent; both are
-- Director parties as well.
do
  local _,g=walker(10)
  local r={id=g.unique_id,group=g,command_point={x=10,y=0},started=0}
  s.operations[900]={id=900,kind='objective',battle={reserve=r},group={valid=false}}
  complete(r,'success',50)
  assert(r.walk_completed,'a reserve that completed its walk widens its arrival radius')
  complete(r,'fail',60)
  assert(not r.walk_completed and r.retry.failed_at==60 and r.retry.kind=='objective')
  s.operations[900]=nil
  local _,eg=walker(12)
  local escort={id=eg.unique_id,group=eg,command_point={x=12,y=0},members={},deadline=900}
  s.operations[901]={id=901,kind='defend',battle={rescue=escort},group={valid=false}}
  s.escort_parents={[escort.id]=901}
  complete(escort,'fail',70)
  assert(escort.retry.failed_at==70 and escort.retry.kind=='defend')
  s.operations[901],s.escort_parents=nil,nil
end

-- An unreachable outbound waypoint becomes an observation stop where the
-- scout stands. The normal step observes there, then continues or turns home.
do
  local quiet={experience=false}
  local function trip(final)
    local u=walker(20)
    local v={kind='scout',id='stop',nest=nest,position={x=60,y=0},final_position=final}
    local op={id=1,nest=nest,spec=v,origin=nest.position,started=0,cost=1,scout=u,group={valid=true},destination=v.position}
    intel.begin(s,op,0)
    return op,u
  end
  local op,u=trip()
  assert(not intel.step(s,op,u,60,true,quiet),'40 tiles short of the waypoint is no arrival')
  op.field_notes.stop={x=20,y=0}
  local turn=assert(intel.step(s,op,u,120,true,quiet))
  assert(turn.position and op.field_notes.stage=='home' and op.field_notes.visits[1].position.x==20,
    'the scout observes at the stop and turns home')
  op,u=trip({x=80,y=0})
  op.field_notes.stop={x=20,y=0}
  turn=assert(intel.step(s,op,u,120,true,quiet))
  assert(turn.position.x==80 and op.field_notes.stage=='out' and op.field_notes.bearer==u.unit_number,
    'the scout observes at the stop and continues to its next waypoint')
end

-- Missions: an outbound walk that exhausts its re-issues observes in place;
-- a homeward walk that exhausts them tries the next home tile of its nest.
local real_groups=require('field.recruitment')
local courier,party_group
package.loaded['field.recruitment']=setmetatable({recruit=function()
  courier,party_group=walker(0)
  return party_group,courier,1
end},{__index=real_groups})
package.loaded['field.intelligence']=setmetatable({eligible=function() return true end},{__index=intel})
package.loaded['campaign.colonies']={observe=function() end,deliver=function() end}
local missions=require('field.missions')
do
  local rules={recruit_limit=1,difficulty='medium'}
  local spec={source='intel',kind='scout',id='blocked',nest=nest,position={x=60,y=0},limit=1}
  local id=missions.launch(s,spec,rules,1000)
  local op=s.missions[id]
  assert(party_group.command.destination.x==60)
  courier.position={x=20,y=0}
  party_group.command=nil
  complete(op,'fail',1010)
  missions.update(s,1030,rules)
  assert(not party_group.command,'the mission waits 60 ticks before it re-issues')
  missions.update(s,1075,rules)
  assert(party_group.command.destination.x==60 and op.destination.x==60,'the mission repeats its walk')
  party_group.command=nil
  complete(op,'fail',1080)
  missions.update(s,1140,rules)
  assert(party_group.command.destination.x==60 and op.retry.reissues==2)
  party_group.command=nil
  complete(op,'fail',1150)
  missions.update(s,1165,rules)
  local notes=op.field_notes
  assert(notes.stage=='home' and notes.visits[1].position.x==20 and not notes.stop,
    'an exhausted outbound walk is observed where the scout stands, then the scout turns home')
  assert(op.destination.x==0 and op.destination.y==0 and party_group.command.destination.x==0)
  -- Home: the free tile north of the centre is blocked as well.
  f.map.entity_prototype_collides=function(_,p) return p.y==-1 and p.x==0 end
  local reissued=counts().command_reissues
  for _,tick in ipairs{1300,1375} do
    party_group.command=nil
    complete(op,'fail',tick)
    missions.update(s,tick+15,rules)
    assert(not party_group.command,'a failed walk waits for its re-issue instead of a re-walk')
    missions.update(s,tick+60,rules)
    assert(party_group.command.destination.x==0)
  end
  party_group.command=nil
  complete(op,'fail',1450)
  missions.update(s,1465,rules)
  assert(counts().command_reissues==reissued+2)
  assert(op.destination.x==-1 and op.destination.y==0 and party_group.command.destination.x==-1,
    'an exhausted home walk goes to the next nearest free home tile')
  assert(s.missions[id] and op.field_notes.stage=='home' and not op.retry)
  local x,y=op.destination.x,op.destination.y
  party_group.command=nil
  complete(op,'success',1600)
  assert(op.walk_completed,'a mission credits its own successful walk')
  missions.update(s,1615,rules)
  assert(party_group.command and op.destination.x==x and op.destination.y==y and not op.walk_completed,
    'a re-walk short of home forgets the last completion')
  f.map.entity_prototype_collides=function() return false end
  missions.suspend(s,1700)
  -- A relay that cannot reach its receiver turns home and fails there; its
  -- dated report is filed neither at the receiver nor at home.
  local receiver=f.entity('unit-spawner','biter-spawner',60,0,f.enemy)
  combat.on_spawned{entity=receiver}
  local report={id=77,name='radar',type='radar',position={x=90,y=0},seen=1790,trail={nest.unit_number},hops=0}
  local relay={source='intel',kind='relay',id='relay-blocked',nest=nest,receiver=receiver,payload=report,
    position={x=60,y=0},limit=1}
  id=missions.launch(s,relay,rules,1800)
  op=s.missions[id]
  courier.position={x=20,y=0}
  for _,tick in ipairs{1810,1885} do
    party_group.command=nil
    complete(op,'fail',tick)
    missions.update(s,tick+60,rules)
  end
  party_group.command=nil
  complete(op,'fail',1960)
  missions.update(s,1975,rules)
  assert(op.field_notes.stage=='home' and party_group.command.destination.x==0,'an exhausted relay turns home')
  local outcomes={}
  local record=bridge.record
  bridge.record=function(_,outcome,_,note) outcomes[#outcomes+1]={outcome,note} end
  courier.position={x=2,y=0}
  assert(not missions.update(s,1990,rules)[id] and not s.missions[id],'the relay ends at home')
  bridge.record=record
  assert(outcomes[1][1]=='failure' and outcomes[1][2]:find('relay route failed',1,true),
    'a relay that never reached its receiver reports a failure')
  local function cards(n) local e=s.nests[s.index[n.unit_number]] return e.notebook and #e.notebook.cards or 0 end
  assert(cards(receiver)==0 and cards(nest)==0,'the relayed report is filed nowhere')
end

-- Operations: an attack that exhausts its re-issues ends with path_failed.
do
  local rules={reserve=false,alternate_route=false,chase_ticks=180,difficulty='medium',front_limit=1}
  local factory=f.entity('assembling-machine','assembling-machine-2',30,0,f.player)
  local member=f.guard(nest,'medium-biter')
  local g=f.map.create_unit_group{position=member.position,force=f.enemy}
  g.add_member(member)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=2000,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  s.operations[op.id]=op
  local opts=orders.candidates(op,member,2000,rules)
  assert(orders.apply_order(op,1,opts,opts[#opts].id,2000) and g.command.target==factory)
  local notes={}
  local record=bridge.record
  bridge.record=function(_,_,_,note) notes[#notes+1]=note end
  local failures=counts().command_failures
  -- A paid reserve held outside repeats its own walk.
  local _,rg=walker(6)
  local reserve={id=rg.unique_id,group=rg,command_point={x=6,y=0},started=2000}
  op.battle.reserve=reserve
  complete(reserve,'fail',2000)
  combat.update(2060,rules)
  assert(rg.command.destination.x==6 and rg.command.radius==2 and reserve.retry.reissues==1,
    'a stagger reserve repeats its failed walk')
  failures=failures+1
  for _,tick in ipairs{2010,2085} do
    g.command=nil
    complete(op,'fail',tick)
    combat.update(tick+20,rules)
    assert(not g.command,'the operation waits 60 ticks before it re-issues')
    combat.update(tick+65,rules)
    assert(g.command.target==factory and s.operations[op.id],'the operation repeats its attack')
  end
  g.command=nil
  complete(op,'fail',2160)
  combat.update(2175,rules)
  bridge.record=record
  assert(counts().command_failures==failures+3)
  assert(not s.operations[op.id] and not g.valid,'an operation that exhausts its re-issues ends')
  assert(notes[#notes]:find('End: path_failed.',1,true),'the operation ends with reason path_failed')
end

-- Re-issues belong to one order: a party that switches to another order and
-- back gets a fresh budget for the order it returns to.
do
  local factory=f.entity('assembling-machine','assembling-machine-2',30,4,f.player)
  local member=f.guard(nest,'medium-biter')
  local g=f.map.create_unit_group{position=member.position,force=f.enemy}
  g.add_member(member)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=3000,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  s.operations[op.id]=op
  local base={phase='objective',entity=factory,id='objective/'..factory.unit_number}
  local side={phase='detour',entity=factory,id='detour/'..factory.unit_number,point={x=5,y=5}}
  assert(orders.apply_order(op,1,{base},base.id,3000))
  for _,tick in ipairs{3010,3080} do
    g.command=nil
    complete(op,'fail',tick)
    assert(retry.update(op,tick+60,orders.reissue)=='reissued')
  end
  op.waypoint=side.point
  assert(orders.apply_order(op,op.generation+1,{side,base},side.id,3150) and g.command.destination.x==5)
  assert(orders.apply_order(op,op.generation+1,{side,base},base.id,3160) and g.command.target==factory)
  g.command=nil
  complete(op,'fail',3170)
  assert(retry.update(op,3230,orders.reissue)=='reissued' and op.retry.reissues==1,
    'an order given again after another one starts with no used re-issues')
  s.operations[op.id]=nil
end

-- An escort walks home on its own after its parent ended. A failed home walk
-- is re-issued, and its later success is credited.
do
  local rules={front_limit=1}
  local u,eg=walker(20)
  local home={x=0,y=0}
  local escort={id=eg.unique_id,group=eg,command_point=home,deadline=5000,members={[u.unit_number]='injured'},
    sent=1,injured=1,deaths=0}
  local parent={id=950,kind='objective',nest=nest,origin=nest.position,group={valid=false},recruits={[u.unit_number]=true},
    primary_end='deadline reached',home_tile=home,battle={rescue=escort},cost=1,deaths=0}
  s.operations[parent.id]=parent
  s.escort_parents={[escort.id]=parent.id}
  complete(escort,'fail',4000)
  assert(escort.home_interrupted and escort.retry.failed_at==4000)
  combat.update(4060,rules)
  assert(eg.command and eg.command.destination==home and eg.command.radius==3 and escort.retry.reissues==1,
    'an escort of an ended parent repeats its failed home walk')
  assert(not escort.home_interrupted)
  eg.command=nil
  complete(escort,'success',4100)
  assert(escort.walk_completed,'a re-issued escort walk that succeeds is credited')
  s.operations[parent.id],s.escort_parents=nil,nil
end
print('PASS failed commands are re-issued twice, then observed in place, walked to the next home tile or ended')
