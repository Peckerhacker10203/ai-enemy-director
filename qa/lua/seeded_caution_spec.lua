-- Scouts start with what their base knows (spec 5.7.2, 5.7.3): its defense
-- sightings of the last 36,000 ticks are on the caution list of every trail,
-- escort and search from the first step, a turret the scout finds missing
-- leaves the trip and is unconfirmed in the book, and a trail first looks
-- again through a filed gap near its heading.
local intel=require("field.intelligence")
local trail=require("field.trail")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

local observer,units,air
local enemy={index=2,get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
local function watched(p)
  if observer then assert(math.sqrt(dist(p,observer.position))<=40+1e-9,"Scout read beyond its vision") end
end
local surface={name="nauvis",index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,
  get_tile=function() return {collides_with=function() return false end} end}
surface.get_pollution=function(p) watched(p) return air(p) end
surface.entity_prototype_collides=function(_,p) watched(p) return false end
-- A crowded view is sampled by quarter areas around the scout.
local function within(e,q)
  if not q.area then return dist(e.position,q.position)<=q.radius^2 end
  local a,b=q.area[1],q.area[2]
  return e.position.x>=a[1] and e.position.x<=b[1] and e.position.y>=a[2] and e.position.y<=b[2]
end
surface.find_entities_filtered=function(q)
  for _,corner in ipairs(observer and q.area or {}) do
    assert(math.abs(corner[1]-observer.position.x)<=40 and math.abs(corner[2]-observer.position.y)<=40,"Scout sampled beyond its view")
  end
  if observer and not q.area then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=40,"Scout queried beyond its vision")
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
local rules={difficulty="medium",alternate_route=true,experience=false}
local next_id=100
local function building(kind,name,x,y,prototype)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=1,prototype=prototype or {is_building=true}}
  units[#units+1]=e
  return e
end
local weapons={gun={'ammo-turret','gun-turret',18},laser={'electric-turret','laser-turret',24},
  flame={'fluid-turret','flamethrower-turret',30}}
-- A turret that stands, and the sighting a book holds of one; a sighting
-- without its turret is a ghost.
local function turret(kind,x,y)
  local w=weapons[kind]
  return building(w[1],w[2],x,y,{is_building=true,attack_parameters={range=w[3]}})
end
local function sighting(kind,x,y,seen,id)
  local w=weapons[kind]
  next_id=next_id+1
  return {id=id or next_id,name=w[2],type=w[1],position=point(x,y),reach=w[3],seen=seen}
end
local function standing(kind,x,y,seen)
  local e=turret(kind,x,y)
  return sighting(kind,x,y,seen,e.unit_number),e
end
-- It makes ammunition, so it is worth the way home even when it stands alone.
local function assembler(x,y)
  local e=building('assembling-machine','assembling-machine-1',x,y)
  e.get_recipe=function() return {products={{type='item',name='firearm-magazine'}}} end
  return e
end

local NOW=45000
local s
local carried_by -- an ordinary unit's name and vision, in place of the scout
local function scene(field)
  game={forces={enemy=enemy,player=player,neutral={}},tick=NOW}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}}},
    item={['firearm-magazine']={type='ammo'}}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  storage={}
  units={}
  air=field or function(p) return math.max(0,p.x) end
  s={nests={{id=40,nest=n}},index={[40]=1}}
  bases.migrate(s)
  return bases.book(s,n)
end
-- A scout three tiles east of the nest leaves on a trip of the kind.
local function leave(kind,spec,tick)
  local u={type="unit",name=carried_by and carried_by.name or "fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,
    position=point(3),valid=true,active=true,prototype={vision_distance=carried_by and carried_by.vision_distance or 40,speed=.3},health=15}
  local v={source="intel",kind=kind,nest=n,position=point(0),id=kind..":40:test",pursuit=kind..":40",limit=1}
  for k,x in pairs(spec or {}) do v[k]=x end
  tick=tick or NOW
  local op={id=1,nest=n,spec=v,origin=n.position,started=tick,cost=1,scout=u,group={valid=true,members={u}},
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),tick)}
  observer=u
  local start=intel.begin(s,op,tick)
  observer=nil
  op.destination=start and start.position or v.position
  return op,u,start
end
local function step(op,u,tick,arrived)
  observer=u
  local result=intel.step(s,op,u,tick,arrived,rules)
  observer=nil
  if result and result.position then op.destination=result.position end
  return result
end
local function reach(op,u,tick)
  u.position=point(op.destination.x,op.destination.y)
  return step(op,u,tick,true)
end
-- The scout walks as the engine does, 4.5 tiles between two updates, until
-- the trip turns home.
local function walk_out(op,u,tick,check)
  while op.field_notes.stage=='out' do
    tick=tick+15
    local d=math.sqrt(dist(u.position,op.destination))
    local f=d>4.5 and 4.5/d or 1
    u.position=point(u.position.x+(op.destination.x-u.position.x)*f,u.position.y+(op.destination.y-u.position.y)*f)
    if check then check() end
    step(op,u,tick,f==1)
  end
  return tick
end
local function home(op,u,tick)
  for i=1,40 do
    local result=reach(op,u,tick+i)
    if result.outcome then return result end
  end
  error("The scout did not get home")
end
local function ids(list)
  local result={}
  for i,row in ipairs(list) do result[i]=tostring(row.id) end
  return table.concat(result,',')
end
local function filed(book,id)
  for _,d in ipairs(book.defenses) do if d.id==id then return d end end
end
-- The trips that start with their base's knowledge, and their caution lists.
local routes={{heading=0,sector='nauvis/1,0',seen=NOW-10},{heading=20,sector='nauvis/1,0',seen=NOW-20}}
local trips={
  trail=function() local op=leave('trail') return op.field_notes.trail.turrets end,
  escort=function()
    bases.book(s,n).lost_routes=routes
    local op=leave('escort',{heading=0})
    return op.field_notes.trail.turrets
  end,
  search=function()
    local op=leave('search',{position=point(384),contact_id=7,seen=0})
    return op.field_notes.caution.turrets
  end}

-- Every sighting of the last 36,000 ticks that no unit saw destroyed or gone.
for _,kind in ipairs{'trail','escort','search'} do
  local book=scene()
  local oldest,last=sighting('gun',200,60,NOW-36000),sighting('gun',200,70,NOW-10)
  local stale,razed,gone,coming=sighting('gun',200,61,NOW-36001),sighting('gun',200,62,NOW-100),
    sighting('gun',200,63,NOW-100),sighting('gun',200,64,NOW+1)
  razed.destroyed,gone.unconfirmed=NOW-50,NOW-50
  book.defenses={coming,last,razed,gone,oldest,stale}
  equal(ids(trips[kind]()),oldest.id..','..last.id,kind.." starts with")
