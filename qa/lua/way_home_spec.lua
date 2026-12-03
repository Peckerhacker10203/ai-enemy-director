-- The way home (spec 5.8) and the ends of trails (5.9.5): a homeward trip keeps
-- its best distance to its nest and changes its way when it makes no progress,
-- a nest inside the margin of a seen turret can still be reached, and the
-- funnel counts why each trail ended.
local intel=require("field.intelligence")
local trail=require("field.trail")
local deadlines=require("field.deadlines")
local bases=require("field.bases")
local funnel=require("field.funnel")
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function near(a,b) return dist(a,b)<1e-6 end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end
local function at(p,x,y,label) assert(near(p,point(x,y)),string.format("%s: expected %.2f,%.2f got %.2f,%.2f",label,x,y,p.x,p.y)) end

local enemy={index=2,get_friend=function() return false end,get_cease_fire=function() return false end}
local surface={name="nauvis",index=1,is_chunk_generated=function() return true end,count_tiles_filtered=function() return 0 end,
  get_tile=function() return {collides_with=function() return false end} end,get_pollution=function(p) return math.max(0,p.x) end,
  entity_prototype_collides=function() return false end}
local function nest(id,x,y)
  return {name="biter-spawner",type="unit-spawner",unit_number=id,surface=surface,valid=true,active=true,
    force=enemy,position=point(x,y),prototype={vision_distance=36}}
end

local standing
local function gun(id,x,y)
  return {type='ammo-turret',name='gun-turret',surface=surface,force=game.forces.player,unit_number=id,position=point(x,y),
    valid=true,active=true,destructible=true,health=300,max_health=300,prototype={is_building=true,attack_parameters={range=18}}}
end
surface.find_entities_filtered=function(q) return q.type and standing or {} end

