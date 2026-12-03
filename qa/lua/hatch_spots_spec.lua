-- One hatch-spot cursor per nest (spec 5.8): every clutch of a nest, scouts and
-- composition alike, takes its hatch spots from the nest's own cursor in
-- storage.fed_brood.spots. The spots come from the spawner's spawning_radius and
-- spawning_spacing, a spot is reused only after a full cycle, and each
-- placement is checked with find_non_colliding_position. Cursors of dead nests
-- go, and a save from before the field plays on.
local function equal(v,w,label) assert(v==w,(label or "")..": expected "..tostring(w)..", got "..tostring(v)) end
local function size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end

local fair={["tank-3"]=true}
package.loaded["campaign.brood_technology"]={allowed=function() return fair end,kept=function() return fair end}
local brood=require("campaign.brood")
local budget=require("campaign.wave_budget")

local enemy={index=2,get_evolution_factor=function() return 0.5 end,
  get_friend=function() return false end,get_cease_fire=function() return false end}
local player_force={index=1,recipes={}}
game={tick=0,forces={enemy=enemy,player=player_force},players={{force=player_force}},print=function() end}
settings={global={["fed-experience"]={value=true}}}
defines={command={stop=6},distraction={by_enemy=3}}
prototypes=dofile("qa/lua/roles_fixture.lua").install{entity={}}

