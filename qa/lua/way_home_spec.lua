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
  entity_prototype_collides=function() return false end,find_entities_filtered=function() return {} end}
local function nest(id,x,y)
  return {name="biter-spawner",type="unit-spawner",unit_number=id,surface=surface,valid=true,active=true,
    force=enemy,position=point(x,y),prototype={vision_distance=36}}
end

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
  storage={}
  home_nest,other_nest=nest(40,0,0),options.other and nest(41,options.other[1],options.other[2])
  s={nests={{id=40,nest=home_nest}},index={[40]=1}}
  if other_nest then s.nests[2],s.index[41]={id=41,nest=other_nest},2 end
  bases.migrate(s)
  if other_nest then equal(bases.of(s,other_nest).id,bases.of(s,home_nest).id,"base of the second nest") end
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(3),
    valid=true,active=true,prototype={vision_distance=40,speed=.3},health=15}
  local v={source="intel",kind=options.kind or 'trail',nest=home_nest,position=point(0),id="trail:40:test",pursuit="trail:40",limit=1,heading=0}
  local op={id=1,nest=home_nest,spec=v,origin=home_nest.position,base=bases.of(s,home_nest).id,started=0,cost=1,scout=u,
    deadline=deadlines.at(trail.route,deadlines.group_pace(.3),0)}
  op.group={valid=true,members={u}}
  u.commandable={parent_group=op.group}
  if options.known then
    local e={type='ammo-turret',name='gun-turret',surface=surface,force=game.forces.player,unit_number=7,position=point(options.known),
      valid=true,active=true,destructible=true,health=300,max_health=300,prototype={is_building=true,attack_parameters={range=18}}}
    bases.book(s,home_nest).defenses={{id=7,name='gun-turret',position=point(options.known),reach=18,seen=0}}
    surface.find_entities_filtered=function(q) return q.type and {e} or {} end
  end
  intel.begin(s,op,0)
  surface.find_entities_filtered=function() return {} end
  u.position=point(x)
  local seen={}
  for i,row in ipairs(turrets or {}) do seen[i]={id=100+i,position=point(row[1],row[2]),reach=row[3]} end
  trail.sight(op.field_notes,seen)
  return op,u,op.field_notes.trail
end
local rules={difficulty='medium',alternate_route=true,experience=false}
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
    at(trail.return_home(op,u,'hit').position,0,0,"way to a nest "..row[1].." tiles from a turret, margin "..row[3])
    equal(op.field_notes.stage,'home',"stage on the last walk")
    u.position=point(20)
    equal(intel.step(s,op,u,15,false,rules),nil,"a new way on a clear last walk")
  end
  -- Only the last walk gives up margin: the trail point at -30,-1 lies behind a
  -- walk 37.5 tiles from the turret.
  local op,u,t=scene(60,{{0,36.5,30}})
  u.position=point(60,-1)
  t.legs={point(-30,-1)}
  at(trail.return_home(op,u,'hit').position,0,0,"way past a trail point behind the margin")
  -- On the last walk too a scout that strayed inside the margin may walk away.
  op,u=scene(60,{{45,20,3}})
  op.field_notes.stage='home'
  u.position=point(40,12)
  equal(intel.step(s,op,u,15,false,rules),nil,"a new way on a last walk away from a turret")
  op,u=scene(60,{{0,36,40}})
  assert(not near(trail.return_home(op,u,'hit').position,point(0)),"The scout walks into a turret's reach to its nest")
  equal(op.field_notes.stage,'back',"stage with the nest inside a turret's reach")
end
print("PASS a scout reaches a nest inside the margin of a turret it saw")

-- A turret at 45,0 blocks the straight way from 76,0 to the nest. The ways
-- around it lie to both sides: 48.3,16 and 48.3,-16.
local around=76-32*math.sqrt(3)/2
do
  local op,u,t=scene(76,{{45,0,3}},{other={20,24}})
  at(trail.return_home(op,u,'hit').position,around,16,"first way around")
  equal(t.homing.best,76,"best distance at the start of the way home")
  for i=1,2 do at(walked(op,u),around,16,"way around after walk "..i.." without a gain") end
  at(walked(op,u),around,-16,"way around after three walks without a gain")
  equal(op.nest,home_nest,"nest after the first change")
  for i=4,5 do at(walked(op,u),around,-16,"way around after walk "..i.." without a gain") end
  -- The nearest living member of the base is 41, whose straight way is clear.
  at(walked(op,u),20,24,"way after the other side failed too")
  equal(op.nest,other_nest,"nest the trip answers to then")
  equal(op.field_notes.stage,'home',"stage on the straight way to the nearest member")
