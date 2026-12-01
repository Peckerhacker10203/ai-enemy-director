local planner=require('campaign.operation_planner')
local session=require('inference.map_session')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
local map={name='nauvis',index=1,is_chunk_generated=function() return false end}
local nest={name='biter-spawner',type='unit-spawner',unit_number=1,valid=true,active=true,
  position={x=0,y=0},surface=map,force=enemy}
local radar={name='radar',type='radar',unit_number=10,valid=true,destructible=true,
  health=200,position={x=15,y=0},surface=map,force={}}
local local_units={}
for i=1,8 do local_units[i]={name='small-biter',type='unit',unit_number=30+i,valid=true,active=true,
  commandable={spawner=nest},ai_settings={join_attacks=true},force=enemy} end
function map.find_entities_filtered(q)
  if q.type=='radar' then return {radar} end
  if q.type=='unit' then return local_units end
  return {}
end
game={forces={enemy=enemy,neutral={}}}
local actions,reply={},nil
session.request=function(role,group,_,tick)
  actions[#actions+1]={role=role,tick=tick}
  return true
end
session.take=function(role)
  if role=='operation' then local next_reply=reply;reply=nil;return next_reply end
end
local options={difficulty='medium',brain='off',experience=false}
local rules=budget.rules(options)
-- Every attack is a commanded wave (spec 5.2.12): the menu Liquid waits on
-- here offers a colony job of the nest, whose label shows what the nest sees.
local colonies=require('campaign.colonies')
local propose,valid=colonies.propose,colonies.valid
colonies.propose=function(_,n)
  return {{id='supply:1:9',label='Supply a daughter past the radar at '..radar.health..' HP',kind='colony',nest=n}}
end
colonies.valid=function() return true end
local function reset()
  storage={fed_generation=1,fed_link={session='first',roles={operation='ready'},pending={}}}
  storage.fed_director=budget.new(0,rules)
  combat.on_spawned{spawner=nest}
  radar.health=200
  actions={}
end
local function poll(tick,choice)
  game.tick=tick
  reply=choice
  planner.model_operation(budget.offer(storage.fed_director,rules,tick,0,false),tick,options)
end
reset()
local recovery_offer=assert(budget.offer(storage.fed_director,rules,600,0,false))
recovery_offer.defense_only,recovery_offer.model_missions=true,true
planner.model_operation(recovery_offer,600,options)
assert(storage.fed_combat.raid_reviews[1].defense_only==1,'unexplained logistics-only planning window')
reset()
poll(600);poll(615,'wait');poll(660)
local reasons=assert(storage.fed_combat.raid_reviews,'missing planning window diagnostics')
assert(reasons[#reasons].scans>0,'the planning window was not scanned')
assert(reasons[#reasons].menus==1 and reasons[#reasons].explicit_hold==1,'submitted and held menus must be distinct')
assert(#actions==1,'unchanged menu immediately reopened after an explicit wait')
poll(1200);assert(#actions==1)
poll(1260);assert(#actions==2,'deferred menu did not reopen within ten seconds plus planner cadence')
poll(1275,'wait')
radar.health=80
poll(1320);assert(#actions==3,'new confirmed damage failed to wake Liquid')
poll(1335,'wait')
radar.health=200
poll(1380);assert(#actions==3,'returning to a recently declined menu requested it again')
assert(combat.on_damage{entity=nest,cause=radar,final_damage_amount=1,tick=1390})
poll(1440);assert(#actions==4,'a newly observed threat was suppressed')
poll(1455,'wait')
storage.fed_generation=2
poll(1500);assert(#actions==5,'old rules suppressed new generation')
poll(1515,'wait')
storage.fed_link.session='second'
poll(1560);assert(#actions==6,'old wait leaked into a new host session')
poll(1575,'wait')
options.brain='qa'
poll(1620);assert(actions[#actions].role=='plan','Liquid wait blocked an independent Mother Brain request')
options.brain='off'
reset()
poll(600);poll(840)
assert(#actions==2,'missing answer was interpreted as explicit wait')
reset()
for tick=600,4200,60 do
  local count=#actions
  poll(tick)
  if #actions>count then poll(tick+15,'wait') end
end
assert(#actions==6,'repeated explicit waits did not keep a one-minute quiet scene bounded')
colonies.propose,colonies.valid=propose,valid
print('PASS Liquid wait interval, observed changes, threat, generation, session, strategy and timeout')

-- Replay the four available guards from the November Nauvis playtest.
reset()
options={difficulty='nightmare',brain='remote',experience=false,economy={}}
rules=budget.rules(options)
storage.fed_director=budget.new(0,rules)
nest.health=200
local attacker={type='character',name='character',unit_number=30,valid=true,destructible=true,
  health=63,position={x=4,y=0},force=radar.force,surface=map}
for i=#local_units,6,-1 do table.remove(local_units,i) end
local requests={}
session.request=function(role,group,generation,tick,ttl,state,options)
  requests[#requests+1]={role=role,state=state,options=options}
  return true
end
local function hit(tick,damage)
  nest.health=nest.health-damage
  assert(combat.on_damage{entity=nest,cause=attacker,final_damage_amount=damage,tick=tick})
end
hit(601,7);hit(620,11)
poll(660)
local offer=requests[#requests]
assert(offer and offer.role=='operation' and offer.state:find('18 damage',1,true),
  'sustained observed nest damage was not sent directly to Liquid')
assert(offer.state:find('182 HP',1,true) and offer.state:find('4 available',1,true),'missing visible health and available defenders')
assert(#offer.options==3 and offer.options[1].id=='defend:1:30' and offer.options[2].id=='screen:1:30' and offer.options[3].id=='wait')
poll(675,'wait')
local prior=#requests
poll(720)
assert(#requests==prior,'elapsed time woke Liquid without a new shot')
hit(735,17);poll(780)
assert(requests[#requests].state:find('17 more damage',1,true),'consequence of holding reserve was lost')
local launched
combat.defend=function(_,r,_,n,e)
  launched={n,e,r.recruit_limit}
  return 100,r.recruit_limit
end
poll(795,'screen:1:30')
assert(launched and launched[1]==nest and launched[2]==attacker and launched[3]==2,
  'screen did not deploy the offered smaller group')
hit(820,1);hit(825,2);poll(840)
attacker.position.x=60;launched=nil
poll(855,'defend:1:30')
assert(not launched,'stale alarm sent troops beyond the observed nest perimeter')
-- Two players can keep adjacent nests under fire in the same 6-second window.
-- Updating the second nest must not erase the first nest's damage evidence.
local other={name='biter-spawner',type='unit-spawner',unit_number=2,valid=true,active=true,
  health=300,position={x=5,y=3},surface=map,force=enemy}
reset()
attacker.position.x=4;nest.health=200
hit(601,7)
assert(combat.on_damage{entity=other,cause=attacker,final_damage_amount=90,tick=609})
hit(620,11);poll(660)
assert(requests[#requests].role=='operation' and requests[#requests].state:find('18 damage',1,true),
  'alternating nest alarms discarded or combined local damage')
local old_request_count=#requests
hit(1000,1);poll(1020)
assert(#requests>old_request_count and not (requests[#requests].state or ''):find('18 damage',1,true),
  'expired assault burst was reused')
print('PASS observed ongoing damage, immediate Liquid response, consequence of waiting, affordable partial defence and stale choice')

-- Three reserve guards at the donor are never available for a neighboring alarm.
local colony_guard_bonus=0
require('campaign.colonies').garrison=function(n) return n==other and colony_guard_bonus or 0 end
combat.defend=function(_,r,_,n,e,_,protected)
  launched={nest=n,target=e,paid=r.recruit_limit,protected=protected}
  return 102,r.recruit_limit
end
local original_scan=map.find_entities_filtered
local guards={}
local function guarded_alarm(count)
  reset();requests={};launched=nil
  attacker.position.x=4;other.position={x=30,y=0};nest.health=200
  other.active=true;colony_guard_bonus=0
  options.brain='off'
  combat.on_spawned{spawner=other}
  guards={}
  for i=1,count do guards[i]={name='small-biter',unit_number=50+i,valid=true,active=true,
    commandable={spawner=other},ai_settings={join_attacks=true},force=enemy} end
  map.find_entities_filtered=function(q)
    if q.type=='unit-spawner' then return {other,nest} end
    if q.type=='unit' then return q.position==other.position and guards or {} end
    return original_scan(q)
  end
  hit(601,7);hit(620,11)
end
local help='relieve:1:2:30'
local function offered_relief()
  for _,packet in ipairs(requests) do
    for _,op in ipairs(packet.options) do if op.id==help then return packet end end
  end
end
guarded_alarm(3);poll(660);assert(not offered_relief(),'sent the standing garrison')
guarded_alarm(7);colony_guard_bonus=2;guards[7].commandable.parent_group={}
poll(660)
local neighbors=offered_relief()
assert(neighbors and #neighbors.options==2 and neighbors.options[2].id=='wait',
  'empty nest failed to offer a single visible surplus donor alongside waiting')
poll(675,help)
assert(launched and launched.paid==1 and launched.protected==5 and launched.nest==other
  and launched.target==attacker,'borrowed defended or already committed animals')
guarded_alarm(7);poll(660);other.position.x=45;poll(675,help)
assert(not launched,'a neighbor attacked beyond its own observation range')
guarded_alarm(7);poll(660);poll(1020,help)
assert(not launched,'a neighbor launched on an expired alarm')
guarded_alarm(7);poll(660);assert(combat.on_damage{entity=other,cause=attacker,final_damage_amount=7,tick=661})
poll(675,help);assert(not launched,'a different nest alarm accepted old reinforcements')
guarded_alarm(7);poll(660);assert(combat.on_damage{entity=other,cause=attacker,final_damage_amount=7,tick=661})
hit(662,1);poll(675,help);assert(not launched,'an interrupted alarm revived a response to its earlier episode')
guarded_alarm(7);poll(660);guards[1].commandable.parent_group={};poll(675,help)
assert(not launched,'a changed donor roster sent fewer animals than promised')
print('PASS neighboring reserve visibility, real availability, garrison, ownership and alarm expiry')
