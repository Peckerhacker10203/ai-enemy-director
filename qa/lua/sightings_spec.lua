-- Several ranked sightings per trip, each scanned from the scout's own position.
local intel=require("field.intelligence")
local purpose=require("field.target_purpose")
local funnel=require("field.funnel")
local observer,units
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
game={forces={enemy=enemy,neutral={}}}
defines={entity_status={working=1,no_power=2},command={attack=1,go_to_location=2}}
local surface={name="nauvis",is_chunk_generated=function() return true end,get_pollution=function() return 10 end}
surface.find_entities_filtered=function(q)
  -- Every read lies inside the living scout's own view.
  if observer then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=observer.prototype.vision_distance,
      "Scout queried beyond personal sight")
  end
  local kinds={}
  for _,k in ipairs(type(q.type)=="table" and q.type or {q.type}) do kinds[k]=true end
  local result={}
  for _,e in ipairs(units) do
    if e.valid and kinds[e.type] and dist(e.position,q.position)<=q.radius^2 then result[#result+1]=e end
  end
  return result
end
local n={name="biter-spawner",type="unit-spawner",unit_number=40,surface=surface,valid=true,active=true,
  force=enemy,position=point(0),prototype={vision_distance=36}}
local rules={difficulty="medium",alternate_route=true,experience=true}
local next_id=100
local function building(kind,x,y,status,prototype)
  next_id=next_id+1
  local e={type=kind,name=kind,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=status,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
local function gun(x,y) return building("ammo-turret",x,y,nil,{is_building=true,attack_parameters={range=9}}) end
local function fixture()
  storage={}
  units={}
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  local u={type="unit",name="small-biter",surface=surface,force=enemy,unit_number=60,position=point(0),
    valid=true,active=true,prototype={vision_distance=28},health=15}
  local spec
  for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=="scout" then spec=v end end
  assert(spec and spec.position.x==48 and spec.position.y==0,"Expected an outbound scout waypoint at x=48")
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1}
  intel.begin(s,op,0)
  return s,u,op
end
local function step(s,op,u,tick,arrived)
  observer=u
  local result=intel.step(s,op,u,tick,arrived,rules)
  observer=nil
  return result
end
local function ids(cards)
  local list={}
  for i,card in ipairs(cards) do list[i]=card.id end
  return list
end
local function leads(s,tick)
  local list={}
  for _,v in ipairs(intel.propose(s,n,tick,rules)) do if v.kind=="lead" then list[#list+1]=v end end
  return list
end

-- A guarded power plant and an open workshop at the same range: both are kept,
-- and the open workshop leads despite the plant's higher purpose rank.
do
  local s,u,op=fixture()
  local machine=building("assembling-machine",48,-10,1)
  local solar=building("solar-panel",48,10)
  local guards={gun(48,17),gun(54,14)}
  u.position=point(48)
  local turn=step(s,op,u,60,true)
  assert(turn and turn.position and dist(turn.position,n.position)==0,"An arrival scan should send the scout home")
  local cards=op.field_notes.cards
  assert(#cards==3,"A scout carries at most three cards")
  assert(cards[1].id==machine.unit_number and cards[2].id==solar.unit_number,
    "Expected the unguarded workshop before the guarded plant, got "..table.concat(ids(cards),","))
  assert(cards[1].risk==0 and cards[1].guns==0 and cards[1].purpose_rank==3,"Open workshop lost its observed cover")
  assert(cards[2].guns==2 and cards[2].risk>=2 and cards[2].purpose_rank==5,"Guarded plant lost its observed cover")
  assert(cards[3].id==guards[1].unit_number or cards[3].id==guards[2].unit_number)
  -- Delivery stores every card and offers two leads for distinct targets, best first.
  u.position=point(0)
  assert(step(s,op,u,120,true).outcome=="success")
  local book=s.nests[1].notebook
  assert(#book.cards==3 and book.cards[1].id==machine.unit_number,"Delivery lost a carried card")
  assert(funnel.status().cards_delivered==3,"Each stored card counts once")
  local offered=leads(s,121)
  assert(#offered==2 and offered[1].contact_id==machine.unit_number and offered[2].contact_id==solar.unit_number,
    "Expected two ranked leads")
  -- A repeated delivery of the same dated cards stores and counts nothing new.
  op.field_notes.stage="home"
  assert(step(s,op,u,130,true).outcome=="success" and funnel.status().cards_delivered==3)
end
print("PASS observed cover ranks a guarded plant below an open workshop; delivery stores all cards and two leads")

-- Electric poles rank with idle production, below working production.
do
  local s,u,op=fixture()
  local pole=building("electric-pole",48,10)
  local machine=building("assembling-machine",48,-10,1)
  assert(purpose.observe(pole)==2 and select(2,purpose.observe(pole))=="power distribution")
  assert(purpose.observe(building("accumulator",200,0))==5,"Power storage keeps its rank")
  u.position=point(48)
  step(s,op,u,60,true)
  local cards=op.field_notes.cards
  assert(#cards==2 and cards[1].id==machine.unit_number and cards[2].id==pole.unit_number and cards[2].purpose_rank==2,
    "Expected the working machine before the pole, got "..table.concat(ids(cards),","))
end
print("PASS electric poles rank 2 below working production")

-- The card a trip was sent for stays with the scout ahead of better finds.
do
  local s,u,op=fixture()
  local goal=building("assembling-machine",48,12,2)
  for i=1,3 do building("assembling-machine",44+2*i,-6,1) end
  op.spec={source="intel",nest=n,kind="lead",position=point(48),id="lead:40:test",label="test",limit=1,
    contact_id=goal.unit_number,seen=0,fresh_until=30}
  intel.begin(s,op,0)
  u.position=point(48)
  step(s,op,u,60,true)
  local cards=op.field_notes.cards
  assert(#cards==3 and cards[1].id==goal.unit_number and not op.field_notes.missing,
    "The trip's own goal was dropped, got "..table.concat(ids(cards),","))
end
print("PASS the trip's goal card is carried first")

-- Mid-route: a first sighting continues the walk. A third card turns home.
do
  local s,u,op=fixture()
  local pole=building("electric-pole",40,8)
  local radar=building("radar",62,-6)
  u.position=point(30)
  assert(not step(s,op,u,60,false) and op.field_notes.stage=="out","A first minor sighting turned the scout home")
  assert(#op.field_notes.cards==1 and op.field_notes.cards[1].id==pole.unit_number)
  u.position=point(40)
  assert(not step(s,op,u,120,false) and op.field_notes.stage=="out","A second minor sighting turned the scout home")
  assert(#op.field_notes.cards==2,"A repeated sighting was carried twice")
  local idle=building("assembling-machine",60,5,2)
  u.position=point(50)
  local turn=step(s,op,u,180,false)
  assert(turn and dist(turn.position,n.position)==0 and op.field_notes.stage=="home","A third card should turn home")
  local cards=op.field_notes.cards
  assert(#cards==3 and cards[1].id==pole.unit_number and cards[2].id==idle.unit_number and cards[3].id==radar.unit_number,
    "Expected ranked carried cards, got "..table.concat(ids(cards),","))
end
-- One unguarded objective of rank 3 or higher is enough to turn home.
do
  local s,u,op=fixture()
  local machine=building("assembling-machine",44,6,1)
  u.position=point(30)
  local turn=step(s,op,u,60,false)
  assert(turn and dist(turn.position,n.position)==0 and op.field_notes.cards[1].id==machine.unit_number,
    "An unguarded working machine should turn the scout home")
end
-- A guarded worthwhile objective alone does not end the walk.
do
  local s,u,op=fixture()
  local solar=building("solar-panel",44,6)
  gun(48,2)
  u.position=point(30)
  assert(not step(s,op,u,60,false) and op.field_notes.stage=="out" and #op.field_notes.cards==2,
    "A guarded plant should not end the walk")
  assert(op.field_notes.cards[1].id==solar.unit_number and op.field_notes.cards[1].guns==1)
end
print("PASS mid-route sightings continue until three cards or one unguarded worthwhile objective")