-- The ground: every search is logged; a search finds the point it was given
-- moved by two thousandths of a tile (inside the rim tolerance), so a placement can be told from its spot.
local searches,blocked,births={},false,{}
local surface={name="nauvis",
  find_non_colliding_position=function(name,center,radius,precision)
    searches[#searches+1]={name=name,x=center.x,y=center.y,radius=radius,precision=precision}
    if not blocked then return {x=center.x+0.002,y=center.y+0.002} end
  end,
  get_tile=function() return {collides_with=function() return false end} end,
  create_entity=function(args)
    local u={valid=true,unit_number=1000+#births,name=args.name,position=args.position,force=args.force}
    u.destroy=function() u.valid=false end
    u.commandable={set_command=function(c) u.commandable.command=c end}
    births[#births+1]=u
    return u
  end}

-- A 2.1.25 spawner (radius 2, spacing 1) or a 2.0.77 one (10 and 3).
local next_number=80
local function nest(x,spawning_radius,spacing,edge)
  next_number=next_number+1
  return {valid=true,name="biter-spawner",active=true,surface=surface,force=enemy,position={x=x,y=0},
    unit_number=next_number,prototype={spawning_radius=spawning_radius,spawning_spacing=spacing,radius=edge,
      spawn_cooldown={min=360,max=150},
      result_units={{unit="big-biter",spawn_points={{evolution_factor=0.5,weight=1}}}}}}
end

local rules
local function reset()
  storage={fed_director={credits=500,income_tick=0,booked={},recon_credits=20,recon_booked={}}}
  rules=budget.rules{experience=true,difficulty="nightmare",economy={start_credits=500,credit_cap=500}}
  rules.model_missions=true
  rules.scout_minimum=2
  searches,blocked,births={},false,{}
end
local function distance(p,c) return math.sqrt((p.x-c.x)^2+(p.y-c.y)^2) end
local function key(p) return string.format("%.6f,%.6f",p.x,p.y) end
local function from(list,first) -- the searches from the index on, as a list of spots
  local spots={}
  for i=first,#list do spots[#spots+1]=list[i] end
  return spots
end

-- A scout clutch and an assault clutch of one nest take their spots from one
-- cursor: the nest's spots run on across both clutches, never repeating, and the
-- nest has exactly one cursor entry.
do
  reset()
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a),"the scout clutch starts")
  brood.update(600,rules,a)
  equal(#births,2,"two scouts hatched")
  local after_scouts=#searches
  equal(after_scouts,2,"each scout searched once")
  local n,due=brood.start_assault(a,3,600,rules,a.unit_number,nil,100000)
  equal(n,3,"the assault clutch starts")
  brood.update(due,rules,a)
  equal(#births,5,"three more hatched")
  equal(#searches,5,"each hatchling searched once")
  local seen={}
  for _,q in ipairs(searches) do
    assert(not seen[key(q)],"a spot repeated within the first cycle")
    seen[key(q)]=true
  end
  equal(size(storage.fed_brood.spots),1,"one cursor for the nest")
  assert(storage.fed_brood.spots[a.unit_number],"the cursor is kept by the nest's unit number")
end
print("PASS scout and assault clutches of one nest share one cursor")

-- Another nest has its own cursor: its first hatchling takes the first spot of
-- its own area, whatever the first nest has used.
do
  reset()
  local a,b=nest(0,2,1,3.11),nest(100,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  equal(#searches,2,"two spots of the first nest")
  local used=#searches
  assert(brood.start_assault(b,1,600,rules,b.unit_number,nil,100000)==1)
  brood.update(900,rules,a)
  equal(#searches,used+1,"one spot of the second nest")
  local first,mine=searches[1],searches[#searches]
  equal(mine.x-100,first.x,"the second nest starts at the area's first spot (x)")
  equal(mine.y,first.y,"the second nest starts at the area's first spot (y)")
  equal(size(storage.fed_brood.spots),2,"a cursor per nest")
end
print("PASS another nest has its own cursor")

-- The spots come from the spawner's spawning_radius and spawning_spacing: they
-- lie between the area's inner ring and its rim, at least one spacing apart,
-- and the search is given the radius and the spacing.
for _,case in ipairs{{label="2.1.25 spawner",radius=2,spacing=1,edge=3.11},
    {label="2.0.77 spawner",radius=10,spacing=3,edge=3.11}} do
  reset()
  local a=nest(50,case.radius,case.spacing,case.edge)
  blocked=true
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  assert(#searches>=2,case.label..": the blocked hatchery searched")
  for _,q in ipairs(searches) do
    local d=distance(q,a.position)
    assert(d<=case.edge+case.radius+1e-9 and d>=case.edge+case.radius-math.ceil(case.radius/case.spacing-1e-9)*case.spacing
      +case.spacing-1e-9,case.label..": a spot lies in the spawning area, got "..d)
    equal(q.radius,case.radius,case.label..": the search radius")
    equal(q.precision,case.spacing,case.label..": the search precision")
  end
  local nearest=math.huge
  for i=1,#searches do
    for j=i+1,#searches do nearest=math.min(nearest,distance(searches[i],searches[j])) end
  end
  assert(nearest>=case.spacing-1e-9,case.label..": spots a spacing apart, nearest "..nearest)
end
print("PASS the spots come from the spawner's radius and spacing")

-- A spot is reused only after a full cycle. A blocked hatchery searches every
-- spot of its area, each once; its next try starts the cycle again, from the
-- cursor where the cycle ended. The cycle is the area's spot count (R88).
for _,case in ipairs{{radius=2,spacing=1},{radius=10,spacing=3}} do
  reset()
  local a=nest(0,case.radius,case.spacing,3.11)
  blocked=true
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  local cycle=#searches
  assert(cycle>=6,"a cycle holds several spots, got "..cycle)
  local seen={}
  for _,q in ipairs(searches) do
    assert(not seen[key(q)],"a spot repeated inside the cycle")
    seen[key(q)]=true
  end
  brood.update(660,rules,a)
  equal(#searches,2*cycle,"the second try searched a whole cycle again")
  local again=from(searches,cycle+1)
  equal(key(again[1]),key(searches[1]),"the second cycle starts where the first did")
  for i=1,cycle do equal(key(again[i]),key(searches[i]),"the cycle repeats in order") end
end
print("PASS a spot is reused only after a full cycle")

-- Hatching places each unit where find_non_colliding_position puts it, not on
-- the spot itself; a spot with no free ground gets no unit.
do
  reset()
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  brood.update(600,rules,a)
  equal(#births,2,"hatched")
  for i,u in ipairs(births) do
    equal(u.position.x,searches[i].x+0.002,"unit "..i.." stands where the search found ground")
    equal(u.position.y,searches[i].y+0.002,"unit "..i.." row")
  end
  reset()
  blocked=true
  local b=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,b))
  brood.update(600,rules,b)
  equal(#births,0,"no unit without free ground")
end
print("PASS each placement is the engine's non-colliding position")

-- The store is bounded: cursors of nests that no longer stand are dropped,
-- cursors of living nests stay and keep their place.
do
  reset()
  local list={}
  for i=1,5 do
    list[i]=nest(i*100,2,1,3.11)
    assert(brood.start_assault(list[i],1,0,rules,list[i].unit_number,nil,100000)==1)
  end
  brood.update(300,rules,list[1])
  equal(size(storage.fed_brood.spots),5,"five nests hatched")
  list[2].valid=false;list[4].valid=false
  brood.update(360,rules,list[1])
  equal(size(storage.fed_brood.spots),3,"the dead nests' cursors went")
  for _,i in ipairs{1,3,5} do assert(storage.fed_brood.spots[list[i].unit_number],"a living nest keeps its cursor") end
  local kept=#searches
  assert(brood.start_assault(list[3],1,360,rules,list[3].unit_number,nil,100000)==1)
  brood.update(700,rules,list[1])
  equal(#searches,kept+1,"the living nest hatched on")
  local second,first=searches[#searches],searches[3]
  assert(key({x=second.x-300,y=second.y})~=key({x=first.x-300,y=first.y}),"the living nest's cursor moved on")
end
print("PASS cursors of dead nests are dropped")

-- A 0.20 save counts spots in one number, and an older save has none: both
-- play on with per-nest cursors.
for _,old in ipairs{{label="a 0.20 counter",spots=9},{label="no field",spots=false}} do
  reset()
  storage.fed_brood={research=4,research_tick=0,unlocked={},scout_jobs={},assault_jobs={},stock={},stock_size=0,
    local_count={},born=9,spots=old.spots or nil,spent=0,research_spent=0,failed=0,lost=0}
  brood.migrate()
  equal(type(storage.fed_brood.spots),"table",old.label..": migrated to cursors")
  equal(size(storage.fed_brood.spots),0,old.label..": no cursor yet")
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a),old.label..": the scout clutch starts")
  brood.update(600,rules,a)
  equal(#births,2,old.label..": hatched")
  assert(storage.fed_brood.spots[a.unit_number],old.label..": the nest has a cursor")
  -- Without a migration the update reads the old shapes just the same.
  reset()
  storage.fed_brood={research=4,research_tick=0,unlocked={},scout_jobs={},assault_jobs={},stock={},stock_size=0,
    local_count={},born=9,spots=old.spots or nil,spent=0,research_spent=0,failed=0,lost=0}
  local b=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,b))
  brood.update(600,rules,b)
  equal(#births,2,old.label..": hatched without a migration")
end
print("PASS a save without cursors plays on")

-- The status counts the scouts the minimum is compared with: living scouts of
-- a living nest and queued scout eggs; other units do not count.
do
  reset()
  equal(brood.status(nil,nil,0,true).scouts,0,"no brood, no scouts")
  local a=nest(0,2,1,3.11)
  assert(brood.ensure_scouts(0,rules,a))
  equal(brood.status(nil,nil,0,true).scouts,2,"queued scout eggs count")
  brood.update(600,rules,a)
  equal(brood.status(nil,nil,600,true).scouts,2,"living scouts count")
  equal(brood.status(nil,nil,600).scouts,2,"the full status says the same")
  local b=nest(100,2,1,3.11)
  assert(brood.start_assault(b,2,600,rules,b.unit_number,nil,100000)==2)
  brood.update(1200,rules,a)
  assert(#births>=4,"the assault units hatched")
  equal(brood.status(nil,nil,1000,true).scouts,2,"assault units are no scouts")
  a.valid=false
  equal(brood.status(nil,nil,1000,true).scouts,0,"scouts of a dead nest do not count")
end
print("PASS the status counts the scout stock")
