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
local function fixture(field)
  game={forces={enemy=enemy,neutral={}}}
  prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  storage={}
  units={}
  air=field or function(p) return math.max(0,p.x) end
  water=nil
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  local u={type="unit",name="fed-scout-biter",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local spec={source="intel",kind="trail",nest=n,position=point(0),id="trail:40:scent",pursuit="trail:40",limit=1}
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u,group={valid=true},
    deadline=deadlines.at(trail.route,.3,0)}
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

-- Part 2: following the line.
-- Turrets every 20 tiles; the two either side of the gap stand 82 tiles
-- apart, so 30 tiles of the line lie beyond every turret's reach + 8.
-- Pollution is higher to the south: the scout follows the line south first,
-- finds the gap within eight steps, looks through it and sees the assembler
-- behind the line.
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
  -- Arriving at step k-1, the scout plans step k; up to step 4 it sees no gap.
  for k=1,5 do
    result=reach(s,op,u,tick+k)
    assert(near(result.position,point(59,16*k)),"Step "..k.." does not follow the line south at reach + 8")
    equal(#op.field_notes.weak_points,0,"weak points before step "..k)
  end
  result=reach(s,op,u,tick+6)
  local w=op.field_notes.weak_points[1]
  assert(w and w.span>=24 and w.seen==tick+6,"The gap was not recorded at step 5 as a weak point")
  assert(math.abs(w.position.x-line_x)<1e-6 and w.position.y>86 and w.position.y<116,"The weak point lies outside the gap")
  for _,turret in ipairs(t.turrets) do
    assert(dist(w.position,turret.position)>=(turret.reach+8)^2,"A seen turret covers the weak point")
  end
  assert(near(result.position,w.position),"The scout did not walk to the weak point to look through it")
  result=reach(s,op,u,tick+7)
  local card=op.field_notes.cards[1]
  assert(card and card.id==behind.unit_number and card.weak_point and near(card.weak_point.position,w.position),
    "The assembler behind the gap is not marked as seen through the weak point")
  assert(op.field_notes.stage=="back" and t.ended=="objective","The unguarded assembler did not turn the scout home")
  for _,p in ipairs(t.legs) do
    for _,turret in ipairs(t.turrets) do
      assert(dist(p,turret.position)>=(turret.reach+8)^2 or near(p,point(65)),"A perimeter point lies within reach + 8")
    end
  end
  local tries=0
  repeat result=reach(s,op,u,tick+10+tries) tries=tries+1 until op.field_notes.stage=="home" or tries>20
  result=reach(s,op,u,tick+40)
  assert(result.outcome=="success","The scout did not deliver its probe")
  local book=bases.book(s,n)
  assert(book.weak_points[1] and book.weak_points[1].span>=24,"The weak point did not reach the notebook")
  assert(book.cards[1].weak_point,"The card lost its weak point in the notebook")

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
    -- Arriving at step k, the scout plans step k + 1; after step 8 it walks back.
    for k=0,8 do
      result=reach(s,op,u,200+k)
      local planned=k<8 and -16*(k+1) or -16*7
      assert(result.position and near(result.position,point(across,planned)),"The scout left the "..kind.." perimeter at step "..k)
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
-- leaves out the first side.
do
  local s,u,op=fixture()
  local t=op.field_notes.trail
  line("gun",-300,300,20)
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
