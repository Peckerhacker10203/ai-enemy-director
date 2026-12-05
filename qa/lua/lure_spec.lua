-- The look extension by difficulty (spec 5.7.5) and the decoy lure (5.7.6): a
-- trail scout does not turn home for a building that may be a decoy, a wave
-- that finds only that building marks its spot, and the base ranks a lone
-- unguarded card near such a spot below every other card.
local intel=require("field.intelligence")
local trail=require("field.trail")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local contacts=require("field.contact_map")
local funnel=require("field.funnel")
local notes=require("campaign.wave_notes")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

local units
local enemy={index=2,get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local surface={name="nauvis",index=1,is_chunk_generated=function() return true end,count_tiles_filtered=function() return 0 end,
  get_tile=function() return {collides_with=function() return false end} end,get_pollution=function(p) return math.max(0,p.x) end,
  entity_prototype_collides=function() return false end}
surface.find_entities_filtered=function(q)
  local kinds={}
  for _,k in ipairs(type(q.type)=="table" and q.type or {q.type}) do kinds[k]=true end
  local result={}
  for _,e in ipairs(units) do
    if q.limit and #result>=q.limit then break end
    local seen=q.area and math.abs(e.position.x-(q.area[1][1]+q.area[2][1])/2)<=(q.area[2][1]-q.area[1][1])/2
      and math.abs(e.position.y-(q.area[1][2]+q.area[2][2])/2)<=(q.area[2][2]-q.area[1][2])/2
      or not q.area and dist(e.position,q.position)<=q.radius^2
    if e.valid and (not q.type or kinds[e.type]) and seen then result[#result+1]=e end
  end
  return result
end
local n={name="biter-spawner",type="unit-spawner",unit_number=40,surface=surface,valid=true,active=true,
  force=enemy,position=point(0),prototype={vision_distance=36}}
local next_id=100
local function building(kind,name,x,y,prototype)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=1,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
local function gun(x,y) return building('ammo-turret','gun-turret',x,y,{is_building=true,attack_parameters={range=18}}) end
-- A working plant of purpose rank 3, and of rank 4 when it makes ammunition.
local function plant(x,y) return building('assembling-machine','assembling-machine-1',x,y) end
local function arsenal(x,y)
  local e=plant(x,y)
  e.get_recipe=function() return {products={{type='item',name='firearm-magazine'}}} end
  return e
end
local function pole(x,y) return building('electric-pole','small-electric-pole',x,y) end

local s
local function scene()
  game={forces={enemy=enemy,player=player,neutral={}},tick=0}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}}},
    item={['firearm-magazine']={type='ammo'}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=false}}}
  storage={}
  units={}
  s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  return bases.book(s,n)
