-- Perimeter probing: a trail scout that meets a defended line follows it at
-- reach + 8 tiles from the nearest seen turret, looks for weak points, sees
-- only as deep behind the line as its vision allows and reports what it saw.
-- A lead to a card seen through a weak point marches via that weak point.
local intel=require("field.intelligence")
local trail=require("field.trail")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

local observer,units,air,water
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local function watched(p)
  if observer then
    assert(math.sqrt(dist(p,observer.position))<=40+1e-9,"Scout read beyond its vision")
  end
end
local surface={name="nauvis",index=1,is_chunk_generated=function() return true end,
  get_tile=function() return {collides_with=function() return false end} end}
surface.get_pollution=function(p) watched(p) return air(p) end
surface.entity_prototype_collides=function(name,p)
  watched(p)
  return water~=nil and water(p)
end
surface.find_entities_filtered=function(q)
  if observer then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=40,
      "Scout queried beyond its vision")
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
local rules={difficulty="medium",alternate_route=true,experience=false}
local next_id=100
local function building(kind,name,x,y,prototype)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=1,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
-- Turret types with the ranges of their base prototypes.
local weapons={gun={'ammo-turret','gun-turret',18},laser={'electric-turret','laser-turret',24},
  flame={'fluid-turret','flamethrower-turret',30},rocket={'ammo-turret','rocket-turret',36}}
local function turret(kind,x,y)
  local w=weapons[kind]
  return building(w[1],w[2],x,y,{is_building=true,attack_parameters={range=w[3]}})
end
local function assembler(x,y) return building("assembling-machine","assembling-machine-1",x,y) end

-- A scout waits three tiles east of the nest; pollution rises toward +x unless a scene says otherwise.
-- The base's recent lost routes, when given, are filed before the trip begins.
local function fixture(field,routes)
  game={forces={enemy=enemy,player=player,neutral={}}}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  storage={}
  units={}
  air=field or function(p) return math.max(0,p.x) end
  water=nil
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  if routes then bases.book(s,n).lost_routes=routes end
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local spec={source="intel",kind="trail",nest=n,position=point(0),id="trail:40:scent",pursuit="trail:40",limit=1}
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,group={valid=true,members={u}},
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  observer=u
  local start=intel.begin(s,op,0)
  observer=nil
  op.destination=start.position
  return s,u,op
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
-- A line of turrets of one kind along x=85, one every `spacing` tiles for y
-- in [from, to].
local line_x=85
local function line(kind,from,to,spacing)
  for y=from,to,spacing do turret(kind,line_x,y) end
end
-- The scout finishes its first leg at x=35, out of sight of the line, and
-- heads east. Mid-leg it stands `gap` tiles from the line, inside the
-- turrets' reach + 8: the re-check sees the line and the trail, blocked on
-- every heading, turns into a perimeter probe that first backs out.
local function meet(s,op,u,gap)
  reach(s,op,u,1)
  u.position=point(line_x-gap)
  return step(s,op,u,120,false)
end

-- Squared distance from q to the segment a-b.
local function segment(a,b,q)
  local dx,dy=b.x-a.x,b.y-a.y
  local f=math.max(0,math.min(1,((q.x-a.x)*dx+(q.y-a.y)*dy)/(dx*dx+dy*dy)))
  return (a.x+f*dx-q.x)^2+(a.y+f*dy-q.y)^2
end
-- A straight walk keeps reach + 8 tiles from every seen turret.
local function walk_clear(t,from,to)
  for _,turret in ipairs(t.turrets) do
    if segment(from,to,turret.position)<(turret.reach+8)^2-1e-6 then return false end
  end
  return true
end
-- Walk home and deliver. Every walk on the way home keeps clear of every
-- seen turret's reach + 8 tiles.
local function home(s,op,u,tick)
  local t=op.field_notes.trail
  local result
  for i=1,40 do
    result=reach(s,op,u,tick+i)
    if not result.position then return result end
    assert(walk_clear(t,u.position,result.position),"The way home passes within a seen turret's reach + 8")
  end
  error("The scout did not get home")
end

-- Part 1: the fixes to trail legs a perimeter probe depends on.
-- A blocked plan leaves the count of legs without a gain alone.
do
  local s,u,op=fixture(function() return 10 end)
  local t=op.field_notes.trail
  u.position=point(35)
  trail.sight(op.field_notes,{{id=1,position=point(45),reach=18},{id=2,position=point(35,-12),reach=18},
    {id=3,position=point(35,12),reach=18}})
  observer=u
  local p,reason=trail.plan_leg(op.field_notes,u)
  observer=nil
  assert(not p and reason=="blocked","The scout was not blocked")
  assert(t.flat==0 and t.out==1,"A blocked plan counted a leg")
end
print("PASS a blocked plan counts no leg and no leg without a gain")

-- A leg cancelled by the 60-tick re-check counts neither as a leg nor as a
-- leg without a gain: the flat trail re-plans instead of turning home.
do
  local s,u,op=fixture(function() return 10 end)
  local t=op.field_notes.trail
  reach(s,op,u,1)
  assert(t.flat==1 and t.out==2,"The first flat leg was not counted")
  u.position=point(50)
  turret("gun",80,0)
  local result=step(s,op,u,120,false)
  assert(op.field_notes.stage=="out" and result and result.position,"The cancelled leg turned the scout home")
  assert(t.flat==1 and t.out==2 and t.heading==270,"The cancelled leg was counted")
end
print("PASS a cancelled leg counts neither as a leg nor as one without a gain")

-- A turret seen after the scout passed puts a trail point inside its reach
-- + 8 tiles and the straight walk to the next point within it: the way home
-- passes both and walks to the first trail point it reaches clear.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  for leg=1,3 do reach(s,op,u,leg) end
  t.legs={point(40,-60),point(40,30),point(75,0),point(99,0)}
  trail.sight(op.field_notes,{{id=1,position=point(70,10),reach=18}})
  op.field_notes.hit=true
  local result=step(s,op,u,77,false)
  assert(op.field_notes.stage=="back" and near(result.position,point(40,-60)),"The way home did not pass the covered walk")
  assert(walk_clear(t,u.position,result.position),"The way home passes within reach + 8")
  result=home(s,op,u,80)
  assert(result.outcome=="success","The scout did not get home")
end
print("PASS the way home passes trail points and walks within a seen turret's reach + 8")

