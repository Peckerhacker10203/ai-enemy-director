-- Trail scouting: a stocked scout follows rising pollution from a polluted nest
-- in 32-tile legs, keeps clear of every turret it has seen and walks home along
-- its own leg endpoints. The scout reads pollution only at its own position and
-- at probe points 32 tiles out, inside its vision, and knows turrets only from
-- its own sightings.
local deadlines=require('field.deadlines')
local trail={}

local leg,max_legs,margin,passed=32,12,8,4
local probes={-60,-30,0,30,60}
local turns={0,-30,30,-60,60,-90,90}
local scout_speed=0.30 -- movement speed of fed-scout-biter (data.lua)
local reserve,return_slack,return_margin=600,1.25,300
local turret_guard=64

-- The planned route: twelve legs out and the same trail back.
trail.route=2*max_legs*leg
local budget_ticks=deadlines.at(trail.route,scout_speed,0)
trail.label=string.format("Send a scout along rising pollution, up to %d tiles, about %d s; 1 recon credit",
  max_legs*leg,math.floor(budget_ticks/60))

local function point(p) return {x=p.x,y=p.y} end
local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function gap(a,b) return math.abs((a-b+180)%360-180) end

local function toward(from,heading,length)
  local r=math.rad(heading)
  return {x=from.x+length*math.cos(r),y=from.y+length*math.sin(r)}
end

local function ground(unit,p)
  local surface=unit.surface
  return surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
    and not surface.entity_prototype_collides(unit.name,p,false)
end

-- The probe point one leg out and its pollution, where the scout can stand.
local function probe(unit,heading)
  local p=toward(unit.position,heading,leg)
  if ground(unit,p) then return p,unit.surface.get_pollution(p) end
end

-- The mean outbound heading: the direction of the sum of the legs' headings.
local function course(t) return math.deg(math.atan2(t.mean.y,t.mean.x))%360 end

local function steer(t,heading)
  local r=math.rad(heading)
  t.heading=heading
  t.mean.x,t.mean.y=t.mean.x+math.cos(r),t.mean.y+math.sin(r)
end

-- Squared distance from q to the segment a-b.
local function segment_gap2(a,b,q)
  local dx,dy=b.x-a.x,b.y-a.y
  local length=dx*dx+dy*dy
  local f=length>0 and math.max(0,math.min(1,((q.x-a.x)*dx+(q.y-a.y)*dy)/length)) or 0
  return (a.x+f*dx-q.x)^2+(a.y+f*dy-q.y)^2
end

-- A leg is acceptable while its straight path and endpoint stay at least
-- reach + 8 tiles from every turret seen on this trip.
local function clear(t,from,to)
  for _,turret in ipairs(t.turrets) do
    if segment_gap2(from,to,turret.position)<(turret.reach+margin)^2 then return false end
  end
  return true
end

-- The first leg leaves toward the most polluted of twelve probes around the
-- scout, every 30 degrees from east (ties: the first).
function trail.begin(op)
  local unit=op.scout
  local best
  for i=0,11 do
    local p,reading=probe(unit,i*30)
    if p and (not best or reading>best.reading) then best={heading=i*30,reading=reading,position=p} end
  end
  if not best then return {outcome='failure',reason='No ground around the nest to follow a trail'} end
  local t={heading=best.heading,legs={},turrets={},flat=0,mean={x=0,y=0},goal=best.position}
  steer(t,best.heading)
  op.field_notes.trail=t
  return {position=point(best.position)}
end

-- Every newly seen turret joins the trip's caution list with its reach; the
-- newest sightings are kept within the trip's defense guard.
function trail.sight(notes,defenses)
  local turrets=notes.trail.turrets
  for _,d in ipairs(defenses) do
    for i,old in ipairs(turrets) do
      if old.id==d.id then table.remove(turrets,i) break end
    end
    table.insert(turrets,1,{id=d.id,position=point(d.position),reach=d.reach})
    if #turrets>turret_guard then table.remove(turrets) end
  end
