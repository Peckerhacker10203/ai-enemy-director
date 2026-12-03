-- Private comparison against the production intelligence module.
local intel=require("field.intelligence")
local observer,reads,units
local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={index=1}
game={forces={enemy=enemy,neutral={}}}
storage={}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
defines={entity_status={working=1},command={attack=1,go_to_location=2}}
local surface={name="nauvis",index=1,count_tiles_filtered=function() return 0 end,is_chunk_generated=function() return true end,get_pollution=function() return 10 end,
  get_tile=function() return {collides_with=function() return false end} end}
surface.find_entities_filtered=function(q)
  if observer then
    assert(q.position and dist(q.position,observer.position)==0,"Scout queried a location it does not occupy")
    assert(q.radius <= observer.prototype.vision_distance,"Scout queried beyond personal sight")
    reads=reads+1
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
local function fixture()
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  require("field.bases").migrate(s)
  local u={type="unit",name="small-biter",surface=surface,force=enemy,unit_number=60,position=point(0),
    valid=true,active=true,prototype={vision_distance=28},health=15}
  local machine={type="assembling-machine",name="assembling-machine-1",surface=surface,force=player,unit_number=82,
    position=point(43),active=true,valid=true,destructible=true,health=300,max_health=300,status=1,prototype={is_building=true}}
  units={machine}
  local spec
  for _,v in ipairs(intel.propose(s,n,0,rules)) do if v.kind=="scout" then spec=v end end
  assert(spec and spec.position.x==48 and spec.position.y==0,"Expected an outbound scout waypoint at x=48")
  local op={id=1,nest=n,spec=spec,origin=n.position,started=0,cost=1,scout=u}
  intel.begin(s,op,0)
  return s,u,op,machine
end
local function step(s,op,u,tick,arrived)
  reads=0;observer=u
  local result=intel.step(s,op,u,tick,arrived,rules)
  observer=nil
  return result,reads
end
-- A delivered card is a wave target of the base (spec 5.2.12).
local function delivered(s,tick)
  local base=require("field.bases").of(s,n)
  local target=base and require("campaign.wave_targets").candidates(s,base.id,tick)[1]
  return target and target.card
end

for _,survives in ipairs{false,true} do
  local s,u,op,machine=fixture()
  assert(not step(s,op,u,60,false) and #op.field_notes.cards==0,"An unseen machine became a report")
  u.position=point(19) -- The path ends here. The distant waypoint remains unreachable.
  local home,queries=step(s,op,u,120,false)
  assert(home and home.position and dist(home.position,n.position)==0,
    "A living scout that sees the machine en route should turn home with the contact")
  assert(queries>0 and op.field_notes.cards[1].id==machine.unit_number and not delivered(s,121),
    "A field observation must stay with its scout")
  if survives then
    op.destination=home.position
    u.position=point(0)
    assert(step(s,op,u,180,true).outcome=="success")
    assert(delivered(s,181).id==machine.unit_number,"A surviving return failed to deliver the sighting")
  else
    u.valid=false
    assert(step(s,op,u,180,false).outcome=="failure" and not delivered(s,181),"Dead scout reported to its nest")
  end
end
local s,u,op,machine=fixture()
u.position=point(10); machine.position=point(52)
for tick=61,119 do
  local result,queries=step(s,op,u,tick,false)
  assert(not result and queries==0,"An ordinary scout scanned between bounded sampling ticks")
end
assert(not step(s,op,u,120,false) and #op.field_notes.cards==0 and not delivered(s,121),"Outside-sight contact leaked")
print("PASS personal sight, bounded outbound sampling, dead carrier and physical return")