end
print("PASS three walks without a gain turn the way home to the other side once, then to the nearest member")

-- A walk that ends 4 tiles nearer than the scout has been starts the count
-- anew; one that ends less than that nearer does not.
do
  for _,row in ipairs{{72,1},{72.5,-1}} do
    local op,u=scene(76,{{45,0,3}})
    trail.return_home(op,u,'hit')
    walked(op,u)
    walked(op,u)
    u.position=point(row[1])
    local p=walked(op,u)
    assert((p.y>0 and 1 or -1)==row[2],"Third walk ended at "..row[1]..": the way around is "..p.x..","..p.y)
  end
  -- What counts is the best distance, not the last one: a scout that goes back
  -- and forth makes no progress.
  local op,u,t=scene(76,{{45,0,3}})
  trail.return_home(op,u,'hit')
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
  trail.return_home(op,u,'hit')
  for i=1,12 do
    t.back=3
    at(walked(op,u),80,30,"way along the trail after walk "..i)
  end
  op,u,t=scene(76,{{76,30,3},{45,0,3}})
  t.legs={point(76,60)}
  trail.return_home(op,u,'hit')
  for i=1,5 do at(walked(op,u),i<3 and 92 or 60,32*math.sqrt(3)/2,"way around to the trail after walk "..i) end
  at(walked(op,u),around,-16,"way around once both sides failed")
end
print("PASS a scout without progress still goes along its trail, then around toward the nest")

-- When that failed too, the scout keeps half its margin: 14 tiles from a turret
-- with a reach of 10. The straight way runs between two of them.
do
  for _,row in ipairs{{14.01,true},{13.99,false}} do
    local op,u=scene(76,{{38,row[1],10},{38,-row[1],10}})
    trail.return_home(op,u,'hit')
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
    trail.return_home(op,u,'hit')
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
    trail.return_home(op,u,'hit')
    for i=1,8 do assert(not near(walked(op,u),point(0)),"The scout walks past the turret at "..row[1].." after walk "..i) end
    equal(near(walked(op,u),point(0)),row[4],"straight way past the turret at "..row[1].." after nine walks")
  end
  -- It never keeps more than before: 21.5 tiles off the turret at 24.
  local op,u=scene(3,{},{known=24})
  u.position=point(40*math.sqrt(1-(21.5/24)^2),40*21.5/24)
  at(trail.return_home(op,u,'hit').position,0,0,"straight way with the whole margin")
  op.field_notes.stage,op.field_notes.trail.back,op.field_notes.trail.homing.changes='back',1,3
  at(walked(op,u),0,0,"straight way with half the margin")
end
print("PASS a scout that still makes no progress keeps half its margin, and never less")

-- A trip that comes to answer to another nest measures the way there anew. A
-- trip that was on its way home in a 0.20 save starts to measure with its next walk.
do
  local op,u,t=scene(76,{{45,0,3}},{other={-20,10}})
  trail.return_home(op,u,'hit')
  walked(op,u)
  walked(op,u)
  op.nest=other_nest
  walked(op,u)
  equal(t.homing.changes,0,"changes of the way after the nest changed")
  equal(t.homing.walks,0,"walks without a gain after the nest changed")
  assert(math.abs(t.homing.best-math.sqrt(96^2+10^2))<1e-6,"The best distance is still the one to the old nest")
  op,u,t=scene(76,{{45,0,3}})
  trail.return_home(op,u,'hit')
  t.homing=nil
  for i=1,3 do assert(walked(op,u).y>0,"A saved trip changed its way after walk "..i) end
  assert(walked(op,u).y<0,"A saved trip does not change its way")
end
-- A last walk that a turret seen on it cuts short counts like one that ended.
do
  local op,u,t=scene(76)
  at(trail.return_home(op,u,'hit').position,0,0,"way home without a turret")
  u.position=point(74)
  trail.sight(op.field_notes,{{id=101,position=point(45),reach=3}})
  at(intel.step(s,op,u,15,false,rules).position,around-2,16,"way around the turret seen on the last walk")
  equal(t.homing.walks,1,"walks without a gain after one cut short")
end
print("PASS the way home is measured anew for another nest and in a saved trip")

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
    trail.return_home(op,u,reason)
    equal(t.ended,reason,"reason the report gives")
    for _=1,12 do walked(op,u) end
    counted(reason,name)
    -- A carrier lost on its way home: its trail had ended before.
    u.valid=false
    intel.record_loss(s,op,600)
    counted(reason.." and lost",name)
  end
  local op,u,t=scene(76,{},{kind='escort'})
  trail.return_home(op,u,'budget')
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