end

-- The next leg from the scout's position. The highest probe within 90 degrees
-- of the mean outbound heading sets the heading when it gains on the reading
-- here (ties: the smaller turn, then the left one); two legs without a gain
-- end the trip. A leg that comes too close to a seen turret turns by 30, 60
-- or 90 degrees; when none is acceptable the trip has met a defended line.
function trail.plan_leg(notes,unit)
  local t=notes.trail
  if #t.legs>=max_legs then return nil,'budget' end
  local mean=course(t)
  local here=unit.surface.get_pollution(unit.position)
  local best
  for _,angle in ipairs(probes) do
    local heading=(t.heading+angle)%360
    if gap(heading,mean)<=90 then
      local p,reading=probe(unit,heading)
      if p and (not best or reading>best.reading or reading==best.reading and math.abs(angle)<math.abs(best.angle)) then
        best={heading=heading,angle=angle,reading=reading}
      end
    end
  end
  local heading=t.heading
  if best and best.reading>=here+math.max(0.5,0.01*here) then
    heading,t.flat=best.heading,0
  else
    t.flat=t.flat+1
    if t.flat>=2 then return nil,'no_gain' end
  end
  for _,turn in ipairs(turns) do
    local h=(heading+turn)%360
    if gap(h,mean)<=90 then
      local p=toward(unit.position,h,leg)
      if ground(unit,p) and clear(t,unit.position,p) then
        steer(t,h)
        return p
      end
    end
  end
  return nil,'blocked'
end

-- The next leg endpoint on the way home, newest first. Endpoints the scout
-- already stands at are passed; after the first one it walks home.
local function homeward(op,unit)
  local notes=op.field_notes
  local t=notes.trail
  repeat t.back=t.back-1 until t.back<1 or dist2(unit.position,t.legs[t.back])>passed^2
  if t.back<1 then
    notes.stage='home'
    return {position=point(op.nest.position)}
  end
  return {position=point(t.legs[t.back])}
end

-- The scout turns back along its own trail and remembers why. Where it turns
-- is the trail's last endpoint.
function trail.return_home(op,unit,reason)
  local notes=op.field_notes
  local t=notes.trail
  local last=t.legs[#t.legs]
  if not last or dist2(unit.position,last)>passed^2 then t.legs[#t.legs+1]=point(unit.position) end
  notes.stage,t.ended,t.back='back',reason,#t.legs+1
  return homeward(op,unit)
end

-- The walk home along the trail would end the mission budget: the deadline
-- less a 600-tick reserve.
local function spent(op,t,unit,tick)
  local path={unit.position}
  for i=#t.legs,1,-1 do path[#path+1]=t.legs[i] end
  path[#path+1]=op.origin
  return tick+deadlines.length(path)/unit.prototype.speed*return_slack+return_margin>=op.deadline-reserve
end

-- One step of a trail scout, after intelligence has filed what it sees. On
-- the way out it re-checks its leg every 60 ticks: a turret that makes the leg
-- unacceptable, or a spent budget, ends the leg where the scout stands. The
-- first damage turns it home at once.
function trail.step(s,op,unit,tick,arrived,rules)
  local notes=op.field_notes
  local t=notes.trail
  if notes.stage=='back' then
    if arrived then return homeward(op,unit) end
    return
  end
  if notes.hit then return trail.return_home(op,unit,'hit') end
  if not arrived and (tick%60~=0 or not spent(op,t,unit,tick) and clear(t,unit.position,t.goal)) then return end
  t.legs[#t.legs+1]=point(unit.position)
  if spent(op,t,unit,tick) then return trail.return_home(op,unit,'budget') end
  local p,reason=trail.plan_leg(notes,unit)
  if not p then return trail.return_home(op,unit,reason) end
  t.goal=p
  return {position=point(p)}
end

return trail