-- Part 2: following the line.
-- Turrets every 20 tiles; the two either side of the gap stand 82 tiles
-- apart, so 30 tiles of the line lie beyond every turret's reach + 8.
-- Pollution is higher to the south: the scout follows the line south first,
-- walks on past the last turret until it sees the far one, finds the gap
-- within eight steps, looks through it and sees the assembler behind the line.
-- Its cancel point inside the first turret's reach + 8 is no way home.
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("gun",-200,60,20)
  line("gun",142,300,20)
  local behind=assembler(112,100)
  local result=meet(s,op,u,20)
  assert(t.perimeter and op.field_notes.stage=="out","The defended line did not start a perimeter probe")
  equal(t.perimeter.side,-1,"first side")
  assert(near(result.position,point(59,0)),"The scout did not back out to reach + 8")
  local tick=200
  -- Arriving at step k-1, the scout plans step k; until it sees the turret
  -- beyond the gap from step 7 it reports no weak point.
  for k=1,7 do
    result=reach(s,op,u,tick+k)
    assert(near(result.position,point(59,16*k)),"Step "..k.." does not follow the line south at reach + 8")
    equal(#op.field_notes.weak_points,0,"weak points before step "..k)
  end
  result=reach(s,op,u,tick+8)
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24 and w.seen==tick+8,"The gap was not recorded at step 7 as a weak point")
  assert(math.abs(w.position.x-line_x)<1e-6 and math.abs(w.position.y-101)<1e-6 and math.abs(w.span-30)<1e-6,
    "The weak point is not the open 30 tiles of the gap")
  for _,turret in ipairs(t.turrets) do
    assert(dist(w.position,turret.position)>=(turret.reach+8)^2,"A seen turret covers the weak point")
  end
  assert(near(result.position,w.position),"The scout did not walk to the weak point to look through it")
  result=reach(s,op,u,tick+9)
  local card=op.field_notes.cards[1]
  assert(card and card.id==behind.unit_number,"The scout did not see the assembler behind the gap")
  assert(op.field_notes.stage=="back" and t.ended=="objective","The unguarded assembler did not turn the scout home")
  for _,p in ipairs(t.legs) do
    for _,turret in ipairs(t.turrets) do
      assert(dist(p,turret.position)>=(turret.reach+8)^2,"A trail point lies within reach + 8")
    end
  end
  result=home(s,op,u,tick+10)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local book=bases.book(s,n)
  assert(book.weak_points[1] and book.weak_points[1].span>=24,"The weak point did not reach the notebook")
  assert(book.cards[1].id==behind.unit_number and book.cards[1].weak_point and near(book.cards[1].weak_point.position,w.position),
    "The assembler behind the gap was not delivered as seen through the weak point")

  -- A lead to the card marches via the weak point.
  local lead
  for _,v in ipairs(intel.propose(s,n,250,rules)) do if v.kind=="lead" then lead=v end end
  assert(lead and lead.approach and lead.approach.weak_point,"The lead does not carry the weak point")
  assert(near(lead.position,book.weak_points[1].position) and near(lead.final_position,behind.position),
    "The lead does not advance via the weak point")
  assert(near(lead.approach.goal,behind.position) and lead.approach.seen==book.weak_points[1].seen,"approach fields")
  assert(lead.label:find("Advance through the scouted gap to assembling-machine-1",1,true),"lead label")

  local function march(v)
    local g={type="unit",name="small-biter",surface=surface,force=enemy,unit_number=70,position=point(0),
      valid=true,active=true,prototype={vision_distance=30,speed=.2},health=15}
    local trip={id=2,nest=n,spec=v,origin=n.position,started=250,cost=1,scout=g,group={valid=true},recruits={},
      deadline=5000}
    intel.begin(s,trip,250)
    trip.destination=v.position
    return trip,g
  end
  local trip,g=march(lead)
  -- The carrier checks the weak point every 60 ticks while it sees it.
  g.position=point(line_x-20,w.position.y)
  assert(not intel.step(s,trip,g,300,false,rules),"The open weak point stopped the lead")
  g.position=point(lead.position.x,lead.position.y)
  local hit=intel.step(s,trip,g,301,true,rules)
  assert(hit and hit.attack==behind,"The lead did not reacquire its objective through the weak point")

  -- The player closes the gap: the lead ends and the notebook forgets the weak point.
  local closer=turret("gun",line_x,110)
  trip,g=march(lead)
  g.position=point(line_x-20,w.position.y)
  local back=intel.step(s,trip,g,360,false,rules)
  assert(back and near(back.position,n.position) and trip.field_notes.stage=="home","The closed weak point did not end the lead")
  g.position=point(0)
  trip.destination=back.position
  local done=intel.step(s,trip,g,420,true,rules)
  assert(done and done.outcome=="success","The lead did not report the closed weak point")
  equal(#book.weak_points,0,"weak points after closing")
  local filed=false
  for _,d in ipairs(book.defenses) do if d.id==closer.unit_number then filed=true end end
  assert(filed,"The closing turret was not delivered")
  for _,v in ipairs(intel.propose(s,n,480,rules)) do
    if v.kind=="lead" then assert(not v.approach and near(v.position,behind.position),"A closed weak point still routes the lead") end
  end
end
print("PASS the scout follows the line toward higher pollution, finds the gap and a lead marches through it")

-- The gap scene of part 2 up to the look walk: the scout files the gap at
-- step 7 and walks toward its middle.
local function gap_scene()
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  line("gun",-200,60,20)
  line("gun",142,300,20)
  meet(s,op,u,20)
  local result
  for k=1,8 do result=reach(s,op,u,200+k) end
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24 and near(result.position,w.position),"The scout did not walk to the gap to look through it")
  return s,u,op,w
end
local function lead_to(s,id,tick)
  for _,v in ipairs(intel.propose(s,n,tick,rules)) do
    if v.kind=="lead" and v.contact_id==id then return v end
  end
end

-- Lagging as a group walk leaves it, the scout sees the assembler behind the
-- gap 8 tiles before it reaches the gap and turns home at once. The card is
-- tied to the gap at delivery all the same, and its lead marches through it.
do
  local s,u,op,w=gap_scene()
  local behind=assembler(112,100)
  local from=point(59,112)
  local dx,dy=w.position.x-from.x,w.position.y-from.y
  local length=math.sqrt(dx*dx+dy*dy)
  u.position=point(w.position.x-8*dx/length,w.position.y-8*dy/length)
  step(s,op,u,240,false)
  local t=op.field_notes.trail
  assert(op.field_notes.stage=="back" and t.ended=="objective","The assembler seen short of the gap did not turn the scout home")
  local result=home(s,op,u,241)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local book=bases.book(s,n)
  local card
  for _,c in ipairs(book.cards) do if c.id==behind.unit_number then card=c end end
  assert(card and card.weak_point and card.weak_point.id==book.weak_points[1].id,
    "The assembler seen 8 tiles short of the gap was not tied to the gap")
  local lead=lead_to(s,behind.unit_number,300)
  assert(lead and lead.approach and lead.approach.weak_point==book.weak_points[1].id
    and near(lead.position,book.weak_points[1].position) and near(lead.final_position,behind.position),
    "The lead to the tied card does not march through the gap")
end
print("PASS a card seen before the scout reaches the gap is tied to the gap at delivery")

-- Seen from the gap: a pole on the scout's own side of the line and a pole
-- beyond it whose straight way from the gap passes within a turret's reach +
-- 8 stay untied; the assembler behind the gap is tied.
do
  local s,u,op,w=gap_scene()
  local behind=assembler(112,100)
  local own=building("electric-pole","small-electric-pole",70,101)
  local flank=building("electric-pole","small-electric-pole",100,78)
  local result=reach(s,op,u,209)
  local seen={}
  for _,c in ipairs(op.field_notes.cards) do seen[c.id]=true end
  assert(seen[own.unit_number] and seen[flank.unit_number] and seen[behind.unit_number],"The scout did not see the three from the gap")
  result=home(s,op,u,210)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local cards={}
  for _,c in ipairs(bases.book(s,n).cards) do cards[c.id]=c end
  assert(cards[behind.unit_number] and cards[behind.unit_number].weak_point,"The assembler behind the gap was not tied")
  assert(cards[own.unit_number] and not cards[own.unit_number].weak_point,"A card on the scout's own side was tied to the gap")
  assert(cards[flank.unit_number] and not cards[flank.unit_number].weak_point,
    "A card whose way from the gap passes within a turret's reach + 8 was tied to the gap")
end
print("PASS own-side cards and cards behind a turret's reach + 8 from the gap stay untied")

-- Lagging as in the engine, the scout files a gap it cannot look through yet
-- and loses it from sight. Guns end at y=14 and resume at y=104: the gap's
-- middle lies at (85,59). The scout arrives at each station the given tiles
-- short, so it first sees the gun at y=104 from the station at y=96, 10 tiles
-- short, and files the gap there. The walks from that station and the next
-- two to the gap cut the gun's reach + 8. On the walk back it arrives at the
-- station at y=80 12 tiles short, 42 tiles from the gap's middle, where the
-- way to the gap is clear.
local function lagging_gap()
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  line("gun",-186,14,20)
  line("gun",104,300,20)
  local behind=assembler(112,59)
  meet(s,op,u,20)
  local clock={tick=200}
  local function arrive(y,short)
    clock.tick=clock.tick+1
    assert(near(op.destination,point(59,y)),"The scout was not sent to the station at y="..y)
    u.position=point(59,y+short)
    return step(s,op,u,clock.tick,true)
  end
  for _,y in ipairs{0,16,32,48} do arrive(y,0) end
  arrive(64,-8)
  arrive(80,-23)
  equal(#op.field_notes.weak_points,0,"weak points before the gun past the gap is seen")
  local result=arrive(96,-10)
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24 and near(w.position,point(85,59)),"The lagging scout did not file the gap")
  assert(near(result.position,point(59,112)),"The scout did not step on past the gap it cannot walk to")
  return s,u,op,w,behind,arrive,clock
