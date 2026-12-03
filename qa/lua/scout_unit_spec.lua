-- The scout brood: a harmless recon unit at every tier. It needs no human
-- counter, never serves raids, leads, defense or colony jobs, and scans its
-- full 40-tile vision.
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local units=require('campaign.brood_units')
local roles=dofile('qa/lua/roles_fixture.lua')

prototypes=roles.install{entity={}}
for tier=1,5 do
  local name='fed-scout-biter-'..tier
  assert(units.is_scout(name) and units.role(name)=='recon',name..' is a recon unit')
  equal(units.branch(name),nil,name..' needs no fairness branch')
  equal(units.row(name).price,1,name..' costs one recon credit')
end
assert(not units.is_scout('small-biter') and not units.is_scout('fed-runner-biter-3') and not units.is_scout('biter-spawner'))
assert(not units.is_scout('fed-scout-biter'),'the 0.20 scout name is retired')
local function animal(name,vision,x) return {type='unit',name=name,unit_number=60,position=point(x or 0),valid=true,
  active=true,health=15,prototype={vision_distance=vision}} end
equal(units.sight(animal('fed-scout-biter-1',40)),40,'a scout scans its full vision')
equal(units.sight(animal('fed-scout-biter-5',40)),40,'a tier-5 scout scans its full vision')
equal(units.sight(animal('small-biter',40)),36,'every other unit keeps the 36-tile scan cap')
equal(units.sight(animal('small-biter',30)),30,'a short-sighted unit scans its own vision')
print('PASS scout tiers and personal sight')

