package.path='mod/?.lua;'..package.path
local obs=require('field.contact_map')
local combat=require('field.engagements')
local enemies={get_friend=function() return false end,get_cease_fire=function() return false end}
local friendly={}
game={forces={enemy=enemies,neutral={}}}
storage={}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
local surface={name='nauvis',index=1,peaceful_mode=false,get_tile=function() return {collides_with=function() return false end} end}
local function entity(i,kind,x)
  return {unit_number=i,name=kind,type=kind,position={x=x,y=0},health=100,destructible=true,
    valid=true,active=true,surface=surface,force=friendly}
end
local nest=entity(1,'unit-spawner',0)
nest.force,nest.name=enemies,'biter-spawner'
local drill,wall,radar=entity(2,'mining-drill',15),entity(3,'wall',6),entity(4,'radar',20)
local distant,neutral=entity(5,'electric-pole',130),entity(6,'electric-pole',21)
neutral.force=game.forces.neutral
surface.find_entities_filtered=function(q)
  if q.type=='radar' then return {radar} end
  for _,kind in ipairs(type(q.type)=='table' and q.type or {}) do
    if kind=='mining-drill' then return {drill,neutral} end
  end
  return {wall}
end
local targets=obs.model_targets(nest,45)
local by_id={}
for _,v in ipairs(targets) do by_id[v.id]=true end
assert(by_id[2] and by_id[3] and by_id[4] and not by_id[6], 'missing industrial/defensive choices or revealing neutral equipment')
assert(#obs.structures(nest,45)==1, 'baseline objective changed')
local scout=entity(7,'unit',130)
scout.force,scout.commandable=enemies,{spawner=nest}
scout.prototype={vision_distance=25}
local function report(tick)
  combat.report_contact({tick=tick,cause=scout,entity=distant,final_health=distant.health,final_damage_amount=3})
end
assert(not obs.confirmed(nest,distant), 'unobserved cross-map target')
report(100)
local entry=storage.fed_combat.nests[1]
local cards=require('field.bases').book(storage.fed_combat,entry.nest).cards
assert(#cards==1 and cards[1].id==distant.unit_number and not cards[1].entity, 'remote impact must store only a dated position')
local original=cards[1]
distant.position.x=135
assert(not obs.confirmed(nest,distant),'unobserved relocation leaked')
distant.position.x=130
distant.health=60
assert(original.health==100, 'unobserved health leaked')
report(200)
assert(#cards==1 and cards[1].seen==200 and cards[1].health==60, 'repeated observation not replaced')
assert(not obs.confirmed(nest,distant), 'a field report authorized a remote entity attack')
for i=1,12 do
  distant=entity(10+i,'electric-pole',130+i)
  report(200+i)
end
-- Thirteen equal reports: the notebook keeps the twelve nearest to its nest.
local kept={}
for _,card in ipairs(cards) do kept[card.id]=true end
assert(#cards==12 and cards[1].id==21 and kept[5] and not kept[22], 'unbounded scout memory')
scout.position={x=0,y=0}
distant=entity(40,'electric-pole',130)
report(400)
assert(cards[1].id==21,'out-of-sight event became intelligence')
local barrier=entity(31,'wall',-18)
local hostile_turret=entity(32,'ammo-turret',18)
surface.find_entities_filtered=function(q)
  assert(q.radius==36 and q.limit<=32)
  return {barrier,hostile_turret}
end
local grid=obs.grid(nest,radar.position)
assert(grid[3]:sub(2,2)=='#' and grid[3]:sub(3,3)=='G' and grid[3]:sub(4,4)=='T')
local distant_grid=obs.grid(nest,distant.position)
assert(distant_grid[3]:sub(4,4)=='!' and distant_grid[1]=='?????')
-- Drive the real planner in two save branches. An old save might hold a
-- now-invalid remote LuaEntity: migrating must not even access that handle.
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local budget=require('campaign.wave_budget')
require('field.recruitment').capacity=function() return 2 end
-- A lead takes the normal raid capacity of the origin's sources.
require('campaign.front_recruits').capacity=function() return 2,{} end
surface.find_entities_filtered=function() return {} end
local function branch(demolish,legacy,tick,repair_window)
  storage={fed_generation=1,fed_link={roles={operation='ready'},pending={},outbox={},session='test'},fed_director=budget.new(0)}
  local e=entity(30,'mining-drill',120)
  scout.position={x=118,y=0}
  combat.on_spawned{spawner=nest}
  local home=storage.fed_combat.nests[1]
  if legacy then
    home.contacts={{id=30,x=120,y=0,seen=100,health=95,entity=setmetatable({},{
      __index=function() error('migration consulted a remote entity') end})}}
    -- A 0.2 save migrates its hit list on the configuration change.
    game.tick=tick
    require('field.intelligence').migrate(storage.fed_combat)
    assert(not home.contacts,'the 0.2 hit list survived its migration')
  else
    combat.report_contact{entity=e,cause=scout,tick=100}
  end
  if demolish then e.valid=false end
  if repair_window then
    require('field.bases').book(storage.fed_combat,home.nest).approved={target=30,goal={x=120,y=0},position={x=105,y=0},side='west',shape='wall',seen=110}
    storage.fed_combat.repair_windows={{x=165,y=0,surface=surface.index,expires=600}}
  end
  local actual={}
  bridge.request=function(role,_,_,_,_,_,options)
    assert(role=='operation')
    for _,v in ipairs(options) do
      assert(not v.target,'hidden structure became a direct entity target')
      actual[#actual+1]=v.id..'/'..v.label..'/'..(v.position and v.position.x or '-')
    end
    return true
  end
  planner.model_operation({difficulty='medium',model_missions=true,recruit_limit=2,alternate_route=true,recon_open=true},
    tick,{brain='off',difficulty='medium'})
  return table.concat(actual,';')
end
for _,legacy in ipairs{true,false} do
  local fresh=branch(false,legacy,180)
  local old=branch(false,legacy,3780)
  assert(fresh:find('lead:1:30') and old:find('search:1:30'),'missing position-only fresh or ageing mission')
  assert(fresh==branch(true,legacy,180) and old==branch(true,legacy,3780),'unseen demolition changed planner options')
end
assert(not branch(false,false,180,true):find('lead:1:30'),'approach waypoint bypassed the target repair window')
print('PASS observed industrial targets, defensive works, bounded scout contacts and expiry')
