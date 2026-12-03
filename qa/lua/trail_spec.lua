-- Trail missions: a stocked scout follows rising pollution in 32-tile legs,
-- keeps reach + 8 tiles from the turrets it has seen, minds its budget and
-- walks home along its own leg endpoints. Every read lies inside its vision.
local intel=require("field.intelligence")
local trail=require("field.trail")
local deadlines=require("field.deadlines")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

-- Part 1: the trail itself, on an open surface with a pollution field.
local observer,units,air,water
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local function watched(p)
  if observer then
    assert(math.sqrt(dist(p,observer.position))<=40+1e-9,"Scout read pollution beyond its vision")
  end
end
local surface={name="nauvis",index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,
  get_tile=function() return {name='grass-1',collides_with=function() return false end} end}
surface.get_pollution=function(p) watched(p) return air(p) end
surface.entity_prototype_collides=function(name,p)
  watched(p)
  assert(name=="fed-scout-biter-1","Ground was checked for another prototype")
  return water~=nil and water(p)
end
-- Entities are returned in the order they were built, up to the query's limit.
-- A saturated view is sampled by quarter areas around the scout.
local function within(e,q)
  if q.area then
    local a,b=q.area[1],q.area[2]
    return e.position.x>=a[1] and e.position.x<=b[1] and e.position.y>=a[2] and e.position.y<=b[2]
  end
  return dist(e.position,q.position)<=q.radius^2
