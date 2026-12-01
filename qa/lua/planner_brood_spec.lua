-- Every attack is a commanded wave (spec 5.2.12): the planner's paid clutch
-- for a raid its nest could not field retired with the raids. A funded nest
-- with only its garrison is offered none and buys none.
local planner=require('campaign.operation_planner')
local combat=require('field.engagements')
local bridge=require('inference.map_session')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local contacts=require('field.contact_map')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end,
  get_evolution_factor=function() return .7 end}
local human={index=1,recipes={["gun-turret"]={enabled=true}}}
prototypes={entity={["gun-turret"]={attack_parameters={range=18}},["fed-reserve-spitter"]={attack_parameters={range=14}},
  ["small-biter"]={collision_mask={layers={player=true}}}}}
local map={name='nauvis',index=1,get_tile=function() return {collides_with=function() return false end} end}
local nest={name='biter-spawner',type='unit-spawner',valid=true,active=true,force=enemy,
  unit_number=4,position={x=0,y=0},surface=map,health=100}
local radar={name='radar',type='radar',valid=true,destructible=true,health=250,max_health=250,
  unit_number=7,position={x=12,y=0},force=human,surface=map}
function map.find_entities_filtered(q)
  return q.type=='radar' and {radar} or {}
end
game={tick=600,forces={enemy=enemy,player=human,neutral={}},surfaces={nauvis=map}}
storage={fed_generation=1,fed_link={roles={operation='ready'},session='t',pending={}}}
local opts={difficulty='medium',brain='off',experience=true,economy={}}
local rules=budget.rules(opts)
rules.model_missions=true
storage.fed_director=budget.new(0,rules)
combat.on_spawned{spawner=nest}
assert(brood.record({sector=contacts.sector(radar.position),front=contacts.front_key(nest,radar),
  objective='radar',target_id=6,started=1,melee=8,ranged=0,dead_melee=5,dead_ranged=0,cost=8,
  damage=100,max_health=250,observed=true},300))
local selected,seen
bridge.request=function(role,group,generation,tick,lifetime,state,choices)
  if role=='operation' then seen=choices end
  return true
end
bridge.take=function(role)
  if role=='operation' then local reply=selected;selected=nil;return reply end
end
local offer=assert(budget.offer(storage.fed_director,rules,600,0,false))
planner.model_operation(offer,600,opts)
-- The raid's paid clutch was this nest's only option, so no question is asked.
assert(not seen,'a nest without fighters was asked')
local credits=storage.fed_director.credits
selected='incubate-ranged'
planner.model_operation(offer,615,opts)
assert(storage.fed_director.credits==credits and brood.status(nil,nil,615).queued==0,'a raid clutch was bought')
print('PASS funded planning offers no raid clutch')
