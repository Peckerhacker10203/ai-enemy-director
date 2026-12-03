-- Vanilla artillery does not auto-target walking units (spec 5.1). Scouting
-- caution, exposure and weak-point tests ignore its 224-tile reach. It stays a
-- dated defense sighting with its type and name.
local intel=require("field.intelligence")
local trail=require("field.trail")
local contacts=require("field.contact_map")
local weapons=require("compat.weapons")
local observer,units
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
game={forces={enemy=enemy,player=player,neutral={}}}
prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['small-biter']={collision_mask={layers={player=true}}},
  ['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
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
local function building(kind,name,x,y,prototype,status)
  next_id=next_id+1
  local e={type=kind,name=name,surface=surface,force=player,unit_number=next_id,position=point(x,y),valid=true,
    active=true,destructible=true,health=300,max_health=300,status=status,prototype=prototype}
  units[#units+1]=e
  return e
end
-- Vanilla values: the artillery turret fires its artillery-wagon-cannon
-- (range 7 x 32, min_range 32); the gun turret reaches 18 tiles.
local function artillery(x,y)
  return building("artillery-turret","artillery-turret",x,y,{is_building=true,guns={["artillery-wagon-cannon"]=
    {attack_parameters={type="projectile",range=224,min_range=32,ammo_categories={"artillery-shell"}}}}})
end
local function gun(x,y)
  return building("ammo-turret","gun-turret",x,y,{is_building=true,
    attack_parameters={type="projectile",range=18,ammo_categories={"bullet"}}})
end
local function fixture()
  storage={}
  units={}
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  require("field.bases").migrate(s)
  local u={type="unit",name="fed-scout-biter-1",surface=surface,force=enemy,unit_number=60,position=point(0),
    valid=true,active=true,prototype={vision_distance=40},health=15}
  local spec
  for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=="scout" then spec=v end end
  assert(spec and spec.position.x==48 and spec.position.y==0,"Expected an outbound scout waypoint at x=48")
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

-- The reach a walking unit meets: none from artillery, range x quality from a gun.
do
  units={}
  local big,near=artillery(0,0),gun(0,0)
  assert(weapons.walker_reach(weapons.of(big),1)==0 and weapons.walker_reach(weapons.of(big),1.3)==0,
    "Vanilla artillery has no reach against walking units")
  assert(weapons.walker_reach(weapons.of(near),1)==18 and math.abs(weapons.walker_reach(weapons.of(near),1.3)-23.4)<1e-9,
    "A gun's reach is its range times the quality multiplier")
  assert(not weapons.covers(big,point(100)),"Vanilla artillery covered a point 100 tiles out")
  assert(weapons.covers(near,point(10)),"A gun turret lost its cover")
end
print("PASS artillery has no reach against walking units; a gun keeps range x quality")

-- A scout scan with an artillery turret 60 tiles out and a gun beside it.
do
  local s,u,op=fixture()
  local big,near=artillery(60,0),gun(60,10)
  u.position=point(48)
  step(s,op,u,60,true)
  local rows={}
  for _,row in ipairs(op.field_notes.defenses) do rows[row.id]=row end
  local a,g=rows[big.unit_number],rows[near.unit_number]
  assert(a and a.type=="artillery-turret" and a.name=="artillery-turret" and a.seen==60 and a.position,
    "The artillery turret should stay a dated defense sighting")
  assert(a.reach==0,"Expected artillery reach 0 for walking units, got "..tostring(a.reach))
  assert(g and g.type=="ammo-turret" and g.name=="gun-turret" and g.reach==18,"The gun turret lost its reach")
  local seen=op.field_notes.defenses
  -- The path passes 100 tiles from the artillery, inside its 224-tile range.
  assert(trail.exposure(seen,{point(0,-100),point(200,-100)})==0,"A walk through artillery range counted as exposed")
  assert(trail.exposure(seen,{point(0,10),point(200,10)})==1,"A walk through the gun's reach is exposed")
  assert(not trail.covered(seen,point(60,-20)),"A weak point 20 tiles from the artillery counted as covered")
  assert(trail.covered(seen,point(60,30)),"A weak point 20 tiles from the gun is covered")
  -- The scout's own leg checks never counted the artillery.
  assert(not contacts.covered(u,point(48,-30),{big}),"A leg point in artillery range counted as covered")
  assert(contacts.safe_leg(u,point(48,-30),{big},false),"A leg through artillery range counted as unsafe")
end
print("PASS artillery is a defense sighting with reach 0; exposure and weak points ignore it; a gun still counts")

-- Mid-route, an unguarded working machine in artillery range is news: the
-- scout turns home with it instead of standing off 232 tiles away.
do
  local s,u,op=fixture()
  artillery(60,0)
  local machine=building("assembling-machine","assembling-machine",30,-30,{is_building=true},defines.entity_status.working)
  u.position=point(40)
  local turn=step(s,op,u,60,false)
  local card=op.field_notes.cards[1]
  assert(card and card.id==machine.unit_number and card.guns==0,"Artillery counted as a gun covering the machine")
  assert(turn and turn.position and dist(turn.position,n.position)==0 and op.field_notes.stage=="home",
    "An unguarded machine in artillery range should turn the scout home")
end
print("PASS an unguarded objective in artillery range turns the scout home")

-- A sighting names the turret's quality: its health depends on it, as its
-- reach does.
do
  local s,u,op=fixture()
  local rare,plain=gun(60,10),gun(60,-10)
  rare.quality={name="rare",range_multiplier=1.2}
  u.position=point(48)
  step(s,op,u,60,true)
  local rows={}
  for _,row in ipairs(op.field_notes.defenses) do rows[row.id]=row end
  assert(rows[rare.unit_number].quality=="rare" and math.abs(rows[rare.unit_number].reach-21.6)<1e-9,
    "A rare gun's sighting lost its quality")
  assert(rows[plain.unit_number].quality==nil and rows[plain.unit_number].reach==18)
  u.position=point(0)
  assert(step(s,op,u,120,true).outcome=="success")
  for _,row in ipairs(require("field.bases").book(s,n).defenses) do
    assert(row.quality==rows[row.id].quality,"The base book lost a turret's quality")
  end
end
print("PASS a defense sighting keeps the turret's quality")
