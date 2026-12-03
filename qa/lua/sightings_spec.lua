-- Several ranked sightings per trip, each scanned from the scout's own position.
local intel=require("field.intelligence")
local purpose=require("field.target_purpose")
local contacts=require("field.contact_map")
local funnel=require("field.funnel")
local observer,units
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
game={forces={enemy=enemy,player=player,neutral={}}}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
defines={entity_status={working=1,no_power=2},command={attack=1,go_to_location=2}}
local surface={name="nauvis",index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,get_pollution=function() return 10 end,
  get_tile=function() return {collides_with=function() return false end} end}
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
  require("field.bases").migrate(s)
  local u={type="unit",name="small-biter",surface=surface,force=enemy,unit_number=60,position=point(0),
    valid=true,active=true,prototype={vision_distance=28},health=15}
  local spec
  for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=="scout" then spec=v end end
  assert(spec and spec.position.x==48 and spec.position.y==0,"Expected an outbound scout waypoint at x=48")
  -- Intelligence reads the mission's destination on the home leg only. This
  -- surface is free everywhere, so the walked home tile is the nest position.
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,destination=n.position}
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
-- A delivered card is a wave target (spec 5.2.12); 3,600 ticks after its
-- delivery a scout may search it again, in the card ranking.
local function searches(s,tick)
  local list={}
  for _,v in ipairs(intel.propose(s,n,tick,rules)) do if v.kind=="search" then list[#list+1]=v end end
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
  -- Delivery stores every card; their searches come in ranking order, best first.
  u.position=point(0)
  s.nests[1].witnessed=nil
  assert(step(s,op,u,120,true).outcome=="success")
  assert(s.nests[1].witnessed==120,"A delivered card was not witnessed by the receiving nest")
  local book=require("field.bases").book(s,s.nests[1].nest)
  assert(#book.cards==2 and book.cards[1].id==machine.unit_number,"Delivery lost a carried card")
  assert(funnel.status().cards_delivered==2 and funnel.status().by_kind.cards_delivered.scout==2,
    "Each stored card counts once, by the kind of the trip that carried it")
  assert(#book.defenses==2,"Delivery lost a defense sighting")
  assert(#searches(s,121)==0,"A fresh card was offered as a mission")
  local offered=searches(s,3721)
  assert(#offered==2 and offered[1].contact_id==machine.unit_number and offered[2].contact_id==solar.unit_number,
    "Expected two ranked searches")
  -- A repeated delivery of the same dated cards stores and counts nothing new.
  op.field_notes.stage="home"
  assert(step(s,op,u,130,true).outcome=="success" and funnel.status().cards_delivered==2)
  assert(s.nests[1].witnessed==120,"A delivery without a new card was witnessed")
end
print("PASS observed cover ranks a guarded plant below an open workshop; delivery stores all cards and ranks their searches")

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
  op.spec={source="intel",nest=n,kind="search",position=point(48),id="search:40:test",label="test",limit=1,
    contact_id=goal.unit_number,seen=0}
  intel.begin(s,op,0)
  u.position=point(48)
  step(s,op,u,60,true)
  local cards=op.field_notes.cards
  assert(#cards==4 and cards[1].id==goal.unit_number and not op.field_notes.missing,
    "The trip's own goal was dropped, got "..table.concat(ids(cards),","))
end
print("PASS the trip's goal card is carried first")

-- A relay held at a stand-off short of its receiver ends as a failed route
-- and delivers nothing from afar (review M2).
do
  local s,u,op=fixture()
  op.spec={source="intel",nest=n,kind="relay",position=point(200),id="relay:40:far",label="relay",limit=1,
    receiver={valid=true,unit_number=999,position=point(200)},payload={id=1,seen=0}}
  intel.begin(s,op,0)
  op.field_notes.standoff=point(100)
  op.destination=point(100)
  u.position=point(100)
  local r=step(s,op,u,60,true)
  assert(r and r.outcome=="failure" and r.reason=="Relay route failed","a relay delivered from its stand-off")
end
print("PASS a relay stopped short of its receiver delivers nothing")

-- Mid-route: no number of minor sightings ends the walk. An unguarded
-- worthwhile objective does.
do
  local s,u,op=fixture()
  local walk={{30,"electric-pole",40,8},{40,"radar",62,-6},{50,"assembling-machine",60,5,2},
    {60,"radar",75,8},{70,"electric-pole",84,-4}}
  for i,leg in ipairs(walk) do
    building(leg[2],leg[3],leg[4],leg[5])
    u.position=point(leg[1])
    assert(not step(s,op,u,60*i+30,false) and op.field_notes.stage=="out","Sighting "..i.." ended the walk")
    assert(#op.field_notes.cards==i,"Expected "..i.." distinct cards, got "..table.concat(ids(op.field_notes.cards),","))
  end
  local machine=building("assembling-machine",80,4,1)
  local turn=step(s,op,u,390,false)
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
  -- R79: the walk may stop at a stand-off outside the guns' reach + 8; it does not end.
  local r=step(s,op,u,90,false)
  assert(op.field_notes.stage=="out" and r and r.position and op.field_notes.standoff and dist(r.position,op.field_notes.standoff)==0,
    "A guarded plant should stop the walk at a stand-off, not end it")
  local cards=op.field_notes.cards
  assert(#cards==1 and cards[1].id==solar.unit_number and cards[1].guns==2,
    "Expected one guarded plant card, got "..table.concat(ids(cards),","))
end
-- A gun cluster yields defense sightings with reach and no cards.
do
  local s,u,op=fixture()
  gun(44,6);gun(46,6);gun(48,6)
  u.position=point(30)
  local r=step(s,op,u,90,false)
  assert(r and r.position and op.field_notes.standoff and dist(r.position,op.field_notes.standoff)==0
    and op.field_notes.stage=="out" and #op.field_notes.cards==0,"A gun cluster should stop the walk at a stand-off")
  local seen=op.field_notes.defenses
  assert(#seen==3,"Expected one sighting per turret")
  for _,row in ipairs(seen) do
    assert(row.reach==9 and row.seen==90 and row.name=="ammo-turret" and row.type=="ammo-turret" and row.position)
  end
  u.position=point(32)
  step(s,op,u,150,false)
  assert(#op.field_notes.defenses==3 and op.field_notes.defenses[1].seen==150,"A turret was recorded twice")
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
  local book=require("field.bases").book(s,s.nests[1].nest)
  assert(#book.cards==12,"Expected the notebook to keep 12 cards, got "..#book.cards)
  for _,card in ipairs(book.cards) do assert(card.id~=worst.unit_number,"The notebook kept its lowest-ranked card") end
  assert(funnel.status().cards_delivered==12,"Only stored cards count, got "..funnel.status().cards_delivered)
end
-- Delivery merges dated defense sightings by entity, the newest first.
do
  local s,u,op=fixture()
  local a,b=gun(44,6),gun(46,6)
  u.position=point(30)
  step(s,op,u,90,false)
  u.position=point(0)
  op.field_notes.stage="home"
  assert(step(s,op,u,150,true).outcome=="success")
  local book=require("field.bases").book(s,s.nests[1].nest)
  assert(#book.defenses==2)
  b.valid=false
  local c=gun(48,6)
  intel.begin(s,op,210)
  u.position=point(30)
  step(s,op,u,270,false)
  u.position=point(0)
  op.field_notes.stage="home"
  assert(step(s,op,u,330,true).outcome=="success")
  local by={}
  for _,row in ipairs(book.defenses) do assert(not by[row.id],"A turret was stored twice");by[row.id]=row end
  assert(#book.defenses==3 and by[a.unit_number].seen==270 and by[b.unit_number].seen==90 and by[c.unit_number].seen==270)
  assert(book.defenses[3].id==b.unit_number,"The oldest sighting should be last")
end
print("PASS technical guards and notebook bounds keep the best cards and merge defense sightings")

local function home(s,op,u,tick)
  u.position=point(0)
  op.field_notes.stage="home"
  assert(step(s,op,u,tick,true).outcome=="success")
  return require("field.bases").book(s,s.nests[1].nest)
end
local function card_missions(s,tick)
  local list={}
  for _,v in ipairs(intel.propose(s,n,tick,rules)) do
    if v.contact_id and v.kind=="search" then list[#list+1]=v end
  end
  return list
end

-- The menu offers at most two card-based missions, however many cards are current.
do
  local s,u,op=fixture()
  field(3)
  u.position=point(48)
  step(s,op,u,60,true)
  assert(#home(s,op,u,120).cards==3)
  assert(#card_missions(s,3721)==2,"Expected exactly two card-based missions")
end
-- Cards too old to report stay a direction for waves (spec 5.2.3), 12 at most,
-- up to 36,000 ticks after they were seen. They take no current card's place,
-- so a fresh card always gets in, and scouts search only current ones.
do
  local s,u,op=fixture()
  local targets=require("campaign.wave_targets")
  local bases=require("field.bases")
  local id=bases.of(s,n).id
  local function aims(tick)
    local list={}
    for _,t in ipairs(targets.candidates(s,id,tick)) do list[t.sector]=t end
    return list
  end
  local old=field(12)
  u.position=point(48)
  step(s,op,u,60,true)
  assert(#home(s,op,u,120).cards==12)
  for _,e in ipairs(old) do e.valid=false end
  local fresh=building("assembling-machine",66,0,2)
  intel.begin(s,op,20000)
  u.position=point(48)
  step(s,op,u,20060,true)
  local book=home(s,op,u,20120)
  assert(#book.cards==13 and book.cards[1].id==fresh.unit_number,"Old cards kept a fresh card out, or were dropped")
  local offered=card_missions(s,23721)
  assert(#offered==1 and offered[1].kind=="search" and offered[1].contact_id==fresh.unit_number,"An old card was searched")
  local by=aims(20200)
  assert(by[contacts.sector(point(48))] and by[contacts.sector(point(66))],"A wave lost the direction of an old card")

  -- The older set keeps its best 12: the second dozen outranks the first.
  fresh.valid=false
  local next_dozen={}
  for i=0,11 do next_dozen[i+1]=building("assembling-machine",38+i,0,1) end
  intel.begin(s,op,20200)
  u.position=point(48)
  step(s,op,u,20260,true)
  assert(#home(s,op,u,20300).cards==24,"Expected 12 current and 12 older cards")
  for _,e in ipairs(next_dozen) do e.valid=false end
  local last=building("assembling-machine",60,8,2)
  intel.begin(s,op,30000)
  u.position=point(48)
  step(s,op,u,30060,true)
  book=home(s,op,u,30120)
  local ids_now={}
  for _,card in ipairs(book.cards) do ids_now[card.id]=true end
  assert(#book.cards==13 and ids_now[last.unit_number],"The older cards exceed their bound, got "..#book.cards)
  for _,e in ipairs(next_dozen) do assert(ids_now[e.unit_number],"The older set dropped a better card") end

  -- 36,000 ticks after the sighting a card is gone.
  last.valid=false
  local newest=building("assembling-machine",60,-8,2)
  intel.begin(s,op,56300)
  u.position=point(48)
  step(s,op,u,56360,true)
  book=home(s,op,u,56420)
  ids_now={}
  for _,card in ipairs(book.cards) do ids_now[card.id]=true end
  assert(#book.cards==2 and ids_now[last.unit_number] and ids_now[newest.unit_number],
    "Cards older than 36,000 ticks stayed, got "..#book.cards)
end
-- A card delivered late is filed while a wave may still aim at it.
do
  local s,u=fixture()
  local function card(id,seen)
    return {id=id,kind="assembling-machine",name="assembling-machine",position=point(48),seen=seen,hops=0,trail={},
      front="G0L0F0W0",risk=0,guns=0,purpose_rank=3}
  end
  intel.file_sightings(s,n,{card(1,40000-36000),card(2,40000-36001)},{},40000)
  local book=require("field.bases").book(s,n)
  assert(#book.cards==1 and book.cards[1].id==1,"A late card was dropped, or one past 36,000 ticks filed")
end
print("PASS the notebook keeps 12 current and 12 older cards, up to 36,000 ticks")
-- Hits on walls and turrets are no cards and cannot push a target out.
do
  local s,u,op=fixture()
  local solar=building("solar-panel",48,10)
  gun(48,17)
  u.position=point(48)
  step(s,op,u,60,true)
  local book=home(s,op,u,120)
  assert(#book.cards==1 and book.cards[1].id==solar.unit_number)
  intel.impact(s,n,gun(20,4),130)
  for i=1,12 do intel.impact(s,n,building("wall",20+i,-4),130+i) end
  assert(#book.cards==1 and book.cards[1].id==solar.unit_number,"A defense hit became a card")
end
-- A recent card within the origin's own 36 tiles makes no mission; once it
-- is old enough it is searched like any other.
do
  local s=fixture()
  local machine=building("assembling-machine",20,0,1)
  local book=require("field.bases").book(s,n)
  book.cards={{id=machine.unit_number,kind=machine.type,name=machine.name,position=point(20),seen=100,delivered=100,
    hops=0,trail={n.unit_number},front="G0L0F0W0",risk=0,purpose_rank=3,origin=n.unit_number}}
  assert(#card_missions(s,110)==0,"A recent card within the nest's own sight became a mission")
  local search
  for _,v in ipairs(intel.propose(s,n,3710,rules)) do if v.kind=="search" then search=v end end
  assert(search and search.contact_id==machine.unit_number,"An old card within the nest's sight was no longer searched")
end
-- A reported hit has no observed risk and follows every observed card.
do
  local s,u,op=fixture()
  local solar=building("solar-panel",48,10)
  gun(48,17);gun(54,14)
  u.position=point(48)
  step(s,op,u,60,true)
  home(s,op,u,120)
  local machine=building("assembling-machine",40,0,1)
  intel.impact(s,n,machine,130)
  local offered=searches(s,3731)
  assert(#offered==2 and offered[1].contact_id==solar.unit_number and offered[2].contact_id==machine.unit_number,
    "An unobserved risk ranked as the safest")
  assert(contacts.rank_sighting({id=2,risk=3,purpose_rank=0,distance=900},{id=1,purpose_rank=5,distance=1}))
end
-- A survey delivers everything else it saw. The goal follows its own rule.
do
  local s,u,op=fixture()
  local goal=building("assembling-machine",48,10,1)
  local other=building("assembling-machine",48,-10,1)
  local guard=gun(40,-20)
  op.spec={source="intel",nest=n,kind="survey",position=point(48),id="survey:40:test",label="test",limit=1,
    contact_id=goal.unit_number,seen=0,subject={id=goal.unit_number,name=goal.name,force_index=1,
    position=point(48,10),pole=1,struck=0}}
  intel.begin(s,op,0)
  u.position=point(48)
  step(s,op,u,60,true)
  assert(op.field_notes.stage=="home" and #op.field_notes.cards==2)
  u.position=point(0)
  assert(step(s,op,u,120,true).outcome=="success")
  local book=require("field.bases").book(s,s.nests[1].nest)
  assert(#book.cards==1 and book.cards[1].id==other.unit_number,"A survey lost its other sightings")
  assert(#book.defenses==1 and book.defenses[1].id==guard.unit_number,"A survey lost its defense sightings")
end
print("PASS fresh cards, observed risk first, no defense cards from hits, full survey delivery, two missions")

-- Field notes from 0.11 carried one card. The migration converts them once.
do
  local card={id=7,seen=5,name="radar",kind="radar",position=point(60)}
  local scout={field_notes={stage="home",card=card}}
  local empty={field_notes={stage="out"}}
  local current={field_notes={stage="out",cards={card},defenses={}}}
  local plain={}
  local wall={id=8,seen=5,name="stone-wall",kind="wall",position=point(61)}
  local old_book={cards={wall,card}}
  local s={missions={[1]=scout,[2]=empty,[3]=current,[4]=plain},operations={[5]={field_notes={card=card}}},
    nests={{id=40,nest=n,notebook=old_book}},index={[40]=1}}
  intel.migrate(s)
  assert(#scout.field_notes.cards==1 and scout.field_notes.cards[1]==card and scout.field_notes.card==nil)
  assert(#scout.field_notes.defenses==0 and #empty.field_notes.cards==0 and #current.field_notes.cards==1)
  assert(not plain.field_notes and s.operations[5].field_notes.cards[1]==card)
  local book=require("field.bases").book(s,n)
  assert(not s.nests[1].notebook and book.defenses and #book.defenses==0,"The base notebook needs defense sightings")
  assert(#book.cards==1 and book.cards[1]==card,"Old defense cards must leave the notebook")
  local converted,defenses,book_defenses=scout.field_notes.cards,scout.field_notes.defenses,book.defenses
  intel.migrate(s)
  assert(scout.field_notes.cards==converted and scout.field_notes.defenses==defenses
    and require("field.bases").book(s,n)==book and book.defenses==book_defenses and #book.cards==1
    and #converted==1 and current.field_notes.cards[1]==card,"A second migration changed converted notes")
  intel.migrate(nil)
end
print("PASS 0.11 field notes and notebooks migrate once")