end
-- The walk back from the end of the side to the station at y=80.
local function walk_back_to_80(arrive)
  arrive(112,-10)
  local result=arrive(128,-10)
  assert(near(result.position,point(59,112)),"The scout did not walk back at the end of its side")
  result=arrive(112,0)
  assert(near(result.position,point(59,96)),"The scout looked through the gap on a walk that cuts a gun's reach + 8")
  result=arrive(96,10)
  assert(near(result.position,point(59,80)),"The scout looked through the gap on a walk that cuts a gun's reach + 8")
end
local function delivered_card(s,id)
  for _,c in ipairs(bases.book(s,n).cards) do if c.id==id then return c end end
end

-- There it walks to the gap, sees the assembler behind it, and the card is
-- tied to the gap.
do
  local s,u,op,w,behind,arrive,clock=lagging_gap()
  local t=op.field_notes.trail
  walk_back_to_80(arrive)
  local result=arrive(80,12)
  assert(dist(u.position,w.position)>40^2,"The scout still sees the gap")
  assert(near(result.position,w.position),"The scout did not walk to the gap it filed out of sight")
  for _,turret in ipairs(t.turrets) do
    local r=(turret.reach+8)^2
    assert(segment(point(59,80),w.position,turret.position)>=r-1e-6,"The look walk from the station comes within reach + 8")
    assert(segment(u.position,w.position,turret.position)>=math.min(r,dist(u.position,turret.position))-1e-6,
      "The look walk from the scout comes within reach + 8")
  end
  reach(s,op,u,clock.tick+1)
  assert(op.field_notes.stage=="back" and t.ended=="objective","The assembler behind the gap did not turn the scout home")
  result=home(s,op,u,clock.tick+2)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local book=bases.book(s,n)
  local card=delivered_card(s,behind.unit_number)
  assert(card and card.weak_point and card.weak_point.id==book.weak_points[1].id,"The assembler behind the gap was not tied to it")
  local lead=lead_to(s,behind.unit_number,clock.tick+60)
  assert(lead and lead.approach and lead.approach.weak_point==book.weak_points[1].id and near(lead.position,w.position),
    "The lead to the tied card does not march through the gap")
end
print("PASS a gap filed by a lagging scout is looked through once a clear walk leads there, out of sight")

-- A gap the probe filed on its first side is one to look through from the
-- other side too: the probe has walked back past its start and turned to the
-- other side when the scout stands where the way to the gap is clear.
do
  local s,u,op,w=lagging_gap()
  local t=op.field_notes.trail
  local probe=t.perimeter
  probe.switched,probe.back,probe.at,probe.steps=true,nil,nil,0
  probe.side,probe.dir=-probe.side,{x=-probe.dir.x,y=-probe.dir.y}
  u.position=point(59,92)
  observer=u
  local p=trail.perimeter_step(op.field_notes,u,400)
  observer=nil
  assert(p and near(p,w.position) and t.walk.kind=="look","A gap filed on the first side was not looked through from the other side")
end
print("PASS a gap filed on one side of the probe is looked through from the other side")

-- R59: a budget that ends just when a clear look walk opens is extended once
-- by 1,800 ticks, on the budget and the mission deadline alike.
local funnel=require("field.funnel")
local function extensions()
  local row=funnel.status().by_kind.look_extensions
  return funnel.status().look_extensions,row and row.trail or 0
