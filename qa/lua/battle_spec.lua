package.path='mod/?.lua;'..package.path
local battle=require('field.battle')
local rally=require('field.battle_rally')
local orders=require('field.squad_orders')
local groups=require('field.recruitment')
defines={command={attack=1,go_to_location=2},distraction={none=0}}
local foe={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
game={forces={enemy=foe,neutral={}},tick=0,map_settings={unit_group={min_group_radius=5,max_group_radius=30}}}
local map={name='nauvis'}
local entities={}
function map.find_entities_filtered(q)
  local found={}
  for _,e in ipairs(entities) do
    if e.valid and (q.type==e.type or (type(q.type)=='table' and table.concat(q.type,';'):find(e.type,1,true))) and
      (not q.force or q.force==e.force) and (e.position.x-q.position.x)^2+(e.position.y-q.position.y)^2<=q.radius^2 then
      found[#found+1]=e
    end
  end
  return found
end
function map.entity_prototype_collides(_,p) return map.blocked and (p.x>9 and p.x<12) or false end
-- A spawner fills its centre; the nearest free tile lies three tiles east.
function map.find_non_colliding_position(_,p) return {x=p.x+3,y=p.y} end
local function entity(id,kind,x,force)
  local e={unit_number=id,name=kind,type=kind,surface=map,position={x=x,y=0},health=100,max_health=100,
    destructible=true,active=true,valid=true,force=force or player,prototype={vision_distance=30,speed=.2}}
  entities[#entities+1]=e
  return e
end
local sequence=10
function map.create_unit_group(q)
  sequence=sequence+1
  local g={unique_id=sequence,surface=map,force=foe,valid=true,is_script_driven=true,members={},position=q and q.position or {x=0,y=0}}
  function g.set_command(c) g.command=c end
  function g.start_moving() end
  function g.destroy() g.valid=false end
  function g.add_member(u)
    local old=u.commandable.parent_group
    if old then for k,v in ipairs(old.members) do if v==u then table.remove(old.members,k) break end end end
    u.commandable.parent_group=g
    table.insert(g.members,u)
  end
  return g
end
local function operation(target,nestx)
  local g=map.create_unit_group()
  local n=entity(100+g.unique_id,'unit-spawner',nestx or 0,foe)
  n.name='biter-spawner'
  for i=1,4 do
    local u=entity(1000*g.unique_id+i,'unit',2,foe)
    u.name='small-spitter'
    u.commandable={}
    g.add_member(u)
  end
  return {group=g,id=g.unique_id,model=true,scout=g.members[1],origin=n.position,nest=n,kind='objective',
    objective=target,objective_id=target.unit_number,objective_name=target.name,destination=target.position,
    cost=4,deaths=0,hits=0,damage=0,generation=0,samples={},started=0,retry_intercept=0}
end
local rules={reserve=true,alternate_route=false,front_limit=3,chase_ticks=120}
local function choice(op,phase,tick)
  local opts=orders.candidates(op,op.scout,tick,rules)
  for _,v in ipairs(opts) do if v.phase==phase then return v,opts end end
end
local function take(op,phase,tick)
  local v,opts=choice(op,phase,tick)
  assert(v,'missing '..phase)
  assert(orders.apply_order(op,op.generation+1,opts,v.id,tick))
  return v
end
local radar=entity(1,'radar',23)
local op=operation(radar)
local turret=entity(2,'ammo-turret',18)
assert(not choice(op,'probe_retreat',15),'silent turret revealed loaded status')
battle.damage(op,{entity=op.scout,cause=turret,damage_type={name='physical'},tick=30})
assert(choice(op,'probe_retreat',30),'observed shot missing')
local arm=entity(3,'inserter',17)
arm.drop_target=turret
arm.held_stack={valid_for_read=true,type='ammo'}
arm.held_stack_position={x=16.5,y=0}
assert(not choice(op,'supply_arm',45),'a stationary magazine revealed a delivery')
arm.held_stack_position={x=17.5,y=0}
assert(choice(op,'supply_arm',60),'visible magazine motion ignored')
arm.held_stack={valid_for_read=false}
local other=operation(radar)
assert(not choice(other,'supply_arm',45),'manual turret resupply inferred')
local wall=entity(4,'wall',10)
op=operation(radar)
take(op,'breach',60)
assert(op.group.command.target==wall and op.battle.reserve and #op.battle.reserve.group.members>0)
assert(#op.group.members+#op.battle.reserve.group.members==op.cost)
wall.valid=false
map.blocked=true
assert(not choice(op,'exploit_gap',75),'blocked gap reported clear')
map.blocked=false
assert(choice(op,'exploit_gap',90),'visible passable breach missing')
take(op,'exploit_gap',90)
assert(#op.group.members==op.cost,'reserve not released')
do
  -- Another squad can destroy the radar while this group is breaching its wall.
  for _,phase in ipairs{'breach','gap_watch','exploit_gap'} do
    wall.valid=true
    local squad=operation(radar)
    take(squad,'breach',60)
    wall.valid=false
    squad.phase=phase
    squad.objective=setmetatable({valid=false},{__index=function(_,key)
      error('Destroyed objective read: '..key)
    end})
    local offered=orders.candidates(squad,squad.scout,90,rules)
    assert(#offered==1 and offered[1].phase=='retreat','Destroyed objective leaves an unsafe breach mission')
    assert(not squad.battle.reserve and #squad.group.members==squad.cost,'Stranded reserve after radar destruction')
  end
end
wall.valid=true
op=operation(wall)
op.hits=1
wall.health=30
choice(op,'other_wall',100)
wall.health=42
choice(op,'other_wall',115)
wall.health=55
local alternate=entity(5,'wall',11)
alternate.health=50
take(op,'other_wall',130)
assert(op.group.command.target==alternate)
op=operation(radar)
battle.damage(op,{entity=op.scout,damage_type={name='fire'},tick=150})
local fire=entity(6,'fire',5)
take(op,'fire_wait',150)
assert(groups.owned(op))
fire.valid=false
choice(op,'fire_wait',165)
assert(not choice(op,'fire_wait',180),'two clean observations failed to release group')
op=operation(radar)
op.deaths=2
table.remove(op.group.members)
table.remove(op.group.members)
op.recruits={}
for _,u in ipairs(op.group.members) do op.recruits[u.unit_number]=true end
op.scout.health=15
op.scout.position={x=16,y=0}
take(op,'evacuate',300)
assert(groups.owned(op) and not op.battle.finished)
assert(op.group.command.destination.x==op.origin.x+3,'a recall walks to the free tile next to the spawner, not its centre')
for _,u in ipairs(op.group.members) do u.position={x=18,y=0} end
choice(op,'evacuate',315)
assert(not op.battle.finished,'command treated as arrival')
-- Home is judged at the free tile: 6.5 tiles from it, 9.5 from the spawner centre.
for _,u in ipairs(op.group.members) do u.position={x=9.5,y=0} end
choice(op,'evacuate',330)
assert(op.battle.finished,'actual return ignored')
battle.finish_whole_escort(op,'home')
assert(op.battle.rescue_result.injured_returned==1 and op.battle.rescue_result.returned==2)
local car=entity(7,'car',5)
car.get_driver=function() return player end
local worm=entity(8,'turret',3,foe)
worm.name='small-worm-turret'
op=operation(car)
op.kind='defend'
op.nest_hit=true
take(op,'worm_guard',360)
assert(not choice(op,'worm_counter',375))
battle.worm_hit(op,{entity=car,cause=worm,tick=380})
assert(choice(op,'worm_counter',390))
local costly=operation(radar)
costly.hits,costly.deaths,costly.damage=1,4,7
assert(battle.outcome(costly,'lost')=='failure','one hit offset total losses')
assert(battle.outcome(costly,'ownership changed')=='aborted')
local a,b=operation(radar),operation(arm,8)
assert(rally.compatible(a,b))
b.nest=a.nest
assert(not rally.compatible(a,b),'a nest created a second front from itself')
-- Run the two asynchronous operational choices through the same real group
-- commands used for all tactical orders. Move members explicitly to model
-- physical arrival; the command group position alone never counts.
a,b=operation(radar),operation(other.objective,8)
b.objective,b.objective_id,b.destination=turret,turret.unit_number,turret.position
take(a,'objective',0)
take(b,'objective',0)
local bridge=require('inference.map_session')
local asked,reply=0,nil
storage={fed_generation=1,fed_link={session='valid',roles={operation='ready'}}}
bridge.request=function(role,key) assert(role=='operation' and key=='rally') asked=asked+1 return true end
bridge.take=function() local x=reply reply=nil return x end
bridge.cancel=function() end
local registry={operations={[a.id]=a,[b.id]=b}}
rally.update(registry,120,rules)
assert(asked==1)
reply='gather'
rally.update(registry,135,rules)
take(a,'rally',135)
take(b,'rally',135)
for _,e in ipairs(a.group.members) do e.position=a.battle.rally_point end
rally.update(registry,150,rules)
assert(asked==1,'first arrival released two fronts')
for _,e in ipairs(b.group.members) do e.position=b.battle.rally_point end
rally.update(registry,165,rules)
assert(asked==2)
reply='advance'
rally.update(registry,180,rules)
assert(not registry.rally and not a.battle.recall and not b.battle.recall and a.cost+b.cost==8)
take(a,'objective',180)
take(b,'objective',180)
a.battle.rally_retry,b.battle.rally_retry=nil,nil
rally.update(registry,240,rules)
reply='gather'
rally.update(registry,255,rules)
rally.update(registry,870,rules)
assert(not registry.rally and a.battle.recall and b.battle.recall,'stranded peers did not withdraw')
local c
a,b,c=operation(radar),operation(turret,8),operation(arm,-8)
for _,v in ipairs{a,b,c} do take(v,'objective',900) end
registry={operations={[a.id]=a,[b.id]=b,[c.id]=c}}
rally.update(registry,960,rules)
reply='gather'
rally.update(registry,975,rules)
assert(c.battle.rally_point,'third compatible front left out of the rendezvous')
for _,v in ipairs{a,b,c} do take(v,'rally',975) end
for _,v in ipairs{a,b} do for _,u in ipairs(v.group.members) do u.position=v.battle.rally_point end end
for _,u in ipairs(c.group.members) do u.position={x=-65,y=0} end
local before=asked
rally.update(registry,1590,rules)
assert(registry.rally and asked==before+1,'late front prevented a decision on two physically ready fronts')
reply='advance'
rally.update(registry,1605,rules)
assert(not registry.rally and not a.battle.recall and not b.battle.recall and c.battle.recall and c.battle.return_by,
  'a recalled rally group has no return window of its own')
-- Without an answer a rally resolves as an advance would: a release question
-- that expires sends ready groups on, and a lost operation role while the
-- groups gather sends the ready one on and recalls the other.
local function gathered(tick)
  local x,y=operation(radar),operation(turret,8)
  for _,v in ipairs{x,y} do take(v,'objective',tick) end
  registry={operations={[x.id]=x,[y.id]=y}}
  rally.update(registry,tick+60,rules)
  reply='gather'
  rally.update(registry,tick+75,rules)
  for _,v in ipairs{x,y} do take(v,'rally',tick+75) end
  for _,u in ipairs(x.group.members) do u.position=x.battle.rally_point end
  return x,y
end
local x,y=gathered(2100)
for _,u in ipairs(y.group.members) do u.position=y.battle.rally_point end
rally.update(registry,2190,rules)
assert(registry.rally and registry.rally.release,'two ready groups were not asked to advance')
rally.update(registry,2339,rules)
assert(registry.rally,'the release question ended before it expired')
rally.update(registry,2340,rules)
assert(not registry.rally and not x.battle.recall and not y.battle.recall,'an unanswered release recalled ready groups')
x,y=gathered(2460)
storage.fed_link.roles.operation='lost'
rally.update(registry,2550,rules)
assert(not registry.rally and not x.battle.recall and y.battle.recall,
  'a lost operation role did not send the ready group on and recall the other')
storage.fed_link.roles.operation='ready'
-- A rally records its paid costs when it begins: a role lost on the first
-- update after that, or a rally saved without its costs and loaded while the
-- role is not ready, resolves unanswered. Not yet gathered, nothing is recalled.
for _,saved in ipairs{false,true} do
  local p,q=operation(radar),operation(turret,8)
  for _,v in ipairs{p,q} do take(v,'objective',2700) end
  registry={operations={[p.id]=p,[q.id]=q}}
  rally.update(registry,2760,rules)
  assert(registry.rally and registry.rally.costs[p.id]==p.cost and registry.rally.costs[q.id]==q.cost,
    'a new rally did not record its paid costs')
  if saved then registry.rally.costs=nil end
  storage.fed_link.roles.operation='lost'
  rally.update(registry,2775,rules)
  assert(not registry.rally and not p.battle.recall and not q.battle.recall,
    'a rally that lost its role before gathering did not resolve unanswered')
  storage.fed_link.roles.operation='ready'
end
local combat=require('field.engagements')
local trip=operation(radar)
trip.destination=trip.scout.position
trip.group.set_command{type=defines.command.go_to_location,destination=trip.destination}
trip.recruits={}
for _,member in ipairs(trip.group.members) do trip.recruits[member.unit_number]=true end
trip.cost,trip.deaths=5,1
trip.spec={kind='lead'}
storage.fed_combat={operations={},missions={[trip.id]=trip},index={},nests={}}
local old_command=trip.group.command
local original=trip.recruits[trip.scout.unit_number]
trip.recruits[trip.scout.unit_number]=nil
assert(not combat.adopt(storage.fed_combat,rules,1000,trip,radar))
assert(trip.group.valid and trip.group.command==old_command,'rejected adoption changed the original order')
trip.recruits[trip.scout.unit_number]=original
assert(combat.adopt(storage.fed_combat,rules,1015,trip,radar)==trip.id)
local adopted=storage.fed_combat.operations[trip.id]
assert(adopted.group==trip.group and adopted.cost==5 and adopted.deaths==1)
assert(adopted.kind=='objective' and adopted.source_kind=='lead','the adopted lead lost its source kind')
local outsider=entity(99990,'unit',2,foe)
outsider.commandable={parent_group=trip.group}
assert(not combat.owns_attacker(outsider,radar),'unpaid outsider gained credit')
assert(combat.owns_attacker(trip.scout,radar)==adopted)
local nest_entry={}
local reporting=operation(radar)
battle.damage(reporting,{entity=reporting.scout,damage_type={name='physical'},tick=1200})
assert(not battle.deliver_danger(nest_entry,reporting,1215),'distant damage became shared knowledge')
reporting.battle.finished='survivors returned'
for _,u in ipairs(reporting.group.members) do u.position={x=9.5,y=0} end
assert(battle.deliver_danger(nest_entry,reporting,1230),'survivors at the free tile, 9.5 tiles from the centre, are home')
assert(nest_entry.danger and not nest_entry.danger.turret_seen,'unseen shooter gained a turret identity')
reporting.battle.finished=nil
assert(not battle.deliver_danger(nest_entry,reporting,1300))
local function evacuation(now)
  local enemy_target=entity(55500+now,'radar',26)
  local raid=operation(enemy_target)
  raid.cost,raid.deaths,raid.recruits=5,1,{}
  for _,u in ipairs(raid.group.members) do
    u.position={x=18,y=0}
    raid.recruits[u.unit_number]=true
  end
  raid.scout.health=20
  take(raid,'objective',now)
  take(raid,'evacuate',now+15)
  local escort=assert(raid.battle.rescue,'wounded and one paid escort must form a physical group')
  assert(#raid.group.members==2 and #escort.group.members==2 and raid.cost==5)
  assert(raid.phase=='objective' and raid.group.command.target==enemy_target,'remaining fit units lost their order')
  assert(escort.group.command.destination.x==raid.origin.x+3,'the wounded walk to the free tile next to the spawner')
  storage.fed_combat={nests={},index={},operations={[raid.id]=raid}}
  game.surfaces={}
  return raid,escort,enemy_target
end
bridge.record=function() end
local raid,escort,lost=evacuation(1500)
assert(escort.sent==2 and escort.injured==1)
lost.valid=false
local live=combat.update(1530,{front_limit=1})
assert(live[raid.id] and not live[escort.id] and raid.battle.rescue,'main objective loss abandoned return or double-booked it')
-- Within 7 tiles of the free tile, 9.5 tiles from the spawner centre.
for _,u in ipairs(escort.group.members) do u.position={x=9.5,y=0} end
live=combat.update(1545,{front_limit=1})
assert(not live[raid.id] and not storage.fed_combat.operations[raid.id])
local result=raid.battle.rescue_result
assert(result.returned==2 and result.injured_returned==1 and result.deaths==0 and not escort.group.valid)
raid,escort,lost=evacuation(1600)
local wounded_member
for _,u in ipairs(escort.group.members) do if u.health==20 then wounded_member=u end end
combat.death(wounded_member)
wounded_member.valid=false
lost.valid=false
live=combat.update(raid.battle.rescue.deadline+15,{front_limit=1})
result=raid.battle.rescue_result
assert(not live[raid.id] and result.returned==0 and result.deaths==1 and result.status=='deadline')
raid,escort,lost=evacuation(1700)
local foreign={type=defines.command.attack,target=radar}
escort.group.set_command(foreign)
lost.valid=false
combat.update(1745,{front_limit=1})
assert(escort.group.valid and escort.group.command==foreign and raid.battle.rescue_result.status=='ownership changed')
assert(storage.fed_combat.recruitment_flow[1].changed_orders==1)
combat.update(1760,{front_limit=1})
assert(storage.fed_combat.recruitment_flow[1].changed_orders==1,'detached escort takeover counted twice')
do
  local main,party=evacuation(1800)
  main.group.set_command(foreign)
  combat.update(1830,{front_limit=1})
  assert(main.primary_end=='ownership changed' and main.battle.rescue)
  local row=assert(storage.fed_combat.recruitment_flow[1])
  assert(row.changed_orders==1,'primary takeover delayed until escort completion')
  main.group.destroy()
  party.group.destroy()
  combat.update(1845,{front_limit=1})
  assert(row.changed_orders==1,'lost escort or retired primary counted as another takeover')
end
do
  local main=operation(radar)
  main.recruits={}
  for _,unit in ipairs(main.group.members) do main.recruits[unit.unit_number]=true end
  storage.fed_combat={operations={[main.id]=main}}
  wall.valid=true
  take(main,'breach',1870)
  local reserve=assert(main.battle.reserve).group
  reserve.set_command(foreign)
  battle.release(main,true)
  battle.release(main,true)
  assert(storage.fed_combat.recruitment_flow[1].changed_orders==1 and reserve.command==foreign)
end
defines.behavior_result={success=2,fail=1,deleted=3}
defines.group_state={finished=4}
local function park(when)
  local main,party=evacuation(when)
  battle.reindex_escorts(storage.fed_combat)
  assert(battle.update_rescue(main,when+15))
  party.group.position={x=main.origin.x+8,y=main.origin.y}
  for _,u in ipairs(party.group.members) do u.position={x=main.origin.x+12,y=main.origin.y} end
  party.group.command=nil
  party.group.state=defines.group_state.finished
  return main,party
end
local main,party=park(1900)
assert(battle.update_rescue(main,1930),"a silent/cancelled walk claimed an arrival")
local retry=require('field.command_retry')
local function complete(p,result)
  retry.on_completed{unit_number=p.id,result=result,was_distracted=false,tick=1940}
end
-- A cancelled home walk is no arrival; only a later walk's success counts.
complete(party,defines.behavior_result.deleted)
assert(battle.update_rescue(main,1945),"a cancelled home walk claimed an arrival")
main,party=park(2000)
storage.fed_combat.escort_parents=nil
battle.reindex_escorts(storage.fed_combat)
assert(storage.fed_combat.escort_parents[party.id]==main.id,"0.4.0 save lost an in-flight escort before its first update")
complete(party,defines.behavior_result.success)
local last=party.group.members[2]
last.position.x=main.origin.x+24
assert(battle.update_rescue(main,2030),"remote member counted as home")
last.position.x=main.origin.x+12
party.group.position.x=main.origin.x+20
assert(battle.update_rescue(main,2045),"remote virtual formation counted as home")
party.group.position.x=main.origin.x+8
assert(not battle.update_rescue(main,2060) and main.battle.rescue_result.returned==2)
print('PASS observed combat actions, actual paid reserve, retreat, wound escort and costs')
-- A paid tactic divides a real paid roster; both groups retain one operation.
do
  entities={}
  local goal=entity(8151,'radar',22)
  local op=operation(goal)
  op.recruits={}
  for i,u in ipairs(op.group.members) do u.name=i%2==1 and 'small-spitter' or 'small-biter';op.recruits[u.unit_number]=true end
  storage={fed_brood={maneuver='stagger'}}
  rules.experience,rules.difficulty=true,'nightmare'
  op.battle={last_effect={kind='area',seen=21}}
  local v,opts=choice(op,'stagger',21)
  assert(v,'observed area attack with two open legs must offer the purchased formation')
  take(op,'stagger',21)
  assert(#op.group.members==2 and #op.battle.reserve.group.members==2)
  local reserve=op.battle.reserve
  assert(reserve.command_point.y==0,'a staggered reserve starts at its staging point')
  choice(op,'stagger',60)
  assert(reserve.command_point.y==0)
  for _,u in ipairs(op.group.members) do u.position={x=v.point.x,y=v.point.y} end
  choice(op,'stagger',140)
  assert(reserve.command_point.y~=0 and reserve.command_point.y*v.point.y<0,'second wave must use the other sighted leg')
  local right=reserve.command_point
  for _,u in ipairs(reserve.group.members) do u.position={x=right.x,y=right.y} end
  op.group.members[1].position={x=v.point.x+5,y=v.point.y}
  assert(choice(op,'stagger',145),'a front five tiles from its waypoint has not arrived')
  op.group.members[1].position={x=v.point.x,y=v.point.y}
  reserve.group.members[1].position={x=right.x+5,y=right.y}
  assert(choice(op,'stagger',150),'a reserve five tiles from its waypoint has not arrived')
  for _,u in ipairs(reserve.group.members) do u.position=reserve.command_point end
  choice(op,'objective',155)
  assert(not op.battle.reserve and #op.group.members==4,'paid group reunited after physical arrival')
  local next=operation(goal)
  next.recruits={}
  for i,u in ipairs(next.group.members) do u.name=i%2==1 and 'small-spitter' or 'small-biter';next.recruits[u.unit_number]=true end
  storage.fed_brood.maneuver='breach-reserve'
  local wall=entity(8172,'wall',12)
  next.battle={last_effect={kind='blocked',seen=300}}
  local bv,options=choice(next,'breach',300)
  assert(bv and bv.typed_reserve,'confirmed wall interception calls up the paid reserve')
  take(next,'breach',300)
  for _,u in ipairs(next.group.members) do assert(u.name=='small-biter') end
  for _,u in ipairs(next.battle.reserve.group.members) do assert(u.name=='small-spitter') end
  print('PASS staggered second route, melee breach and held spitters')
end
do
  storage={}
  local trial=require('campaign.brood_trials')
  local op=operation(entity(9301,'radar',21))
  op.trial={sector='nauvis/0,0',front='G0L0F1W0'}
  local flame=entity(9302,'fluid-turret',12)
  flame.name='flamethrower-turret'
  battle.damage(op,{entity=op.scout,final_health=90,tick=320,damage_type={name='fire'}})
  assert(not trial.effects(op.trial.sector,op.trial.front,320).area,'source-free damage cannot teach a maneuver')
  battle.damage(op,{entity=op.scout,cause=flame,final_health=90,tick=321,damage_type={name='fire'}})
  assert(trial.effects(op.trial.sector,op.trial.front,321).area,'witnessed base flamethrower teaches area exposure')
end

do
  local corridor=require('field.breach_corridor')
  local approaches=require('field.facility_approaches')
  local lead={key='1/2/10',axis='x',side='y',sign=1,plane=15,low=2,high=5,gap={x=15,y=3.5}}
  local same_wall={key='3/4/10',axis='x',side='y',sign=1,plane=15,low=10,high=13,gap={x=15,y=11.5}}
  assert(approaches.kind(lead,lead)=='reinforce' and approaches.kind(lead,same_wall)=='split')
  same_wall.plane,same_wall.gap.x=22,22
  assert(approaches.kind(lead,same_wall)=='split','offset wall sections hid a laterally separate entrance')
  same_wall.start,same_wall.path={x=12,y=3.5},{{x=18,y=3.5},{x=23,y=11.5}}
  assert(not approaches.kind(lead,same_wall),'a route through both gates was offered as separate')
  same_wall.start,same_wall.path=nil,nil
  same_wall.low,same_wall.high,same_wall.gap.y=2,5,3.5
  assert(not approaches.kind(lead,same_wall),'successive barriers on one approach were called two entrances')
  local s={operations={},corridors={pending={},counts={}}}
  storage.fed_combat=s
  local ms={find_entities_filtered=function() return {} end}
  local squad=operation(entity(7001,'assembling-machine',20))
  local u=squad.scout
  u.surface,squad.objective.surface=ms,ms
  squad.recruits={}
  for _,m in ipairs(squad.group.members) do squad.recruits[m.unit_number]=true end
  squad.battle={}
  s.operations[squad.id]=squad
  local function response(t,path,busy)
    local r={request=23,witness=u,start={x=2,y=0},radius=30,stage={x=18,y=0},length=16,
      gap={x=10,y=0},a={valid=true,position={x=10,y=-2},force=player},b={valid=true,position={x=10,y=2},force=player},
      axis='x',side='y',sign=1,plane=10,low=-1.5,high=1.5,goal=squad.objective}
    squad.battle.corridor=r
    s.corridors.pending[23]={id=squad.id,expires=80}
    corridor.path_finished{id=23,tick=t,path=path,try_again_later=busy}
    assert(not s.corridors.pending[23])
    return squad.battle.corridor
  end
  local goal={position={x=18,y=0}}
  local c=s.corridors.counts
  assert(not response(20,nil,true) and c.busy==1,'busy native solver approved a crossing')
  assert(not response(81,{goal}) and c.stale==1,'expired path was used')
  squad.group.is_script_driven=false
  assert(not response(20,{goal}) and c.ownership==1,'foreign group accepted delayed path')
  squad.group.is_script_driven=true
  assert(not response(20,{{position={x=9,y=31}},goal}) and c.geometry==1,'path left original sight')
  assert(not response(20,{{position={x=11,y=3}},goal}) and c.geometry==2,'path crossed a different aperture')
  assert(not response(20,{{position={x=10,y=0},needs_destroy_to_reach=true},goal}) and c.geometry==3)
  assert(response(20,{goal}).path,'short witnessed contiguous native path was rejected')
  ms.request_path=function() error('path quota exceeded') end
  squad.battle.corridor=nil
  s.corridors.window,s.corridors.issued=100,0
  s.corridors.pending={[40]={expires=80},[41]={expires=80}}
  corridor.option(squad,u,101,{reserve=true})
  assert(c.busy==2 and s.corridors.pending[40] and s.corridors.pending[41],'expired native workers lost their slots')
  squad.battle.corridor_scan=nil
  s.corridors.pending,s.corridors.issued={},4
  corridor.option(squad,u,102,{reserve=true})
  assert(c.busy==3,'rate limit did not bound total requests')
end

do
  local corridor=require('field.breach_corridor')
  local goal=entity(70000,'assembling-machine',25)
  goal.bounding_box={left_top={x=24,y=-1},right_bottom={x=26,y=1}}
  local lead,rear=operation(goal),operation(goal)
  local walls={}
  local surface={}
  local function wall_end(id,x,y)
    local e=entity(id,'wall',x)
    e.surface,e.position.y=surface,y
    e.bounding_box={left_top={x=x-.4,y=y-.4},right_bottom={x=x+.4,y=y+.4}}
    walls[#walls+1]=e
    return e
  end
  local a,b=wall_end(81,10,-2),wall_end(82,10,2)
  -- A second wall on the same line of travel scores better by distance.
  wall_end(83,11,-2); wall_end(84,11,2)
  wall_end(85,13,4); wall_end(86,13,8)
  function surface.find_entities_filtered(q)
    if q.area then return {} end
    if type(q.type)=='table' and q.type[1]=='wall' then return walls end
    for _,t in ipairs(type(q.type)=='table' and q.type or {}) do
      if t==goal.type then return {goal} end
    end
    return {}
  end
  local requested
  function surface.request_path(spec) requested=spec.goal return 101 end
  goal.surface=surface
  prototypes=prototypes or {}
  prototypes.entity=prototypes.entity or {}
  prototypes.entity['small-spitter']={collision_mask={layers={}}}
  for _,op in ipairs{lead,rear} do
    op.recruits={}
    for _,m in ipairs(op.group.members) do op.recruits[m.unit_number]=true; m.surface=surface end
    op.battle={corridor={key='81/82/70000',axis='x',side='y',sign=1,plane=10,low=-1.6,high=1.6,
      gap={x=10,y=0},start={x=2,y=0},stage={x=21,y=0},path={{x=21,y=0}},goal=goal,a=a,b=b,
      witness=op.scout,body='small-spitter',length=19,risk=0,expires=120}}
  end
  lead.battle.corridor.committed=true
  require('inference.map_session').request=function() return false end
  storage.fed_director={booked={[lead.id]=4,[rear.id]=4}}
  storage.fed_combat={operations={[lead.id]=lead,[rear.id]=rear},corridors={pending={},counts={},window=0,issued=0}}
  corridor.option(rear,rear.scout,15,rules)
  assert(requested and requested.y==6,'the nearer serial wall masked the viable stepped-wall probe')
end
