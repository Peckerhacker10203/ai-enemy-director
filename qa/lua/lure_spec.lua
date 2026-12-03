-- The look extension by difficulty (spec 5.7.5).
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
      local before=spent(op,u,t,60*i)
      local result=step(op,u,60*i,false,difficulty)
      assert(op.field_notes.stage=='out' and near(result.position,point(70)),difficulty..": no look extension "..i)
      equal(op.deadline,before+row[2],difficulty..": deadline after extension "..i)
      equal(t.extended,60*i,"tick of the last extension")
    end
    local before=spent(op,u,t,600)
    step(op,u,600,false,difficulty)
    equal(t.ended,'budget',difficulty..": end without an extension left")
    equal(op.deadline,before,difficulty..": deadline without an extension")
    equal(funnel.status().look_extensions,row[1],difficulty..": extensions counted")
  end
  -- A trip of a 0.20 save that had its extension holds only the tick of it.
  local op,u,t=looking('hard')
  t.extended=30
  spent(op,u,t,60)
  step(op,u,60,false,'hard')
  equal(t.ended,'budget',"end of a saved trip that had its extension")
  op,u,t=looking('nightmare')
  t.extended=30
  for i=1,2 do
    spent(op,u,t,60*i)
    step(op,u,60*i,false,'nightmare')
    equal(t.ended,i==2 and 'budget' or nil,"end of a saved trip at its spent budget "..i)
  end
end
print("PASS a look extension is none on Easy, 900 ticks on Medium, 1,800 on Hard and twice 1,800 on Nightmare")