end
-- The return estimate of the trail budget from where the scout stands.
local function return_ticks(op,u)
  local t=op.field_notes.trail
  local path={u.position}
  for i=#t.legs,1,-1 do path[#path+1]=t.legs[i] end
  path[#path+1]=op.origin
  return deadlines.length(path)/deadlines.group_pace(.3)*1.25+300
end
-- A deadline the budget check at the given tick finds spent.
local function spent_at(op,u,tick) op.deadline=tick+math.floor(return_ticks(op,u))+600 end
-- Storage as a save holds it: plain tables, copied.
local function reloaded(v)
  if type(v)~="table" then return v end
  local copy={}
  for key,value in pairs(v) do copy[key]=reloaded(value) end
  return copy
end

-- The budget would end at the station at y=80, where the look walk opens:
-- the trip gets its one extension, walks to the gap and ties the card.
do
  local s,u,op,w,behind,arrive,clock=lagging_gap()
  local t=op.field_notes.trail
  walk_back_to_80(arrive)
  u.position=point(59,92)
  spent_at(op,u,clock.tick+1)
  local before=op.deadline
  local result=arrive(80,12)
  assert(near(result.position,w.position),"The spent budget turned the scout home instead of extending it for the look walk")
  equal(t.extended,clock.tick,"tick of the extension")
  equal(op.deadline,before+1800,"deadline after the extension")
  local total,trails=extensions()
  assert(total==1 and trails==1,"The extension was not counted for the trail")
  reach(s,op,u,clock.tick+1)
  assert(op.field_notes.stage=="back" and t.ended=="objective","The assembler behind the gap did not turn the scout home")
  result=home(s,op,u,clock.tick+2)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local card=delivered_card(s,behind.unit_number)
  assert(card and card.weak_point and card.weak_point.id==bases.book(s,n).weak_points[1].id,
    "The card seen on the extended look walk was not tied to the gap")
end
print("PASS a budget ending at a clear look walk is extended once and the card is tied")

-- The extension is used once per trip and kept across a save: when the
-- budget is spent again on the extended look walk, the scout turns home
-- although the way to the gap is still clear.
do
  local s,u,op,w,behind,arrive,clock=lagging_gap()
  walk_back_to_80(arrive)
  u.position=point(59,92)
  spent_at(op,u,clock.tick+1)
  local result=arrive(80,12)
  assert(near(result.position,w.position),"The trip got no extension for its look walk")
  local extended=op.deadline
  op.field_notes=reloaded(op.field_notes)
  local t=op.field_notes.trail
  assert(t.extended==clock.tick,"The save lost the used extension")
  u.position=point(60.5,90)
  local tick=extended-extended%60+60
  result=step(s,op,u,tick,false)
  assert(op.field_notes.stage=="back" and t.ended=="budget","A spent extended budget did not turn the scout home")
  equal(op.deadline,extended,"deadline after a second spent budget")
  equal(t.extended,clock.tick,"tick of the one extension")
  assert(extensions()==1,"A second extension was counted")
end
print("PASS a trip gets one extension only, also after a save")

-- No clear look walk, no extension: the budget spent at the station at
-- y=112, from where the walk to the gap cuts a gun's reach + 8, turns the
-- scout home.
do
  local s,u,op,w,behind,arrive,clock=lagging_gap()
  local t=op.field_notes.trail
  arrive(112,-10)
  arrive(128,-10)
  u.position=point(59,112)
  spent_at(op,u,clock.tick+1)
  local before=op.deadline
  arrive(112,0)
  assert(op.field_notes.stage=="back" and t.ended=="budget","A spent budget without a clear look walk did not turn the scout home")
  assert(t.extended==nil and op.deadline==before and extensions()==0,"A trip without a clear look walk got an extension")
end
print("PASS a spent budget without a clear look walk gets no extension")

-- Ten uncovered poles behind the same gap, seen only from the weak point: each
-- is an uncovered objective in sight and the walk ends with a weak point, but
-- none pushes the gap out of the trip's list, the notebook keeps only the
-- gap, and a lead to a pole still marches through it.
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("gun",-200,60,20)
  line("gun",142,300,20)
  local poles={}
  for y=92,110,2 do poles[#poles+1]=building("electric-pole","small-electric-pole",118,y) end
  meet(s,op,u,20)
  local tick=200
  for k=1,8 do reach(s,op,u,tick+k) end
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24,"The gap was not recorded")
  reach(s,op,u,tick+9)
  assert(op.field_notes.stage=="back" and t.ended=="weak_point","The uncovered poles did not end the walk with a weak point")
  local gaps=0
  for _,row in ipairs(op.field_notes.weak_points) do if row.span>0 then gaps=gaps+1 end end
  assert(gaps==1 and #op.field_notes.weak_points==8,"Uncovered poles pushed the gap out of the trip's weak points")
  local result=home(s,op,u,tick+10)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local book=bases.book(s,n)
  assert(#book.weak_points==1 and book.weak_points[1].span>0,"The notebook kept a row that is no gap")
  local lead
  for _,v in ipairs(intel.propose(s,n,250,rules)) do if v.kind=="lead" then lead=v end end
  assert(lead and lead.approach and lead.approach.weak_point==book.weak_points[1].id,"The pole lead lost its gap approach")
end
print("PASS uncovered objectives never push a gap out and the notebook keeps gaps only")

-- Depth hidden: a scout keeps reach + 8 tiles from every turret and sees 40
-- tiles, so it sees 40 - (reach + 8) tiles behind a turret on its line of
-- sight: 14 behind gun turrets, 8 behind lasers, 2 behind flamethrowers and
-- nothing behind rocket turrets.
do
  local cases={{"gun",20,18,15,13},{"laser",28,24,9,7},{"flame",34,30,3,1},{"rocket",38,36,1}}
  for _,case in ipairs(cases) do
    local kind,gap,range,hidden,seen=case[1],case[2],case[3],case[4],case[5]
    local s,u,op=fixture()
    local t=op.field_notes.trail
    line(kind,-192,192,16)
    local deep=assembler(line_x+hidden,-48)
    local shallow=seen and assembler(line_x+seen,-80)
    local result=meet(s,op,u,gap)
    assert(t.perimeter and t.perimeter.side==1,"The "..kind.." line was not probed clockwise on a tie")
    equal(t.turrets[1].reach,range,kind.." reach")
    local across=line_x-(range+8)
    assert(near(result.position,point(across)),"The scout did not back out to reach + 8 from the "..kind.." line")
    -- Arriving at step k, the scout plans step k + 1. From reach + 8 = 44
    -- tiles of a rocket line it sees no turret and none of the line, so its
    -- views cover none of it and it steps on like along the other lines.
    for k=0,6 do
      result=reach(s,op,u,200+k)
      assert(near(u.position,point(across,-16*k)),"The scout left the "..kind.." perimeter at step "..k)
      assert(result.position and near(result.position,point(across,-16*(k+1))),"The scout did not plan its "..kind.." walk after step "..k)
    end
    local found={}
    for _,card in ipairs(op.field_notes.cards) do found[card.id]=true end
    assert(not found[deep.unit_number],"The scout saw "..hidden.." tiles behind the "..kind.." line")
    if shallow then assert(found[shallow.unit_number],"The scout missed "..seen.." tiles behind the "..kind.." line") end
    if kind=="rocket" then equal(#t.turrets,1,"rocket turrets seen from reach + 8") end
    equal(#op.field_notes.weak_points,0,kind.." weak points")
  end
end
print("PASS a defended line hides what lies behind it in proportion to its reach")

-- Eight steps without a weak point: the scout walks back past its entry to
-- the other side, probes eight steps there and turns home; the way home
-- leaves out the first side. The two turrets 66 tiles apart leave 14 open
-- tiles, too few for a weak point.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  line("gun",-80,300,20)
  line("gun",-306,-146,20)
  local result=meet(s,op,u,20)
  local visited={result.position}
  local tick=200
  repeat
    tick=tick+1
    result=reach(s,op,u,tick)
    visited[#visited+1]=result.position
  until op.field_notes.stage~="out" or tick>260
  equal(t.ended,"perimeter","reason")
  equal(#visited,1+8+8+8+1,"walks of the probe")
  for k=1,8 do
    assert(near(visited[1+k],point(59,-16*k)),"Clockwise step "..k.." is off the line")
    assert(near(visited[9+k],point(59,-16*(8-k))),"The walk back passed step "..(8-k))
    assert(near(visited[17+k],point(59,16*k)),"Counter-clockwise step "..k.." is off the line")
  end
  for _,p in ipairs(t.legs) do assert(p.y>-1,"The way home walks the first side again") end
  assert(near(visited[#visited],point(59,16*7)),"The scout did not turn home along the second side")
end
print("PASS eight steps without a weak point lead to the other side, then home")

-- Paired turrets and a second row: a turret within a few tiles of the
-- anchor stands in its cluster and is no next turret along the line. The
-- scout follows the line at reach + 8, never goes behind it and ends each
-- side within eight walks.
do
  local layouts={
    {"paired",function() for y=-200,200,20 do turret("gun",line_x,y) turret("gun",line_x+2,y) end end},
    {"second row",function() line("gun",-200,200,20) for y=-190,190,20 do turret("gun",line_x+4,y) end end},
    {"staggered pair",function() for y=-200,200,20 do turret("gun",line_x,y) turret("gun",line_x+3,y-3) end end}}
  for _,layout in ipairs(layouts) do
    local s,u,op=fixture()
    local t=op.field_notes.trail
    layout[2]()
    meet(s,op,u,20)
    local tick,walks,kinds=200,0,{}
    repeat
      tick=tick+1
      reach(s,op,u,tick)
      local kind=t.walk and t.walk.kind
      if kind then kinds[kind]=(kinds[kind] or 0)+1 end
      walks=walks+1
      assert(u.position.x<=line_x-24 and u.position.x>=line_x-26-8-1e-6,
        "The scout left the "..layout[1].." line: "..u.position.x..","..u.position.y)
      for _,turret in ipairs(t.turrets) do
        assert(dist(u.position,turret.position)>=(turret.reach+8)^2-1e-6,"A station lies within reach + 8")
      end
    until op.field_notes.stage~="out" or tick>300
    equal(t.ended,"perimeter",layout[1].." reason")
    equal(#op.field_notes.weak_points,0,layout[1].." weak points")
    assert((kinds.step or 0)+(kinds.align or 0)<=2*8 and walks<=1+8+8+8+1,"The "..layout[1].." probe walked past its step cap")
    home(s,op,u,tick)
  end
end
print("PASS paired turrets and a second row: the scout follows the line and ends each side within its cap")

-- A second row straight behind the line, 6, 10 or 14 tiles back: the row
-- runs along the line, so the probe follows the line on the scout's side with
-- eight steps to each side.
do
  for _,depth in ipairs{6,10,14} do
    local s,u,op=fixture()
    local t=op.field_notes.trail
    line("gun",-200,200,20)
    for y=-200,200,20 do turret("gun",line_x+depth,y) end
    meet(s,op,u,20)
    local tick,steps=200,0
    repeat
      tick=tick+1
      reach(s,op,u,tick)
      if t.walk and t.walk.kind=="step" then steps=steps+1 end
      assert(math.abs(u.position.x-(line_x-26))<1e-6,"The scout left the near side of the line ("..depth..")")
    until op.field_notes.stage~="out" or tick>300
    equal(t.ended,"perimeter","reason with a row "..depth.." behind")
    equal(steps,16,"steps with a row "..depth.." behind")
    home(s,op,u,tick)
  end
end
print("PASS a second row behind the line: the probe follows the line on the near side")

-- The first side is blocked at once by water: the other side still probes
-- its full eight steps.
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("gun",-200,200,20)
  meet(s,op,u,20)
  equal(t.perimeter.side,-1,"first side")
  water=function(p) return p.y>8 end
  local tick,steps=200,0
  repeat
    tick=tick+1
    reach(s,op,u,tick)
    if t.walk and t.walk.kind=="step" then steps=steps+1 end
  until op.field_notes.stage~="out" or tick>300
  equal(t.ended,"perimeter","reason with the first side blocked")
  equal(steps,8,"steps on the second side")
  assert(near(u.position,point(59,-128)),"The second side did not probe to its cap")
end
print("PASS a side blocked at once leaves the other side its full step budget")

-- A scout that keeps arriving 10 tiles off its station settles again after
-- every walk; each settling counts as a step, so the probe still ends.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  line("gun",-200,200,20)
  meet(s,op,u,20)
  local tick,walks=200,0
  repeat
    tick=tick+1
    u.position=point(op.destination.x-10,op.destination.y)
    step(s,op,u,tick,true)
    walks=walks+1
  until op.field_notes.stage~="out" or tick>300
  equal(t.ended,"perimeter","reason off station")
  assert(walks<=1+8+8+8+1,"Settling walks were not counted: "..walks)
end
print("PASS settling walks count against the step cap")

-- A small ring of turrets: the line turns less than 90 degrees from where
-- each side began, so the scout never walks round to the far side.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  local centre=point(line_x+24,0)
  for a=0,330,30 do
    local r=math.rad(a)
    turret("gun",centre.x+24*math.cos(r),centre.y+24*math.sin(r))
  end
  meet(s,op,u,20)
  local tick=200
  repeat
    tick=tick+1
    reach(s,op,u,tick)
    assert(u.position.x<centre.x,"The scout walked round to the far side: "..u.position.x..","..u.position.y)
  until op.field_notes.stage~="out" or tick>300
  equal(t.ended,"perimeter","reason at the ring")
  home(s,op,u,tick)
end
print("PASS a ring of turrets: the scout never walks round to the far side")

-- An L-shaped line: turrets every 20 tiles north to a corner, then every 10
-- or 40 tiles east. A turn of 90 degrees is no line ahead: the scout walks on
-- past the corner until the line is out of view, never behind the line, and
-- reports no weak point at the corner.
do
  for _,spacing in ipairs{10,40} do
    local s,u,op=fixture(function(p) return math.max(0,p.x)-0.01*p.y end)
    local t=op.field_notes.trail
    line("gun",-80,200,20)
    for x=line_x+spacing,line_x+200,spacing do turret("gun",x,-80) end
    local result=meet(s,op,u,20)
    local tick,north=200,0
    repeat
      tick=tick+1
      result=reach(s,op,u,tick)
      north=math.min(north,u.position.y)
      equal(#op.field_notes.weak_points,0,"weak points at the corner ("..spacing..")")
      assert(u.position.x<line_x-8,"The scout went behind the line ("..spacing..")")
      for _,turret in ipairs(t.turrets) do
        assert(dist(u.position,turret.position)>=(turret.reach+8)^2-1e-6,"A station lies within reach + 8")
      end
    until op.field_notes.stage~="out" or tick>300
    equal(t.ended,"perimeter","reason at the corner ("..spacing..")")
    assert(north<-80 and north>=-80-48-16,"The scout did not end its side past the corner ("..spacing..")")
    home(s,op,u,tick)
  end
end
print("PASS an L-shaped line: the scout ends the side past the corner, never behind it or reporting the corner")

-- A curved line: gun turrets every 12 degrees on a circle of radius 100. The
-- scout follows the curve at reach + 8 from the nearest seen turret, within
-- 6 tiles more where the next turret is still out of view, on both sides,
-- and reports no weak point.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  local centre=point(line_x+100,0)
  for a=60,300,12 do
    local r=math.rad(a)
    turret("gun",centre.x+100*math.cos(r),centre.y+100*math.sin(r))
  end
  meet(s,op,u,20)
  local tick=200
  local steps=0
  repeat
    tick=tick+1
    reach(s,op,u,tick)
    equal(#op.field_notes.weak_points,0,"weak points on the curve")
    local closest=math.huge
    for _,turret in ipairs(t.turrets) do closest=math.min(closest,math.sqrt(dist(u.position,turret.position))-turret.reach) end
    assert(closest>=8-1e-6 and closest<=8+6,"Station "..tick.." is not at reach + 8 from the curve: "..closest)
    if t.walk and t.walk.kind=="step" then steps=steps+1 end
  until op.field_notes.stage~="out" or tick>300
  assert(steps>=16,"The scout did not follow the curve on both sides")
  equal(t.ended,"perimeter","reason on the curve")
  home(s,op,u,tick)
end
print("PASS a curved line: the scout follows it at reach + 8 without reporting a weak point")

-- The engine scenario 6b: a gun line at y=-160 meets the trail, then four
-- flamethrowers, four lasers, a 30-tile gap and guns again. Every walk the
-- scout plans, perimeter walks included, keeps reach + 8 tiles from every
-- turret it has seen at that moment, also on its straight way there (a walk
-- that starts closer only leads away). Teleported to each target, the scout
-- finds the gap. Only turrets it has not seen yet can lie near a target.
do
  local s,u,op=fixture(function(p) return math.max(5,200-math.sqrt((p.x-127)^2+(p.y+200)^2)*0.6) end)
  local function row(kind,from,to) for x=from,to,8 do turret(kind,x,-160) end end
  row("gun",-224,16)
  row("flame",24,48)
  row("laser",56,80)
  row("gun",168,288)
  for x=0,104,16 do building("electric-pole","substation",x,-168) end
  local t=op.field_notes.trail
  local result
  for i=1,60 do
    local from=point(u.position.x,u.position.y)
    local seen={}
    for k,turret in ipairs(t.turrets) do seen[k]=turret end
    if i>1 then
      for _,turret in ipairs(seen) do
        local limit=math.min((turret.reach+t.margin)^2,dist(from,turret.position))
        assert(segment(from,op.destination,turret.position)>=limit-1e-6,
          "Walk "..i.." comes within reach + 8 of a turret seen when it was planned")
      end
    end
    result=reach(s,op,u,10+i)
    if not result.position then break end
  end
  assert(result.outcome=="success" and t.ended=="weak_point","The probe of the scenario line did not end at its gap")
  local gap=bases.book(s,n).weak_points[1]
  assert(gap and gap.position.x>=112 and gap.position.x<=142 and gap.span>=24,"The 30-tile gap was not reported")
end
print("PASS the scenario line: every planned walk keeps reach + 8 from the turrets seen so far")

-- Walking as the engine walks: the mission update runs every 15 ticks and the
-- scout covers 0.30 tiles per tick, 4.5 tiles per update, from where it stands
-- toward its destination. The scout never stands inside the reach of any
-- turret, seen or not. Full inspections run only at walk ends and every 60
-- ticks; in between the scout reads the turrets in view alone.
local turret_types=require("compat.weapons").turrets
local function walk_trip(s,op,u,tick)
  local find,now,log=surface.find_entities_filtered,tick,{full={},turrets={},arrivals={}}
  surface.find_entities_filtered=function(q)
    if observer then
      if q.type==turret_types then log.turrets[now]=true else log.full[now]=true end
    end
    return find(q)
  end
  local result
  repeat
    now=now+15
    local d=op.destination
    local dx,dy=d.x-u.position.x,d.y-u.position.y
    local length=math.sqrt(dx*dx+dy*dy)
    local arrived=length<=4.5
    u.position=arrived and point(d.x,d.y) or point(u.position.x+4.5*dx/length,u.position.y+4.5*dy/length)
    for _,e in ipairs(units) do
      local p=e.prototype.attack_parameters
      assert(not p or dist(u.position,e.position)>=p.range^2,string.format(
        "The scout stood %.2f tiles from a %s (reach %d) at tick %d",math.sqrt(dist(u.position,e.position)),e.name,p and p.range or 0,now))
    end
    log.arrivals[now]=arrived or nil
    result=step(s,op,u,now,arrived)
  until result and result.outcome or now>=op.deadline
  surface.find_entities_filtered=find
  for at in pairs(log.full) do
    assert(at%60==0 or log.arrivals[at],"A full inspection ran between two 60-tick re-checks at tick "..at)
  end
  return result,now,log
end

-- The engine geometry of item 6b, one turret: a leg east from x=35 ends 2.4
-- tiles inside the reach of a laser (24) or a flamethrower (30) that the scout
-- cannot see when it plans the leg. The turret comes into view mid-leg; the
-- next 15-tick read sees it, within 4.5 tiles of the edge of the view, and the
-- leg it makes unacceptable stops there and is planned again. Each leg starts
-- so that a 60-tick re-check falls just before the turret comes into view:
-- that cadence alone let the scout finish the leg inside the turret's reach.
for _,case in ipairs{{"laser",15},{"flame",60}} do
  local kind,start=case[1],case[2]
  local s,u,op=fixture()
  local t=op.field_notes.trail
  reach(s,op,u,1)
  local reach_of=weapons[kind][3]
  local e=turret(kind,67+reach_of-2.4,0)
  assert(near(op.destination,point(67)),"The second leg does not end at x=67 ("..kind..")")
  local first
  local find=surface.find_entities_filtered
  surface.find_entities_filtered=function(q)
    local found=find(q)
    for _,f in ipairs(found) do
      if f==e and observer and not first then first=math.sqrt(dist(observer.position,e.position)) end
    end
    return found
  end
  local _,_,log=walk_trip(s,op,u,start)
  surface.find_entities_filtered=find
  assert(first and first>40-4.5-1e-6,"The "..kind.." was first seen "..tostring(first).." tiles away")
  assert(t.turrets[#t.turrets].id==e.unit_number or t.turrets[1].id==e.unit_number,"The "..kind.." did not join the caution list")
  for _,p in ipairs(t.legs) do
    assert(math.abs(p.x-67)>1e-6 or math.abs(p.y)>1e-6,"The scout finished the leg into the "..kind.."'s reach")
  end
  local between=false
  for at in pairs(log.turrets) do between=between or at%60~=0 and not log.full[at] end
  assert(between,"No turret read ran between two 60-tick re-checks ("..kind..")")
end
print("PASS a laser and a flamethrower seen mid-leg: the walk stops and is planned again outside their reach")

-- The scenario line of item 6b, walked: a turret that comes into view during
-- a walk ends it outside its reach, and the scout gets home alive. Planned
-- again from where the lasers came into view, the trail finds the gap itself
-- and walks through it as legs.
do
  local s,u,op=fixture(function(p) return math.max(5,200-math.sqrt((p.x-127)^2+(p.y+200)^2)*0.6) end)
  local function row(kind,from,to) for x=from,to,8 do turret(kind,x,-160) end end
  row("gun",-224,16)
  row("flame",24,48)
  row("laser",56,80)
  row("gun",168,288)
  for x=0,104,16 do building("electric-pole","substation",x,-168) end
  local result=walk_trip(s,op,u,0)
  local t=op.field_notes.trail
  assert(result.outcome=="success","The walked trail did not get home: "..tostring(result.reason))
  local through=false
  for _,p in ipairs(t.legs) do through=through or p.y<-160 and p.x>80 and p.x<168 end
  assert(through,"The walked trail did not pass the line through its gap")
end
print("PASS the scenario line walked at 15-tick updates: never inside reach, through the gap and home")

-- On the way home the 15-tick read re-plans too: a gun the scout could not see
-- when it turned home lies within reach + 8 of the trail point it walks to.
-- The read sees it mid-walk, and the walk turns at once. The straight walk to
-- the next trail point (35) would pass 24 tiles from the gun, so the scout
-- goes around keeping reach + 8 (R95), and gets home.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  for leg=1,3 do reach(s,op,u,leg) end
  op.destination=trail.return_home(op,u,'budget').position
  assert(near(op.destination,point(67)),"The way home does not start toward x=67")
  local gun=turret("gun",62,24)
  local tick,result=15
  repeat
    tick=tick+15
    u.position=point(u.position.x-4.5)
    result=step(s,op,u,tick,false)
  until result or u.position.x<=67
  assert(result and result.position and u.position.x>67,
    "The walk home to a trail point near a newly seen gun was not planned again")
  assert(walk_clear(t,u.position,result.position),"The walk planned again passes within the gun's reach + 8")
  assert(t.turrets[1].id==gun.unit_number and dist(u.position,gun.position)>18^2,"The gun was not seen outside its reach")
  result=walk_trip(s,op,u,tick)
  equal(result.outcome,"success","outcome of the re-planned way home")
end
print("PASS a gun seen on the way home: the walk to the trail point near it is planned again at once")

-- A 15-tick turret read that fills its limit on the way out is blind like a
-- full scan: the scout turns home at once and plans no leg or step from it.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  reach(s,op,u,1)
  local find=surface.find_entities_filtered
  surface.find_entities_filtered=function(q)
    local found=find(q)
    if q.limit and #found>q.limit then
      local cut={}
      for i=1,q.limit do cut[i]=found[i] end
      return cut
    end
    return found
  end
  -- 68 guns 38 to 40 tiles from x=44.5, all more than 40 tiles from x=40.
  for y=-10,10,0.625 do turret("gun",82.5,y) turret("gun",83,y) end
  u.position=point(40)
  assert(not step(s,op,u,60,false) and #t.turrets==0,"The scout saw the guns from x=40")
  u.position=point(44.5)
  local result=step(s,op,u,75,false)
  surface.find_entities_filtered=find
  assert(op.field_notes.stage=="back" and t.ended=="blind","A blind 15-tick read did not turn the scout home")
  assert(result and result.position and not t.perimeter and #(op.field_notes.weak_points or {})==0,
    "A blind 15-tick read planned a walk out")
end
print("PASS a blind 15-tick turret read on the way out turns the scout home")

-- A turret first seen by a 15-tick read becomes a dated defense sighting
-- with its reach, on the way out and on the way home, as from a full scan.
do
  local s,u,op=fixture()
  local notes=op.field_notes
  reach(s,op,u,1)
  local gun=turret("gun",83.5,0)
  u.position=point(40)
  step(s,op,u,60,false)
  assert(#notes.defenses==0,"The scout saw the gun from x=40")
  u.position=point(44.5)
  step(s,op,u,75,false)
  local row=notes.defenses[1]
  assert(#notes.defenses==1 and row.id==gun.unit_number and row.seen==75 and row.reach==18,
    "A turret seen by a 15-tick read was not filed as a dated defense sighting")
  assert(notes.bearer==u.unit_number,"The scout does not carry its defense sightings")
  trail.return_home(op,u,'budget')
  local other=turret("laser",44.5,39)
  step(s,op,u,90,false)
  local filed
  for _,d in ipairs(notes.defenses) do if d.id==other.unit_number then filed=d end end
  assert(filed and filed.seen==90 and filed.reach==24,"A turret read on the way home was not filed")
end
print("PASS turrets seen by 15-tick reads become dated defense sightings")

-- Walking as a group walks: in the engine a lone scout's walk ends with the
-- scout 9 to 14 tiles short of its point. The probe plans each station from
-- the station it planned last, so the stations still run 16 tiles apart at
-- reach + 8 and the scout reaches the gap within its eight steps. No station
-- and no planned walk, from the last station or from where the scout lags,
-- comes within reach + 8 of a seen turret, and the scout never stands inside
-- a turret's reach.
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("gun",-200,60,20)
  line("gun",142,300,20)
  assembler(112,100)
  local result=meet(s,op,u,20)
  assert(near(result.position,point(59,0)),"The scout did not back out to reach + 8")
  local lags={9,12,14,11,10,13}
  local planned_from=point(u.position.x,u.position.y)
  local function check(p,from)
    for _,turret in ipairs(t.turrets) do
      local r=(turret.reach+8)^2
      assert(dist(p,turret.position)>=r-1e-6,"A planned point lies within reach + 8")
      assert(segment(from,p,turret.position)>=math.min(r,dist(from,turret.position))-1e-6,
        "A walk planned from the last station comes within reach + 8")
      assert(segment(u.position,p,turret.position)>=math.min(r,dist(u.position,turret.position))-1e-6,
        "A walk planned from where the scout stands comes within reach + 8")
    end
  end
  local stations,k={},0
  repeat
    k=k+1
    local d=op.destination
    local dx,dy=d.x-u.position.x,d.y-u.position.y
    local length=math.sqrt(dx*dx+dy*dy)
    local lag=math.min(lags[(k-1)%#lags+1],length)
    u.position=point(d.x-lag*dx/length,d.y-lag*dy/length)
    for _,turret in ipairs(t.turrets) do
      assert(dist(u.position,turret.position)>=turret.reach^2,"The lagging scout stood inside a turret's reach")
    end
    planned_from=point(d.x,d.y)
    result=step(s,op,u,200+k,true)
    if result.position and op.field_notes.stage=="out" then
      check(result.position,planned_from)
      stations[#stations+1]=result.position
    end
  until op.field_notes.stage~="out" or k>40
  -- Where the walk from the lagging scout would cut a turret's reach + 8,
  -- the station moves out from the line; it still lies 16 tiles on.
  for i=1,7 do
    local p=stations[i]
    assert(math.abs(p.y-16*i)<1e-6 and p.x<=59+1e-6,"Station "..i.." is not 16 tiles on from the last station")
  end
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24 and math.abs(w.position.y-101)<1e-6,"The lagging scout did not find the gap")
  assert(#stations<=9 and t.perimeter.steps<=8,"The gap took more than the side's eight steps")
end
print("PASS a scout lagging 9 to 14 tiles behind each station still reaches the gap within eight steps")

-- A station the scout did not reach is no start for the next walk: after a
-- walk stopped by a failed command, and after the re-check cancelled one for
-- a newly seen turret, the next station is planned from where the scout
-- stands.
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("gun",-200,60,20)
  line("gun",142,300,20)
  meet(s,op,u,20)
  reach(s,op,u,201)
  local station=op.destination
  assert(near(station,point(59,16)),"The first step is not on the line")
  -- The engine gave up the walk 6 tiles short: the scout observes where it stands.
  u.position=point(59,10)
  op.field_notes.stop=point(59,10)
  local result=step(s,op,u,202,true)
  op.field_notes.stop=nil
  assert(t.perimeter.at==nil and near(result.position,point(59,26)),"A stopped walk was planned on from its station")
  -- A gun ahead comes into view mid-walk and makes the step unacceptable.
  u.position=point(59,14)
  turret("gun",76,40)
  result=step(s,op,u,240,false)
  assert(t.perimeter.at==nil and result.position,"The re-check did not plan the cancelled step again")
  for _,turret in ipairs(t.turrets) do
    assert(segment(u.position,result.position,turret.position)>=math.min((turret.reach+8)^2,dist(u.position,turret.position))-1e-6,
      "The step planned again from the scout comes within reach + 8")
  end
end
print("PASS a station the scout did not reach is no start for the next walk")

-- A side ends from what the scout saw, not from where its next station lies.
-- The scout walks as a group walks, ending each walk 9 to 14 tiles short and
-- reading turrets every 4.5 tiles on the way. Past the end of a laser or
-- flamethrower segment a 30-tile gap opens before guns resume, as in the
-- engine scene 6b: the scout steps on until it sees the gun past the gap and
-- files the gap. A line that really ends ends
-- the side once the scout's views cover reach + 8 + 48 tiles past its last
-- turret. No station and no walk comes within reach + 8 of a seen turret.
local lags={9,12,14,11,10,13}
local function lagging(s,op,u,last_tick)
  local t=op.field_notes.trail
  local k,tick,result,views,filed=0,200
  local covered=-math.huge
  repeat
    k=k+1
    local d=op.destination
    local dx,dy=d.x-u.position.x,d.y-u.position.y
    local length=math.sqrt(dx*dx+dy*dy)
    local lag=math.min(lags[(k-1)%#lags+1],length)
    local stop=point(d.x-lag*dx/length,d.y-lag*dy/length)
    local planned_from=point(d.x,d.y)
    while true do
      local ex,ey=stop.x-u.position.x,stop.y-u.position.y
      local l=math.sqrt(ex*ex+ey*ey)
      if l<=4.5 then u.position=stop break end
      u.position=point(u.position.x+4.5*ex/l,u.position.y+4.5*ey/l)
      for _,e in ipairs(units) do
        local p=e.prototype.attack_parameters
        assert(not p or dist(u.position,e.position)>=p.range^2,"The lagging scout stood inside a turret's reach")
      end
      tick=tick+15
      step(s,op,u,tick,false)
    end
    tick=tick+15
    local probe=t.perimeter
    local side=probe and {switched=probe.switched,steps=probe.steps}
    result=step(s,op,u,tick,true)
    if not filed and side and #(op.field_notes.weak_points or {})>0 then filed=side end
    if result.position and op.field_notes.stage=="out" then
      for _,turret in ipairs(t.turrets) do
        local r=(turret.reach+8)^2
        assert(dist(result.position,turret.position)>=r-1e-6,"A station lies within reach + 8")
        assert(segment(planned_from,result.position,turret.position)>=math.min(r,dist(planned_from,turret.position))-1e-6,
          "A walk planned from the last station comes within reach + 8")
        assert(segment(u.position,result.position,turret.position)>=math.min(r,dist(u.position,turret.position))-1e-6,
          "A walk planned from where the scout stands comes within reach + 8")
      end
    end
  until op.field_notes.stage~="out" or tick>=last_tick
  return filed
end
for _,case in ipairs{{"laser",24},{"flame",30}} do
  local kind,range=case[1],case[2]
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line(kind,-200,0,8)
  local gap_from=range+8
  local resume=gap_from+30+18+8
  line("gun",resume,300,8)
  meet(s,op,u,range+4)
  local filed=lagging(s,op,u,6000)
  local w
  for _,row in ipairs(bases.book(s,n).weak_points or op.field_notes.weak_points) do
    if row.span>=24 and row.position.y>=gap_from-4 and row.position.y<=gap_from+34 then w=row end
  end
  assert(w,"The lagging scout did not file the gap past the "..kind.." segment")
  -- Past lasers the scout files the gap within the side's eight steps. Past
  -- flamethrowers it stands 38 tiles out and sees the gap's middle only on
  -- its walk back, where it files it.
  if kind=="laser" then
    assert(filed and not filed.switched and filed.steps<=8,"The laser gap was not filed within the side's eight steps")
  end
end
do
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end)
  local t=op.field_notes.trail
  line("laser",-200,0,8)
  meet(s,op,u,28)
  -- The laser line ends at y=0; the scout's first-side views must cover it
  -- to y=80 (24 + 8 + 48) before the side ends, short of the step cap.
  local probe=t.perimeter
  local ended
  local plan=trail.perimeter_step
  trail.perimeter_step=function(notes,unit,tick,...)
    local before=probe.switched
    local p,reason=plan(notes,unit,tick,...)
    if not before and probe.switched and not ended then
      ended={steps=#probe.path-1,at=point(unit.position.x,unit.position.y)}
    end
    return p,reason
  end
  lagging(s,op,u,6000)
  trail.perimeter_step=plan
  assert(ended,"The side of a line that ends never ended")
  assert(ended.steps<8,"The side of a line that ends ran to its step cap")
  assert(ended.at.y+math.sqrt(40^2-(85-ended.at.x)^2)>=80-1e-6,"The side ended before the scout saw 48 tiles past the line's end")
  equal(#op.field_notes.weak_points,0,"weak points of a line that ends")
end
print("PASS a side ends from what the lagging scout saw: past a gap it steps on to the far turret, a line that ends ends it")

-- Every heading has a recent loss, so the trip keeps reach + 16 tiles: the
-- stations along a flamethrower line stand 46 tiles out, beyond the scout's
-- 40 tiles of sight. Its views there saw none of the line and cover none of
-- it, so the side runs to its eight-step cap instead of ending once the
-- scout has walked 94 tiles past the last flamethrower.
do
  local losses={}
  for heading=0,270,90 do losses[#losses+1]={heading=heading,seen=0} end
  local s,u,op=fixture(function(p) return math.max(0,p.x)+0.01*p.y end,losses)
  local t=op.field_notes.trail
  equal(t.margin,16,"margin with every heading lost")
  line("flame",-200,0,8)
  meet(s,op,u,40)
  local probe=t.perimeter
  local ended
  local plan=trail.perimeter_step
  trail.perimeter_step=function(notes,unit,tick,...)
    local before=probe.switched
    local p,reason=plan(notes,unit,tick,...)
    if not before and probe.switched and not ended then ended={steps=#probe.path-1} end
    return p,reason
  end
  lagging(s,op,u,6000)
  trail.perimeter_step=plan
  assert(ended,"The side of a line seen from beyond sight never ended")
  equal(ended.steps,8,"steps of a side whose line the scout never saw")
end
print("PASS views beyond sight of the line cover none of it: a wide-margin flamethrower side runs to its cap")

-- R95: the engine walks a group off the straight way a check approved, and a
-- unit off its group (2.1.25 megabase: 5 and 10 tiles, two trail scouts lost
-- on their way home). Every update judges the walk from where the scout
-- actually stands, out and home, with no new sighting needed.
-- A straight walk keeps reach + 8 from every seen turret, or, from a point
-- inside that margin, never comes closer than where it starts.
local function keeps_margin(t,from,to)
  for _,turret in ipairs(t.turrets) do
    local limit=math.min((turret.reach+8)^2,dist(from,turret.position))
    if segment(from,to,turret.position)<limit-1e-6 then return false end
  end
  return true
end
-- Home: walking from x=99 to the trail point at 67 past a gun at (67, 30),
-- seen on the way out, the scout drifts to (85, 14), inside the gun's reach +
-- 8. Its straight way on comes closer to the gun: the walk is planned again
-- at once, by a walk that never comes closer to the gun.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  turret("gun",67,30)
  for leg=1,3 do reach(s,op,u,leg) end
  equal(#t.turrets,1,"the gun seen on the way out")
  op.destination=trail.return_home(op,u,'budget').position
  assert(near(op.destination,point(67)),"The way home does not start toward x=67")
  u.position=point(85,14)
  local result=step(s,op,u,101,false)
  assert(result and result.position,"A drift toward a seen gun on the way home was not judged")
  assert(keeps_margin(t,u.position,result.position),"The walk planned after a drift comes closer to a seen turret")
end
print("PASS a scout that drifts toward a seen gun on its way home is walked again at once, never closer to it")

-- Home, the fallback: from x=99 every trail point lies inside a gun's reach +
-- 8 (a gun at (50, 8)) and the walk to the nest crosses its reach. The scout
-- no longer walks into reach: it goes around, keeping reach + 8.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  for leg=1,3 do reach(s,op,u,leg) end
  t.turrets[#t.turrets+1]={id=999,name="gun-turret",position=point(50,8),reach=18}
  local result=trail.return_home(op,u,'budget')
  assert(result and result.position and not near(result.position,u.position),"The scout has no way home")
  assert(walk_clear(t,u.position,result.position),"The way home crosses a seen turret's reach + 8")
end
print("PASS a scout with no clear way home goes around instead of walking into a seen turret's reach")

-- Home, the go-around's heading (db608c1, M-1): a trail that went east, north
-- and east again, legs at (32, 0), (32, -32) and (64, -32); a gun at (48, -10),
-- seen on the way, blocks every straight walk home from (64, -32), where the
-- scout stands outside its reach + 8. The go-around turns from the heading to
-- the next point home, (32, -32), never from the heading to the nest and
-- never from the trail point the scout stands on.
local function bent_trail()
  local s,u,op=fixture()
  local t=op.field_notes.trail
  t.legs={point(32),point(32,-32),point(64,-32)}
  t.turrets={{id=999,name="gun-turret",position=point(48,-10),reach=18}}
  u.position=point(64,-32)
  return s,u,op,t
end
-- The angle between the walk from the scout and the heading to the point.
local function off_heading(u,p,goal)
  local a=math.atan2(p.y-u.position.y,p.x-u.position.x)
  local b=math.atan2(goal.y-u.position.y,goal.x-u.position.x)
  return math.abs((math.deg(a-b)+180)%360-180)
end
do
  -- Walking home from (64, -32) toward (32, -32).
  local s,u,op,t=bent_trail()
  op.field_notes.stage,t.ended,t.back='back','budget',3
  local result=step(s,op,u,100,true)
  assert(result and result.position and not near(result.position,u.position),"The scout has no way home")
  assert(walk_clear(t,u.position,result.position),"The go-around crosses a seen turret's reach + 8")
  assert(off_heading(u,result.position,t.legs[2])<=30+1e-6,
    "The go-around does not turn from the heading to the next point home: "..off_heading(u,result.position,t.legs[2]))
  -- Turning home where it stands on its newest trail point.
  s,u,op,t=bent_trail()
  result=trail.return_home(op,u,'budget')
  assert(result and result.position and not near(result.position,u.position),"The scout has no way home")
  assert(off_heading(u,result.position,t.legs[2])<=30+1e-6,
    "The go-around after turning home does not head for the next point home: "..off_heading(u,result.position,t.legs[2]))
end
print("PASS a scout that goes around heads for its next point home, also right after it turns home")

-- Home, the last walk: from the trail point at 35 to the nest past a gun at
-- (30, 27), seen on the way out. The scout drifts to (40, 10), inside the
-- gun's reach + 8, and its straight way on comes closer: the walk to the nest
-- is judged too, and planned again at once.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  turret("gun",30,27)
  reach(s,op,u,1)
  equal(#t.turrets,1,"the gun seen on the way out")
  op.destination=trail.return_home(op,u,'budget').position
  equal(op.field_notes.stage,"home","stage of the walk to the nest")
  u.position=point(40,10)
  local result=step(s,op,u,101,false)
  assert(result and result.position,"A drift toward a seen gun on the walk to the nest was not judged")
  assert(keeps_margin(t,u.position,result.position),"The walk planned after the drift comes closer to a seen turret")
end
print("PASS the walk to the nest is judged from where the scout stands")

-- Out: on its second leg from 35 to 67 past a gun at (51, 30), the scout
-- drifts to (45, 8), inside the gun's reach + 8, at tick 75, between two
-- 60-tick checks. The leg ends at once.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  turret("gun",51,30)
  reach(s,op,u,1)
  equal(#t.turrets,1,"the gun seen at the first leg's end")
  assert(near(op.destination,point(67)),"The second leg does not head for x=67")
  u.position=point(45,8)
  local result=step(s,op,u,75,false)
  assert(result,"A drift into a seen gun's reach + 8 between two checks was not judged")
  -- The leg ends where the scout stands, and the next walk is planned from
  -- there; that spot lies inside the margin, so it is no trail point home.
  assert(result.position and t.goal and near(t.goal,result.position),"No walk was planned where the leg ended")
  assert(keeps_margin(t,u.position,result.position),"The walk planned where the leg ended comes closer to a seen turret")
  for _,p in ipairs(t.legs) do assert(not near(p,point(45,8)),"A spot inside the margin became a trail point home") end
end
print("PASS a scout that drifts into a seen gun's reach + 8 on its way out is judged at once")