local s,home_nest,other_nest
-- A trip that stands at x on its way home to the nest at 0,0. Each turret is
-- one it saw on the trip: x, y and reach. A known turret is one at x,0 with a
-- reach of 18 that the base told it of and that it saw standing as it left.
local function scene(x,turrets,options)
  options=options or {}
  game={forces={enemy=enemy,player={index=1},neutral={}},tick=0}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}}},item={}}
  defines={entity_status={working=1},command={attack=1,go_to_location=2}}
  settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=false}}}
  storage,standing={},{}
  home_nest=nest(40,0,0)
  s={nests={{id=40,nest=home_nest}},index={[40]=1}}
  for i,row in ipairs(options.others or {}) do s.nests[i+1],s.index[40+i]={id=40+i,nest=nest(40+i,row[1],row[2])},i+1 end
  other_nest=s.nests[2] and s.nests[2].nest
  bases.migrate(s)
  for _,e in ipairs(s.nests) do equal(bases.of(s,e.nest).id,bases.of(s,home_nest).id,"base of nest "..e.id) end
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local v={source="intel",kind=options.kind or 'trail',nest=home_nest,position=point(0),id="trail:40:test",pursuit="trail:40",limit=1,heading=0}
  local op={id=1,nest=home_nest,spec=v,origin=home_nest.position,base=bases.of(s,home_nest).id,started=0,cost=1,scout=u,
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  op.group={valid=true,members={u}}
  u.commandable={parent_group=op.group}
  if options.known then
    standing={gun(7,options.known,0)}
    bases.book(s,home_nest).defenses={{id=7,name='gun-turret',position=point(options.known),reach=18,seen=0}}
  end
  intel.begin(s,op,0)
  standing={}
  u.position=point(x)
  local seen={}
  for i,row in ipairs(turrets or {}) do seen[i]={id=100+i,position=point(row[1],row[2]),reach=row[3]} end
  trail.sight(op.field_notes,seen,home_nest.position)
  return op,u,op.field_notes.trail
end
local rules={difficulty='medium',alternate_route=true,experience=false}
-- The first damage turns the trip home.
local function turn(op,u)
  op.field_notes.hit=true
  return trail.step(s,op,u,15,false,rules).position
end
-- A walk of the way home ends where the scout stands: what it does next.
local function walked(op,u,x,y)
  if x then u.position=point(x,y) end
  local result=trail.step(s,op,u,15,true,rules)
  return result and result.position
end

-- A turret seen on the trip can stand nearer to the nest than its reach + the
-- margin. On the way home the scout keeps off it as far as the nest itself
-- stands, so the last walk is clear; it never enters the reach.
do
  for _,row in ipairs{{36.5,30,8},{45,30,16}} do
    local op,u,t=scene(60,{{0,row[1],row[2]}})
    t.margin=row[3]
    at(turn(op,u),0,0,"way to a nest "..row[1].." tiles from a turret, margin "..row[3])
    equal(op.field_notes.stage,'home',"stage on the last walk")
    u.position=point(20)
    equal(intel.step(s,op,u,15,false,rules),nil,"a new way on a clear last walk")
  end
  -- Only the last walk gives up margin, to a member 24 tiles from a turret: the
  -- trail point at -30,-27.5 lies behind a walk 24.9 tiles from it.
  local op,u,t=scene(60,{{0,-50,18}},{others={{0,-26}}})
  u.position=point(60,-20)
  t.legs={point(-30,-27.5)}
  at(turn(op,u),0,-26,"way past a trail point behind the margin")
  -- On the last walk too a scout that strayed inside the margin may walk away.
  op,u=scene(60,{{45,20,3}})
  op.field_notes.stage='home'
  u.position=point(40,12)
  equal(intel.step(s,op,u,15,false,rules),nil,"a new way on a last walk away from a turret")
end
print("PASS a scout reaches a nest inside the margin of a turret it saw")

-- A turret at 45,0 blocks the straight way from 76,0 to the nest. The ways
-- around it lie to both sides: 48.3,16 and 48.3,-16.
local around=76-32*math.sqrt(3)/2
do
  local op,u,t=scene(76,{{45,0,3}},{others={{0,31}}})
  at(turn(op,u),around,16,"first way around")
  equal(t.homing.best,76,"best distance at the start of the way home")
  for i=1,2 do at(walked(op,u),around,16,"way around after walk "..i.." without a gain") end
  at(walked(op,u),around,-16,"way around after three walks without a gain")
  equal(op.nest,home_nest,"nest after the first change")
  for i=4,5 do
    at(walked(op,u),around,-16,"way around after walk "..i.." without a gain")
    equal(op.nest,home_nest,"nest after walk "..i.." without a gain")
  end
  -- From 75,40 the nearest living member of the base is 41, whose straight way is clear.
  t.back=1
  at(walked(op,u,75,40),0,31,"way after the other side failed too")
  equal(op.nest,other_nest,"nest the trip answers to then")
  equal(op.field_notes.stage,'home',"stage on the straight way to the nearest member")
end
print("PASS three walks without a gain turn the way home to the other side once, then to the nearest member")

-- A walk that ends 4 tiles nearer than the scout has been starts the count
-- anew; one that ends less than that nearer does not.
do
  for _,row in ipairs{{72,1},{72.5,-1}} do
    local op,u=scene(76,{{45,0,3}})
    turn(op,u)
    walked(op,u)
    walked(op,u)
    u.position=point(row[1])
    local p=walked(op,u)
    assert((p.y>0 and 1 or -1)==row[2],"Third walk ended at "..row[1]..": the way around is "..p.x..","..p.y)
  end
  -- What counts is the best distance, not the last one: a scout that goes back
  -- and forth makes no progress.
  local op,u,t=scene(76,{{45,0,3}})
  turn(op,u)
  assert(walked(op,u,72).y>0 and walked(op,u,79).y>0 and walked(op,u,74).y>0,"The way around turned too soon")
  assert(walked(op,u,72).y<0,"The scout goes back and forth on the same side")
  -- The other side stays the first choice after a gain.
  t.back=1
  assert(walked(op,u,68).y<0,"A gain turned the way around back")
end
print("PASS only 4 tiles nearer than ever is progress")

-- Ground the scout walked on its way out stays its first choice: a trail point
-- with a clear way comes before the nest. Without one the go-around heads for
-- the next trail point, and once both sides failed for the nest.
do
  local op,u,t=scene(76)
  t.legs={point(60,40),point(80,30)}
  turn(op,u)
  for i=1,12 do
    t.back=3
    at(walked(op,u),80,30,"way along the trail after walk "..i)
  end
  op,u,t=scene(76,{{76,30,3},{45,0,3}})
  t.legs={point(76,60)}
  turn(op,u)
  for i=1,5 do at(walked(op,u),i<3 and 92 or 60,32*math.sqrt(3)/2,"way around to the trail after walk "..i) end
  at(walked(op,u),around,-16,"way around once both sides failed")
end
print("PASS a scout without progress still goes along its trail, then around toward the nest")

-- When that failed too, the scout keeps half its margin: 14 tiles from a turret
-- with a reach of 10. The straight way runs between two of them.
do
  for _,row in ipairs{{14.01,true},{13.99,false}} do
    local op,u=scene(76,{{38,row[1],10},{38,-row[1],10}})
    turn(op,u)
    for i=1,8 do assert(not near(walked(op,u),point(0)),"The scout walks home "..row[1].." tiles from a turret after walk "..i) end
    equal(near(walked(op,u),point(0)),row[2],"straight way home "..row[1].." tiles from two turrets after nine walks")
    if row[2] then equal(intel.step(s,op,u,15,false,rules),nil,"a new way on the walk with half the margin")
    else
      for i=10,20 do assert(not near(walked(op,u),point(0)),"The scout gave up more of its margin after walk "..i) end
    end
  end
  -- A trail point 16 tiles from a turret with a reach of 10 counts again then.
  for changed=2,3 do
    local op,u,t=scene(76,{{60,40,10}})
    t.legs={point(60,24)}
    turn(op,u)
    op.field_notes.stage,t.back,t.homing.changes='back',2,changed
    at(walked(op,u),changed==3 and 60 or 0,changed==3 and 24 or 0,"way after change "..changed)
  end
  -- A trip cuts the reach of a turret its base knew near its nest. Half the
  -- margin counts from the actual reach there: 22 tiles, and the trip keeps 25
  -- or 21 from the turret at 28 or 24.
  for _,row in ipairs{{28,22.8,32.8,true},{24,24.4,31.7,false}} do
    local op,u=scene(3,{},{known=row[1]})
    equal(#op.field_notes.trail.turrets,1,"turrets the trip knows of")
    u.position=point(row[2],row[3])
    turn(op,u)
    for i=1,8 do assert(not near(walked(op,u),point(0)),"The scout walks past the turret at "..row[1].." after walk "..i) end
    equal(near(walked(op,u),point(0)),row[4],"straight way past the turret at "..row[1].." after nine walks")
  end
  -- It never keeps more than before: 21.5 tiles off the turret at 24.
  local op,u=scene(3,{},{known=24})
  u.position=point(40*math.sqrt(1-(21.5/24)^2),40*21.5/24)
  at(turn(op,u),0,0,"straight way with the whole margin")
  op.field_notes.stage,op.field_notes.trail.back,op.field_notes.trail.homing.changes='back',1,3
  at(walked(op,u),0,0,"straight way with half the margin")
end
print("PASS a scout that still makes no progress keeps half its margin, and never less")

-- A trip that comes to answer to another nest measures the way there anew. A
-- trip that was on its way home in a 0.20 save starts to measure with its next walk.
do
  local op,u,t=scene(76,{{45,0,3}},{others={{-20,10}}})
  turn(op,u)
  walked(op,u)
  walked(op,u)
  home_nest.valid,op.nest=false,other_nest
  walked(op,u)
  equal(t.homing.changes,0,"changes of the way after the nest changed")
  equal(t.homing.walks,0,"walks without a gain after the nest changed")
  assert(math.abs(t.homing.best-math.sqrt(96^2+10^2))<1e-6,"The best distance is still the one to the old nest")
  op,u,t=scene(76,{{45,0,3}})
  turn(op,u)
  t.homing=nil
  for i=1,3 do assert(walked(op,u).y>0,"A saved trip changed its way after walk "..i) end
  assert(walked(op,u).y<0,"A saved trip does not change its way")
end
-- A last walk that a turret seen on it cuts short counts like one that ended.
do
  local op,u,t=scene(76)
  at(turn(op,u),0,0,"way home without a turret")
  u.position=point(74)
  trail.sight(op.field_notes,{{id=101,position=point(45),reach=3}})
  at(intel.step(s,op,u,15,false,rules).position,around-2,16,"way around the turret seen on the last walk")
  equal(t.homing.walks,1,"walks without a gain after one cut short")
end
print("PASS the way home is measured anew for another nest and in a saved trip")

-- From the third change on the scout goes to the next nearest member that has
-- not failed yet, and starts again with the nearest once all have. A turret at
-- 60,0 stands before all three.
do
  for _,dead in ipairs{false,true} do
    local op,u=scene(76,{{60,0,10}},{others={{20,24},{10,-28}}})
    turn(op,u)
    local order={op.nest.unit_number}
    if dead then s.nests[3].nest.valid=false end
    for _=1,7 do
      for _=1,3 do walked(op,u) end
      order[#order+1]=op.nest.unit_number
    end
    equal(table.concat(order,' '),dead and '41 41 41 40 41 40 41 40' or '41 41 41 42 40 41 42 40',"nests the trip goes to")
  end
  -- A member inside a reach is left out also when all others have failed.
  local op,u=scene(76,{{60,0,10},{30,6,12}},{others={{20,24},{10,-28},{30,0}}})
  turn(op,u)
  local order={op.nest.unit_number}
  for _=1,7 do
    for _=1,3 do walked(op,u) end
    order[#order+1]=op.nest.unit_number
  end
  equal(table.concat(order,' '),'41 41 41 42 40 41 42 40',"nests the trip goes to past a nearer one inside a reach")
  op.field_notes.trail.homing.failed={[40]=true,[41]=true,[42]=true}
  trail.answer(s,op,u,true)
  equal(op.nest.unit_number,41,"nest once all outside a reach have failed")
  -- The first change keeps the nest, the second takes the one nearest by then.
  op,u=scene(76,{{60,0,10}},{others={{20,24}}})
  turn(op,u)
  for _=1,3 do walked(op,u,90,-55) end
  equal(op.nest.unit_number,41,"nest after the first change")
  for _=1,3 do walked(op,u) end
  equal(op.nest.unit_number,40,"nest after the second change")
  -- A member that does not fail stays the choice, also where another is nearer.
  op,u=scene(76,{{60,0,10}},{others={{20,24},{10,-28}}})
  turn(op,u)
  for _=1,9 do walked(op,u) end
  equal(op.nest.unit_number,42,"nest after the third change")
  u.position=point(25,24)
  trail.answer(s,op,u)
  equal(op.nest.unit_number,42,"nest beside a member that failed")
end
print("PASS the way home goes on to the next member, and starts again once all failed")

-- A scout goes home to a member outside the actual reach of every turret it
-- knows, also when its own nest is nearer, and walks through no reach on the way.
-- Only without such a member does it go to one inside a reach.
do
  for _,row in ipairs{{15,18,-25},{25,30,-20}} do
    local op,u=scene(60,{{0,row[1],row[2]}},{others={{0,row[3]}}})
    at(turn(op,u),0,row[3],"way home with a turret "..row[1].." tiles from the own nest")
    equal(op.nest,other_nest,"nest outside the reach")
    for _=1,20 do
      local d=math.sqrt(dist(u.position,other_nest.position))
      local f=math.min(1,4.5/d)
      u.position=point(u.position.x*(1-f),u.position.y+(row[3]-u.position.y)*f)
      assert(dist(u.position,point(0,row[1]))>=row[2]^2,"The way to the safe member leads into a reach")
      equal(intel.step(s,op,u,15,false,rules),nil,"a new way to the safe member")
    end
    -- The trip sees it only on the last walk.
    op,u=scene(60,{},{others={{0,row[3]}}})
    at(turn(op,u),0,0,"way home before the turret is seen")
    trail.sight(op.field_notes,{{id=101,position=point(0,row[1]),reach=row[2]}},home_nest.position)
    at(intel.step(s,op,u,15,false,rules).position,0,row[3],"way home once the turret is seen")
    -- The same choice for a party that keeps only a caution list.
    op,u=scene(60,{},{others={{0,row[3]}}})
    op.field_notes.trail,op.field_notes.caution=nil,{margin=8,turrets={{id=101,position=point(0,row[1]),reach=row[2]}}}
    trail.answer(s,op,u)
    equal(op.nest,other_nest,"nest of a party without a trail")
  end
  local op,u,t=scene(60,{{0,15,18}})
  t.legs={point(5,-1)}
  at(turn(op,u),0,0,"way home to the only nest, inside a reach, past a trail point inside it")
  op,u=scene(60,{{0,15,18}},{others={{12,12}}})
  at(turn(op,u),12,12,"way home to the nearest of two nests inside a reach")
end
print("PASS a scout goes home to a member outside every known reach when there is one")

-- A party without a trail walks straight home: to the nearest member it reaches
-- through no known reach, and without one as a trail does.
do
  for _,row in ipairs{{60,30,41,"behind a reach"},{60,56,40,"from inside a reach"},{60,-60,40,"with a clear way"}} do
    local op,u=scene(row[1],{},{others={{0,30}}})
    op.field_notes.trail,op.field_notes.caution=nil,{margin=8,turrets={{id=101,position=point(row[2]),reach=10}}}
    trail.answer(s,op,u)
    equal(op.nest.unit_number,row[3],"nest of a party without a trail "..row[4])
  end
  -- A trail goes around the turret.
  local op,u=scene(60,{{30,0,10}},{others={{0,30}}})
  trail.answer(s,op,u)
  equal(op.nest.unit_number,40,"nest of a trail behind a reach")
end
-- The choice reads each member's position once, however many turrets it knows.
do
  local turrets={}
  for i=1,20 do turrets[i]={100,i*3,18} end
  local op,u=scene(60,turrets,{others={{20,24},{10,-28}}})
  local reads=0
  for _,e in ipairs(s.nests) do
    local p=e.nest.position
    e.nest.position=nil
    setmetatable(e.nest,{__index=function(_,key)
      if key=='position' then reads=reads+1 return p end
    end})
  end
  trail.answer(s,op,u)
  -- The way home is then measured to the chosen one.
  equal(reads,4,"position reads for three members and 20 turrets")
  reads=0
  trail.answer(s,op,u)
  equal(reads,3,"position reads of the next choice")
end

-- A wave on the march has no nest to return to: it keeps off the whole reach.
do
  local op,_,t=scene(76)
  trail.sight(op.field_notes,{{id=101,position=point(30),reach=18}})
  equal(t.turrets[1].reach,18,"reach a wave keeps its margin from")
end

-- On the last walk the scout still reads the turrets in view every 15 ticks.
do
  local op,u,t=scene(75)
  at(turn(op,u),0,0,"way home before the turret is in view")
  standing={gun(101,28,10)}
  local result
  local goal=point(0)
  for i=1,60 do
    local d=math.sqrt(dist(u.position,goal))
    local f=math.min(1,4.5/d)
    u.position=point(u.position.x+(goal.x-u.position.x)*f,u.position.y+(goal.y-u.position.y)*f)
    assert(dist(u.position,point(28,10))>=18^2,"The scout walks into the reach of a turret it passes on its last walk")
    result=intel.step(s,op,u,15*i,f==1,rules)
    if result and result.outcome then break end
    if result then goal=result.position end
  end
  equal(result and result.outcome,'success',"the trip past a turret on the last walk")
  equal(bases.book(s,home_nest).defenses[1].id,101,"turret the base learned of")
  equal(t.turrets[1].reach,14,"reach the trip keeps its margin from, 30 tiles from its nest")
  -- Between two reads it does not look, however often it is stepped.
  op,u=scene(75)
  turn(op,u)
  local find,scans=surface.find_entities_filtered,0
  surface.find_entities_filtered=function(q)
    scans=scans+1
    return find(q)
  end
  intel.step(s,op,u,15,false,rules)
  local one=scans
  for tick=20,75,5 do intel.step(s,op,u,tick,false,rules) end
  surface.find_entities_filtered=find
  assert(one>0 and scans==5*one,"The scout does not look every 15 ticks on its last walk")
end
print("PASS a scout sees a turret on its last walk and goes around it")

-- Each trail ends once, for one reason, and the funnel counts it by its kind.
do
  local ends={budget='budget',no_gain='no_gain',blocked='blocked',blind='blocked',perimeter='perimeter_done',
    weak_point='perimeter_done',objective='unguarded_target',hit='hit',water='water'}
  local all={'budget','no_gain','blocked','perimeter_done','unguarded_target','hit','water','lure_continue','lost','timeout'}
  local function counted(label,name,kind)
    local status=funnel.status()
    for _,key in ipairs(all) do
      equal(status['trail_end_'..key],key==name and 1 or 0,label..": trail_end_"..key)
      equal((status.by_kind['trail_end_'..key] or {})[kind or 'trail'],key==name and 1 or nil,label..": trail_end_"..key.." by kind")
    end
  end
  for reason,name in pairs(ends) do
    local op,u,t=scene(76,{{45,0,3}})
    trail.return_home(s,op,u,reason)
    equal(t.ended,reason,"reason the report gives")
    for _=1,12 do walked(op,u) end
    counted(reason,name)
    -- A carrier lost on its way home: its trail had ended before.
    u.valid=false
    intel.record_loss(s,op,600)
    counted(reason.." and lost",name)
  end
  local op,u,t=scene(76,{},{kind='escort'})
  trail.return_home(s,op,u,'budget')
  counted('escort','budget','escort')
  op,u,t=scene(76,{})
  u.valid=false
  intel.record_loss(s,op,600)
  equal(t.ended,'lost',"end of a lost trail")
  counted('lost on the way out','lost')
  -- A 0.20 trip out of time is on its way home without an end.
  op,u,t=scene(76,{})
  intel.record_loss(s,op,600)
  equal(t.ended,'timeout',"end of a saved trail out of time")
  counted('out of time','timeout')
  op,u,t=scene(76,{})
  op.field_notes.trail=nil
  u.valid=false
  intel.record_loss(s,op,600)
  counted('a lost party without a trail',nil)
end
print("PASS the funnel counts why each trail ended")
