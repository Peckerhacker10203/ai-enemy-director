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
-- and the open workshop leads despite the plant's higher purpose rank. The
-- turrets are no cards. They only describe the plant's observed cover.
do
  local s,u,op=fixture()
  local machine=building("assembling-machine",48,-10,1)
  local solar=building("solar-panel",48,10)
  gun(48,17);gun(54,14)
  u.position=point(48)
  local turn=step(s,op,u,60,true)
  assert(turn and turn.position and dist(turn.position,n.position)==0,"An arrival scan should send the scout home")
  local cards=op.field_notes.cards
  assert(#cards==2,"Expected the workshop and the plant, turrets excluded, got "..table.concat(ids(cards),","))
  assert(cards[1].id==machine.unit_number and cards[2].id==solar.unit_number,
    "Expected the unguarded workshop before the guarded plant, got "..table.concat(ids(cards),","))
  assert(cards[1].risk==0 and cards[1].guns==0 and cards[1].purpose_rank==3,"Open workshop lost its observed cover")
  assert(cards[2].guns==2 and cards[2].risk>=2 and cards[2].purpose_rank==5,"Guarded plant lost its observed cover")
  local seen=op.field_notes.defenses
  assert(#seen==2 and seen[1].reach==9 and seen[1].type=="ammo-turret" and seen[1].seen==60 and seen[1].position,
    "Turrets in view should become dated defense sightings")
  -- Delivery stores every card and offers two leads for distinct targets, best first.
  u.position=point(0)
  assert(step(s,op,u,120,true).outcome=="success")
  local book=s.nests[1].notebook
  assert(#book.cards==2 and book.cards[1].id==machine.unit_number,"Delivery lost a carried card")
  assert(funnel.status().cards_delivered==2,"Each stored card counts once")
  assert(#book.defenses==2,"Delivery lost a defense sighting")
  local offered=leads(s,121)
  assert(#offered==2 and offered[1].contact_id==machine.unit_number and offered[2].contact_id==solar.unit_number,
    "Expected two ranked leads")
  -- A repeated delivery of the same dated cards stores and counts nothing new.
  op.field_notes.stage="home"
  assert(step(s,op,u,130,true).outcome=="success" and funnel.status().cards_delivered==2)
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
  assert(#cards==4 and cards[1].id==goal.unit_number and not op.field_notes.missing,
    "The trip's own goal was dropped, got "..table.concat(ids(cards),","))
end
print("PASS the trip's goal card is carried first")

-- Mid-route: no number of minor sightings ends the walk. An unguarded
-- worthwhile objective does.
do
  local s,u,op=fixture()
  local walk={{30,"electric-pole",40,8},{40,"radar",62,-6},{50,"assembling-machine",60,5,2},
    {60,"radar",75,8},{70,"electric-pole",84,-4}}
  for i,leg in ipairs(walk) do
    building(leg[2],leg[3],leg[4],leg[5])
    u.position=point(leg[1])
    assert(not step(s,op,u,60*i,false) and op.field_notes.stage=="out","Sighting "..i.." ended the walk")
    assert(#op.field_notes.cards==i,"Expected "..i.." distinct cards, got "..table.concat(ids(op.field_notes.cards),","))
  end
  local machine=building("assembling-machine",80,4,1)
  local turn=step(s,op,u,360,false)
  assert(turn and dist(turn.position,n.position)==0 and op.field_notes.stage=="home",
    "An unguarded working machine should turn the scout home")
  assert(#op.field_notes.cards==6 and op.field_notes.cards[1].id==machine.unit_number)
end
-- A plant guarded by two turrets is one card and does not end the walk alone.
do
  local s,u,op=fixture()
  local solar=building("solar-panel",44,6)
  gun(48,2);gun(40,10)
  u.position=point(30)
  assert(not step(s,op,u,60,false) and op.field_notes.stage=="out","A guarded plant should not end the walk")
  local cards=op.field_notes.cards
  assert(#cards==1 and cards[1].id==solar.unit_number and cards[1].guns==2,
    "Expected one guarded plant card, got "..table.concat(ids(cards),","))
end
-- A gun cluster yields defense sightings with reach and no cards.
do
  local s,u,op=fixture()
  gun(44,6);gun(46,6);gun(48,6)
  u.position=point(30)
  assert(not step(s,op,u,60,false) and op.field_notes.stage=="out" and #op.field_notes.cards==0)
  local seen=op.field_notes.defenses
  assert(#seen==3,"Expected one sighting per turret")
  for _,row in ipairs(seen) do
    assert(row.reach==9 and row.seen==60 and row.name=="ammo-turret" and row.type=="ammo-turret" and row.position)
  end
  u.position=point(32)
  step(s,op,u,120,false)
  assert(#op.field_notes.defenses==3 and op.field_notes.defenses[1].seen==120,"A turret was recorded twice")
end
print("PASS mid-route sightings continue until one unguarded worthwhile objective")

local function farthest(list)
  local best,worst=-1
  for _,e in ipairs(list) do
    local d=dist(e.position,n.position)
    if d>best or (d==best and e.unit_number>worst.unit_number) then best,worst=d,e end
  end
  return worst
end
local function field(count)
  local list={}
  for i=0,count-1 do list[#list+1]=building("assembling-machine",40+(i%5)*4,-8+math.floor(i/5)*4,2) end
  return list
end
-- Technical guard: a trip keeps the best 24 of 25 targets.
do
  local s,u,op=fixture()
  local worst=farthest(field(25))
  u.position=point(48)
  step(s,op,u,60,true)
  local cards=op.field_notes.cards
  assert(#cards==24,"Expected 24 carried cards, got "..#cards)
  for _,card in ipairs(cards) do assert(card.id~=worst.unit_number,"The lowest-ranked card was kept") end
end
-- The notebook keeps the best 12 of 13 delivered cards and counts what it stored.
do
  local s,u,op=fixture()
  local worst=farthest(field(13))
  u.position=point(48)
  step(s,op,u,60,true)
  assert(#op.field_notes.cards==13)
  u.position=point(0)
  assert(step(s,op,u,120,true).outcome=="success")
  local book=s.nests[1].notebook
  assert(#book.cards==12,"Expected the notebook to keep 12 cards, got "..#book.cards)
  for _,card in ipairs(book.cards) do assert(card.id~=worst.unit_number,"The notebook kept its lowest-ranked card") end
  assert(funnel.status().cards_delivered==12,"Only stored cards count, got "..funnel.status().cards_delivered)
end
-- Delivery merges dated defense sightings by entity, the newest first.
do
  local s,u,op=fixture()
  local a,b=gun(44,6),gun(46,6)
  u.position=point(30)
  step(s,op,u,60,false)
  u.position=point(0)
  op.field_notes.stage="home"
  assert(step(s,op,u,120,true).outcome=="success")
  local book=s.nests[1].notebook
  assert(#book.defenses==2)
  b.valid=false
  local c=gun(48,6)
  intel.begin(s,op,180)
  u.position=point(30)
  step(s,op,u,240,false)
  u.position=point(0)
  op.field_notes.stage="home"
  assert(step(s,op,u,300,true).outcome=="success")
  local by={}
  for _,row in ipairs(book.defenses) do assert(not by[row.id],"A turret was stored twice");by[row.id]=row end
  assert(#book.defenses==3 and by[a.unit_number].seen==240 and by[b.unit_number].seen==60 and by[c.unit_number].seen==240)
  assert(book.defenses[3].id==b.unit_number,"The oldest sighting should be last")
end
print("PASS technical guards and notebook bounds keep the best cards and merge defense sightings")

-- Field notes from 0.11 carried one card. The migration converts them once.
do
  local card={id=7,seen=5,name="radar",kind="radar",position=point(60)}
  local scout={field_notes={stage="home",card=card}}
  local empty={field_notes={stage="out"}}
  local current={field_notes={stage="out",cards={card},defenses={}}}
  local plain={}
  local old_book={cards={card}}
  local s={missions={[1]=scout,[2]=empty,[3]=current,[4]=plain},operations={[5]={field_notes={card=card}}},
    nests={{notebook=old_book},{}}}
  intel.migrate(s)
  assert(#scout.field_notes.cards==1 and scout.field_notes.cards[1]==card and scout.field_notes.card==nil)
  assert(#scout.field_notes.defenses==0 and #empty.field_notes.cards==0 and #current.field_notes.cards==1)
  assert(not plain.field_notes and s.operations[5].field_notes.cards[1]==card)
  assert(old_book.defenses and #old_book.defenses==0 and old_book.cards[1]==card,"Old notebooks need defense sightings")
  local converted,defenses,book_defenses=scout.field_notes.cards,scout.field_notes.defenses,old_book.defenses
  intel.migrate(s)
  assert(scout.field_notes.cards==converted and scout.field_notes.defenses==defenses and old_book.defenses==book_defenses
    and #converted==1 and current.field_notes.cards[1]==card,"A second migration changed converted notes")
  intel.migrate(nil)
end
print("PASS 0.11 field notes and notebooks migrate once")