end
print("PASS a trail, an escort and a search start with the base's standing sightings of 36,000 ticks")

-- At most 64, the nearest to the route, nearest first.
for _,kind in ipairs{'trail','escort','search'} do
  local book=scene()
  local expected={}
  for i=100,1,-1 do
    local d=sighting('gun',250,60+i,NOW-100,1000+i)
    book.defenses[#book.defenses+1]=d
    if i<=64 then table.insert(expected,1,d) end
  end
  equal(ids(trips[kind]()),ids(expected),kind.." keeps")
end
do
  local book=scene()
  book.defenses={sighting('gun',200,-60,NOW-100,1002),sighting('gun',200,60,NOW-100,1001),sighting('gun',200,-60,NOW-100,1003)}
  equal(ids(trips.trail()),'1001,1002,1003',"equally near sightings")
end
print("PASS a trip starts with the 64 sightings nearest its route")

-- The first leg keeps reach + 8 from a turret no scout of the trip has seen:
-- straight on and the 30-degree turns pass within 26 tiles.
do
  local book=scene()
  book.defenses={sighting('gun',50,0,NOW-30000)}
  local op,_,start=leave('trail')
  local t=op.field_notes.trail
  equal(t.heading,300,"heading past the known turret")
  assert(near(start.position,{x=3+16,y=-32*math.sin(math.rad(60))}) and near(t.sent.position,start.position) and t.sent.heading==300,
    "The first leg ignores the known turret")
end
-- A book whose turrets all stand, and the walk of a trip through them: never
-- in the reach of one, and home with success. Without the check the scout may
-- pass the turrets that reach its nest.
local function stand(list)
  local book=scene()
  for _,row in ipairs(list) do book.defenses[#book.defenses+1]=(standing(row[1],row[2],row[3],NOW-30000)) end
  return book
end
local function ring(kind,radius)
  local list={}
  for i=0,17 do
    local r=math.rad(20*i)
    list[#list+1]={kind,1.5+radius*math.cos(r),radius*math.sin(r)}
  end
  return list
end
local function safe_trip(op,u,label)
  local function check()
    for _,e in ipairs(units) do
      assert(dist(u.position,e.position)>=e.prototype.attack_parameters.range^2-1e-6,label.." led into a turret's reach")
    end
  end
  local tick=walk_out(op,u,NOW,check)
  for _=1,400 do
    tick=tick+15
    local d=math.sqrt(dist(u.position,op.destination))
    local f=d>4.5 and 4.5/d or 1
    u.position=point(u.position.x+(op.destination.x-u.position.x)*f,u.position.y+(op.destination.y-u.position.y)*f)
    check()
    local result=step(op,u,tick,f==1)
    if result and result.outcome then equal(result.outcome,'success',label) return end
  end
  error(label.." did not get home")
end
-- A turret within 36 tiles of its nest that its base does not know: a trail
-- that sees it keeps half the margin from it, or as far off as the nest stands,
-- walks through no reach and tells the base.
do
  for _,list in ipairs{{{'gun',30,5}},{{'gun',28,12},{'gun',30,-16}},{{'laser',34,0}},{{'gun',30,0},{'gun',0,30},{'flame',-10,-34}}} do
    local book=scene()
    for _,row in ipairs(list) do turret(row[1],row[2],row[3]) end
    local first=units[1]
    local op,u=leave('trail')
    local label="the trip past "..#list.." unknown "..list[1][1].." turret(s)"
    safe_trip(op,u,label)
    equal((filed(book,first.unit_number) or {}).reach,weapons[list[1][1]][3],label..": the reach its base learned")
  end
  -- The first leg already respects the turrets the scout sees as it leaves, with
  -- a reach that begins 1 to 5 tiles from its start. Nobody was told of them yet.
  for _,x in ipairs{22,24,26} do
    local book=scene()
    turret('gun',x,0)
    local op,u,start=leave('trail')
    assert(start.position,"An unknown turret out of reach kept the scout at home")
    equal(#book.defenses+#op.field_notes.defenses,0,"turrets filed before the scout left")
    safe_trip(op,u,"the trip past an unknown turret "..x.." tiles from the nest")
  end
  -- With the start in the reach of one and no way out it stays at home, as it
  -- does for one its base knows.
  for _,row in ipairs{{19,false},{21,true}} do
    scene()
    for _,r in ipairs(ring('gun',row[1])) do turret(r[1],r[2],r[3]) end
    local _,_,start=leave('trail')
    equal(start.position~=nil,row[2],"a trail out of a ring of "..row[1].." tiles of unknown turrets")
  end
  -- A trip keeps reach + 4 from a turret 36 tiles from its nest and reach + 8 from
  -- one farther off; with the nest nearer than that, as far off as the nest.
  for _,row in ipairs{{36,0,22},{36.1,0,26},{20,0,20}} do
    scene()
    local e=turret('gun',row[1],row[2])
    -- Both the read every 15 ticks and the full one.
    for _,ticks in ipairs{15,90} do
      local op,u=leave('trail')
      step(op,u,NOW+ticks,false)
      local t=op.field_notes.trail
      equal(t.turrets[1].id,e.unit_number,"turret the trip sees")
      equal(t.turrets[1].reach+t.margin,row[3],"distance a trip keeps from a turret "..row[1].." tiles from its nest")
    end
  end
  -- A building that near is no card.
  scene()
  assembler(25,25)
  local op,u=leave('trail')
  step(op,u,NOW+90,false)
  assert(op.field_notes.stage=='out' and #op.field_notes.cards==0,"A building near its own nest turned the scout home")
end
-- With no clear leg the scout walks as far as it can toward the pollution and
-- probes the line from there.
do
  local book=stand(ring('gun',36))
  local op,u,start=leave('trail')
  assert(start.position and start.position.x>11 and start.position.y==0,"The scout did not walk toward the known line")
  for _,d in ipairs(book.defenses) do
    assert(dist(start.position,d.position)>=26^2-1e-6,"The first walk ends inside a known turret's reach + 8")
  end
  safe_trip(op,u,"the trip in the ring")
end
-- Inside margins, but in no turret's reach, it leaves: away from the turrets,
-- and never nearer to them than its nest and its start lie.
do
  stand{{'gun',20,17},{'gun',20,-17}}
  local op,u,start=leave('trail')
  assert(start.position and start.position.x<-10 and op.field_notes.trail.sent.heading==180,"The first leg does not lead away from the turrets")
  safe_trip(op,u,"the trip from two margins")
  for _,kind in ipairs{'gun','laser'} do
    stand(ring(kind,kind=='gun' and 21 or 27))
    op,u,start=leave('trail')
    assert(start.position,"A margin kept the trail at home")
    safe_trip(op,u,"the trip in margins all around")
  end
end
-- Only the reach of a turret it sees standing keeps it at home.
do
  local book=stand(ring('gun',17))
  local _,_,start=leave('trail')
  assert(start.outcome=='failure' and start.reason:find('no way out',1,true),"A scout left through the turrets that reach it")
  assert(not book.defenses[1].unconfirmed,"A standing turret was reported gone")
end
-- A scout that leaves from inside a reach walks out of it and goes on with its
-- trip: the turret covers the nest and the start, or only the start. The engine
-- may end a walk up to 14 tiles short of its goal, still inside.
do
  local ended_inside=0
  for _,kind in ipairs{'gun','laser','flame'} do
    local r=weapons[kind][3]
    for _,at in ipairs{{0,15},{17,0},{-5,0},{4,-6},{r+2,0}} do
      for _,short in ipairs{4.5,14} do
        scene()
        local e=turret(kind,at[1],at[2])
        local op,u,start=leave('trail')
        local label=string.format("the trip from a start in the reach of a %s at %d,%d",kind,at[1],at[2])
        assert(start.position,label.." did not leave")
        local t=op.field_notes.trail
        local tick,last=NOW,math.sqrt(dist(u.position,e.position))
        assert(last<r,label.." starts outside")
        while dist(u.position,point(0))<=60^2 do
          tick=tick+15
          local d=math.sqrt(dist(u.position,op.destination))
          local f=d>4.5 and 4.5/d or 1
          u.position=point(u.position.x+(op.destination.x-u.position.x)*f,u.position.y+(op.destination.y-u.position.y)*f)
          local now=math.sqrt(dist(u.position,e.position))
          assert(now>=r or now>last,label.." does not lead straight out")
          last=now
          if d<=short and now<r then ended_inside=ended_inside+1 end
          step(op,u,tick,d<=short)
          equal(op.field_notes.stage,'out',label..", stage "..math.floor(now).." tiles from the turret")
          if now>=r+8 then equal(t.leaving,nil,label..", the allowance outside the margin") end
        end
      end
    end
  end
  assert(ended_inside>0,"No walk ended inside a reach")
  -- A walk that would come closer ends at once, and the next one leads away.
  scene()
  local e=turret('gun',17,0)
  local op,u=leave('trail')
  local t=op.field_notes.trail
  t.goal,op.destination=point(40),point(40)
  local result=step(op,u,NOW+15,false)
  equal(op.field_notes.stage,'out',"stage after a walk toward the turret")
  local d=dist(u.position,e.position)
  for i=1,10 do
    local p=result.position
    local q=point(u.position.x+(p.x-u.position.x)*i/10,u.position.y+(p.y-u.position.y)*i/10)
    assert(dist(q,e.position)>=d-1e-6,"The next walk comes closer to the turret")
  end
  -- A trip that turns home while it is still inside ends the allowance to leave.
  scene()
  turret('gun',17,0)
  op,u=leave('trail')
  equal(op.field_notes.trail.leaving,true,"the allowance of a trail that starts inside")
  op.field_notes.hit=true
  step(op,u,NOW+15,false)
  equal(op.field_notes.stage,'home',"stage after a hit inside the reach")
  equal(op.field_notes.trail.leaving,nil,"the allowance to leave on the way home")
  -- A trail of a save without the allowance still comes home.
  scene()
  turret('gun',0,15)
  op,u=leave('trail')
  op.field_notes.trail.leaving=nil
  local tick=walk_out(op,u,NOW)
  equal(home(op,u,tick).outcome,'success',"a saved trip that left from inside a reach")
end
print("PASS a trail that leaves from inside a reach walks out of it and goes on")

-- A scout that stays at home tells its base what it saw, and the next party of
-- the base knows it. One that leaves tells nothing before it is back.
do
  for _,row in ipairs{{19,18},{21,0}} do
    local book=scene()
    for _,r in ipairs(ring('gun',row[1])) do turret(r[1],r[2],r[3]) end
    book.weak_points={{id='20,0',position=point(20),span=30,seen=NOW-100}}
    local _,_,start=leave('trail')
    equal(start.outcome,row[2]>0 and 'failure' or nil,"start in a ring of "..row[1].." tiles")
    equal(#book.defenses,row[2],"turrets the base knows in a ring of "..row[1].." tiles")
    equal(#book.weak_points,row[2]>0 and 0 or 1,"gaps the base knows in a ring of "..row[1].." tiles")
    if row[2]>0 then
      equal(book.defenses[1].seen,NOW,"tick of the sighting")
      equal(#leave('search',{position=point(140),contact_id=7,seen=NOW-5000}).field_notes.caution.turrets,18,"turrets the next party knows")
    end
  end
end
print("PASS a refused start tells the base of the turrets in view")

-- Turrets that vanished, in view as the scout leaves, neither stop nor turn
-- it, and the base knows at once: two guns 24 tiles off, a ring around it.
for _,list in ipairs{{{'gun',20,17},{'gun',20,-17}},ring('gun',17)} do
  local book=stand(list)
  for _,e in ipairs(units) do e.valid=false end
  local op=leave('trail')
  assert(near(op.destination,point(35)) and #op.field_notes.trail.turrets==0,"Vanished turrets turned the trail")
  for _,d in ipairs(book.defenses) do equal(d.unconfirmed,NOW,"the mark of a vanished turret") end
end
-- Only what the scout sees: not a spot past its 40 tiles, not from a full scan.
do
  local book=scene()
  book.defenses={sighting('gun',43,0,NOW-100),sighting('gun',43.5,0,NOW-100)}
  leave('trail')
  assert(book.defenses[1].unconfirmed==NOW and not book.defenses[2].unconfirmed,"The look around does not end at the scout's sight")
  book=scene()
  book.defenses={sighting('gun',20,17,NOW-100)}
  for i=0,63 do turret('gun',-30+i%8,-4+math.floor(i/8)) end
  leave('trail')
  assert(not book.defenses[1].unconfirmed,"A full scan reported a turret gone")
  for _,row in ipairs(ring('gun',17)) do book.defenses[#book.defenses+1]=sighting(row[1],row[2],row[3],NOW-100) end
  local _,_,start=leave('trail')
  assert(start.position,"Turrets the full scan did not show kept the scout at home")
end
-- Every cautious party looks around as it leaves.
do
  local book=scene()
  book.defenses={sighting('gun',30,0,NOW-100)}
  local op=leave('search',{position=point(100),contact_id=7,seen=NOW-5000})
  assert(near(op.destination,point(100)) and book.defenses[1].unconfirmed==NOW,"A vanished turret in view held the search")
end
-- The turned first leg keeps off a recent lost route; an escort follows its own.
do
  local book=scene()
  book.defenses={sighting('gun',58,0,NOW-100)}
  equal(leave('trail').field_notes.trail.heading,330,"the first turn past the known turret")
  book.lost_routes={{heading=310,sector='nauvis/1,-1',seen=NOW-10}}
  equal(leave('trail').field_notes.trail.heading,30,"the first turn off the lost route")
  book.weak_points={{id='200,0',position=point(200),span=30,seen=NOW-100}}
  local t=leave('trail').field_notes.trail
  assert(t.revisit and t.heading==30,"The way to a gap led toward the lost route")
  book.defenses,book.weak_points,book.lost_routes={},nil,routes
  equal(leave('escort',{heading=0}).field_notes.trail.heading,0,"an escort's heading")
end
-- A turret that covers the nest or the start is kept on the trip at the reach
-- that leaves both outside its margin, so the way home stays open.
do
  stand{{'gun',-20,0},{'gun',27,0}}
  local op=leave('trail')
  local t=op.field_notes.trail
  assert(t.goal.x<27 and dist(t.goal,point(27))>=24^2,"The first leg approaches the turret the scout stands at")
  equal(#t.turrets,2,"turrets that cover the nest or the start")
  for _,row in ipairs(t.turrets) do equal(row.reach,row.position.x<0 and 12 or 16,"the reach kept clear of at "..row.position.x) end
  stand{{'gun',-20,0}}
  local u
  op,u=leave('trail')
  assert(near(op.destination,point(35)),"The trip did not leave away from the turret at the nest")
  reach(op,u,NOW+1)
  op.field_notes.hit=true
  equal(home(op,u,NOW+10).outcome,'success',"a trip from a covered nest")
end
print("PASS the first leg keeps clear of known turrets, and only the reach of a standing one keeps the scout at home")

-- A standing turret inside the margin of the nest has its reach cut below
-- zero for the trip: it covers nothing then, not a phantom circle of its own,
-- and the nest stays outside its margin, so the scout gets home.
for _,row in ipairs{{6,8},{5,16}} do
  local off,margin=row[1],row[2]
  local book=scene()
  book.defenses={(standing('gun',-off,0,NOW-100))}
  if margin==16 then
    book.lost_routes={}
    for i=0,11 do book.lost_routes[i+1]={heading=i*30,sector='nauvis/9,9',seen=NOW-10} end
  end
  local op,u=leave('trail')
  local t=op.field_notes.trail
  equal(t.margin,margin,"the trip's margin")
  equal(t.turrets[1].reach,off-margin,"the cut reach")
  assert(not trail.in_reach(t.turrets,point(-off)) and not trail.in_reach(t.turrets,point(-off+1)),
    "A reach below zero covers the ground around its turret")
  equal(trail.covered(t.turrets,point(-off)),off-margin+8>0,"the cover of a weak point beside a turret "..off.." tiles from the nest")
  -- A card beside the turret, seen beyond a filed gap, keeps its open way.
  local gap={id='g',position=point(-off+40),span=30,seen=NOW}
  t.filed={g={ground=true,far=point(-1)}}
  op.field_notes.weak_points={gap}
  op.field_notes.cards={{id=1,position=point(-off-1)}}
  trail.tie(op.field_notes)
  equal(op.field_notes.cards[1].weak_point~=nil,off-margin+8<=0,"a card tied past a turret "..off.." tiles from the nest")
  op.field_notes.cards,op.field_notes.weak_points,t.filed={},nil,nil
  for i=1,3 do reach(op,u,NOW+i) end
  op.field_notes.hit=true
  equal(home(op,u,NOW+10).outcome,'success',"the way home past a turret "..off.." tiles from the nest")
end
print("PASS a turret beside the nest covers nothing for the trip and leaves the way home open")

-- A known turret counts only where the party can come to see it: while its
-- reach + margin lies below the carrier's sight, or it stands in view.
do
  local function go(kind,list,carrier,losses)
    local book=scene()
    book.defenses,book.lost_routes=list,losses
    carried_by=carrier
    local op,u=leave(kind,kind~='trail' and {position=point(140),contact_id=7,seen=NOW-5000,receiver=n} or nil)
    carried_by=nil
    return op,u,book
  end
  local biter={name='small-biter',vision_distance=30}
  for _,kind in ipairs{'search','relay','probe'} do
    for _,ghost in ipairs{'laser','flame'} do
      local op=go(kind,{sighting(ghost,100,0,NOW-20000)},biter)
      assert(near(op.destination,point(140)) and not op.field_notes.standoff,"A "..ghost.." ghost holds the "..kind.." of an ordinary unit")
    end
    local op=go(kind,{sighting('gun',100,0,NOW-20000)},biter)
    assert(op.destination.x<75,"The "..kind.." of an ordinary unit walks at a known gun")
    op=go(kind,{sighting('flame',100,0,NOW-20000)})
    assert(op.destination.x<63,"The "..kind.." of a scout walks at a known flamethrower turret")
  end
  -- The margin of 8 + reach 32 is the scout's sight; one tile less counts.
  local edge,below=sighting('laser',45,0,NOW-100),sighting('laser',45,1,NOW-100)
  edge.reach,below.reach=32,31.9
  equal(ids(go('trail',{edge,below}).field_notes.trail.turrets),tostring(below.id),"turrets at the edge of the scout's sight")
  -- Two lasers of reach 36 just out of view do not stop a trail.
  local a,b=sighting('laser',34,29,NOW-100),sighting('laser',34,-29,NOW-100)
  a.reach,b.reach=36,36
  local op=go('trail',{a,b})
  assert(near(op.destination,point(35)),"Ghosts out of view turned the trail")
  -- With every heading lost the margin is 16: a laser counts no more, a gun does.
  local all={}
  for i=0,7 do all[i+1]={heading=i*45,sector='nauvis/1,0',seen=NOW-10} end
  local gun=sighting('gun',200,30,NOW-100)
  equal(ids(go('trail',{gun,sighting('laser',200,0,NOW-100)},nil,all).field_notes.trail.turrets),tostring(gun.id),"turrets with the wide margin")
  -- One that stands in view counts whatever its reach.
  local book=scene()
  local seen=standing('flame',37,18,NOW-100)
  seen.reach=36
  book.defenses={seen}
  equal(ids(leave('trail').field_notes.trail.turrets),tostring(seen.id),"a turret of reach 36 in view")
end
print("PASS a known turret counts only where the party can come to see whether it stands")

-- A ghost in view of a full scan leaves the trip, and the leg runs on past
-- its spot. The base learns of it when the scout is back, and the next trip
-- does not carry it; a later sighting brings it back.
do
  local book=scene()
  local ghost=sighting('gun',100,10,NOW-30000)
  local real=standing('gun',110,35,NOW-30000)
  book.defenses={ghost,real}
  local op,u=leave('trail')
  local t=op.field_notes.trail
  reach(op,u,NOW+1)
  equal(ids(t.turrets),ghost.id..','..real.id,"turrets out of view")
  local result=reach(op,u,NOW+2)
  equal(ids(t.turrets),ids{real},"turrets once the ghost's spot is in view")
  assert(near(result.position,point(99)),"The trail still turns away from the ghost")
  assert(not filed(book,ghost.id).unconfirmed,"The base learned of the ghost before the scout was back")
  reach(op,u,NOW+3)
  assert(#t.turrets==1 and not t.turrets[1].seeded,"The seen turret is still held as hearsay")
  op.field_notes.hit=true
  equal(home(op,u,NOW+10).outcome,'success',"the ghost trip")
  equal(filed(book,ghost.id).unconfirmed,NOW+2,"the ghost's mark")
  assert(not filed(book,real.id).unconfirmed and filed(book,real.id).seen==NOW+3,"The standing turret was not refreshed")
  op=leave('trail',nil,NOW+1000)
  equal(ids(op.field_notes.trail.turrets),ids{real},"the next trip")
  local again=sighting('gun',100,10,NOW+1100,ghost.id)
  intel.file_sightings(s,n,{},{again},NOW+1200)
  assert(not filed(book,ghost.id).unconfirmed,"A later sighting did not bring the turret back")
  op=leave('trail',nil,NOW+1300)
  equal(#op.field_notes.trail.turrets,2,"the trip after the new sighting")
end
-- Only a scan that shows the spot counts: not a full one, and not one that
-- leaves out the turrets near home.
do
  local book=scene()
  local close=standing('gun',0,30,NOW-100)
  book.defenses={close}
  local op,u=leave('trail')
  step(op,u,NOW+20-(NOW+20)%15,false)
  equal(ids(op.field_notes.trail.turrets),ids{close},"a standing turret near home")
  assert(not op.field_notes.gone,"A standing turret near home was reported gone")
  book=scene()
  local ghost=sighting('gun',60,25,NOW-100)
  book.defenses={ghost}
  op,u=leave('trail')
  for i=0,63 do turret('gun',8+i%8,-25+math.floor(i/8)) end
  reach(op,u,NOW+1)
  assert(op.field_notes.trail.ended=='blind' and not op.field_notes.gone,"A full scan reported a turret gone")
  equal(#op.field_notes.trail.turrets,64,"turrets after a full scan")
  -- What the scout saw itself stays on its caution for the trip.
  book=scene()
  op,u=leave('trail')
  local own=turret('gun',60,25)
  reach(op,u,NOW+1)
  own.valid=false
  step(op,u,NOW+90,false)
  equal(ids(op.field_notes.trail.turrets),tostring(own.unit_number),"turrets the scout saw")
end
print("PASS a turret missing from its spot leaves the trip and is unconfirmed in the book until seen again")

-- A cup of laser turrets that is gone: from the first leg's end every heading
-- is blocked by turrets out of view. The scout goes as near as stays clear to
-- see them, finds them missing, and the trail goes on through their line.
do
  local book=scene()
  for x=15,75,20 do
    book.defenses[#book.defenses+1]=sighting('laser',x,50,NOW-30000)
    book.defenses[#book.defenses+1]=sighting('laser',x,-50,NOW-30000)
  end
  for y=-40,40,20 do book.defenses[#book.defenses+1]=sighting('laser',90,y,NOW-30000) end
  local op,u=leave('trail')
  local t=op.field_notes.trail
  local result=reach(op,u,NOW+1)
  assert(not t.perimeter and result.position.y==0 and result.position.x>57 and result.position.x<=58,
    "The scout did not go to see the line it heard of")
  local tick=NOW+1
  while op.field_notes.stage=='out' do
    tick=tick+1
    reach(op,u,tick)
  end
  local far=0
  for _,p in ipairs(t.legs) do far=math.max(far,p.x) end
  assert(far>130 and t.ended=='budget',"The scout stayed at the ghost line: "..far..", "..t.ended)
  equal(home(op,u,tick).outcome,'success',"the trip through the ghost line")
end
-- The scout goes to see a line only where that brings it a step of 16 tiles
-- nearer on ground, and not where a turret it sees itself blocks the way.
do
  local function cup(x)
    local book=scene()
    for i=15,75,20 do
      book.defenses[#book.defenses+1]=sighting('laser',i,50,NOW-30000)
      book.defenses[#book.defenses+1]=sighting('laser',i,-50,NOW-30000)
    end
    for y=-40,40,20 do book.defenses[#book.defenses+1]=sighting('laser',x,y,NOW-30000) end
    return leave('trail')
  end
  local op,u=cup(90)
  reach(op,u,NOW+1)
  assert(not op.field_notes.trail.perimeter,"The scene does not lead to the line")
  op,u=cup(80)
  reach(op,u,NOW+1)
  assert(op.field_notes.trail.perimeter,"The scout walked less than a step to see the line")
  op,u=cup(90)
  turret('gun',70,19)
  reach(op,u,NOW+1)
  assert(op.field_notes.trail.perimeter,"The scout walked at a turret it sees")
  op,u=cup(90)
  local solid=surface.entity_prototype_collides
  surface.entity_prototype_collides=function(_,p) return p.x>50 and p.x<60 end
  reach(op,u,NOW+1)
  surface.entity_prototype_collides=solid
  assert(op.field_notes.trail.perimeter,"The scout walks to a point without ground")
end
-- The same cup standing: seen from there the line starts a perimeter probe.
do
  local book=scene()
  for x=15,75,20 do
    book.defenses[#book.defenses+1]=standing('laser',x,50,NOW-30000)
    book.defenses[#book.defenses+1]=standing('laser',x,-50,NOW-30000)
  end
  for y=-40,40,20 do book.defenses[#book.defenses+1]=standing('laser',90,y,NOW-30000) end
  local op,u=leave('trail')
  reach(op,u,NOW+1)
  reach(op,u,NOW+2)
  assert(op.field_notes.trail.perimeter,"The standing line did not start a perimeter probe")
  for i=3,60 do
    if op.field_notes.stage~='out' then break end
    reach(op,u,NOW+i)
    for _,e in ipairs(units) do assert(dist(u.position,e.position)>=32^2-1e-6,"The scout came within reach + 8 of a laser turret") end
  end
  equal(home(op,u,NOW+100).outcome,'success',"the trip in the cup")
end
-- A probe whose last turret is gone is over, also with the budget spent.
for _,spent in ipairs{false,true} do
  scene()
  local op,u=leave('trail')
  local t=op.field_notes.trail
  for y=-60,60,20 do turret('gun',75,y) end
  reach(op,u,NOW+1)
  u.position=point(55)
  step(op,u,NOW+20-(NOW+20)%60+90,false)
  assert(t.perimeter,"The scene needs a probe")
  for _,e in ipairs(units) do trail.forget(t,e.unit_number) e.valid=false end
  if spent then op.deadline=NOW end
  local result=reach(op,u,NOW+200)
  if spent then equal(t.ended,'budget',"a spent probe without turrets")
  else assert(result.position and not t.perimeter and op.field_notes.stage=='out',"The probe outlived its line") end
end
-- A hole in the probed line lets the trail go on through it, unless the
-- budget is spent; a hole too narrow leaves the probe as it was.
for _,case in ipairs{'open','spent','narrow'} do
  local book=scene()
  for _,y in ipairs{-60,-40,40,60} do book.defenses[#book.defenses+1]=standing('gun',75,y,NOW-100) end
  for _,y in ipairs{-62,62} do book.defenses[#book.defenses+1]=standing('laser',48,y,NOW-100) end
  local op,u=leave('trail')
  local t=op.field_notes.trail
  for y=-20,20,20 do turret('gun',75,y) end
  reach(op,u,NOW+1)
  u.position=point(55)
  step(op,u,NOW+90,false)
  assert(t.perimeter,"The scene needs a probe")
  for _,e in ipairs(units) do
    if math.abs(e.position.y)<=(case=='narrow' and 0 or 20) then trail.forget(t,e.unit_number) e.valid=false end
  end
  assert(t.reopened)
  if case=='spent' then op.deadline=NOW end
  op.destination=point(48)
  local result=reach(op,u,NOW+200)
  equal(t.reopened,nil,"the "..case.." hole once judged")
  if case=='open' then
    assert(not t.perimeter and near(result.position,point(80)),"The trail does not go on through the hole")
  elseif case=='spent' then equal(t.ended,'budget',"a spent probe at a hole")
  else assert(t.perimeter and op.field_notes.stage=='out' and result.position.x<60,"The narrow hole ended the probe") end
end
-- A known turret beyond the end of the line does not draw the probe on.
do
  local function probe(seeded)
    local book=scene()
    local op,u=leave('trail')
    for y=-60,60,20 do turret('gun',75,y) end
    if seeded then
      for _,y in ipairs{-250,250} do table.insert(op.field_notes.trail.turrets,{id=9000+y,position=point(75,y),reach=18,seeded=true}) end
    end
    local low,high,i=0,0,0
    while op.field_notes.stage=='out' do
      i=i+1
      reach(op,u,NOW+i)
      low,high=math.min(low,u.position.y),math.max(high,u.position.y)
    end
    return low..','..high
  end
  equal(probe(true),probe(false),"the reach of a probe with a known turret beyond its line")
end
print("PASS a probe of a line that is gone gives way to the trail")

-- A search stopped short of its goal by a ghost walks on to it.
do
  local book=scene()
  local ghost=sighting('gun',100,4,NOW-30000)
  book.defenses={ghost}
  book.cards={{id=7,kind='assembling-machine',name='assembling-machine-1',position=point(110),origin=40,seen=NOW-5000,
    hops=0,trail={},purpose_rank=3}}
  local op,u=leave('search',{position=point(110),contact_id=7,seen=NOW-5000})
  assert(op.field_notes.standoff and op.destination.x<75,"The search walks at a turret its base saw 30,000 ticks ago")
  u.position=point(65)
  local result=step(op,u,NOW+20-(NOW+20)%15,false)
  assert(result and near(result.position,point(110)) and not op.field_notes.standoff,"The search still stops at the ghost")
  equal(reach(op,u,NOW+300).position.x,0,"the search observes its goal")
  op.destination=n.position
  equal(reach(op,u,NOW+600).outcome,'success',"the search")
  assert(filed(book,ghost.id).unconfirmed and #book.cards==0,"The search did not report its ghost and its missing goal")
end
-- The ghost's spot comes into view only where the search stops; with its goal
-- still out of view it walks on from there.
do
  local book=scene()
  book.defenses={sighting('flame',100,0,NOW-30000)}
  local op,u=leave('search',{position=point(150),contact_id=7,seen=NOW-5000})
  assert(op.destination.x>61 and op.destination.x<=62,"The search does not stop at reach + 8")
  local result=reach(op,u,NOW+61)
  assert(op.field_notes.stage=='out' and near(result.position,point(150)),"The search turned home at a ghost")
end
-- With a second turret in the way the party walks on as far as that allows,
-- once, and turns home from there.
do
  local book=scene()
  book.defenses={sighting('flame',100,0,NOW-30000),sighting('flame',140,0,NOW-30000)}
  local op,u=leave('search',{position=point(180),contact_id=7,seen=NOW-5000})
  local result=reach(op,u,NOW+61)
  assert(result.position.x>101 and result.position.x<=102,"The search does not stop at the second turret")
  local gun=turret('flame',140,0)
  op.field_notes.caution.turrets[1].id=gun.unit_number
  reach(op,u,NOW+300)
  equal(op.field_notes.stage,'home',"the search at the second turret")
end
-- A party that stands in a known turret's margin walks out of it.
do
  local book=scene()
  book.defenses={(standing('gun',-20,0,NOW-100))}
  local op=leave('search',{position=point(100),contact_id=7,seen=NOW-5000})
  assert(near(op.destination,point(100)) and not op.field_notes.standoff,"The search is held by the turret behind it")
end
-- A turret first seen where the party arrived does not move it any more.
do
  local book=scene()
  book.defenses={(standing('flame',100,0,NOW-30000))}
  local op,u=leave('search',{position=point(150),contact_id=7,seen=NOW-5000})
  turret('gun',75,21.5)
  u.position=point(60)
  local result=step(op,u,NOW+61,true)
  assert(op.field_notes.stage=='home' and near(result.position,n.position),"The search did not turn home where it stands")
end
print("PASS a search walks on to its goal once the turret that stopped it is gone")

-- The gap scene of 5.7.3: two guns 82 tiles apart leave 30 open tiles at
-- (200,60), 17 degrees off the rising pollution. The base filed it 30,000
-- ticks ago, as a 0.20 save holds it.
local function gap(x,y,seen) return {id=x..','..y,position=point(x,y),span=30,seen=seen or NOW-30000} end
local function gap_scene()
  local book=scene()
  book.defenses={standing('gun',200,101,NOW-30000),(standing('gun',200,19,NOW-30000))}
  book.weak_points={gap(200,60)}
  return book,book.weak_points[1]
end
-- The trail walks to the gap in legs, looks through it, then follows the
-- pollution from there. Back home the gap is as new.
do
  local book,w=gap_scene()
  local op,u,start=leave('trail')
  local t=op.field_notes.trail
  local length=math.sqrt(dist(point(3),w.position))
  assert(near(start.position,point(3+32*197/length,32*60/length)),"The trail does not leave toward the filed gap")
  local tick=NOW
  while not op.field_notes.weak_points do
    tick=tick+1
    assert(reach(op,u,tick).position and op.field_notes.stage=='out',"The trail ended before the gap: "..tostring(t.ended))
  end
  assert(dist(u.position,w.position)<=14^2,"The gap was judged from afar")
  local row=op.field_notes.weak_points[1]
  assert(row.id==w.id and row.seen==tick and row.span==30,"The gap was not refreshed")
  assert(t.goal.x>u.position.x+30 and t.goal.y<60,"The trail does not follow the pollution from the gap")
  equal(book.weak_points[1].seen,NOW-30000,"the gap's date before the scout is back")
  op.field_notes.hit=true
  equal(home(op,u,tick).outcome,'success',"the look at the gap")
  assert(#book.weak_points==1 and book.weak_points[1].seen==tick,"The base's gap was not refreshed")
end
-- A walk that ends 10 tiles short, as a group leaves its scout, is a look.
do
  local _,w=gap_scene()
  local op,u=leave('trail')
  for i=1,12 do
    local d=math.sqrt(dist(u.position,op.destination))
    local f=d>10 and (d-10)/d or 0
    u.position=point(u.position.x+(op.destination.x-u.position.x)*f,u.position.y+(op.destination.y-u.position.y)*f)
    step(op,u,NOW+i,true)
    if op.field_notes.weak_points then break end
  end
  assert(op.field_notes.weak_points and op.field_notes.weak_points[1].id==w.id,"A lagging scout never looked through the gap")
end
-- What the scout sees through the gap is tied to it, so waves go through it,
-- also when it turns home before it reaches the gap.
for _,x in ipairs{206,232} do
  local book,w=gap_scene()
  local machine=assembler(x,66)
  local own=assembler(165,20)
  own.status=2
  local op,u=leave('trail')
  local tick=NOW
  if x==206 then
    tick=walk_out(op,u,tick)
    assert(op.field_notes.trail.revisit,"The scout reached the gap before it saw the machine")
  else
    while op.field_notes.stage=='out' do tick=tick+1 reach(op,u,tick) end
  end
  equal(op.field_notes.trail.ended,'objective',"the trail that saw the machine")
  equal(home(op,u,tick).outcome,'success',"the trip")
  local tied={}
  for _,card in ipairs(book.cards) do tied[card.id]=card.weak_point and card.weak_point.id or 'none' end
  equal(tied[machine.unit_number],w.id,"the machine beyond the gap")
  equal(tied[own.unit_number],'none',"the machine on the scout's side")
  assert(trail.find_weak_point(book.weak_points,w),"The gap left the book")
end
-- A turret built at the gap closes it: the trail leaves it alone, keeps its
-- margin and goes on, and the base forgets the gap when the scout is back.
do
  local book,w=gap_scene()
  local op,u=leave('trail')
  local built=turret('gun',204,64)
  local t=op.field_notes.trail
  local tick=walk_out(op,u,NOW,function()
    assert(dist(u.position,built.position)>=26^2-1e-6,"The scout walked into the turret at the gap")
  end)
  assert(not t.revisit,"The trail still heads for the closed gap")
  equal(home(op,u,tick).outcome,'success',"the trip to the closed gap")
  assert(not trail.find_weak_point(book.weak_points,w),"The base still holds the closed gap")
end
print("PASS a trail first looks again through a filed gap near its heading, refreshes or closes it, and goes on")

-- Not every gap is looked at: one past 45 degrees, past 36,000 ticks, past
-- the trip's legs or under a known turret is left, and so is one toward a
-- recent lost route. Of several the nearest comes first.
do
  local function first(list,defenses,lost)
    local book=scene()
    book.weak_points,book.defenses,book.lost_routes=list,defenses or {},lost
    local op=leave('trail')
    return op.field_notes.trail.revisit and op.field_notes.trail.revisit.id or 'none'
  end
  equal(first{gap(100,90)},gap(100,90).id,"a gap at 43 degrees")
  equal(first{gap(100,100)},'none',"a gap at 46 degrees")
  equal(first{gap(200,60,NOW-36000)},'200,60',"a gap of 36,000 ticks")
  equal(first{gap(200,60,NOW-36001)},'none',"a gap past 36,000 ticks")
  equal(first{gap(200,60,NOW+1)},'none',"a gap of a later tick")
  equal(first{gap(388,0)},'none',"a gap past twelve legs")
  equal(first({gap(200,60)},{sighting('gun',200,80,NOW-100)}),'none',"a gap under a known turret")
  equal(first{gap(200,60),gap(150,-60),gap(180,0)},'150,-60',"the nearest gap")
  equal(first{gap(103,100)},'103,100',"a gap at 45 degrees")
  equal(first{gap(100,50),gap(100,-50)},'100,-50',"the lower id of two equally near gaps")
  equal(first{gap(100,-50),gap(100,50)},'100,-50',"the lower id, whatever the order")
  -- Only the turns of 90 degrees are clear here, and they lead away from it.
  equal(first({gap(200,0)},{sighting('gun',38,20,NOW-100),sighting('gun',38,-20,NOW-100)}),'none',"a gap no leg leads nearer to")
  equal(first({gap(100,80)},nil,{{heading=60,sector='nauvis/1,1',seen=NOW-10}}),'none',"a gap toward a lost route")
  local book=scene()
  book.weak_points,book.lost_routes={gap(200,60)},routes
  assert(not leave('escort',{heading=0}).field_notes.trail.revisit,"An escort left its lost route for a gap")
end
-- A gap nearer than a leg is the leg's end. The far side is the one its
-- scout filed, else the side beyond as the trail comes.
do
  local book=scene()
  book.weak_points={gap(23,0)}
  local op=leave('trail')
  assert(near(op.destination,point(23)) and near(op.field_notes.trail.revisit.far,point(1)),"The leg overshoots the gap")
  -- One under the scout's feet leads nowhere: no leg ends nearer to it.
  local here=op.scout.position
  book.weak_points={gap(here.x,here.y)}
  op=leave('trail')
  assert(op.scout.position.x==here.x and op.scout.position.y==here.y and not op.field_notes.trail.revisit
    and op.destination.x==op.destination.x,"A gap under the scout's feet has a far side")
  book.weak_points={gap(23,0)}
  book.weak_points[1].far=point(0,1)
  op=leave('trail')
  assert(near(op.field_notes.trail.filed['23,0'].far,point(0,1)),"The filed far side was not taken over")
end
-- The scout looks from within 14 tiles of the middle and with room left in its
-- scan; a turret that covers the gap is no look. The row keeps the far side.
do
  local function look(x,turrets)
    local book=scene()
    book.weak_points={gap(45,0)}
    book.weak_points[1].far=point(0,1)
    local op,u=leave('trail')
    if turrets then turrets() end
    u.position=point(x)
    step(op,u,NOW+90,false)
    return op.field_notes,op.field_notes.weak_points and op.field_notes.weak_points[1]
  end
  local notes,row=look(30.9)
  assert(not row and notes.trail.revisit,"The gap was judged from 14.1 tiles")
  notes,row=look(31)
  assert(row and row.seen==NOW+90 and near(row.far,point(0,1)) and not notes.trail.revisit,"The gap was not looked at from 14 tiles")
  notes,row=look(35,function() for i=0,63 do turret('gun',8+i%8,-25+math.floor(i/8)) end end)
  assert(not row,"A full scan refreshed the gap")
  notes,row=look(35,function() turret('gun',60,15) end)
  assert(not row and not notes.trail.revisit and not notes.trail.filed['45,0'],"A covered gap was refreshed")
end
-- A gap the trail looked through is not looked through again by its probe.
do
  gap_scene()
  local op,u=leave('trail')
  local notes=op.field_notes
  for i=1,12 do
    if notes.weak_points then break end
    reach(op,u,NOW+i)
  end
  observer=u
  trail.perimeter_step(notes,u,NOW+100,false)
  observer=nil
  assert(notes.trail.perimeter and notes.trail.walk.kind~='look',"The probe looks through the gap again")
end
-- With no leg nearer to the gap the trail gives it up.
do
  local book=scene()
  book.weak_points={gap(200,0)}
  local op,u=leave('trail')
  local t=op.field_notes.trail
  for _,y in ipairs{20,-20} do table.insert(t.turrets,{id=9000+y,position=point(70,y),reach=18}) end
  u.position=point(35)
  observer=u
  local p=trail.plan_leg(op.field_notes,u)
  observer=nil
  assert(p and p.x<36 and not t.revisit,"The trail still heads for a gap it cannot near")
end
-- The way to the gap costs no leg without a gain: in even pollution the trail
-- still goes a leg on from there.
do
  local book=scene(function() return 5 end)
  book.weak_points={gap(200,0)}
  local op,u=leave('trail')
  for i=1,12 do
    reach(op,u,NOW+i)
    if op.field_notes.weak_points then break end
  end
  assert(op.field_notes.weak_points and op.field_notes.stage=='out' and op.destination.x>200,"The trail ended at the gap")
end
print("PASS only a current, open gap within 45 degrees and the trip's legs is looked at, never toward a lost route")

-- The book drops a gap 36,000 ticks after it was seen, or once any unit
-- reports a turret that covers it, seen after the gap and still standing.
do
  local book=scene()
  book.weak_points={gap(200,60,NOW-100),gap(300,60,NOW-36000)}
  local function report(d) intel.file_sightings(s,n,{},{d},NOW) return #book.weak_points end
  equal(report(sighting('gun',200,90,NOW-50)),2,"gaps with a turret 30 tiles off")
  equal(report(sighting('gun',200,80,NOW-101)),2,"gaps with a turret seen before the gap")
  local razed=sighting('gun',200,80,NOW-50)
  razed.destroyed=NOW-40
  equal(report(razed),2,"gaps with a razed turret")
  local missing=sighting('gun',200,80,NOW-50)
  missing.unconfirmed=NOW-40
  equal(report(missing),2,"gaps with a turret found missing")
  equal(report(sighting('gun',200,80,NOW-50)),1,"gaps with a turret 20 tiles off")
  equal(book.weak_points[1].id,'300,60',"the open gap")
  intel.observe(s,n,NOW,rules)
  equal(#book.weak_points,1,"gaps at 36,000 ticks")
  intel.observe(s,n,NOW+60,rules)
  equal(#book.weak_points,0,"gaps past 36,000 ticks")
  -- A visit to the nest only looks at their age: cover changes with a report.
  book.weak_points={gap(200,60,NOW-100)}
  book.defenses={sighting('gun',200,80,NOW-50)}
  intel.observe(s,n,NOW+120,rules)
  equal(#book.weak_points,1,"gaps after a visit without a report")
end
-- A turret the trip saw at the gap and then saw die does not close it.
for _,dies in ipairs{true,false} do
  local book,w=gap_scene()
  local op,u=leave('trail')
  local built=turret('gun',204,64)
  local tick=NOW
  while not filed(op.field_notes,built.unit_number) do tick=tick+1 reach(op,u,tick) end
  if dies then
    observer=u
    intel.defense_died(op,u,built,tick+1)
    observer=nil
    built.valid=false
  end
  op.field_notes.hit=true
  equal(home(op,u,tick+1).outcome,'success',"the trip to the gap")
  equal(filed(book,built.unit_number).destroyed,dies and tick+1 or nil,"the mark of the gun at the gap")
  equal(trail.find_weak_point(book.weak_points,w)~=nil,dies,"the gap in the book")
end
print("PASS a filed gap stays 36,000 ticks or until a unit saw it covered")

-- A report that is older than the turret's loss does not raise it again.
do
  local book=scene()
  for _,mark in ipairs{'destroyed','unconfirmed'} do
    local d=sighting('gun',200,60,NOW-500)
    d[mark]=NOW-100
    book.defenses={d}
    intel.file_sightings(s,n,{},{sighting('gun',200,60,NOW-200,d.id)},NOW)
    equal(filed(book,d.id).seen,NOW-200,"the newer sighting")
    equal(filed(book,d.id)[mark],NOW-100,mark.." after an older report")
    intel.file_sightings(s,n,{},{sighting('gun',200,60,NOW-50,d.id)},NOW)
    equal(filed(book,d.id)[mark],nil,mark.." after a later sighting")
  end
end
print("PASS a sighting older than a turret's loss does not raise it again")
