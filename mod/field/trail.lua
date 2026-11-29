-- Trail scouting: a stocked scout follows rising pollution from a polluted nest
-- in 32-tile legs, keeps clear of every turret it has seen and walks home along
-- its own leg endpoints. The scout reads pollution only at its own position and
-- at probe points 32 tiles out, inside its vision, and knows turrets only from
-- its own sightings. A defended line it cannot pass is probed for weak points.
local deadlines=require('field.deadlines')
local units=require('campaign.brood_units')
local trail={}

local leg,max_legs,margin,passed=32,12,8,4
local probes={-60,-30,0,30,60}
local turns={0,-30,30,-60,60,-90,90}
local scout_speed=0.30 -- movement speed of fed-scout-biter (data.lua)
local reserve,return_slack,return_margin=600,1.25,300
local turret_guard=64
local step,steps_per_side,span_min,weak_guard=16,8,24,8
-- Rounding room for a walk that runs exactly at reach + 8 tiles.
local slack=1e-6

-- The planned route: twelve legs out and the same trail back.
trail.route=2*max_legs*leg
local budget_ticks=deadlines.at(trail.route,scout_speed,0)
trail.label=string.format("Send a scout along rising pollution, up to %d tiles, about %d s; 1 recon credit",
  max_legs*leg,math.floor(budget_ticks/60))

local function point(p) return {x=p.x,y=p.y} end
local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function dot(a,b) return a.x*b.x+a.y*b.y end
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

-- A point the scout sees from where it stands and can stand on.
local function standing(unit,p)
  return dist2(unit.position,p)<=units.sight(unit)^2 and ground(unit,p)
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

-- A walk is acceptable while its straight path and endpoint stay at least
-- reach + 8 tiles from every turret seen on this trip. On the perimeter a
-- walk that starts closer may only lead away: it never comes closer than
-- where it starts.
local function clear(t,from,to,retreat)
  for _,turret in ipairs(t.turrets) do
    local limit=(turret.reach+margin)^2
    if retreat then limit=math.min(limit,dist2(from,turret.position)) end
    if segment_gap2(from,to,turret.position)<limit-slack then return false end
  end
  return true
end

-- A seen turret covers a point within its reach plus the given margin.
local function covers(turrets,p,extra)
  for _,turret in ipairs(turrets) do
    if dist2(turret.position,p)<(turret.reach+extra)^2-slack then return true end
  end
  return false
end

-- A weak point is covered once a seen turret's reach comes within 8 tiles.
function trail.covered(defenses,p) return covers(defenses,p,margin) end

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
  local t={heading=best.heading,legs={},turrets={},flat=0,out=1,walk={kind='leg',flat=0},mean={x=0,y=0},goal=best.position}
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
-- Only a planned leg counts as a leg and as one without a gain.
function trail.plan_leg(notes,unit)
  local t=notes.trail
  if t.out>=max_legs then return nil,'budget' end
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
  local heading,flat=t.heading,0
  if best and best.reading>=here+math.max(0.5,0.01*here) then
    heading=best.heading
  else
    flat=t.flat+1
    if flat>=2 then return nil,'no_gain' end
  end
  for _,turn in ipairs(turns) do
    local h=(heading+turn)%360
    if gap(h,mean)<=90 then
      local p=toward(unit.position,h,leg)
      if ground(unit,p) and clear(t,unit.position,p) then
        steer(t,h)
        t.walk={kind='leg',flat=t.flat}
        t.flat,t.out=flat,t.out+1
        return p
      end
    end
  end
  return nil,'blocked'
end

-- Perimeter probing works in a frame laid on the defended line: 'along' runs
-- clockwise around the defended side, 'across' points from the line out to
-- the scout.
local function frame(probe,p)
  local d={x=p.x-probe.origin.x,y=p.y-probe.origin.y}
  return dot(d,probe.axis),dot(d,probe.normal)
end

local function place(probe,along,across)
  return {x=probe.origin.x+along*probe.axis.x+across*probe.normal.x,
    y=probe.origin.y+along*probe.axis.y+across*probe.normal.y}
end

-- The perimeter point at one position along the line: reach + 8 tiles out
-- from the line, farther out where a seen turret requires it.
local function station(t,probe,along)
  local across=probe.base
  for _,turret in ipairs(t.turrets) do
    local u,w=frame(probe,turret.position)
    local r=turret.reach+margin
    if math.abs(along-u)<r then across=math.max(across,w+math.sqrt(r*r-(along-u)^2)) end
  end
  return place(probe,along,across)
end