end
local function leave(kind)
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local v={source="intel",kind=kind or 'trail',nest=n,position=point(kind and 90 or 0),id="trail:40:test",pursuit="trail:40",limit=1}
  local op={id=1,nest=n,spec=v,origin=n.position,started=0,cost=1,scout=u,group={valid=true,members={u}},
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  local start=intel.begin(s,op,0)
  op.destination=start and start.position or v.position
  return op,u,op.field_notes.trail
end
local function step(op,u,tick,arrived,difficulty)
  local result=intel.step(s,op,u,tick,arrived,{difficulty=difficulty or 'medium',alternate_route=true,experience=false})
  if result and result.position then op.destination=result.position end
  return result
end
local function reach(op,u,tick)
  u.position=point(op.destination.x,op.destination.y)
  return step(op,u,tick,true)
end
local function home(op,u,tick)
  for i=1,40 do
    local result=reach(op,u,tick+i)
    if result.outcome then return result end
  end
  error("The scout did not get home")
end

-- A spent budget at a clear look walk through a filed gap gets more ticks, on
-- the budget and the deadline alike, as often as the difficulty allows.
do
  -- A deadline the budget check at the tick finds just spent.
  local function spent(op,u,t,tick)
    local path={u.position}
    for i=#t.legs,1,-1 do path[#path+1]=t.legs[i] end
    path[#path+1]=op.origin
    op.deadline=tick+math.floor(deadlines.length(path)/deadlines.group_pace(.3)*1.25)+900
    return op.deadline
  end
  local function looking(difficulty)
    scene()
    local op,u,t=leave()
    reach(op,u,1)
    trail.sight(op.field_notes,{{id=1,position=point(70,40),reach=18}})
    op.field_notes.weak_points={{id='70,0',position=point(70),span=30,seen=1}}
    t.filed={['70,0']={ground=true,far=point(1)}}
    local p=trail.perimeter_step(op.field_notes,u,2)
    assert(near(p,point(70)) and t.walk.kind=='look',"The scout does not walk to look through the gap")
    t.goal,op.destination=p,p
    u.position=point(40)
    return op,u,t
  end
  for _,row in ipairs{{0,0,'easy'},{1,900,'medium'},{1,1800,'hard'},{2,1800,'nightmare'}} do
    local difficulty=row[3]
    local op,u,t=looking(difficulty)
    for i=1,row[1] do
      local before=spent(op,u,t,60*i+30)
      local result=step(op,u,60*i+30,false,difficulty)
      assert(op.field_notes.stage=='out' and near(result.position,point(70)),difficulty..": no look extension "..i)
      equal(op.deadline,before+row[2],difficulty..": deadline after extension "..i)
      equal(t.extended,60*i+30,"tick of the last extension")
    end
    local before=spent(op,u,t,630)
    step(op,u,630,false,difficulty)
    equal(t.ended,'budget',difficulty..": end without an extension left")
    equal(op.deadline,before,difficulty..": deadline without an extension")
    equal(funnel.status().look_extensions,row[1],difficulty..": extensions counted")
  end
  -- A trip of a 0.20 save that had its extension holds only the tick of it.
  local op,u,t=looking('hard')
  t.extended=30
  spent(op,u,t,90)
  step(op,u,90,false,'hard')
  equal(t.ended,'budget',"end of a saved trip that had its extension")
  op,u,t=looking('nightmare')
  t.extended=30
  for i=1,2 do
    spent(op,u,t,60*i+30)
    step(op,u,60*i+30,false,'nightmare')
    equal(t.ended,i==2 and 'budget' or nil,"end of a saved trip at its spent budget "..i)
  end
end
print("PASS a look extension is none on Easy, 900 ticks on Medium, 1,800 on Hard and twice 1,800 on Nightmare")

-- What the scout does about the buildings in its view after the given legs.
local function judged(legs,build,arrived)
  scene()
  local op,u,t=leave()
  for i=1,legs do reach(op,u,i) end
  assert(op.field_notes.stage=='out' and t.out==legs+1,"The scout does not stand after leg "..legs)
  build(u.position.x)
  if arrived then reach(op,u,90) else step(op,u,90,false) end
  return t.ended or op.field_notes.stage,op,u,t
end
local function continued() return funnel.status().trail_end_lure_continue end

-- One plant of rank 3 in the first half of the legs keeps the scout going. It
-- files the card, counts the trip once and brings the card home.
do
  local card
  local stage,op,u,t=judged(1,function(x) card=plant(x+20,10) end)
  equal(stage,'out',"stage at a lone plant")
  equal(op.field_notes.cards[1] and op.field_notes.cards[1].id,card.unit_number,"the card in the notes")
  equal(continued(),1,"trips that went on past a decoy")
  equal(funnel.status().by_kind.trail_end_lure_continue.trail,1,"trails that did")
  step(op,u,150,false)
  equal(op.field_notes.stage,'out',"stage at the next scan")
  plant(u.position.x+2,30)
  step(op,u,210,false)
  equal(continued(),1,"trips counted after three scans")
  op.field_notes.hit=true
  step(op,u,225,false)
  home(op,u,200)
  local ids={}
  for _,c in ipairs(bases.book(s,n).cards) do ids[c.id]=true end
  assert(ids[card.unit_number],"The card of the lone plant was not delivered")
end
-- Half of the twelve legs walked: the sixth counts once the scout is there.
do
  local function lone(x) plant(x+36,10) end
  equal(judged(5,lone),'out',"on the sixth leg")
  equal(judged(5,lone,true),'objective',"at the end of the sixth leg")
  equal(continued(),0,"trips that turned home at a plant")
  equal(judged(6,lone),'objective',"on the seventh leg")
end
-- The walks of a perimeter probe are no legs: the sixth leg is walked.
do
  scene()
  local op,u,t=leave()
  t.out,t.walk=6,{kind='step'}
  assert(trail.halfway(t,false),"A probe after the sixth leg is not halfway")
  t.walk={kind='leg'}
  assert(not trail.halfway(t,false),"The sixth leg counts before it is walked")
end
-- Rank 4 is worth the way home at once, and so are three objectives within 24
-- tiles of each other's middle one, whatever the other two are.
equal(judged(1,function(x) arsenal(x+20,10) end),'objective',"an ammunition plant")
equal(judged(1,function(x) plant(x+20,0) pole(x+20,24) pole(x+20,-24) end),'objective',"a plant and two poles")
equal(judged(1,function(x) plant(x+20,0) pole(x+20,24) pole(x+20,-24.5) end),'out',"a plant with one pole near it")
equal(judged(1,function(x) plant(x+20,0) pole(x+20,10) end),'out',"a plant and a pole")
-- What the trip saw earlier counts, also out of view.
do
  local stage,op,u,t=judged(1,function(x) pole(x+36,0) pole(x+36,2) end)
  equal(stage,'out',"stage at two poles")
  units={}
  u.position=point(u.position.x+20,-30)
  plant(u.position.x+2,-14)
  step(op,u,150,false)
  equal(t.ended,'objective',"end at a plant near two poles seen before")
end
-- A guarded plant is no decoy, and an objective the base knows is no news.
do
  local stage=judged(1,function(x) plant(x+30,0) gun(x+38,0) end)
  equal(stage,'out',"stage at a guarded plant")
  equal(continued(),0,"trips counted at a guarded plant")
  -- A turret the trip saw before, gone from this view, still covers it.
  for _,build in ipairs{plant,arsenal} do
    local end_of,op,u,t=judged(1,function(x) gun(x+38,0) end)
    units={}
    build(60,0)
    trail.sight(op.field_notes,{{id=900,position=point(75,0),reach=18}})
    op.destination=point(40)
    t.goal=point(40)
    u.position=point(38)
    step(op,u,150,false)
    equal(t.ended,nil,"end at a plant in the reach of a turret seen before")
    equal(continued(),0,"trips counted at a plant in the reach of a turret seen before")
  end
end
-- A scout sent to a waypoint turns home for a lone plant as before.
do
  scene()
  local op,u=leave('scout')
  plant(50,10)
  u.position=point(30)
  step(op,u,90,false)
  equal(op.field_notes.stage,'home',"stage of a waypoint scout at a lone plant")
  -- A view too full of turrets cannot show that it is unguarded.
  scene()
  op,u=leave('scout')
  plant(50,-10)
  for i=1,64 do gun(40,20+i/16) end
  u.position=point(30)
  step(op,u,90,false)
  equal(op.field_notes.stage,'out',"stage of a waypoint scout in a blind scan")
end
print("PASS a trail scout passes a possible decoy by, files its card and goes on")

-- A wave on its way from staging to a card's goal.
local function wave_at(x,y,target,phase)
  local u={type='unit',name='small-biter',surface=surface,force=enemy,unit_number=70,position=point(x,y),valid=true,active=true,
    prototype={vision_distance=30,speed=.2},health=15}
  return {base=bases.of(s,n).id,phase=phase or 'dispatched',group={position=u.position,members={u}},members={[70]=true},
    target=target and {kind='sector',card=target,sector=contacts.sector(target.position)}},u
end
local function card_of(e,seen)
  return {id=e.unit_number,kind=e.type,name=e.name,position=point(e.position.x,e.position.y),seen=seen or 1,hops=0,trail={},
    guns=0,risk=0,purpose_rank=3,health=300}
end
local function look(wave,u,x,y,tick)
  u.position=point(x,y)
  wave.group.position=u.position
  notes.observe(s,wave,tick)
end
local function report(wave,tick)
  wave.group.position=point(20)
  return notes.deliver(s,wave,tick)
end

-- It stands near the goal and has seen nothing but that building: its spot is
-- a lure, also when the wave has razed it since.
do
  local book=scene()
  local e=plant(300,0)
  book.cards={card_of(e)}
  local wave,u=wave_at(272,0,book.cards[1])
  look(wave,u,272,0,100)
  assert(not book.lures,"The base learned of the lure before the wave was back")
  report(wave,101)
  assert(not book.lures,"A building seen from afar was taken for a decoy")
  look(wave,u,286,0,110)
  wave.notes.cards={}
  assert(report(wave,120),"A lure was no news")
  assert(not report(wave,121),"A lure the base knows was news")
  equal(#book.lures,1,"lures")
  assert(near(book.lures[1].position,point(300)) and book.lures[1].seen==110,"The lure is not the card's spot")
  look(wave,u,286,0,130)
  report(wave,140)
  equal(book.lures[1].seen,110,"tick of a lure told once")
  -- Razed before the wave came near.
  book=scene()
  e=plant(300,0)
  book.cards={card_of(e)}
  wave,u=wave_at(272,0,book.cards[1])
  look(wave,u,272,0,100)
  units={}
  look(wave,u,290,0,110)
  report(wave,120)
  equal(book.lures and #book.lures,1,"lures after the building was razed")
  equal(#book.cards,0,"cards after the building was razed")
end
-- What a wave finds alone where it goes on after its target says nothing: it may have
-- razed the rest itself.
do
  local book=scene()
  local e=plant(300,0)
  book.cards={card_of(e)}
  local wave,u=wave_at(272,0,book.cards[1])
  wave.target.kind='further'
  look(wave,u,286,0,110)
  report(wave,120)
  assert(not book.lures,"The last building of a place the wave razed was taken for a decoy")
end
-- A new building on the spot is the building the card names.
do
  local book=scene()
  local e=plant(300,0)
  local card=card_of(e)
  units={}
  plant(300,0)
  book.cards={card}
  local wave,u=wave_at(290,0,card)
  look(wave,u,290,0,100)
  report(wave,110)
  equal(book.lures and #book.lures,1,"lures where a decoy was built again")
end
-- Anything else within 24 tiles of it, seen at any time on the way, makes it
-- none; so do an empty spot, a crowded view, another phase and a wave
-- without a card.
do
  local function marks(build,phase,far)
    local book=scene()
    local e=plant(300,0)
    local card=card_of(e)
    book.cards={card}
    build(e)
    local wave,u=wave_at(272,0,far~='trail' and card or nil,phase)
    if far=='trail' then wave.target={kind='trail'} end
    look(wave,u,272,0,100)
    if far=='razed' then units={e} elseif far=='one' then table.remove(units,2) end
    look(wave,u,290,0,110)
    wave.phase='home'
    report(wave,120)
    return book.lures and #book.lures or 0
  end
  equal(marks(function() end),1,"lures at a lone building")
  equal(marks(function() pole(300,24) end),0,"lures with a pole 24 tiles off")
  equal(marks(function() pole(300,24.5) end),1,"lures with a pole farther off")
  equal(marks(function() gun(310,0) end),0,"lures with a gun beside it")
  equal(marks(function() pole(280,0) end,nil,'razed'),0,"lures where the wave razed the rest")
  equal(marks(function() gun(280,0) end,nil,'razed'),0,"lures where the wave razed the gun")
  equal(marks(function() gun(280,0) gun(266,0) end,nil,'one'),0,"lures where the wave razed the near gun")
  equal(marks(function() for i=1,64 do gun(265,i/16) end end),0,"lures in a view too full of guns")
  equal(marks(function() units={} end),0,"lures at an empty spot")
  equal(marks(function() units={} gun(300,0) end),0,"lures where a gun replaced the building")
  equal(marks(function() for i=1,48 do building('wall','stone-wall',280,i/4) end end),0,"lures in a crowded view")
  equal(marks(function() end,'staging'),0,"lures before the wave goes")
  equal(marks(function() end,nil,'trail'),0,"lures of a wave without a card")
end
-- One more look shows more: the spot is none any more, as long as the base was
-- not told. A wave turned to another card judges that one.
do
  local book=scene()
  local e,other=plant(300,0),plant(300,200)
  book.cards={card_of(e),card_of(other)}
  local wave,u=wave_at(290,0,book.cards[1])
  look(wave,u,290,0,100)
  pole(310,0)
  look(wave,u,295,0,110)
  report(wave,120)
  assert(not book.lures,"A building with another beside it was marked")
  wave.target={kind='sector',card=card_of(other),sector='x'}
  look(wave,u,290,200,130)
  report(wave,140)
  assert(#book.lures==1 and near(book.lures[1].position,point(300,200)),"The second card's spot was not judged")
end
-- A lure the base was not told of outlives the next target and a merge.
do
  local book=scene()
  local first,second,third=plant(300,0),plant(300,200),plant(300,400)
  local function found(e)
    local wave,u=wave_at(290,e.position.y,card_of(e))
    look(wave,u,290,e.position.y,100+e.position.y)
    return wave,u
  end
  local function told()
    local list={}
    for i,row in ipairs(book.lures or {}) do list[i]=row.position.y..'@'..row.seen end
    return table.concat(list,' ')
  end
  local wave,u=found(first)
  wave.target={kind='sector',card=card_of(second),sector='x'}
  look(wave,u,290,200,300)
  local host=found(third)
  notes.absorb(s,host,wave)
  report(host,600)
  equal(told(),'400@500 200@300 0@100',"lures of a wave with two targets and the wave that took it over")
  book.lures=nil
  report(host,610)
  equal(told(),'',"lures told twice")
  -- It is news also when the wave has nothing else to tell.
  wave,u=found(first)
  wave.target={kind='sector',card=card_of(second),sector='x'}
  look(wave,u,290,-200,620)
  wave.notes.cards={}
  assert(report(wave,630),"A lure of an earlier target was no news")
  equal(told(),'0@100',"lures of a wave without cards")
end
-- A wave that takes over another's notes tells of its lure.
do
  local book=scene()
  local e=plant(300,0)
  book.cards={card_of(e)}
  local donor,u=wave_at(290,0,book.cards[1])
  look(donor,u,290,0,100)
  local wave=wave_at(20,0)
  wave.phase='holding'
  notes.absorb(s,wave,donor)
  report(wave,120)
  equal(book.lures and #book.lures,1,"lures of the merged wave")
  -- A donor without one leaves the wave its own.
  look(donor,u,290,0,130)
  donor.notes.spot.told=nil
  notes.absorb(s,donor,wave_at(20,0))
  assert(donor.notes.spot and donor.notes.spot.single==130,"The wave lost its own lure in the merge")
  -- Two full notes: the decoy goes first.
  wave=wave_at(20,0)
  notes.of(wave).cards[1]=card_of(plant(300,0),125)
  notes.of(wave).scanned=125
  donor=wave_at(20,0)
  for i=1,24 do
    local other=card_of(plant(600+50*i,300),125)
    other.risk=5
    notes.of(donor).cards[i]=other
  end
  notes.absorb(s,wave,donor)
  equal(#wave.notes.cards,24,"cards of the merged notes")
  for _,c in ipairs(wave.notes.cards) do assert(c.position.x>300,"The merged notes kept the decoy for a better card") end
end
print("PASS a wave that finds only the building it was sent to marks a lure")

-- The book holds the 16 newest lures, one per spot, for 36,000 ticks.
do
  local book={}
  for _,i in ipairs{3,1,2} do bases.note_lure(book,point(i),i) end
  bases.note_lure(book,point(1),9)
  bases.note_lure(book,point(1),5)
  local list=bases.lures(book,10)
  assert(#list==3 and list[1].seen==9 and list[1].position.x==1 and list[3].seen==2,"One spot holds two lures")
  for i=20,40 do bases.note_lure(book,point(i),i) end
  assert(#book.lures==16 and book.lures[1].seen==40 and book.lures[16].seen==25,"The book does not hold the 16 newest")
  equal(#bases.lures(book,36025),16,"lures at 36,000 ticks")
  equal(#bases.lures(book,36026),15,"lures at 36,001 ticks")
  equal(#bases.lures({},1),0,"lures of an older save")
end
print("PASS a lure stands for 36,000 ticks and the book holds 16")

-- A lone unguarded card within 32 tiles of a lure ranks below every other, also
-- below one without observed risk. The card a trip was sent for still leads.
do
  local function card(id,x,y,more)
    local c={id=id,position=point(x,y),seen=1,risk=0,guns=0,purpose_rank=5}
    for k,v in pairs(more or {}) do c[k]=v end
    return c
  end
  local function order(cards,lures)
    local list={}
    for i,c in ipairs(intel.rank_cards(cards,point(0),lures or {})) do list[i]=c.id end
    return table.concat(list,' ')
  end
  local lure={{position=point(100),seen=1}}
  local plain=card(2,500,0,{risk=9,purpose_rank=1})
  local hit={id=3,position=point(0,400),seen=1}
  equal(order({card(1,100,32),plain,hit}),'1 2 3',"order without a lure")
  equal(order({card(1,100,32),plain,hit},lure),'2 3 1',"order with a lure 32 tiles off")
  equal(order({card(1,100,32.5),plain,hit},lure),'1 2 3',"order with a lure farther off")
  equal(order({card(1,100,0,{guns=1}),plain,hit},lure),'1 2 3',"order of a guarded card")
  equal(order({card(1,100,0),card(4,100,24),plain},lure),'1 4 2',"order of two cards that stand together")
  equal(order({card(1,100,0),card(4,100,24.5),plain},lure),'2 1 4',"order of two lone cards")
  equal(order({card(1,100,0),card(4,100,30),plain,hit},{lure[1],{position=point(900),seen=1}}),'2 3 1 4',"order with two lures")
end
-- The notebook drops it first and offers its search last; a trip keeps it last.
do
  local book=scene()
  bases.note_lure(book,point(300),0)
  local function search()
    local list={}
    for _,v in ipairs(intel.propose(s,n,4000,{difficulty='medium',alternate_route=true,experience=false})) do
      if v.kind=='search' then list[#list+1]=v.contact_id end
    end
    return table.concat(list,' ')
  end
  local recruits=require('field.recruitment')
  local capacity=recruits.capacity
  recruits.capacity=function() return 2 end
  local decoy=card_of(plant(300,0),100)
  decoy.delivered=100
  book.cards={decoy}
  equal(search(),tostring(decoy.id),"searches of a base that knows only the decoy")
  for i=1,2 do
    local other=card_of(plant(600,200*i),100)
    other.delivered,other.risk=100,5
    book.cards[#book.cards+1]=other
  end
  assert(not search():find(tostring(decoy.id),1,true),"The decoy was searched before other cards")
  recruits.capacity=capacity
  -- Twelve worse cards and the decoy: a full notebook drops the decoy.
  units={}
  book.cards={decoy}
  local wave=wave_at(20,0)
  wave.phase='home'
  for i=1,12 do
    local other=card_of(plant(600+50*i,300),200)
    other.risk=5
    notes.of(wave).cards[i]=other
  end
  report(wave,210)
  equal(#book.cards,12,"cards of the notebook")
  for _,c in ipairs(book.cards) do assert(c.id~=decoy.id,"The notebook kept the decoy for a better card") end
end
do
  local book=scene()
  bases.note_lure(book,point(60,-10),0)
  local op,u=leave()
  reach(op,u,1)
  plant(60,0)
  pole(60,30)
  step(op,u,90,false)
  equal(op.field_notes.cards[1].kind,'electric-pole',"the first card of a trip near a lure")
  local wave,w=wave_at(55,10)
  look(wave,w,55,10,70)
  equal(wave.notes.cards[1].kind,'electric-pole',"the first card of a wave near a lure")
end
print("PASS a lone unguarded card near a lure ranks below every other card")
