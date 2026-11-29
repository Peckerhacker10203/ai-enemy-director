-- Observe the ordinary operation packet after the map applies its wire budget.
local f=dofile('qa/lua/front_fixture.lua')()
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local plan=require('campaign.operation_planner')
storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
combat.on_spawned{spawner=nest}
for i=1,14 do f.guard(nest,'small-biter') end
if holdout then
  for i=1,11 do f.entity('tree','tree-02',85,i,f.enemy) end
end
local side=mirror and -1 or 1
local power,ammo
local function panel()
  if defended=='idle-changed' then return f.entity('assembling-machine','assembling-machine-2',0,side*24,f.player) end
  if holdout then return f.entity('generator','steam-engine',0,side*24,f.player) end
  return f.entity('solar-panel','solar-panel',side*22,0,f.player)
end
local function factory()
  if holdout then return f.entity('assembling-machine','assembling-machine-2',0,-side*22,f.player) end
  return f.entity('assembling-machine','assembling-machine-2',-side*22,0,f.player)
end
if mirror then ammo=factory();power=panel() else power=panel();ammo=factory() end
local product=holdout and 'explosive-rocket' or 'firearm-magazine'
ammo.status=defines.entity_status.working
ammo.get_recipe=function() return {products={{name=product,type='item'}}} end
prototypes={item={[product]={type='ammo'}},get_entity_filtered=function()return {}end}
if defended=='power' or defended=='ammo' then
  local sign=defended=='power' and side or -side
  for i=1,2 do
    local gun=holdout and f.entity('electric-turret','laser-turret',i*4,sign*25,f.player)
      or f.entity('ammo-turret','gun-turret',sign*25,i*4,f.player)
    gun.prototype.attack_parameters={range=16}
  end
elseif defended=='both-guarded' then
  for _,sign in ipairs{-1,1} do
    for i=1,3 do
      local gun=f.entity('electric-turret','laser-turret',i*2,sign*26,f.player)
      gun.prototype.attack_parameters={range=19}
    end
  end
elseif defended=='idle-changed' then power.status=17
elseif defended=='scout' or defended=='reserve' then
  power.position={x=100,y=80};ammo.position={x=-100,y=80}
end
local options={brain='off',difficulty='nightmare',experience=true,economy={start_credits=90,credit_cap=90,recruit_max=6}}
local rules=budget.rules(options)
rules.model_missions=true
storage.fed_director=budget.new(0,rules)
storage.fed_director.maturity=100
storage.fed_director.recon_credits=1
helpers.table_to_json=function(payload)
  if payload.kind=='observe' then capture(payload) end
  return encode(payload)
end
if defended=='reserve' then
  storage.fed_link.plan={id='reserve',reference='test-reserve',author='mother-brain',sector='nauvis/0,0',
    reserve_floor=89,expires=1800,enforced_until=1800,generation=1}
end
plan.model_operation(assert(budget.offer(storage.fed_director,rules,600,0,false)),600,options)
if defended=='reserve' then return 'wait' end
if defended=='scout' or defended=='both-guarded' then return 'scout:'..nest.unit_number..':0:1' end
return 'raid:'..nest.unit_number..':'..((defended=='power' or defended=='idle-changed') and ammo.unit_number or power.unit_number)