-- The line is met at the seen turret the scout is least clear of (ties: the
-- lower unit number) and runs toward that turret's nearest seen neighbor.
-- The scout first follows the side whose next perimeter point reads the
-- higher pollution (tie: clockwise).
local function enter(t,unit)
  local here=unit.position
  local first,room
  for _,turret in ipairs(t.turrets) do
    local r=math.sqrt(dist2(here,turret.position))-turret.reach
    if not first or r<room or r==room and turret.id<first.id then first,room=turret,r end
  end
  if not first then return end
  local second,apart
  for _,turret in ipairs(t.turrets) do
    local d=dist2(first.position,turret.position)
    if d>0 and (not second or d<apart or d==apart and turret.id<second.id) then second,apart=turret,d end
  end
  local out={x=here.x-first.position.x,y=here.y-first.position.y}
  local normal
  if second then
    local length=math.sqrt(apart)
    normal={x=(first.position.y-second.position.y)/length,y=(second.position.x-first.position.x)/length}
    if dot(normal,out)<0 then normal={x=-normal.x,y=-normal.y} end
  else
    local length=math.sqrt(dot(out,out))
    if length==0 then return end
    normal={x=out.x/length,y=out.y/length}
  end
  local probe={origin=point(first.position),normal=normal,axis={x=-normal.y,y=normal.x},base=first.reach+margin,
    views={},index=0,side=1,mark=#t.legs}
  probe.entry=frame(probe,here)
  local function reading(side)
    local p=station(t,probe,probe.entry+side*step)
    if standing(unit,p) then return unit.surface.get_pollution(p) end
    return -math.huge
  end
  if reading(-1)>reading(1) then probe.side=-1 end
  return probe
end

-- The stretch of the line the scout sees from here joins what it has seen.
local function view(probe,here,sight)
  local u,w=frame(probe,here)
  if w*w>=sight*sight then return end
  local h=math.sqrt(sight*sight-w*w)
  local lo,hi=u-h,u+h
  local views={}
  for _,v in ipairs(probe.views) do
    if v.hi<lo or v.lo>hi then views[#views+1]=v else lo,hi=math.min(lo,v.lo),math.max(hi,v.hi) end
  end
  views[#views+1]={lo=lo,hi=hi}
  table.sort(views,function(a,b) return a.lo<b.lo end)
  probe.views=views
end

-- Seen stretches of the line at least 24 tiles long where no seen turret's
-- reach comes within 8 tiles.
local function gaps(t,probe)
  local cover={}
  for _,turret in ipairs(t.turrets) do
    local u,w=frame(probe,turret.position)
    local r=turret.reach+margin
    if w*w<r*r then
      local h=math.sqrt(r*r-w*w)
      cover[#cover+1]={lo=u-h,hi=u+h}
    end
  end
  table.sort(cover,function(a,b) return a.lo<b.lo or a.lo==b.lo and a.hi<b.hi end)
  local result={}
  for _,v in ipairs(probe.views) do
    local from=v.lo
    for _,c in ipairs(cover) do
      if c.lo>=v.hi then break end
      if c.hi>from then
        if c.lo-from>=span_min then result[#result+1]={lo=from,hi=c.lo} end
        from=math.max(from,c.hi)
      end
    end
    if v.hi-from>=span_min then result[#result+1]={lo=from,hi=v.hi} end
  end
  return result
end

local function weak_point(p,span,seen)
  return {id=string.format('%d,%d',math.floor(p.x+.5),math.floor(p.y+.5)),position=point(p),span=span,seen=seen}
end

-- Stretches less than 24 tiles apart are one weak point; an uncovered
-- objective is one weak point per position.
local function same(a,b)
  if a.span>0 and b.span>0 then return dist2(a.position,b.position)<span_min^2 end
  return a.id==b.id
end

-- The newest observation of a weak point replaces older ones and leads the
-- list; the oldest beyond the limit is dropped.
function trail.file_weak_point(list,row,limit)
  for i=#list,1,-1 do
    if same(list[i],row) then
      if list[i].seen>row.seen then return false end
      table.remove(list,i)
    end
  end
  table.insert(list,1,row)
  if #list>limit then table.remove(list) end
  return true
end

-- The stretch weak point a sighting refers to, as the list holds it now.
function trail.find_weak_point(list,w)
  for _,row in ipairs(list) do
    if row.span>0 and dist2(row.position,w.position)<span_min^2 then return row end
  end
end

-- A weak point found covered is closed: the list forgets the stretch.
function trail.close_weak_point(list,p)
  for i=#list,1,-1 do
    if list[i].span>0 and dist2(list[i].position,p)<span_min^2 then table.remove(list,i) end
  end
end

-- The trip's weak points as the scout knows them now: the open stretches of
-- the line it has seen and every objective in sight that no seen turret
-- covers. Objectives seen earlier stay while no seen turret covers them.
local function survey(notes,probe,unit,tick)
  local t=notes.trail
  local list={}
  for _,row in ipairs(notes.weak_points or {}) do
    if row.span==0 and not covers(t.turrets,row.position,0) then list[#list+1]=row end
  end
  for _,g in ipairs(gaps(t,probe)) do
    trail.file_weak_point(list,weak_point(place(probe,(g.lo+g.hi)/2,0),g.hi-g.lo,tick),weak_guard)
  end
  local sight=units.sight(unit)
  for _,card in ipairs(notes.cards) do
    if dist2(unit.position,card.position)<=sight^2 and not covers(t.turrets,card.position,0) then
      trail.file_weak_point(list,weak_point(card.position,0,card.seen),weak_guard)
    end
  end
  notes.weak_points=list
end

-- The scout inside a seen turret's reach + 8 tiles first backs out.
local function inside(t,p)
  for _,turret in ipairs(t.turrets) do
    if dist2(p,turret.position)<(turret.reach+margin)^2-slack then return true end
  end
  return false
end

-- The next perimeter point. The scout backs out to the line's perimeter,
-- looks through the first open stretch it can reach, or steps 16 tiles along
-- the line: at most 8 steps to a side, then back past its entry to the other
-- side. Nil when the probe is over; the reason says whether it found a weak
-- point.
function trail.perimeter_step(notes,unit,tick)
  local t=notes.trail
  local probe=t.perimeter
  if not probe then
    probe=enter(t,unit)
    if not probe then return nil,'blocked' end
    t.perimeter=probe
  end
  local here=unit.position
  if not probe.looked then view(probe,here,units.sight(unit)) end
  survey(notes,probe,unit,tick)
  local result=#notes.weak_points>0 and 'weak_point' or 'perimeter'
  if probe.looked then return nil,result end
  if inside(t,here) then
    local p=station(t,probe,(frame(probe,here)))
    if standing(unit,p) and clear(t,here,p,true) then
      t.walk={kind='retreat'}
      return p
    end
    return nil,result
  end
  for _,w in ipairs(notes.weak_points) do
    if w.span>0 and standing(unit,w.position) and clear(t,here,w.position) then
      t.walk={kind='look',weak_point=w}
      return point(w.position)
    end
  end
  for _=1,2 do
    if probe.index*probe.side<steps_per_side then
      local p=station(t,probe,probe.entry+(probe.index+probe.side)*step)
      if standing(unit,p) and clear(t,here,p,true) then
        t.walk={kind='step',index=probe.index}
        probe.index=probe.index+probe.side
        return p
      end
    end
    if probe.switched then break end
    probe.side,probe.switched=-probe.side,true
  end
  return nil,result
end

-- The open weak point the scout has just reached to look through.
function trail.vantage(notes)
  local t=notes.trail
  local walk=t and t.walk
  if walk and walk.kind=='look' and not trail.covered(t.turrets,walk.weak_point.position) then return walk.weak_point end
end

-- The walk in flight ends. An arrival completes it; back at its entry from
-- the first side, the scout's trail forgets that side, so the return does
-- not walk it again. A walk cancelled by the re-check counts for nothing.
local function settle(t,arrived)
  local walk,probe=t.walk,t.perimeter
  t.walk=nil
  if not walk then return end
  if arrived then
    if walk.kind=='look' then probe.looked=true
    elseif walk.kind=='step' and probe.switched and probe.index==0 then
      for i=#t.legs,probe.mark+1,-1 do t.legs[i]=nil end
    end
  elseif walk.kind=='leg' then t.flat,t.out=walk.flat,t.out-1
  elseif walk.kind=='step' then probe.index=walk.index end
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
-- the way out it re-checks its walk every 60 ticks: a turret that makes the
-- walk unacceptable, or a spent budget, ends it where the scout stands. A
-- defended line turns the trail into a perimeter probe. The first damage
-- turns it home at once.
function trail.step(s,op,unit,tick,arrived,rules)
  local notes=op.field_notes
  local t=notes.trail
  if notes.stage=='back' then
    if arrived then return homeward(op,unit) end
    return
  end
  if notes.hit then return trail.return_home(op,unit,'hit') end
  if not arrived and (tick%60~=0 or not spent(op,t,unit,tick) and clear(t,unit.position,t.goal,t.perimeter~=nil)) then return end
  settle(t,arrived)
  t.legs[#t.legs+1]=point(unit.position)
  if spent(op,t,unit,tick) then return trail.return_home(op,unit,'budget') end
  local p,reason
  if not t.perimeter then p,reason=trail.plan_leg(notes,unit) end
  if t.perimeter or reason=='blocked' then p,reason=trail.perimeter_step(notes,unit,tick) end
  if not p then return trail.return_home(op,unit,reason) end
  t.goal=p
  return {position=point(p)}
end

return trail