end
surface.find_entities_filtered=function(q)
  if observer and q.area then
    for _,corner in ipairs(q.area) do
      assert(math.abs(corner[1]-observer.position.x)<=40 and math.abs(corner[2]-observer.position.y)<=40,
        "Scout sampled beyond its view")
    end
  elseif observer then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=40,
      "Scout queried beyond its vision")
  end
  local kinds={}
  for _,k in ipairs(type(q.type)=="table" and q.type or {q.type}) do kinds[k]=true end
  local result={}
  for _,e in ipairs(units) do
    if q.limit and #result>=q.limit then break end
    if e.valid and kinds[e.type] and within(e,q) then result[#result+1]=e end
  end
  return result
end
local n={name="biter-spawner",type="unit-spawner",unit_number=40,surface=surface,valid=true,active=true,
  force=enemy,position=point(0),prototype={vision_distance=36}}
local rules={difficulty="medium",alternate_route=true,experience=true}
local next_id=100
local function building(kind,name,x,y,prototype)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=1,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
local function gun(x,y) return building("ammo-turret","gun-turret",x,y,{is_building=true,attack_parameters={range=18}}) end

-- A scout waits three tiles east of the nest; pollution rises toward +x unless a scene says otherwise.
local function fixture(field)
  game={forces={enemy=enemy,player=player,neutral={}}}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  storage={}
  units={}
  air=field or function(p) return math.max(0,p.x) end
  water=nil
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  require("field.bases").migrate(s)
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local spec={source="intel",kind="trail",nest=n,position=point(0),id="trail:40:scent",pursuit="trail:40",limit=1}
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,group={valid=true,members={u}},
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  observer=u
  local start=intel.begin(s,op,0)
  observer=nil
  op.destination=start.position
  return s,u,op,start
end
local function step(s,op,u,tick,arrived)
  observer=u
  local result=intel.step(s,op,u,tick,arrived,rules)
  observer=nil
  if result and result.position then op.destination=result.position end
  return result
end
-- Walk to the destination and arrive there.
local function reach(s,op,u,tick)
  u.position=point(op.destination.x,op.destination.y)
  return step(s,op,u,tick,true)
end

-- Rising pollution toward +x: heading 0 for six planned legs; the factory comes into view at leg seven.
do
  local s,u,op,start=fixture()
  local t=op.field_notes.trail
  assert(start.position and near(start.position,point(35)),"The first leg did not leave toward the highest probe")
  assert(t.heading==0 and #t.legs==0 and #t.turrets==0 and t.flat==0,"The trail did not start at heading 0")
  local factory=building("assembling-machine","assembling-machine-1",3+7*32+30,0)
  local result
  for leg=1,7 do
    result=reach(s,op,u,leg)
    equal(#t.legs,leg,"leg count")
    assert(near(t.legs[leg],point(3+32*leg)),"Leg "..leg.." did not end on the rising axis")
    if leg<7 then
      assert(op.field_notes.stage=="out" and t.heading==0 and near(result.position,point(3+32*(leg+1))),
        "Leg "..leg.." did not keep heading 0")
    end
  end
  assert(op.field_notes.stage=="back" and t.ended=="objective","The unguarded factory did not turn the scout back")
  assert(op.field_notes.cards[1].id==factory.unit_number,"The factory is not in the field notes")
  -- The return walks the leg endpoints in reverse, then home.
  assert(near(result.position,t.legs[6]),"The return did not start at the previous endpoint")
  for back=5,1,-1 do
    result=reach(s,op,u,8+back)
    assert(near(result.position,t.legs[back]),"The return skipped endpoint "..back)
  end
  result=reach(s,op,u,20)
  assert(op.field_notes.stage=="home" and near(result.position,n.position),"The return did not end at the nest")
  result=reach(s,op,u,21)
  assert(result.outcome=="success" and result.reason:find("Trail of 7 legs ended (objective)",1,true),
    "The scout did not deliver its trail")
  local book=require("field.bases").book(s,n)
  assert(book.cards[1].id==factory.unit_number,"The factory card did not reach the notebook")
end
print("PASS rising pollution: heading 0 for six legs, the factory at leg seven, home along the trail")

-- Twelve legs are the most a trail walks out.
do
  local s,u,op=fixture()
  local result
  for leg=1,12 do result=reach(s,op,u,leg) end
  local t=op.field_notes.trail
  assert(#t.legs==12 and t.ended=="budget" and op.field_notes.stage=="back","The trail walked past twelve legs")
  assert(near(result.position,t.legs[11]),"The twelfth leg did not turn home along the trail")
end
print("PASS twelve legs at most")

-- A flat field: two legs without a gain end the outbound trip.
do
  local s,u,op=fixture(function() return 10 end)
  local t=op.field_notes.trail
  local result=reach(s,op,u,1)
  assert(op.field_notes.stage=="out" and t.flat==1 and t.heading==0 and near(result.position,point(67)),
    "The first leg without a gain did not keep its heading")
  result=reach(s,op,u,2)
  assert(op.field_notes.stage=="back" and t.ended=="no_gain" and #t.legs==2,"Two flat legs did not end the trip")
  assert(near(result.position,t.legs[1]),"The flat trip did not return along its trail")
end
print("PASS two legs without a gain turn home")

-- The best-reading probe lies on water: the best ground probe is chosen.
do
  local s,u,op=fixture()
  u.position=point(100)
  local readings={[-60]=12,[-30]=14,[0]=13,[30]=20,[60]=11}
  local function angle(p) return math.floor(math.deg(math.atan2(p.y-u.position.y,p.x-u.position.x))+.5) end
  air=function(p) if near(p,u.position) then return 10 end return readings[angle(p)] end
  water=function(p) return not near(p,u.position) and angle(p)==30 end
  observer=u
  local p,reason=trail.plan_leg(op.field_notes,u)
  observer=nil
  local t=op.field_notes.trail
  assert(p and not reason and t.heading==330,"The scout did not take the best ground probe")
  assert(near(p,{x=100+32*math.cos(math.rad(-30)),y=32*math.sin(math.rad(-30))}),"The leg does not end at the ground probe")
end
print("PASS a probe on water gives way to the best ground probe")

-- A gun turret seen mid-leg cancels the leg; the new leg keeps 18 + 8 tiles from it.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  reach(s,op,u,2)
  local t=op.field_notes.trail
  u.position=point(110)
  op.field_notes.trail.goal=point(131)
  assert(not step(s,op,u,89,false),"The scout re-planned between checks")
  local turret=gun(148,0)
  assert(not step(s,op,u,121,false) and #t.legs==2,"The scout re-planned outside the 60-tick check")
  local result=step(s,op,u,150,false)
  assert(#t.turrets==1 and t.turrets[1].id==turret.unit_number and t.turrets[1].reach==18,"The turret was not recorded")
  assert(result and result.position and #t.legs==3 and near(t.legs[3],point(110)),"The leg was not cancelled where the scout stood")
  -- Heading 0 and the 30-degree turns pass within 26 tiles of the turret (19 tiles); 60 degrees left clears it.
  equal(t.heading,300,"heading after the turret")
  assert(near(result.position,{x=110+16,y=-32*math.sin(math.rad(60))}),"The new leg does not turn 60 degrees left")
  assert(dist(result.position,turret.position)>=26^2,"The new leg ends within reach + 8 of the turret")
end
print("PASS a turret seen mid-leg cancels the leg and re-plans at reach + 8")

-- Every heading within 90 degrees of the mean passes the turret line: the
-- scout probes the line instead of turning home, first backing out to reach + 8.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-60,60,12 do gun(67+18,y) end
  local result=reach(s,op,u,2)
  local t=op.field_notes.trail
  assert(op.field_notes.stage=="out" and t.perimeter and not t.ended,"A defended line did not start a perimeter probe")
  assert(near(result.position,point(85-26)),"The scout did not back out to reach + 8 from the line")
end
print("PASS a defended line within 90 degrees starts a perimeter probe")

-- Without a seen turret a blocked trail still turns home: water on every heading.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  water=function(p) return not near(p,u.position) end
  local result=reach(s,op,u,2)
  local t=op.field_notes.trail
  assert(op.field_notes.stage=="back" and t.ended=="blocked" and not t.perimeter,"A blocked trail without turrets did not turn home")
  assert(near(result.position,t.legs[1]),"The blocked scout did not return along its trail")
end
print("PASS a trail blocked by terrain turns home")

-- The budget: elapsed + trail / group pace x 1.25 + 300 >= deadline - 600 turns the scout home.
-- A lone 0.30 scout walks at a group pace of 0.15 tiles/tick.
do
  for _,row in ipairs{{820,"out"},{821,"back"}} do
    local s,u,op=fixture()
    op.deadline=2279
    reach(s,op,u,1)
    -- At the second leg end the trail home is 67 tiles: 67/0.15*1.25+300 = 858.4 ticks.
    reach(s,op,u,row[1])
    equal(op.field_notes.stage,row[2],"stage at tick "..row[1])
    if row[2]=="back" then equal(op.field_notes.trail.ended,"budget","reason") end
  end
end
print("PASS the return budget turns the scout home")

-- The first damage returns the scout at once, along its trail.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  reach(s,op,u,2)
  u.position=point(80)
  op.field_notes.hit=true
  local t=op.field_notes.trail
  local result=step(s,op,u,77,false)
  assert(op.field_notes.stage=="back" and t.ended=="hit" and near(result.position,t.legs[2]),
    "The first damage did not turn the scout home along its trail")
end
print("PASS the first damage returns the scout at once")

-- Sixty walls listed before two gun turrets fill the mixed scan; the turret
-- scan still sees both guns and the re-planned leg keeps 18 + 8 tiles from them.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-29,30 do building("wall","stone-wall",60,y) end
  local guns={gun(70,-8),gun(70,8)}
  local t=op.field_notes.trail
  local result=step(s,op,u,90,false)
  equal(#t.turrets,2,"turrets seen behind the walls")
  assert(result and result.position and op.field_notes.stage=="out","The scout did not re-plan its leg")
  for _,g in ipairs(guns) do
    assert(dist(result.position,g.position)>=26^2-1e-6,"The new walk ends within reach + 8 of a gun behind the walls")
  end
end
print("PASS a wall-saturated view still shows the turrets behind it")

-- A turret the trip saw earlier still covers a factory that comes into view
-- without it: the factory is no unguarded news and does not turn the scout home.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  local t=op.field_notes.trail
  t.turrets={{id=999,position=point(88),reach=18}}
  local factory=building("assembling-machine","assembling-machine-1",73,0)
  step(s,op,u,90,false)
  assert(op.field_notes.cards[1] and op.field_notes.cards[1].id==factory.unit_number,"The factory was not seen")
  assert(t.ended~="objective","A factory in the reach of a turret seen earlier turned the scout home")
end
print("PASS an objective covered by a turret seen earlier is no reason to turn home")

-- A turret scan that fills its 64-turret guard is blind: the scout turns home.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  for y=-32,31 do gun(55,y) end
  step(s,op,u,90,false)
  local t=op.field_notes.trail
  assert(op.field_notes.stage~="out" and t.ended=="blind","A blind turret scan did not turn the scout home")
end
print("PASS a full turret scan turns the scout home")

-- One cover list per scan gives every card the front, risk and gun counts
-- the full mixed scan gave it, on a saturated scene of guns, walls and machines.
do
  local s,u,op=fixture()
  reach(s,op,u,1)
  local contacts=require("field.contact_map")
  for _,y in ipairs{-12,-4,4,12} do gun(66,y) end
  for y=-10,9 do building("wall","stone-wall",62,y) end
  for x=50,59 do
    for y=-1,1 do building("assembling-machine","assembling-machine-1",x,y*3) end
  end
  observer=u
  local seen=contacts.scout_contacts(u,40)
  observer=nil
  assert(seen.saturated,"The scene does not saturate the mixed scan")
  local before={}
  for _,e in ipairs(units) do
    if e.type=="assembling-machine" then
      observer=u
      local front,risk,count,approach=contacts.front_key(u,e,seen)
      observer=nil
      before[e.unit_number]={front=front,risk=risk,guns=count,approach_guns=approach}
    end
  end
  step(s,op,u,90,false)
  local cards,guarded=op.field_notes.cards,0
  assert(#cards==24,"The scan did not fill the trip's cards")
  for _,card in ipairs(cards) do
    local old=assert(before[card.id],"A card has no full-scan reading")
    assert(card.front==old.front and card.risk==old.risk and card.guns==old.guns and card.approach_guns==old.approach_guns,
      "Card "..card.id.." changed: "..tostring(card.front).." vs "..tostring(old.front))
    if card.guns>0 then guarded=guarded+1 end
  end
  assert(guarded>0 and cards[1].front:sub(-1)=="+","The comparison saw no covered card or no partial scan")
end
print("PASS one cover list per scan keeps every card's front")

-- Part 2: offer, launch and release through the planner's real modules.
local fixture2=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local brood=require('campaign.brood')
local brood_units=require('campaign.brood_units')
local missions=require('field.missions')
local bridge=require('inference.map_session')
bridge.record=function() end

local function world(difficulty)
  local f=fixture2()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  f.map.is_chunk_generated=function() return true end
  f.map.get_pollution=function(p) return math.max(0,p.x+50) end
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local plain=f.entity('unit-spawner','biter-spawner',300,0,f.enemy)
  f.map.get_pollution=function(p) if p.x==300 and p.y==0 then return 0 end return math.max(0,p.x+50) end
  combat.on_spawned{spawner=nest}
  combat.on_spawned{spawner=plain}
  local rules=budget.rules{brain='off',difficulty=difficulty,experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  budget.advance(storage.fed_director,rules,120,combat.state())
  storage.fed_brood={research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},stock_size=0,local_count={},
    born=0,spent=0,research_spent=0,failed=0}
  local function scout(at,x)
    local u=f.entity('unit','fed-scout-biter-1',x,0,f.enemy)
    u.prototype={vision_distance=40,speed=.3}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    storage.fed_brood.stock[u.unit_number]={unit=u,origin=at.unit_number,home=at}
    return u
  end
  return {f=f,nest=nest,plain=plain,rules=rules,s=combat.state(),scout=scout}
end
local function trails(w,n,tick)
  local list={}
  for _,v in ipairs(intel.propose(w.s,n,tick,w.rules)) do if v.kind=='trail' then list[#list+1]=v end end
  return list
end

-- Medium offers a trail from a scent-list nest with a stocked scout; Easy never does.
do
  local w=world('medium')
  equal(#trails(w,w.nest,200),0,"a nest without a stocked scout offered a trail")
  local far=w.scout(w.nest,25)
  equal(#trails(w,w.nest,200),0,"a scout outside the guard area stocked a trail")
  far.position=point(3)
  local v=trails(w,w.nest,200)[1]
  assert(v and v.id=='trail:'..w.nest.unit_number..':scent' and v.limit==1,"the trail lost its identity")
  equal(v.label,"Send a scout along rising pollution, up to 384 tiles, about 129 s; 1 recon credit","trail label")
  w.scout(w.plain,303)
  equal(#trails(w,w.plain,200),0,"a nest outside the scent list offered a trail")
  local easy=world('easy')
  easy.scout(easy.nest,3)
  equal(#trails(easy,easy.nest,200),0,"Easy offered a trail")
end
print("PASS trails are offered on Medium from scent nests with a stocked scout")

-- The launch takes the stocked scout and plans twelve legs out and back; the
-- scout's first damage is noted; the finished trip parks the scout at its nest.
do
  local w=world('hard')
  local u=w.scout(w.nest,3)
  local v=trails(w,w.nest,200)[1]
  local id,count=missions.launch(w.s,v,w.rules,200)
  assert(id and count==1,"the trail did not launch")
  local op=w.s.missions[id]
  assert(op.scout==u and u.commandable.parent_group==op.group,"the trail did not take the stocked scout")
  -- Twelve legs out and back, 768 tiles at the group pace 0.15: 7,168 ticks + 600.
  equal(op.deadline,200+7768,"trail deadline")
  assert(op.field_notes.trail and near(op.destination,point(35)),"the first leg does not lead up the gradient")
  assert(#brood.scouts(w.nest)==0,"a scout in a party was still offered")
  missions.wounded(w.s,u)
  assert(op.field_notes.hit,"the first damage was not noted")
  missions.suspend(w.s,260)
  assert(not w.s.missions[id] and not u.commandable.parent_group,"the trip did not release its scout")
  assert(brood_units.standby(u,u.commandable.command),"the released scout does not wait at its nest")
  equal(brood.take_scout(w.nest),u,"the released scout is not stocked again")
end
print("PASS a trail takes a stocked scout, plans its budget and releases the scout")

-- A chosen trail whose scout finds no ground to walk out over, as on the
-- megabase island, does not launch: the scout stays stocked, the recon
-- credits stay in the bank and the funnel counts the trail as unlaunched.
-- Its origin then offers no trail for one credit period (R71).
do
  local w=world('medium')
  local u=w.scout(w.nest,3)
  local planner=require('campaign.operation_planner')
  local session=require('inference.map_session')
  local funnel=require('field.funnel')
  local opts={brain='off',difficulty='medium',experience=false}
  local state=storage.fed_director
  state.recon_credits,state.grace_until=3,0
  -- The trail takes the reconnaissance place once the scent list holds the
  -- nest; a menu without the trail is withdrawn and drafted again.
  local id,pending,tick='trail:'..w.nest.unit_number..':scent',nil,210
  while not (pending and pending.options[id]) do
    if pending then session.cancel('operation','front') end
    tick=tick+60
    assert(tick<=630,"no menu offered the trail")
    planner.model_operation(assert(budget.offer(state,w.rules,tick,0,false)),tick,opts)
    pending=storage.fed_link.pending['operation:front']
  end
  tick=tick+1
  session.receive{source_port=10,player_index=1,tick=tick,payload=helpers.table_to_json{v=1,kind='choice',world='w',
    session='s',role='operation',group='front',request=pending.request,generation=pending.generation,option=id}}
  w.f.map.entity_prototype_collides=function() return true end
  assert(not planner.model_operation(assert(budget.offer(state,w.rules,tick+1,0,false)),tick+1,opts),"a trail without ground launched")
  local c=funnel.status()
  assert(c.recon_unlaunched==1 and c.by_kind.recon_unlaunched.trail==1 and c.recon_launched==0,
    "the chosen trail that did not launch was not counted")
  assert(state.recon_credits==3 and brood.take_scout(w.nest)==u and next(w.s.missions)==nil,
    "the unlaunched trail spent its credit or kept its scout")
  w.f.map.entity_prototype_collides=function() return false end
  local held=tick+1+1800
  for _,at in ipairs{tick+2,held-1} do
    equal(#trails(w,w.nest,at),0,"the origin offered a trail "..(at-tick-1).." ticks after an unlaunched one")
  end
  local entry=w.s.nests[w.s.index[w.nest.unit_number]]
  equal(entry.trail_held_until,held,"the hold on the registry entry")
  equal(#trails(w,w.nest,held),1,"the origin offered no trail once the credit period passed")
  -- A save from before the hold has none: the trail is offered.
  entry.trail_held_until=nil
  equal(#trails(w,w.nest,tick+2),1,"an origin without a hold offered no trail")
end
print("PASS a chosen trail that does not launch is counted as unlaunched and holds its origin's trails")

-- Every other reconnaissance kind takes a stocked scout of its nest first and
-- an ordinary unit when none is stocked; the scout goes back to stock after.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local played={scout={'easy','medium'},relay={'hard'},search={'medium'},probe={'medium'},survey={'medium'}}
  for _,kind in ipairs{'scout','relay','search','probe','survey'} do
    for _,difficulty in ipairs(played[kind]) do
      for _,stocked in ipairs{true,false} do
        local w=world(difficulty)
        for _=1,4 do w.f.guard(w.nest,'small-biter') end
        local u=stocked and w.scout(w.nest,3)
        local v={source='intel',nest=w.nest,kind=kind,position=point(60),id=kind..':'..w.nest.unit_number..':t',
          pursuit=kind..':t',label=kind,limit=1}
        local label=kind..' on '..difficulty..(stocked and ' with' or ' without')..' a stocked scout'
        local id,count=missions.launch(w.s,v,w.rules,200)
        assert(id and count==1,label..' did not launch')
        local op=w.s.missions[id]
        if stocked then
          assert(op.scout==u and #op.group.members==1,label..' did not take the stocked scout alone')
          missions.suspend(w.s,260)
          equal(brood.take_scout(w.nest),u,label..': the scout was not stocked again')
        else
          equal(op.scout.name,'small-biter',label..': carrier')
        end
      end
    end
  end
  intel.eligible=eligible
end
print("PASS other reconnaissance prefers a stocked scout and falls back to an ordinary unit")

-- After repeated failures the engine dissolves a scout's group while the scout
-- lives. The trip re-forms around the scout and its living escort under the
-- new group, keeps its booking, counts one failed command and, past its two
-- re-issues, observes where it stands. It records no lost route.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  for _=1,4 do w.f.guard(w.nest,'small-biter') end
  local u=w.scout(w.nest,3)
  local v={source='intel',nest=w.nest,kind='scout',position=point(60),id='scout:'..w.nest.unit_number..':t',
    pursuit='scout:t',label='scout',limit=1}
  local id=missions.launch(w.s,v,w.rules,200)
  local op=w.s.missions[id]
  local escort=w.f.guard(w.nest,'small-biter')
  op.group.add_member(escort)
  op.recruits[escort.unit_number]=true
  storage.fed_director.recon_booked[id]=2
  op.retry={point={x=op.command_point.x,y=op.command_point.y},reissues=2,kind='scout'}
  op.group.destroy()
  local live=missions.update(w.s,260,w.rules)
  local new=op.id
  assert(new~=id and w.s.missions[new]==op and not w.s.missions[id] and live[new],'the trip was not re-keyed to its new group')
  assert(op.group.valid and u.commandable.parent_group==op.group and escort.commandable.parent_group==op.group,
    'the new group lost the scout or its escort')
  assert(storage.fed_director.recon_booked[new]==2 and not storage.fed_director.recon_booked[id],'the booking did not follow the party')
  equal(storage.fed_funnel.by_kind.command_failures.scout,1,'the dissolution as a failed command')
  missions.update(w.s,330,w.rules)
  assert(w.s.missions[new] and op.field_notes.stage=='home' and op.destination.x<10,
    'the third failure did not make the scout observe where it stands and turn home')
  local book=require('field.bases').book(w.s,w.nest)
  assert(not book.lost_routes or #book.lost_routes==0,'a living scout filed a lost route')
  assert(not (storage.fed_funnel.recon_lost or storage.fed_funnel.recon_timeout),'a living scout counted as lost')
  -- A scout that cannot form a group ends the trip as group lost, without a loss.
  w.f.map.create_unit_group=function() end
  op.group.destroy()
  missions.update(w.s,400,w.rules)
  assert(not w.s.missions[new] and storage.fed_funnel.by_kind.recon_failed.scout==1 and not storage.fed_funnel.recon_lost,
    'a living scout without a group was not ended as group lost')
  intel.eligible=eligible
end
print("PASS a dissolved group re-forms around its living scout and keeps the trip")

-- Ruling R73, the 2.1 megabase stall: on the way home a walk to a trail point
-- completes with the group centre 6.9 tiles from the point and the scout 17
-- tiles behind it, and walks to the same point complete at once without
-- moving the scout. The trail point counts as reached, a party whose centre
-- stopped short re-forms around its scout after two such walks and goes on
-- to the next point, and the party never stands without a command.
do
  local retry=require('field.command_retry')
  -- The fixture's defines lack the engine's group states and walk results.
  local function engine_states()
    defines.group_state=defines.group_state or {moving=1,finished=4}
    defines.behavior_result=defines.behavior_result or {fail=1,success=2,deleted=3}
  end
  local function homebound(w,offered)
    engine_states()
    local u=w.scout(w.nest,3)
    local v=offered and offered(w) or trails(w,w.nest,200)[1]
    local id=assert(missions.launch(w.s,v,w.rules,200),'the '..v.kind..' did not launch')
    local op=w.s.missions[id]
    local t=op.field_notes.trail
    t.legs={point(32),point(64),point(96),point(128)}
    op.field_notes.stage,t.ended,t.back='back','perimeter',2
    -- The walk to the trail point at 64 started where the scout stands, 17 tiles behind it.
    op.destination,op.command_point,op.walk_from=point(64),point(64),point(64+17)
    u.position=point(64+17)
    return u,op
  end
  -- The engine finishes the walk: no command, the group parked at centre.
  local function finished(op,u,centre,scout)
    op.group.command,op.group.state=nil,defines.group_state.finished
    op.group.position,u.position=point(centre),point(scout)
    retry.on_completed{unit_number=op.id,result=defines.behavior_result.success,tick=0,was_distracted=false}
  end
  local eligible=intel.eligible
  intel.eligible=function() return true end
  -- (a) The centre within 10 tiles: the point is reached and the scout walks on.
  local w=world('hard')
  local u,op=homebound(w)
  finished(op,u,64+6.9,64+17)
  missions.update(w.s,1000,w.rules)
  assert(near(op.destination,point(32)) and op.group.command and op.group.command.destination.x==32,
    'a trail point the group reached with its scout 17 tiles behind was not passed')
  -- (b) The centre stopped short: two walks that leave the scout where it
  -- stands re-form the party around the scout, which walks on to the next point.
  w=world('hard')
  u,op=homebound(w)
  local first=op.id
  for i,tick in ipairs{1000,1060} do
    finished(op,u,64+12,64+17)
    missions.update(w.s,tick,w.rules)
    if i==1 then
      assert(op.id==first and near(op.destination,point(64)) and op.group.command,
        'the first walk that left the scout in place was not walked again')
    end
  end
  assert(op.id~=first and w.s.missions[op.id]==op and u.commandable.parent_group==op.group,
    'the stalled party did not re-form around its scout')
  assert(near(op.destination,point(32)) and op.group.command and op.group.command.destination.x==32,
    'the re-formed party did not go on to the next trail point')
  equal(storage.fed_funnel.by_kind.command_failures.trail,1,'the stall as one failed command')
  -- A scout that moved between the walks is no stall.
  w=world('hard')
  u,op=homebound(w)
  first=op.id
  for i,tick in ipairs{1000,1060} do
    finished(op,u,64+12,64+17-i*2)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id==first and near(op.destination,point(64)),'a scout that kept moving was re-formed')
  -- (c) A party whose last walk ended with no next order gets one, at most
  -- every 60 ticks. Only a trail or an escort party gets it.
  local function idle(w,op,tick)
    op.group.command,op.group.state=nil,defines.group_state.finished
    missions.update(w.s,tick,w.rules)
    return op.group.command
  end
  w=world('hard')
  u,op=homebound(w)
  op.approaches=3
  op.group.position,u.position=point(64+12),point(64+17)
  local command=idle(w,op,1000)
  assert(command and command.destination.x==64,'a trail party stood without a command')
  assert(not idle(w,op,1059),'a trail party was walked again 59 ticks after its last idle walk')
  command=idle(w,op,1060)
  assert(command and command.destination.x==64,'a trail party stood without a command 60 ticks after its last idle walk')
  -- An escort party, offered after two close losses, walks again the same way.
  local function escort(w)
    for _=1,4 do w.f.guard(w.nest,'small-biter') end
    w.rules.recruit_limit=6
    local sector=require('field.contact_map').sector(w.nest.position)
    require('field.bases').book(w.s,w.nest).lost_routes={{heading=30,sector=sector,seen=150},{heading=0,sector=sector,seen=100}}
    for _,v in ipairs(intel.propose(w.s,w.nest,200,w.rules)) do if v.kind=='escort' then return v end end
    error('no escort was offered after two close losses')
  end
  w=world('hard')
  u,op=homebound(w,escort)
  assert(op.spec.kind=='escort' and #op.group.members>1,'the escort party did not form')
  op.approaches=3
  op.group.position,u.position=point(64+12),point(64+17)
  command=idle(w,op,1000)
  assert(command and command.destination.x==64,'an escort party stood without a command')
  assert(not idle(w,op,1059),'an escort party was walked again 59 ticks after its last idle walk')
  command=idle(w,op,1060)
  assert(command and command.destination.x==64,'an escort party stood without a command 60 ticks after its last idle walk')
  -- A short scouting party that stands without an order is left to its own
  -- arrival rules: no idle walk.
  w=world('hard')
  engine_states()
  for _=1,4 do w.f.guard(w.nest,'small-biter') end
  w.scout(w.nest,3)
  local v={source='intel',nest=w.nest,kind='scout',position=point(60),id='scout:'..w.nest.unit_number..':t',
    pursuit='scout:t',label='scout',limit=1}
  local id=assert(missions.launch(w.s,v,w.rules,200),'the scouting trip did not launch')
  op=w.s.missions[id]
  op.approaches=3
  assert(not idle(w,op,1000),'a short scouting party was given an idle walk')
  intel.eligible=eligible
end
print("PASS a trail scout lagging behind its group passes its trail points, a stalled party re-forms, a standing trail party walks again at most every 60 ticks")

-- Ruling R96, the 2.1 megabase stand: on its way home the scout stands inside
-- a seen gun's reach + 8 and backs out. In both engines a group's walk ends
-- up to 7 tiles short of its point, so a back-out walk to the first tile
-- outside the margin (4 tiles here, 6 on the megabase) completed at once and
-- left the scout where it stood; judged from there, it got the same point
-- again. The back-out walk now runs a perimeter step at least. A scout left
-- where the walk began behind a group that finished short of the point is
-- given the same point again, and the re-walk does not move it either: the
-- group's arrival is no arrival of the scout. The second such walk is a
-- stall, and the party re-forms around its scout and walks out.
do
  local retry=require('field.command_retry')
  local function inside_gun(w,scout_at)
    -- The fixture's defines lack the engine's group states and walk results.
    defines.group_state=defines.group_state or {moving=1,finished=4}
    defines.behavior_result=defines.behavior_result or {fail=1,success=2,deleted=3}
    local u=w.scout(w.nest,3)
    local id=assert(missions.launch(w.s,trails(w,w.nest,200)[1],w.rules,200),'the trail did not launch')
    local op=w.s.missions[id]
    local t=op.field_notes.trail
    t.legs={point(32),point(64),point(96),point(128)}
    t.turrets={{id=999,name='gun-turret',position=point(70,20),reach=18}}
    op.field_notes.stage,t.ended,t.back='back','perimeter',2
    op.destination,op.command_point=point(64),point(64)
    u.position=scout_at
    -- The walk to the trail point at 64 is under way.
    op.group.command={type=defines.command.go_to_location,destination=point(64)}
    op.group.position=point(scout_at.x,scout_at.y)
    return u,op
  end
  local function finished(op,u,centre,scout)
    op.group.command,op.group.state=nil,defines.group_state.finished
    op.group.position,u.position=point(centre.x,centre.y),point(scout.x,scout.y)
    retry.on_completed{unit_number=op.id,result=defines.behavior_result.success,tick=0,was_distracted=false}
  end
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('hard')
  local here=point(81,0)
  local u,op=inside_gun(w,here)
  missions.update(w.s,1000,w.rules)
  local out=op.destination
  local gun=op.field_notes.trail.turrets[1].position
  assert(not near(out,point(64)) and dist(out,gun)>=26^2-1e-3,'the scout inside the gun\'s reach + 8 did not back out')
  assert(dist(out,here)>=16^2-1e-3,'the back-out walk is shorter than a perimeter step: '..math.sqrt(dist(out,here)))
  -- The group finishes 7 tiles short of the point; the scout stays put.
  local d=math.sqrt(dist(out,here))
  local short=point(out.x-(out.x-here.x)*7/d,out.y-(out.y-here.y)*7/d)
  local first=op.id
  for _,tick in ipairs{1015,1030,1045,1060} do
    if op.id~=first then break end
    finished(op,u,short,here)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id~=first and w.s.missions[op.id]==op and u.commandable.parent_group==op.group,
    'a scout left behind a group that finished its back-out walk stood: its party was not re-formed')
  assert(near(op.group.position,here) and near(op.destination,out) and op.group.command
    and near(op.group.command.destination,out),'the re-formed party does not walk its scout out of the margin')
  equal(storage.fed_funnel.by_kind.command_failures.trail,1,'the stall as one failed command')
  -- A scout that stands with no way at all is at the point it was given: its
  -- walks complete where it stands, and that is no stall.
  w=world('hard')
  u,op=inside_gun(w,here)
  op.field_notes.trail.turrets={{id=999,name='gun-turret',position=point(70,20),reach=18},
    {id=998,name='gun-turret',position=point(92,-20),reach=18},{id=997,name='gun-turret',position=point(100,10),reach=18}}
  missions.update(w.s,1000,w.rules)
  assert(near(op.destination,here),'the scene needs a scout with no way at all')
  first=op.id
  for _,tick in ipairs{1015,1030,1045,1060} do
    finished(op,u,here,here)
    missions.update(w.s,tick,w.rules)
  end
  assert(op.id==first,'a scout standing at its own point was re-formed')
  -- A scout that jitters under a tile gets a back-out point a little apart
  -- each time (M-3): within a tile it is the same point, and a stall.
  w=world('hard')
  u,op=inside_gun(w,here)
  missions.update(w.s,1000,w.rules)
  first=op.id
  local points={}
  for i,tick in ipairs{1015,1030,1045,1060} do
    if op.id~=first then break end
    points[i]=point(op.destination.x,op.destination.y)
    local at=point(here.x+0.3*i,here.y)
    local p=op.destination
    finished(op,u,point(p.x-(p.x-at.x)*7/16,p.y-(p.y-at.y)*7/16),at)
    missions.update(w.s,tick,w.rules)
  end
  assert(points[2] and not near(points[1],points[2]),'the scene needs back-out points a little apart')
  assert(op.id~=first and u.commandable.parent_group==op.group,
    'a scout jittering under a tile behind its finished group was not re-formed')
  intel.eligible=eligible
end
print("PASS a scout backs out a perimeter step at least; one behind a group that finished short is re-formed and walks out, also when it jitters; one with no way stands")

-- The base dissolves while its trail is out: the trip ends as origin
-- unavailable, without a loss and without an error.
do
  local w=world('hard')
  local u=w.scout(w.nest,3)
  local id=missions.launch(w.s,trails(w,w.nest,200)[1],w.rules,200)
  assert(id,'the trail did not launch')
  local reasons={}
  bridge.record=function(_,_,_,summary) reasons[#reasons+1]=summary end
  w.nest.valid=false
  require('field.bases').remove(w.s,w.nest.unit_number)
  assert(not missions.update(w.s,230,w.rules)[id] and not w.s.missions[id],'the trip outlived its base')
  assert(reasons[1]:find('origin unavailable',1,true),'the trip did not end as origin unavailable')
  assert(storage.fed_funnel.by_kind.recon_failed.trail==1 and not storage.fed_funnel.recon_lost,'the ended trip counted as a loss')
  assert(not u.commandable.parent_group,'the scout stayed in a dead party')
  bridge.record=function() end
end
print("PASS a base dissolving mid-trip ends the trail as origin unavailable")

-- The planner offers the trail on a recon slot although the nest has no ordinary
-- unit to spare. The stocked scout can also carry the nest's frontier scouting,
-- but while the trail is available it takes the single reconnaissance place
-- on every draft (R70); without it the frontier scouting has the place again.
do
  local planner=require('campaign.operation_planner')
  local colonies=require('campaign.colonies')
  colonies.propose=function() return {} end
  local menu,labels
  bridge.request=function(role,_,_,_,_,_,choices)
    if role=='operation' then
      menu,labels={},{}
      for i,v in ipairs(choices) do menu[i]=v.id;labels[v.id]=v.label end
    end
    return true
  end
  bridge.take=function() end
  local w=world('medium')
  w.scout(w.nest,3)
  local account=storage.fed_director
  account.income_tick,account.recon_credits=630,2
  local offer=assert(budget.offer(account,w.rules,630,0,false,0))
  assert(offer.recon_open,'the scene has no recon slot')
  local id='trail:'..w.nest.unit_number..':scent'
  for _,tick in ipairs{630,690,750} do
    planner.model_operation(offer,tick,{brain='off',difficulty='medium',experience=false})
    assert(menu and #menu==2 and menu[1]==id and menu[2]=='wait',
      'the trail did not take the reconnaissance place at tick '..tick..': '..table.concat(menu or {},','))
  end
  assert(labels[id]:find(trail.label,1,true),'the menu did not offer the trail')
  dofile('qa/lua/host_contract.lua')(w.s.proposed,'trail draft')
  account.scent={}
  planner.model_operation(offer,810,{brain='off',difficulty='medium',experience=false})
  assert(menu and #menu==2 and menu[1]:find('^scout:'..w.nest.unit_number..':') and menu[2]=='wait',
    'without a trail the draft did not offer the scout-carried frontier scouting')
end
print("PASS the planner offers a trail from a scent nest without spare recruits")

-- Ruling R79, all scouts must survive: a search led by a scout toward a goal
-- its base saw under a gun turret stops reach + 8 tiles from the turret on
-- the line to the goal, sees the goal from there and delivers its card.
do
  local eligible=intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  local u=w.scout(w.nest,3)
  local target=w.f.entity('assembling-machine','assembling-machine-2',110,0,w.f.player)
  target.status=defines.entity_status.working
  local book=require('field.bases').book(w.s,w.nest)
  book.cards={{id=target.unit_number,kind=target.type,name=target.name,position=point(110),origin=w.nest.unit_number,
    seen=100,delivered=100,hops=0,trail={},health=100,max_health=100,force_index=1,purpose_rank=5,front='G1L0F0W0T0',risk=1,guns=1}}
  book.defenses={{id=9900,name='gun-turret',type='ammo-turret',position=point(100,4),reach=18,seen=3000}}
  local v={source='intel',nest=w.nest,kind='search',position=point(110),id='search:'..w.nest.unit_number..':t',
    pursuit='card:'..target.unit_number,contact_id=target.unit_number,seen=100,label='search',limit=1}
  local id=assert(missions.launch(w.s,v,w.rules,4000),'the search did not launch')
  local op=w.s.missions[id]
  assert(op.scout==u,'the search is not led by the scout')
  local stand=op.destination
  local gap=math.sqrt((stand.x-100)^2+(stand.y-4)^2)
  assert(gap>=26-0.01 and stand.x<110,'the search walks into the seen turret\'s reach + 8: '..stand.x..','..stand.y)
  assert(math.abs(stand.y)<1e-6 and gap<26.6,'the stand-off is not the farthest clear point on the line: '..gap)
  -- Its time covers the way to the goal: the turret may turn out to be gone.
  equal(op.deadline,missions.deadline(220,deadlines.pace(op.group.members),4000),'the deadline of a search that stands off')
  -- At the stand-off the scout sees the goal 36 tiles away and turns home with it.
  op.group.position,u.position=point(stand.x,stand.y),point(stand.x,stand.y)
  missions.update(w.s,4600,w.rules)
  assert(op.field_notes.stage=='home' and op.field_notes.cards[1] and op.field_notes.cards[1].id==target.unit_number,
    'the search did not observe its goal from the stand-off')
  assert(not op.field_notes.missing,'a goal seen from the stand-off was reported missing')
  op.group.position,u.position=point(op.destination.x,op.destination.y),point(op.destination.x,op.destination.y)
  missions.update(w.s,5200,w.rules)
  assert(not w.s.missions[id],'the search did not end at home')
  equal(book.cards[1].seen,4600,'the delivered card')
  -- A turret first seen on the walk (the 15-tick read) moves the stand-off.
  book.defenses={}
  local gun=w.f.entity('ammo-turret','gun-turret',100,4,w.f.player)
  gun.prototype={is_building=true,attack_parameters={range=18}}
  v.id=v.id..':2'
  id=assert(missions.launch(w.s,v,w.rules,6000),'the second search did not launch')
  op=w.s.missions[id]
  assert(near(op.destination,point(110)),'with nothing seen the search goes to its goal')
  op.group.position,u.position=point(65),point(65)
  missions.update(w.s,6015,w.rules)
  gap=math.sqrt((op.destination.x-100)^2+(op.destination.y-4)^2)
  assert(gap>=26-0.01 and op.destination.x<75,'a turret seen on the walk did not stop the search outside reach + 8')
  -- A search carried by an ordinary unit (no scout in stock) keeps the same
  -- margin (2.1 megabase: two searches carried by spitters were lost).
  w.s.missions[id]=nil
  u.valid=false
  storage.fed_brood.stock={}
  for _=1,5 do w.f.guard(w.nest,'small-biter') end
  gun.valid=false
  book.defenses={{id=9900,name='gun-turret',type='ammo-turret',position=point(100,4),reach=18,seen=6000}}
  v.id=v.id..':3'
  id=assert(missions.launch(w.s,v,w.rules,6100),'the ordinary search did not launch')
  op=w.s.missions[id]
  assert(op.scout.name=='small-biter','the scene needs an ordinary carrier')
  gap=math.sqrt((op.destination.x-100)^2+(op.destination.y-4)^2)
  assert(gap>=26-0.01,"a search carried by an ordinary unit walked into a seen turret's reach + 8")
  -- A party that stands at its goal itself has arrived, whatever its stand-off.
  for _,m in ipairs(op.group.members) do m.position=point(110) end
  op.group.position=point(110)
  missions.update(w.s,6600,w.rules)
  assert(op.field_notes.stage=='home','a party at its goal did not count as arrived because of its stand-off')
  intel.eligible=eligible
end
print("PASS a search observes a goal under a seen turret from reach + 8 and delivers it, whoever carries it")

-- On its way a scout looks at colonies once per cycle, in phase 2 (spec 5.9.1).
do
  local colonies=require('campaign.colonies')
  local observe,eligible=colonies.observe,intel.eligible
  intel.eligible=function() return true end
  local w=world('medium')
  w.scout(w.nest,3)
  local looks,now={}
  colonies.observe=function() looks[#looks+1]=now end
  local id=assert(missions.launch(w.s,{source='intel',nest=w.nest,kind='scout',position=point(200),
    id='scout:'..w.nest.unit_number..':t',pursuit='scout:t',label='scout',limit=1},w.rules,0),'the scout did not launch')
  for tick=15,240,15 do
    now=tick
    missions.update(w.s,tick,w.rules)
    assert(w.s.missions[id] and w.s.missions[id].field_notes.stage=='out','the scout is not on its way at tick '..tick)
  end
  equal(table.concat(looks,' '),'30 90 150 210','ticks of the looks at colonies')
  colonies.observe,intel.eligible=observe,eligible
end
print("PASS a scout on its way looks at colonies once per cycle, in phase 2")
