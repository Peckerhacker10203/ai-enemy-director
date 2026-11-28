local fixture=dofile('qa/lua/front_fixture.lua')
local contacts=require('field.contact_map')
local combat=require('field.engagements')
local planner=require('campaign.operation_planner')
local budget=require('campaign.wave_budget')

local function scene(covered,brain,without_radar)
  local f=fixture()
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  if encode_target_packet then
    local record=helpers.table_to_json
    helpers.table_to_json=function(p) record(p);return encode_target_packet(p) end
  end
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
  for i=1,15 do f.guard(nest,'small-biter') end
  local radar=f.entity('radar','radar',-21,0,f.player)
  radar.valid=not without_radar
  local factory=f.entity('assembling-machine','assembling-machine-2',21,0,f.player)
  factory.status=defines.entity_status.working
  local hidden=f.entity('lab','lab',100,0,f.player)
  f.entity('reactor','nuclear-reactor',1,0,f.enemy)
  for i=1,2 do
    local turret=f.entity('ammo-turret','gun-turret',covered=='factory' and 24 or -24,i*4,f.player)
    turret.prototype.attack_parameters={range=18}
  end
  local tick=600
  local targets=contacts.model_targets(nest,tick)
  local safer=covered=='factory' and radar or factory
  assert(targets[1].entity==safer,'weaker observed side must lead regardless of facility type')
  local stale={id=hidden.unit_number,entity=hidden,seen=0,x=100,y=0}
  for _,v in ipairs(contacts.model_targets(nest,901,{stale})) do
    assert(v.entity~=hidden and v.entity.force==f.player,'stale or friendly target offered')
  end
  local options={brain=brain and 'fixture' or 'off',difficulty='nightmare',experience=true,
    economy={start_credits=90,credit_cap=90,recruit_max=12,max_fronts=3}}
  local rules=budget.rules(options)
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  storage.fed_director.maturity=100
  storage.fed_link.roles.brain=brain and 'ready' or 'off'
  game.tick=tick
  local offer=assert(budget.offer(storage.fed_director,rules,tick,0,false))
  planner.model_operation(offer,tick,options)
  local role=brain and 'plan' or 'operation'
  local request
  for _,p in ipairs(f.packets) do if p.kind=='observe' and p.role==role then request=p end end
  assert(request,'missing actual '..role..' request')
  local prefix=brain and 'focus:' or 'raid:'..nest.unit_number..':'
  local labels={}
  for _,v in ipairs(request.options) do labels[v.id]=v.label end
  local function option(entity) return labels[prefix..entity.unit_number] end
  assert(option(factory) and option(factory):find('production',1,true),'factory class missing from '..role)
  assert(option(factory):find(covered=='factory' and 'High-risk attack.' or 'Low-risk attack.',1,true),'incorrect factory cover')
  if radar.valid then
    assert(option(radar) and option(radar):find(covered=='radar' and 'High-risk attack.' or 'Low-risk attack.',1,true),'missing radar comparison')
  else assert(not option(radar),'absent radar offered') end
  assert(not option(hidden),'unseen target reached model')
  if save_target_request then save_target_request(covered,role,without_radar==true,request,safer.unit_number) end
end

for _,brain in ipairs{false,true} do
  scene('radar',brain,false)
  scene('factory',brain,false)
  scene('radar',brain,true)
end
do
  local f=fixture()
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local belt=f.entity('transport-belt','transport-belt',5,0,f.player)
  local modded=f.entity('simple-entity-with-owner','test-mod-process-vessel',8,0,f.player)
  prototypes={get_entity_filtered=function() return {belt.prototype,modded.prototype} end}
  for _,e in ipairs{belt,modded} do e.prototype.type=e.type;e.prototype.is_building=true end
  local counts={}
  for _,v in ipairs(contacts.model_targets(nest,600)) do counts[v.id]=true end
  assert(counts[belt.unit_number] and counts[modded.unit_number],'missing fallback structures with no radar or industry')
  for i=1,20 do local b=f.entity('transport-belt','transport-belt',i,1,f.player);b.prototype=belt.prototype end
  local plant=f.entity('assembling-machine','chemical-plant',27,0,f.player)
  assert(contacts.model_targets(nest,601)[1].entity==plant,'belt saturation hid valuable production')
end
print('PASS local industry, mirrored fire coverage, no radar, stale reports and real decision requests')