-- A sighting 38 tiles away lies inside a scout's view and beyond any other unit's scan.
local intel=require('field.intelligence')
local contacts=require('field.contact_map')
local purpose=require('field.target_purpose')
do
  local observer,things
  local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
  local player={index=1}
  game={forces={enemy=enemy,player=player,neutral={}}}
  prototypes=roles.install{entity={['small-biter']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1,no_power=2},command={attack=1,go_to_location=2}}
  local surface={name='nauvis',index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,get_pollution=function() return 10 end,
    get_tile=function() return {collides_with=function() return false end} end}
  surface.find_entities_filtered=function(q)
    if observer then
      assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=observer.prototype.vision_distance,
        'Scout queried beyond personal sight')
    end
    local kinds={}
    for _,k in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[k]=true end
    local result={}
    for _,e in ipairs(things) do
      if e.valid and kinds[e.type] and dist(e.position,q.position)<=q.radius^2 then result[#result+1]=e end
    end
    return result
  end
  local n={name='biter-spawner',type='unit-spawner',unit_number=40,surface=surface,valid=true,active=true,
    force=enemy,position=point(0),prototype={vision_distance=36}}
  local rules={difficulty='medium',alternate_route=true,experience=true}
  local function building(kind,id,x,y,prototype)
    return {type=kind,name=kind,surface=surface,force=player,unit_number=id,position=point(x,y),valid=true,
      active=true,destructible=true,health=300,max_health=300,prototype=prototype or {is_building=true}}
  end
  local function trip(name)
    storage={}
    local machine=building('assembling-machine',101,86)
    local gun=building('ammo-turret',102,86,5,{is_building=true,attack_parameters={range=9}})
    things={machine,gun}
    local s={nests={{id=40,nest=n}},index={[40]=1}}
    require("field.bases").migrate(s)
    local spec
    for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=='scout' then spec=v end end
    assert(spec and spec.position.x==48 and spec.position.y==0,'Expected an outbound scout waypoint at x=48')
    local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1}
    intel.begin(s,op,0)
    local u=animal(name,40,48)
    u.surface,u.force=surface,enemy
    op.scout=u
    observer=u
    local turn=intel.step(s,op,u,60,true,rules)
    observer=nil
    assert(turn and turn.position and dist(turn.position,n.position)==0,'An arrival scan should send the walker home')
    return op.field_notes,machine,gun
  end
  local notes,machine,gun=trip('fed-scout-biter-1')
  local card=notes.cards[1]
  assert(card and card.id==machine.unit_number,'A scout should card the machine 38 tiles away')
  assert(card.front~='unknown' and card.guns==1,'A scout should read the gun covering that machine')
  assert(#notes.defenses==1 and notes.defenses[1].id==gun.unit_number and notes.defenses[1].reach==9,
    'A scout should bring the covering gun home as a dated defense sighting')
  notes=trip('small-biter')
  assert(#notes.cards==0 and #notes.defenses==0,'An ordinary unit with equal vision still scans only 36 tiles')
  local scout,biter=animal('fed-scout-biter-1',40),animal('small-biter',40)
  equal(contacts.covered(scout,point(38),{}),false,'a scout sees an open leg 38 tiles long')
  equal(contacts.covered(biter,point(38),{}),true,'beyond its 36-tile scan an ordinary unit cannot prove a leg open')
  local drill={type='mining-drill',status=defines.entity_status.working,mining_target={valid=true,position=point(38),
    prototype={mineable_properties={products={{type='fluid',name='crude-oil'}}}}}}
  equal(purpose.observe(drill,scout),4,'a scout sees the oil a drill 38 tiles away extracts')
  assert(purpose.observe(drill,biter)~=4,'an ordinary unit cannot see that resource')
end
print('PASS a scout scans 40 tiles, others stay capped at 36')

-- A stocked scout waiting at its nest is never recruited; a runner in the same state is.
local groups=require('field.recruitment')
local enemy={index=2,get_evolution_factor=function() return 0 end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local nest={force=enemy,unit_number=7,valid=true}
defines={command={stop=1,wander=2,compound=3},distraction={none=0,by_enemy=1}}
storage={fed_brood={stock={},stock_size=0,local_count={},scout_jobs={},assault_jobs={}}}
local function stocked(name,number)
  local u={valid=true,name=name,unit_number=number,force=enemy,active=true,ai_settings={join_attacks=true},commandable={}}
  u.commandable.set_command=function(c) u.commandable.command=c end
  u.destroy=function() u.valid=false end
  storage.fed_brood.stock[number]={unit=u,origin=nest.unit_number,home=nest}
  storage.fed_brood.stock_size=storage.fed_brood.stock_size+1
  storage.fed_brood.local_count[nest.unit_number]=(storage.fed_brood.local_count[nest.unit_number] or 0)+1
  units.wait_at_nest(u)
  return u
end
local runner,scout=stocked('fed-runner-biter-3',11),stocked('fed-scout-biter-1',12)
local fair={['runner-3']=true}
assert(groups.eligible(runner,nest,nil,fair),'a waiting runner can join a raid')
assert(not groups.eligible(scout,nest,nil,fair),'a waiting scout never joins a raid, lead or colony job')
assert(not groups.eligible(scout,nest,{valid=true},fair),'a waiting scout never joins a defense')
print('PASS recruitment rejects scouts')

-- Without any human counter weapon, no fighting role unit is fielded. Scouts
-- deal no damage and have no branch.
local tech=require('campaign.brood_technology')
local player={index=1,recipes={}}
game={tick=100,forces={enemy=enemy,player=player,neutral={}},players={{force=player}},print=function() end,
  surfaces={nauvis={get_property=function() return 1000 end,map_gen_settings={autoplace_controls={}}}}}
settings={global={['fed-difficulty']={value='hard'}}}
prototypes=roles.install{entity={},mod_data={['fed-nauvis-counter-supply']={data={schema=2,rules={},counters={}}}}}
tech.invalidate()
local allowed=tech.allowed(enemy,true)
for _,branch in ipairs{'runner-1','tank-1','swarm-1','artillery-1','runner-3'} do
  assert(not allowed[branch],'an unarmed defender allows '..branch)
end
assert(not allowed.stagger and not allowed['breach-reserve'],'an unarmed defender allows a manoeuvre')
enemy.get_friend=function() return true end
tech.invalidate()
equal(next(tech.allowed(enemy,true)),nil,'with no hostile faction nothing is fielded')
print('PASS scouts need no counter supply')

-- Fairness pruning retires the uncounterable runner and keeps the stocked scout.
local brood=require('campaign.brood')
enemy.get_friend=function() return false end
tech.invalidate()
brood.update(200)
assert(not runner.valid and storage.fed_brood.retired==1,'an uncounterable runner is retired')
assert(scout.valid and storage.fed_brood.stock[12] and storage.fed_brood.stock_size==1,'the stocked scout stays')
enemy.get_friend=function() return true end
tech.invalidate()
brood.update(260)
assert(scout.valid and storage.fed_brood.stock[12] and storage.fed_brood.stock_size==1,'a scout stays without a hostile faction')
print('PASS stock pruning keeps scouts')

-- The supply catalog compiles counters for combat brood only.
do
  local compile=require('campaign.brood_catalog').build
  local bite={type='direct',action_delivery={type='instant',target_effects={type='damage',damage={type='physical',amount=3}}}}
  local raw={unit={['fed-scout-biter-1']={},['fed-runner-biter-3']={}},character={character={crafting_categories={'crafting'}}},
    item={tower={stack_size=1,place_result='gun'}},recipe={tower={results={{name='tower'}}},round={results={{name='round'}}}},
    ammo={round={stack_size=1,ammo_category='test',ammo_type={action=bite}}},
    ['ammo-turret']={gun={name='gun',attack_parameters={range=20,ammo_category='test'}}}}
  local targets={}
  for _,c in pairs(compile(raw).counters) do targets[c.target]=true end
  assert(targets['fed-runner-biter-3'],'the same gun counters a runner')
  assert(not targets['fed-scout-biter-1'],'no counter is compiled for the harmless scout')
end
print('PASS no counter supply for scouts')
