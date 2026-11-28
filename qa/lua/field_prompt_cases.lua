-- Generate new release-test inputs by capturing the actual Lua model requests.
-- The expected action never enters the game observation or the model request.
package.path='mod/?.lua;'..package.path
local bridge=require('inference.map_session')
local combat=require('field.engagements')
local rally=require('field.battle_rally')
local colonies=require('campaign.colonies')
local sites=require('campaign.colony_sites')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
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
local function op(cost,alive,injured,hits,age)
  local g=group(alive,injured)
  local target={valid=true,health=100,destructible=true,name='radar',type='radar',surface=surface,force=player,
    unit_number=alloc(),position={x=15,y=0}}
  return {id=g.unique_id,group=g,scout=g.members[1],nest=site(),objective=target,objective_id=target.unit_number,
    cost=cost,hits=hits,deaths=cost-alive,damage=hits*4,origin={x=0,y=0},destination=target.position,
    phase='objective',kind='objective',model=true,battle={last_hurt=age and tick-age},started=1000,
    route_checked=true,retry_intercept=0,generation=1,sector='nauvis/0,0',samples={}}
end

local rules={reserve=true,alternate_route=false,front_limit=2,chase_ticks=120}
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

local breaches={{6,6,0,4,210,'exploit_gap'},{6,3,3,0,8,'gap_watch'},
    {5,2,2,0,14,'gap_watch'},{5,5,0,7,false,'exploit_gap'}}
-- Additional cases change wounds, progress and incoming damage independently.
-- Only the benchmark reader sees the expected actions.
if probe_front_size then
  for _,case in ipairs{{60,58,2,6,170,'exploit_gap'},{60,25,18,0,195,'gap_watch'},
      {60,57,1,9,15,'exploit_gap'},{60,52,45,0,5,'gap_watch'}} do
    breaches[#breaches+1]=case
  end
end
for i,v in ipairs(breaches) do
  reset('gap',i,v[6])
  local scale=probe_front_size and probe_front_size/v[1] or 1
  local paid,alive,wounded=math.floor(v[1]*scale),math.floor(v[2]*scale),math.floor(v[3]*scale)
  local rear=math.max(1,math.floor(scale))
  local a=op(paid,alive-rear,math.max(0,wounded-rear),v[4],v[5])
  local reserve=group(rear,math.min(rear,wounded))
  a.deaths=paid-alive
  a.phase,a.choice_id='gap_watch','gap_watch'
  a.battle.reserve={id=reserve.unique_id,group=reserve}
  a.battle.breach_deadline=tick+180
  a.battle.gap={x=4,y=0}
  a.battle.forward={x=1,y=0}
  a.battle.gap_watch={x=0,y=0}
  a.battle.wall={valid=false}
  storage.fed_combat={operations={[a.id]=a},index={},nests={}}
  combat.update(tick,rules)
end

-- Each frontline is a real eligible operation in the release stage of the
-- production rendezvous. All paid members are physically at their meeting point.
for i,v in ipairs({
    {{4,4,0,2,220},{5,5,0,3,false},'advance'},
    {{4,1,1,0,6},{5,2,2,0,10},'recall'},
    {{6,3,2,0,9},{4,1,1,1,4},'recall'},
    {{6,5,0,5,180},{4,4,0,2,260},'advance'}}) do
  reset('rendezvous',i,v[3])
  local function formation(row)
    local scale=probe_front_size and probe_front_size/row[1] or 1
    return op(math.floor(row[1]*scale),math.floor(row[2]*scale),math.floor(row[3]*scale),row[4],row[5])
  end
  local a,b=formation(v[1]),formation(v[2])
  a.phase,b.phase='rally','rally'
  local p={x=0,y=0}
  local operations={[a.id]=a,[b.id]=b}
  local meeting={ids={a.id,b.id},points={[a.id]=p,[b.id]=p},gather=true,
    expires=tick+120,session='holdout',generation=1}
  if probe_front_size then
    local c=formation(v[1])
    c.phase='rally'
    operations[c.id],meeting.ids[3],meeting.points[c.id]=c,c.id,p
  end
  rally.update({operations=operations,rally=meeting},tick,rules)
end
assert(#reports==8+#breaches,'every independent situation must yield exactly one production request')
for _,report in ipairs(reports) do
  if report.scene=='wounded' and report.variant==2 then
    assert(report.state:find('No fit carriers remain',1,true),'a fully wounded convoy must identify its loss of capability')
  end
  if report.scene=='gap' and report.variant==1 then
    assert(report.state:find('No recent incoming damage',1,true),'stale fire described like a current threat')
    assert(report.state:find('radar',1,true),'breach order lacks its actual mission objective')
  end
end
return reports
