local fixture=dofile('qa/lua/front_fixture.lua')
local contacts=require('field.contact_map')
local combat=require('field.engagements')

-- The weaker observed side leads the nest's targets, whatever the facility
-- type; unseen and friendly structures are no targets. Every attack is a
-- commanded wave (spec 5.2.12): no planner menu offers these as raids.
local function scene(covered,without_radar)
  local f=fixture()
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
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
  local targets=contacts.model_targets(nest,600)
  local safer=covered=='factory' and radar or factory
  assert(targets[1].entity==safer,'weaker observed side must lead regardless of facility type')
  for _,v in ipairs(contacts.model_targets(nest,901)) do
    assert(v.entity~=hidden and v.entity.force==f.player,'stale or friendly target offered')
  end
end

scene('radar',false)
scene('factory',false)
scene('radar',true)
do
  local f=fixture()
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local belt=f.entity('transport-belt','transport-belt',5,0,f.player)
  local modded=f.entity('simple-entity-with-owner','test-mod-process-vessel',8,0,f.player)
  prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}},get_entity_filtered=function() return {belt.prototype,modded.prototype} end}
  for _,e in ipairs{belt,modded} do e.prototype.type=e.type;e.prototype.is_building=true end
  local counts={}
  for _,v in ipairs(contacts.model_targets(nest,600)) do counts[v.id]=true end
  assert(counts[belt.unit_number] and counts[modded.unit_number],'missing fallback structures with no radar or industry')
  for i=1,20 do local b=f.entity('transport-belt','transport-belt',i,1,f.player);b.prototype=belt.prototype end
  local plant=f.entity('assembling-machine','chemical-plant',27,0,f.player)
  assert(contacts.model_targets(nest,601)[1].entity==plant,'belt saturation hid valuable production')
end
print('PASS local industry, mirrored fire coverage, no radar and stale reports')

-- A dense bank of factories must not consume every slot before other sides are inspected.
for turn=0,3 do
  local f=fixture()
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local function place(kind,name,x,y)
    for _=1,turn do x,y=-y,x end
    return f.entity(kind,name,x,y,f.player)
  end
  for col=0,2 do for row=-2,2 do place('assembling-machine','assembling-machine-2',13+col*4,row*4) end end
  local open=place('assembling-machine','assembling-machine-2',-21,0)
  local gun=place('ammo-turret','gun-turret',26,0)
  gun.prototype.attack_parameters={range=18}
  local found=false
  for _,target in ipairs(contacts.model_targets(n,600)) do if target.entity==open then found=true end end
  assert(found,'an entire exposed industrial side fell outside the bounded candidate scan')
end
do
  local f=fixture()
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local goal=f.entity('assembling-machine','assembling-machine-2',32,0,f.player)
  local gun=f.entity('ammo-turret','gun-turret',4,0,f.player)
  gun.prototype.attack_parameters={range=5}
  local guarded=contacts.front_key(n,goal)
  gun.position={x=10,y=0}
  local moved=contacts.front_key(n,goal)
  gun.valid=false
  local bare=contacts.front_key(n,goal)
  assert(bare~=guarded and guarded~=moved and bare~=moved,'approach-only weapon did not distinguish trial layouts')
  assert(contacts.same_destination(guarded,bare) and contacts.same_destination(moved,bare),
    'a change of observer angle changed the identity of the destination')
  gun.position,gun.valid={x=4,y=0},true
  assert(contacts.front_key(n,goal)==guarded,'restored approach lost its comparable trial key')
  for _,target in ipairs(contacts.model_targets(n,600)) do
    if target.entity==goal then
      assert(target.guns==0 and target.approach_guns==1 and target.risk>0,'uncovered goal behind covered approach')
    end
  end
