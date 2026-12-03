-- Generate new release-test inputs by capturing the actual Lua model requests.
-- The expected action never enters the game observation or the model request.
package.path='mod/?.lua;'..package.path
local bridge=require('inference.map_session')
local colonies=require('campaign.colonies')
local sites=require('campaign.colony_sites')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local surface={name='nauvis',index=1,find_entities_filtered=function() return {} end,
  entity_prototype_collides=function() return false end}
game={forces={enemy=enemy,neutral={}},surfaces={nauvis=surface},map_settings={enemy_expansion={enabled=true}}}
defines={command={attack=1,go_to_location=2},distraction={none=0}}
local tick=1805
local reports={}
local scene,variant,reference
function bridge.request(role,group,generation,t,ttl,state,options)
  assert(#options==2)
  reports[#reports+1]={role=role,scene=scene,variant=variant,expected=reference,state=state,options=options,ttl=ttl}
  return true
end
bridge.cancel=function() end
bridge.take=function() end
local function reset(name,index,expected)
  scene,variant,reference=name,index,expected
  storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready'},session='holdout'}}
end
local seq=10
local function alloc() seq=seq+1; return seq end
local function group(alive,injured)
  local g={valid=true,unique_id=alloc(),is_script_driven=true,members={},surface=surface,force=enemy}
  for i=1,alive do
    local u={unit_number=alloc(),valid=true,position={x=0,y=0},commandable={parent_group=g},surface=surface,
      force=enemy,type='unit',name='small-biter',health=i<=injured and 10 or 90,max_health=100,
      prototype={vision_distance=30,speed=.2}}
    u.get_health_ratio=function() return u.health/u.max_health end
    g.members[i]=u
  end
  return g
end
local function site()
  return {valid=true,active=true,unit_number=alloc(),name='biter-spawner',type='unit-spawner',force=enemy,
    position={x=0,y=0},surface=surface}
end
local rules={reserve=true,alternate_route=false,front_limit=2}
for i,v in ipairs({
    {'supply',2,1,0,1,'continue'},{'supply',2,2,2,1,'retreat'},
    {'settle',4,3,3,3,'retreat'},{'settle',4,4,1,3,'continue'}}) do
  reset('wounded',i,v[6])
  local n=site()
  local e=sites.get(n)
  local g=group(v[3],v[4])
  local m={id=g.unique_id,group=g,origin=e.id,p={x=50,y=0},cost=v[2],phase='out',members={},
    spec={job=v[1],min_count=v[5]},deadline=tick+1000,sector='nauvis/0,0'}
  for _,u in ipairs(g.members) do m.members[u.unit_number]=true end
  sites.state().missions[m.id]=m
  colonies.update(tick,rules)
end

assert(#reports==4,'every independent situation must yield exactly one production request')
for _,report in ipairs(reports) do
  if report.scene=='wounded' and report.variant==2 then
    assert(report.state:find('No fit carriers remain',1,true),'a fully wounded convoy must identify its loss of capability')
  end
end
return reports
