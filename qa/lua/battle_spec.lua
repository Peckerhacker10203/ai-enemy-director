package.path='mod/?.lua;'..package.path
local battle=require('field.battle')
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
  return {group=g,id=g.unique_id,model=true,scout=g.members[1],origin=n.position,nest=n,kind='defend',
    objective=target,objective_id=target.unit_number,objective_name=target.name,destination=target.position,
    cost=4,deaths=0,hits=0,damage=0,generation=0,started=0}
end
local rules={reserve=true,alternate_route=false,front_limit=3}
local function choice(op,phase,tick)
  local opts=orders.candidates(op,op.scout,tick,rules)
  for _,v in ipairs(opts) do if v.phase==phase then return v,opts end end
end
-- A defense starts on its attack order at the attacker.
local function begin(op,tick)
  local v={phase=op.kind,entity=op.objective,id=op.kind..'/'..op.objective_id}
  assert(orders.apply_order(op,op.generation+1,{v},v.id,tick))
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
local bridge=require('inference.map_session')
storage={fed_generation=1,fed_link={session='valid',roles={operation='ready'}}}
bridge.request=function() error('no model question is expected here') end
bridge.take=function() end
bridge.cancel=function() end
local combat=require('field.engagements')
local adopted=operation(radar)
adopted.recruits={}
for _,member in ipairs(adopted.group.members) do adopted.recruits[member.unit_number]=true end
begin(adopted,1015)
storage.fed_combat={operations={[adopted.id]=adopted},missions={},index={},nests={}}
local outsider=entity(99990,'unit',2,foe)
outsider.commandable={parent_group=adopted.group}
assert(not combat.owns_attacker(outsider,radar),'unpaid outsider gained credit')
assert(combat.owns_attacker(adopted.scout,radar)==adopted)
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
  begin(raid,now)
  take(raid,'evacuate',now+15)
  local escort=assert(raid.battle.rescue,'wounded and one paid escort must form a physical group')
  assert(#raid.group.members==2 and #escort.group.members==2 and raid.cost==5)
  assert(raid.phase=='defend' and raid.group.command.target==enemy_target,'remaining fit units lost their order')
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

-- What the group is told (spec 5.9.3): how much of it is fit, in a word and in numbers, and
-- the fire it stands before come first, then what else its units saw.
do
  local function told(hurt,dead,o)
    o=o or {}
    local op=operation(entity(60000+10*hurt+dead,'character',23))
    for i=1,dead do table.remove(op.group.members) end
    op.deaths=dead
    for i=1,hurt do op.group.members[i].health=40 end
    op.phase='defend'
    op.battle={last_hurt=o.hurt and 2000-o.hurt}
    op.known_danger=o.danger
    return battle.report(op,o.options or {{phase='defend'}},2000)
  end
  local function says(text,expected) assert(text==expected,'expected "'..expected..'", got "'..text..'"') end
  says(told(0,0),'Most of the group is fit to fight: 4 of 4 units are here, 0 of them badly hurt. Current order defend. 0 observed goal hits.')
  says(told(1,0),'Most of the group is fit to fight: 4 of 4 units are here, 1 of them badly hurt. Current order defend. 0 observed goal hits.')
  says(told(1,1),'Half of the group is fit to fight: 3 of 4 units are here, 1 of them badly hurt. Current order defend. 0 observed goal hits.')
  says(told(1,2),'Most of the group is dead or badly hurt: 2 of 4 units are here, 1 of them badly hurt. Current order defend. 0 observed goal hits.')
  says(told(0,0,{hurt=30,options={{phase='fire_wait'},{phase='defend'}},danger={position={x=2,y=0},seen=1900,source_class='gun'}}),
    'Most of the group is fit to fight: 4 of 4 units are here, 0 of them badly hurt. Fire burns where the group was hurt. '..
    'Recent incoming damage 0.5 seconds ago. Current order defend. 0 observed goal hits. A survivor reported gun fire here.')
  says(told(0,0,{hurt=120}),'Most of the group is fit to fight: 4 of 4 units are here, 0 of them badly hurt. No recent incoming damage. '..
    'Current order defend. 0 observed goal hits.')
  assert(not told(0,0,{danger={position={x=2,y=0},seen=100}}):find('survivor',1,true),'an old report was told')
  assert(not told(0,0,{danger={position={x=40,y=0},seen=1900}}):find('survivor',1,true),'a far report was told')
end
print('PASS the report of a fighting group leads with how much of it is fit and the fire before it')