end
do
  local f=fixture()
  local i=require('field.intelligence')
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local scout=f.guard(n,'small-biter')
  local pole=f.entity('electric-pole','small-electric-pole',18,0,f.player)
  local drill=f.entity('mining-drill','electric-mining-drill',22,0,f.player)
  drill.status=defines.entity_status.working
  defines.entity_status.no_power=2
  local s={nests={{id=n.unit_number,nest=n}},index={[n.unit_number]=1}}
  require("field.bases").migrate(s)
  local function offer(kind,t)
    for _,v in ipairs(i.propose(s,n,t,{experience=true,alternate_route=true})) do if v.kind==kind then return v end end
  end
  local attack={id=31,nest=n,objective=pole,objective_id=pole.unit_number,kind='objective',model=true}
  i.observe_industry(attack,20)
  pole.valid=false;attack.lethal_hit=true
  i.outcome(s,attack,50,'success')
  local v=assert(offer('survey',60))
  assert(v.contact_id==drill.unit_number)
  local trip={nest=n,spec=v,origin=n.position,scout=scout,destination=n.position}
  i.begin(s,trip,65)
  scout.position=v.position;drill.status=defines.entity_status.no_power
  assert(i.step(s,trip,scout,75,true).position)
  assert(not trip.confirmed_supply_goal,'unreturned observer leaked a conclusion')
  scout.position=n.position
  local result=i.step(s,trip,scout,105,true)
  assert(result.outcome=='success' and trip.confirmed_supply_goal==drill.unit_number)
  assert(not offer('survey',110))
  local book=require("field.bases").book(s,s.nests[1].nest)
  local confirmed
  for _,card in ipairs(book.cards) do if card.id==drill.unit_number then confirmed=card end end
  assert(confirmed and confirmed.delivered==105,'confirmed machine did not become a target')
  -- A delivered card is a wave target, not a mission (spec 5.2.12).
  assert(not offer('lead',110) and not offer('search',110),'a delivered card became a mission')
  assert(require('field.industry_survey').brief(book,110):find('no power'))
end


-- Two separately witnessed build sequences are required before paying to revisit a third site.
do
  local survey=require('field.industry_survey')
  local book={}
  local function note(id,x,running,force) return {pole=id,position={x=x,y=0},running=running,force_index=force or 1} end
  survey.deliver_landmark(book,note(1,0,false),100)
  survey.deliver_landmark(book,note(1,0,true),110)
  survey.deliver_landmark(book,note(2,60,false),120)
  survey.deliver_landmark(book,note(3,120,false),130)
  assert(not survey.prediction(book,500),'single outpost treated as a recurring pattern')
  survey.deliver_landmark(book,note(2,60,true),200)
  survey.deliver_landmark(book,note(4,180,false,2),250)
  local prediction=assert(survey.prediction(book,600))
  assert(prediction.pole==3,'predicted construction for the wrong force or an already working site')
  survey.depart(book,3,601)
  assert(not survey.prediction(book,700),'missing or lost prediction scout immediately offered a second identical trip')
  assert(survey.prediction(book,1600).pole==3)
  survey.deliver_landmark(book,note(3,120,false),1700,3)
  assert(not survey.prediction(book,2200),'disconfirmed worksite offered again')
  survey.deliver_landmark(book,note(3,120,true),1600)
  assert(not book.industry.sites[2].confirmed,'an older report overrode newer field evidence')
  assert(not survey.prediction(book,20000),'expired construction evidence still bought a visit')
  local f=fixture()
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local pole=f.entity('electric-pole','substation',12,0,f.player)
  local plant=f.entity('assembling-machine','assembling-machine-2',13,0,f.player)
  plant.status=defines.entity_status.working
  local observed=assert(survey.before(n,pole,10))
  assert(survey.verdict(observed,plant)=='working')
  defines.entity_status.not_plugged_in_electric_network=9
  plant.status=9
  assert(survey.verdict(observed,plant)=='interrupted','disconnected machine reported inconclusive')
  plant.status=13
  assert(survey.verdict(observed,plant)=='unknown','unrelated status inferred a service interruption')
  plant.unit_number=plant.unit_number+1000
  assert(survey.verdict(observed,plant)=='unknown','replacement counted as original machine')
end

-- A returning animal's plume transect may steer a later scout into a neighboring sector.
do
  local f=fixture()
  local i=require('field.intelligence')
  local n=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local s={nests={{id=n.unit_number,nest=n}},index={[n.unit_number]=1}}
  require("field.bases").migrate(s)
  local rules={experience=true,alternate_route=true}
  local function exploration(t)
    for _,v in ipairs(i.propose(s,n,t,rules)) do if v.kind=='scout' then return v.position end end
  end
  local first=exploration(100)
  local dx,dy=0-first.x,0-first.y
  -- The nest's own pollution readings stay with the nest; visits belong to its base.
  s.nests[1].readings={rising=true,pollution=2}
  require("field.bases").book(s,n).visits={{id=math.floor(dx/32)..','..math.floor(dy/32),seen=100,pollution=15,position={x=dx,y=dy}}}
  local next_point=exploration(250)
  assert(next_point.x*dx+next_point.y*dy>0,'field-measured plume did not steer the next scout')
  assert(next_point.x~=dx or next_point.y~=dy,'scout immediately revisited known plume site')
  local stale=exploration(12000)
  assert(stale.x==first.x and stale.y==first.y,'expired plume still steered new scouts')
end
