-- Trail scouting: a stocked scout follows rising pollution from a polluted nest
-- in 32-tile legs, keeps clear of every turret it has seen and walks home along
-- its own leg endpoints. The scout reads pollution only at its own position and
-- at probe points 32 tiles out, inside its vision, and knows turrets only from
-- its own sightings and from what its base told it as it left. A defended line
-- it cannot pass is probed for weak points. A base remembers the headings of
-- its lost routes: a new trail avoids them, and two losses close together send
-- the next scout with an escort. It also remembers its filed gaps: a new trail
-- first looks again through one near its heading. Where water blocks the way
-- the trail follows the shore for a few legs.
local bases=require('field.bases')
local deadlines=require('field.deadlines')
local traps=require('field.traps')
local funnel=require('field.funnel')
local units=require('campaign.brood_units')
local work=require('campaign.work_phases')
local trail={}

local leg,max_legs,passed=32,12,4
-- A trip keeps its caution margin of reach + 8 tiles from every seen turret,
-- reach + 16 when every heading has a recent loss; "reach + 8" below means
-- the trip's margin. A weak point stays clear of reach + 8 tiles in any case.
local margin,wide_margin,weak_margin=8,16,8
-- A lost route is recent for 18,000 ticks; headings within 45 degrees of it
-- are avoided. An escort takes up to four ordinary units.
local lost_window,lost_gap=18000,45
trail.escorts=4
-- What stands within 36 tiles of the nest is near home.
trail.near_home=36
local probes={-60,-30,0,30,60}
local turns={0,-30,30,-60,60,-90,90}
-- Along a shore a leg turns by 60, 90 or 120 degrees from the mean outbound
-- heading, for at most four legs of the trip. The ends 30 degrees beside a leg
-- of 32 tiles lie 16 tiles beside its end.
local shore_turns,max_shores,shore_width={60,90,120},4,16
-- Legs that end within 8 tiles of each other lead to the same place.
local same_end=8
-- Three walks home in a row that bring the scout less than 4 tiles nearer than
-- it has been change how it goes on (spec 5.8).
local home_walks,home_gain=3,4
local scout_speed=0.30 -- movement speed of every fed-scout-biter tier (roles.lua)
local reserve,return_slack,return_margin=600,1.25,300
-- A clear look walk through a filed gap that the budget would end gets more
-- ticks, on the budget and the mission deadline alike: so many times per trip,
-- so many ticks each (spec 5.7.5). Easy has no trails.
local look_extensions={medium={times=1,ticks=900},hard={times=1,ticks=1800},nightmare={times=2,ticks=1800}}
local turret_guard=64
-- A new trail looks again through a filed gap within 45 degrees of its
-- heading. It has looked once it stands within 14 tiles of the gap's middle,
-- as close as a completed group walk brings it: from there it sees every gun
-- turret that could cover the gap.
local gap_angle,look_range=45,14
local step,steps_per_side,span_min,weak_guard=16,8,24,8
-- A side ends once the scout has seen 48 tiles past the last seen cover; a
-- scout off its station by more than 8 tiles first settles at reach + 8 from
-- the line; a station moves out by at most 16 tiles where the line bends away.
local stray,aligned,bends,cluster=48,8,16,6
-- Rounding room for a walk that runs exactly at reach + 8 tiles.
local slack=1e-6

-- The planned route: twelve legs out and the same trail back.
trail.route=2*max_legs*leg
local budget_ticks=deadlines.at(trail.route,deadlines.group_pace(scout_speed),0)
trail.label=string.format("Send a scout along rising pollution, up to %d tiles, about %d s; 1 recon credit",
  max_legs*leg,math.floor(budget_ticks/60))
trail.escort_label=string.format("Send a scout with up to %d escorts along the lost route; 1 recon credit and escort units",
  trail.escorts)

local function point(p) return {x=p.x,y=p.y} end
local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function dot(a,b) return a.x*b.x+a.y*b.y end
local function gap(a,b) return math.abs((a-b+180)%360-180) end
local function bearing(a,b) return math.deg(math.atan2(b.y-a.y,b.x-a.x))%360 end

local function toward(from,heading,length)
  local r=math.rad(heading)
  return {x=from.x+length*math.cos(r),y=from.y+length*math.sin(r)}
end

local function ground(unit,p)
  local surface=unit.surface
  return surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
    and not surface.entity_prototype_collides(unit.name,p,false)
end

-- Water the unit cannot stand in.
local function water(unit,p)
  return unit.surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)} and not ground(unit,p)
    and unit.surface.get_tile(math.floor(p.x),math.floor(p.y)).collides_with('water_tile')
end

-- A point the scout sees from where it stands and can stand on.
local function standing(unit,p)
  return dist2(unit.position,p)<=units.sight(unit)^2 and ground(unit,p)
end

-- The probe point one leg out and its pollution, where the scout can stand.
-- A leg is 32 tiles unless the caller gives a shorter one: a prober reads
-- pollution only inside its own sight.
local function probe(unit,heading,length)
  local p=toward(unit.position,heading,length)
  if ground(unit,p) then return p,unit.surface.get_pollution(p) end
end

-- The scout could not walk a leg to there on this trip: across water its end is
-- an island, and from the same spot it would be chosen again.
local function failed(t,p)
  for _,q in ipairs(t.failed or {}) do
    if dist2(p,q)<=same_end^2 then return true end
  end
  return false
end

-- The mean outbound heading: the direction of the sum of the legs' headings.
local function course(t) return math.deg(math.atan2(t.mean.y,t.mean.x))%360 end

local function steer(t,heading)
  local r=math.rad(heading)
  t.heading=heading
  t.mean.x,t.mean.y=t.mean.x+math.cos(r),t.mean.y+math.sin(r)
end

-- Half of the trip's legs lie behind the scout; one it is still on does not
-- count.
function trail.halfway(t,arrived)
  local underway=t.walk and t.walk.kind=='leg' and not arrived
  return t.out-(underway and 1 or 0)>=max_legs/2
end

-- Squared distance from q to the segment a-b.
local function segment_gap2(a,b,q)
  local dx,dy=b.x-a.x,b.y-a.y
  local length=dx*dx+dy*dy
  local f=length>0 and math.max(0,math.min(1,((q.x-a.x)*dx+(q.y-a.y)*dy)/length)) or 0
  return (a.x+f*dx-q.x)^2+(a.y+f*dy-q.y)^2
end

-- How often the way home has changed for want of progress (progress).
local function changes(t) return t.homing and t.homing.changes or 0 end

-- The trip counts with a shorter reach of a turret near its nest, and remembers
-- the actual one.
local function cut_reach(turret,reach)
  if reach<turret.reach then turret.reach,turret.actual=reach,turret.reach end
end

-- How far the trip keeps from a turret it knows: reach + the trip's margin, and
-- never less than the actual reach. After the third change of the way home it
-- keeps half the margin from the actual reach. On the last walk, to a nest nearer
-- to the turret than that, it keeps as far off as the nest itself stands: else
-- that walk would never be clear.
local function kept(t,turret,home)
  local actual=turret.actual or turret.reach
  local off=math.max(turret.reach+t.margin,actual)
  if changes(t)>=3 then off=math.min(off,actual+t.margin/2) end
  return home and math.min(off,math.sqrt(dist2(home,turret.position))) or off
end

-- A walk is acceptable while its straight path and endpoint stay that far from
-- every turret the trip knows. On the perimeter, and for a scout inside a
-- margin as it leaves (leaving) or on its way home, a walk that starts closer
-- may only lead away: it never comes closer than where it starts.
local function clear(t,from,to,retreat,home)
  for _,turret in ipairs(t.turrets) do
    local limit=kept(t,turret,home)^2
    if retreat or t.leaving then limit=math.min(limit,dist2(from,turret.position)) end
    if segment_gap2(from,to,turret.position)<limit-slack then return false end
  end
  return true
end

-- A turret's reach plus the given margin. The trip cuts the reach of one that
-- stands inside the margin of the nest below zero (trail.begin): it then
-- covers nothing.
local function cover_radius(turret,extra) return math.max(0,turret.reach+extra) end

-- A seen turret covers a point within its reach plus the given margin.
local function covers(turrets,p,extra)
  for _,turret in ipairs(turrets) do
    if dist2(turret.position,p)<cover_radius(turret,extra)^2-slack then return true end
  end
  return false
end

-- Nearer to a known turret than the trip keeps off the last walk.
local function inside(t,p)
  for _,turret in ipairs(t.turrets) do
    if dist2(turret.position,p)<kept(t,turret)^2-slack then return true end
  end
  return false
end

-- The first walk of the length, straight along the heading or turned by 30,
-- 60 or 90 degrees, that is allowed, has ground and stays clear: its end and
-- its heading. With retreat a walk that starts inside a margin may lead out.
local function turned(t,unit,heading,length,allowed,retreat)
  for _,turn in ipairs(turns) do
    local h=(heading+turn)%360
    local p=toward(unit.position,h,length)
    if allowed(h,p) and ground(unit,p) and clear(t,unit.position,p,retreat) then return p,h end
  end
end

-- What the base tells a party as it leaves (spec 5.7.2): its defense
-- sightings of the last 36,000 ticks that no unit saw destroyed or gone,
-- because turrets rarely move. They are seeded until the trip sees them. One
-- the party does not see standing as it leaves counts only while its reach +
-- the margin lies below the carrier's sight: kept off farther than it sees,
-- the party could never find it gone.
local function known(defenses,tick,unit,margin,standing)
  local list,sight={},units.sight(unit)
  for _,d in ipairs(defenses or {}) do
    if bases.standing(d) and d.seen<=tick and tick-d.seen<=bases.memory_ticks
        and (standing[d.id] or d.reach+margin<sight) then
      list[#list+1]={id=d.id,position=point(d.position),reach=d.reach,seeded=true}
    end
  end
  return list
end

-- The 64 turrets nearest the straight route, the nearest first (ties: the
-- lower unit number), so new sightings push out the farthest.
local function along(turrets,from,to)
  local off={}
  for _,turret in ipairs(turrets) do off[turret.id]=segment_gap2(from,to,turret.position) end
  table.sort(turrets,function(a,b)
    if off[a.id]~=off[b.id] then return off[a.id]<off[b.id] end
    return a.id<b.id
  end)
  for i=#turrets,turret_guard+1,-1 do turrets[i]=nil end
  return turrets
end

-- A weak point is covered once a seen turret's reach comes within 8 tiles.
function trail.covered(defenses,p) return covers(defenses,p,weak_margin) end
-- A point lies within a seen turret's reach.
function trail.in_reach(turrets,p) return covers(turrets,p,0) end
-- The squared distance below which a point lies within the one turret's reach.
function trail.reach2(turret) return cover_radius(turret,0)^2-slack end
-- The seen turrets whose reach comes within the margin of a straight walk along the path,
-- in their order; with a limit nil once there are more than so many. A wave that looks
-- around asks this for every turret and target, so the distance is worked out in place.
function trail.near_walk(turrets,path,margin,limit)
  local legs,list={},{}
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    local square=dx*dx+dy*dy
    -- A leg without a length is the start of the next.
    if square>0 or i==#path-1 then legs[#legs+1]={x=a.x,y=a.y,dx=dx,dy=dy,square=square} end
  end
  for _,turret in ipairs(turrets) do
    local p=turret.position
    local x,y,reach=p.x,p.y,(turret.reach+margin)^2
    for _,leg in ipairs(legs) do
      local ox,oy,dx,dy,square=x-leg.x,y-leg.y,leg.dx,leg.dy,leg.square
      local f=ox*dx+oy*dy
      if f>=square then ox,oy=ox-dx,oy-dy
      elseif f>0 then ox,oy=ox-dx*f/square,oy-dy*f/square end
      if ox*ox+oy*oy<reach then
        list[#list+1]=turret
        if limit and #list>limit then return end
        break
      end
    end
  end
  return list
end
-- The seen turrets whose reach a straight walk along the path enters.
function trail.exposure(turrets,path)
  local count=0
  for _,turret in ipairs(turrets) do
    for i=1,#path-1 do
      if segment_gap2(path[i],path[i+1],turret.position)<turret.reach^2-slack then
        count=count+1
        break
      end
    end
  end
  return count
end

-- The lost routes still recent at the tick, newest first as the notebook keeps them.
function trail.recent_losses(routes,tick)
  local list={}
  for _,route in ipairs(routes or {}) do
    if route.seen<=tick and tick-route.seen<=lost_window then list[#list+1]=route end
  end
  return list
end

local function lost(recent,heading)
  for _,route in ipairs(recent) do
    if gap(heading,route.heading)<=lost_gap then return true end
  end
  return false
end

-- A new loss within 45 degrees of a recent escorted route is that route's.
function trail.escorted_near(routes,heading,tick)
  for _,route in ipairs(trail.recent_losses(routes,tick)) do
    if route.escorted and gap(heading,route.heading)<=lost_gap then return true end
  end
  return false
end

-- The newest recent lost route with another recent loss within 45 degrees of
-- it, and that other loss: the pair an escort follows. A pair is escorted at
-- most once: rows an escort already followed, and the escort's own loss, do
-- not form another pair while they are recent.
function trail.lost_pair(routes,tick)
  local recent={}
  for _,route in ipairs(trail.recent_losses(routes,tick)) do
    if not route.escorted then recent[#recent+1]=route end
  end
  for i,route in ipairs(recent) do
    for j=i+1,#recent do
      if gap(route.heading,recent[j].heading)<=lost_gap then return route,recent[j] end
    end
  end
end

-- An escort leaves along its lost route or, where the first leg there is no
-- ground, the nearest heading within 60 degrees that has ground (ties: the
-- left one).
local veers={0,-30,30,-60,60}
local function escort_heading(unit,heading,length)
  for _,veer in ipairs(veers) do
    local h=(heading+veer)%360
    local p,reading=probe(unit,h,length)
    if p then return {heading=h,reading=reading,position=p} end
  end
end

-- The filed gap a new trail looks through first (spec 5.7.3): within 45
-- degrees of its heading, 36,000 ticks old at most, within the trip's legs,
-- under no known turret, no trap and not toward an avoided heading. Of several the
-- nearest (ties: the lower id).
local function filed_gap(t,book,here,heading,tick,allowed)
  local best,nearest
  for _,w in ipairs(book and book.weak_points or {}) do
    local d2,way=dist2(here,w.position),bearing(here,w.position)
    if w.seen<=tick and tick-w.seen<=bases.memory_ticks and d2<=(max_legs*leg)^2
        and gap(way,heading)<=gap_angle and allowed(way) and not trail.covered(t.turrets,w.position) and not traps.at(book,w.position)
        and (not best or d2<nearest or d2==nearest and w.id<best.id) then best,nearest=w,d2 end
  end
  return best
end

-- A leg toward the gap: each one ends nearer to it.
local function toward_gap(t,unit,w,length,allowed,retreat)
  local d2=dist2(unit.position,w.position)
  return turned(t,unit,bearing(unit.position,w.position),math.min(length,math.sqrt(d2)),function(h,p)
    return allowed(h,p) and dist2(p,w.position)<d2
  end,retreat)
end

-- A scout inside a seen turret's reach + 8 tiles backs out: along the
-- first of the turns from straight away from the turrets that cover it, to
-- the first tile outside every margin it can stand on, by a walk that never
-- comes closer to any seen turret than where it stands. The walk runs a
-- perimeter step at least (R96): the engine finishes a group's walk up to 7
-- tiles short of its point (2.1.25 and 2.0.77: a back-out walk of 6 tiles
-- completed at once and left the scout where it stood), and a walk counts as
-- arrived up to 14 tiles short. Nil when no turn leads out within a leg.
local function back_out(t,unit)
  local here=unit.position
  local away={x=0,y=0}
  for _,turret in ipairs(t.turrets) do
    local d={x=here.x-turret.position.x,y=here.y-turret.position.y}
    local r=math.sqrt(dot(d,d))
    local over=kept(t,turret)-r
    if over>0 and r>0 then away.x,away.y=away.x+d.x/r*over,away.y+d.y/r*over end
  end
  if away.x==0 and away.y==0 then return end
  local heading=math.deg(math.atan2(away.y,away.x))
  for _,turn in ipairs(turns) do
    for length=1,leg do
      if not inside(t,toward(here,heading+turn,length)) then
        local p=toward(here,heading+turn,math.max(length,step))
        if not inside(t,p) and ground(unit,p) and clear(t,here,p,true) then return p end
        break
      end
    end
  end
end

-- The first leg leaves toward the most polluted of twelve probes around the
-- scout, every 30 degrees from east (ties: the first), avoiding headings
-- within 45 degrees of a recent lost route of the base. Only headings with
-- ground count: when every one of them has a recent loss none is avoided,
-- and the trip keeps reach + 16 tiles from seen turrets. An escort leaves
-- along its lost route; with no ground near it, it chooses like a trail.
-- length, 32 tiles by default, is the probe distance and the leg length.
--
-- The base's book, when given, tells the trip its turrets and its filed gaps.
-- The trip also knows the turrets the scout sees as it leaves, the scan seen,
-- when given: its first leg could lead into their reach. A trail with a filed
-- gap near its heading heads there instead. Either way the first leg turns as
-- later ones do to keep clear of the known turrets. With no such leg a scout
-- in the reach of one it sees stays at home, one inside a margin leads away
-- from the turrets, and any other walks as far toward the pollution as stays
-- clear and judges the line from there. A scout that leaves from inside a margin
-- may walk out of it, over several legs if need be, until it is outside every
-- one. A turret whose margin covers the nest or the scout's place would leave no
-- clear way home: the trip keeps as far off it as the nearer of the two lies, but
-- never less than its actual reach.
function trail.begin(op,routes,tick,length,book,seen)
  length=length or leg
  local unit=op.scout
  local recent=trail.recent_losses(routes,tick)
  local headings,open={},false
  for i=0,11 do
    local heading=i*30
    local p,reading=probe(unit,heading,length)
    if p then
      headings[#headings+1]={heading=heading,reading=reading,position=p}
      open=open or not lost(recent,heading)
    end
  end
  local escort=op.spec.kind=='escort'
  local best=escort and escort_heading(unit,op.spec.heading,length)
  if not best then
    for _,row in ipairs(headings) do
      if not (open and lost(recent,row.heading)) and (not best or row.reading>best.reading) then best=row end
    end
  end
  if not best then return {outcome='failure',reason='No ground around the nest to follow a trail'} end
  local here=unit.position
  local home=op.nest and op.nest.position or here
  local t={legs={},flat=0,out=1,walk={kind='leg',flat=0},mean={x=0,y=0},margin=open and margin or wide_margin}
  local standing=seen and seen.standing or {}
  t.turrets=known(book and book.defenses,tick,unit,t.margin,standing)
  local told={}
  for _,turret in ipairs(t.turrets) do told[turret.id]=true end
  for _,d in ipairs(seen or {}) do
    if not told[d.id] then t.turrets[#t.turrets+1]={id=d.id,position=point(d.position),reach=d.reach} end
  end
  local function allowed(heading) return escort or not (open and lost(recent,heading)) end
  local retreat=inside(t,here)
  local w=not escort and filed_gap(t,book,here,best.heading,tick,allowed)
  local p,heading
  if w then p,heading=toward_gap(t,unit,w,length,allowed,retreat) end
  if p then
    -- Cards seen beyond the gap are tied to it: beyond is the far side its
    -- scout filed, or, for a gap of an older save, the way the trail comes.
    local d=math.sqrt(dist2(here,w.position))
    local far=w.far or {x=(w.position.x-here.x)/d,y=(w.position.y-here.y)/d}
    t.revisit={id=w.id,position=point(w.position),span=w.span,seen=w.seen,far=point(far)}
    t.filed={[w.id]={ground=true,far=point(far)}}
  else p,heading=turned(t,unit,best.heading,length,allowed,retreat) end
  if not p then
    for _,turret in ipairs(t.turrets) do
      if standing[turret.id] and covers({turret},here,0) then
        return {outcome='failure',reason='Standing turrets leave no way out of the nest'}
      end
    end
    p=retreat and back_out(t,unit)
    if p then heading=bearing(here,p) else p,heading=trail.stand_off(t,here,best.position),best.heading end
  end
  for _,turret in ipairs(t.turrets) do
    local off=math.sqrt(math.min(dist2(turret.position,home),dist2(turret.position,here)))
    cut_reach(turret,off-t.margin)
  end
  t.turrets=along(t.turrets,here,toward(here,heading,max_legs*leg))
  -- The trip remembers where it was sent: the heading and the first leg's end.
  t.goal,t.sent=p,{heading=heading,position=point(p)}
  t.leaving=retreat or nil
  steer(t,heading)
  op.field_notes.trail=t
  return {position=point(p)}
end

-- Every newly seen turret joins a caution list with its reach; the newest
-- sightings are kept within the trip's defense guard. True when a turret not
-- on the list joined it.
local function note_turrets(turrets,defenses)
  local joined=false
  for _,d in ipairs(defenses) do
    local known=false
    for i,old in ipairs(turrets) do
      if old.id==d.id then table.remove(turrets,i) known=true break end
    end
    table.insert(turrets,1,{id=d.id,position=point(d.position),reach=d.reach})
    if #turrets>turret_guard then table.remove(turrets) end
    joined=joined or not known
  end
  return joined
end

-- A trip that stayed as far off a turret near its own nest as off any other would
-- find no way out or back: within 36 tiles of the nest it keeps half the margin,
-- and from no turret more than the nest itself lies off. A wave on the march has
-- no nest to return to.
function trail.sight(notes,defenses,home)
  local t=notes.trail
  note_turrets(t.turrets,defenses)
  if not home then return end
  for i=1,#defenses do
    local turret=t.turrets[i]
    local off=math.sqrt(dist2(turret.position,home))
    cut_reach(turret,math.min(off<=trail.near_home and turret.reach-t.margin/2 or turret.reach,off-t.margin))
  end
end

-- The turret is gone: it leaves the trip, which plans its way anew.
function trail.forget(t,id)
  for i,turret in ipairs(t.turrets) do
    if turret.id==id then
      table.remove(t.turrets,i)
      t.reopened=true
      return
    end
  end
end

-- The rules changed under the trip: no turret it knows and nothing it judged by
-- one holds any more. A trail with a leg behind it is on that leg still; a
-- perimeter or look walk belongs to a line it no longer knows and ends as a
-- plain walk. From there the trip plans its way anew, by what it sees.
function trail.forget_reaches(t)
  t.turrets,t.reopened={},true
  t.perimeter,t.revisit,t.filed=nil,nil,nil
  if t.walk and t.walk.kind~='leg' then t.walk=nil end
end

-- The seeded turrets whose spot lies in the observer's sight and that its
-- turret scan does not show leave the trip (spec 5.7.2); returns their ids. A
-- full scan shows no spot empty.
function trail.drop_missing(t,unit,defenses)
  local gone={}
  if defenses.blind then return gone end
  for _,turret in ipairs(t.turrets) do
    if turret.seeded and not defenses.standing[turret.id] and dist2(unit.position,turret.position)<=units.sight(unit)^2 then
      gone[#gone+1]=turret.id
    end
  end
  for _,id in ipairs(gone) do trail.forget(t,id) end
  return gone
end

-- Caution for every other scouting party that carries a scout (R79): the
-- trail's margin and segment clearance against the turrets it has seen on
-- the trip and those its base knows, the 64 nearest the straight route
-- (spec 5.7.2). The margin widens to 16 when every heading has a recent lost
-- route. standing names the turrets the carrier sees as it leaves.
function trail.caution(defenses,routes,tick,unit,to,standing)
  local recent,open=trail.recent_losses(routes,tick),false
  for i=0,11 do open=open or not lost(recent,i*30) end
  local t={margin=open and margin or wide_margin}
  t.turrets=along(known(defenses,tick,unit,t.margin,standing),unit.position,to)
  return t
end
function trail.caution_sight(t,defenses) return note_turrets(t.turrets,defenses) end
-- A party that stands inside a margin may walk out of it.
function trail.clear(t,from,to) return clear(t,from,to,inside(t,from)) end

-- The point a cautious party observes its goal from: the goal itself when
-- the straight walk to it stays clear, otherwise the farthest point on that
-- line it can still walk to clear, to half a tile.
function trail.stand_off(t,from,to)
  if trail.clear(t,from,to) then return point(to) end
  local low,high=0,1
  local length=math.sqrt(dist2(from,to))
  while (high-low)*length>0.5 do
    local mid=(low+high)/2
    if trail.clear(t,from,{x=from.x+(to.x-from.x)*mid,y=from.y+(to.y-from.y)*mid}) then low=mid else high=mid end
  end
  return {x=from.x+(to.x-from.x)*low,y=from.y+(to.y-from.y)*low}
end

-- What a turret scan with room left shows of the gap the trail looks at again
-- (spec 5.7.3): a turret that covers it closes it, and the base forgets it
-- with that sighting; seen open from close by it is filed anew. Either way
-- the trail follows the pollution from there.
function trail.recheck(notes,unit,tick)
  local t=notes.trail
  local w=t.revisit
  if not w then return end
  if trail.covered(t.turrets,w.position) then t.revisit,t.filed[w.id]=nil,nil
  elseif dist2(unit.position,w.position)<=look_range^2 then
    notes.weak_points=notes.weak_points or {}
    trail.file_weak_point(notes.weak_points,{id=w.id,position=w.position,span=w.span,seen=tick,far=w.far},weak_guard)
    t.revisit,t.filed[w.id].looked=nil,true
  end
end

-- A leg that only turrets the scout has not seen itself block is walked as
-- far as it stays clear, a perimeter step at least: from its end the scout
-- sees whether they still stand.
local function hearsay_leg(t,unit,heading,length)
  local here,seen=unit.position,{}
  for _,turret in ipairs(t.turrets) do
    if not turret.seeded then seen[#seen+1]=turret end
  end
  local to=toward(here,heading,length)
  if not clear({turrets=seen,margin=t.margin},here,to) then return end
  local p=trail.stand_off(t,here,to)
  if dist2(here,p)>=step^2 and ground(unit,p) and not failed(t,p) then return p end
end

-- The leg along the heading and the ones 30 degrees beside it end in water.
local function at_shore(unit,heading,length)
  for turn=-30,30,30 do
    if not water(unit,toward(unit.position,heading+turn,length)) then return false end
  end
  return true
end

-- A detour leg (spec 5.7.4): the first of 60, 90 and 120 degrees from the mean
-- heading that has ground and stays clear, on the side whose ground reads the
-- higher pollution (tie: the left one), then on the other. The side is chosen
-- where the detour begins: the scout would turn back and forth otherwise. A
-- leg only heard-of turrets block goes to see, as any other. Without a leg the
-- way is blocked when there was ground, else it ends at the water.
local function shore_leg(t,unit,length)
  if (t.shores or 0)>=max_shores then return nil,'water' end
  local legs,best,reading={[-1]={},[1]={}}
  for _,side in ipairs{-1,1} do
    for _,turn in ipairs(shore_turns) do
      local heading=(course(t)+side*turn)%360
      local p,value=probe(unit,heading,length)
      if p and not failed(t,p) then
        table.insert(legs[side],{position=p,heading=heading})
        if not best or value>reading then best,reading=side,value end
      end
    end
  end
  if not best then return nil,'water' end
  local first=t.side or best
  for _,way in ipairs{function(row) return clear(t,unit.position,row.position) and row.position end,
      function(row) return hearsay_leg(t,unit,row.heading,length) end} do
    for _,side in ipairs{first,-first} do
      for _,row in ipairs(legs[side]) do
        local p=way(row)
        if p then return p,side end
      end
    end
  end
  return nil,'blocked'
end

-- The straight way from one point to the other meets the water that ended the
-- trail.
function trail.meets_water(t,from,to)
  return segment_gap2(from,to,t.water.position)<=shore_width^2
end

-- The next leg from the scout's position. The highest probe within 90 degrees
-- of the mean outbound heading sets the heading when it gains on the reading
-- here (ties: the smaller turn, then the left one); two legs without a gain
-- end the trip. A leg that comes too close to a seen turret turns by 30, 60
-- or 90 degrees; when none is acceptable the trip has met a defended line, and
-- one it only heard of it first goes to see.
-- Only a planned leg counts as a leg and as one without a gain. length, 32
-- tiles by default, is the probe distance and the leg length. A trail on its
-- way to a filed gap walks there first; with no leg that leads nearer it
-- follows the pollution from where it stands. Without a gain, where the leg
-- would end in water, the trail follows the shore: a detour leg is judged by
-- no gain and leaves the heading as it is, so the trail goes on as before once
-- land leads on. A leg the scout could not walk is not offered again on the
-- trip. At its end the third result is the water ahead.
function trail.plan_leg(notes,unit,length)
  length=length or leg
  local t=notes.trail
  if t.out>=max_legs then return nil,'budget' end
  local mean=course(t)
  local function ahead(heading,p) return gap(heading,mean)<=90 and not failed(t,p) end
  local function depart(p,heading,flat)
    steer(t,heading)
    t.walk={kind='leg',flat=t.flat}
    t.flat,t.out,t.side=flat,t.out+1,nil
    return p
  end
  if t.revisit then
    local p,heading=toward_gap(t,unit,t.revisit,length,ahead)
    if p then return depart(p,heading,0) end
    t.revisit=nil
  end
  local here=unit.surface.get_pollution(unit.position)
  local best
  for _,angle in ipairs(probes) do
    local heading=(t.heading+angle)%360
    if gap(heading,mean)<=90 then
      local p,reading=probe(unit,heading,length)
      if p and not failed(t,p) and (not best or reading>best.reading or reading==best.reading and math.abs(angle)<math.abs(best.angle)) then
        best={heading=heading,angle=angle,reading=reading}
      end
    end
  end
  local heading,flat=t.heading,0
  if best and best.reading>=here+math.max(0.5,0.01*here) then
    heading=best.heading
  elseif at_shore(unit,t.heading,length) then
    local p,way=shore_leg(t,unit,length)
    if not p then return nil,way,way=='water' and toward(unit.position,t.heading,length) or nil end
    t.walk={kind='leg',flat=t.flat,shores=t.shores or 0}
    t.flat,t.out,t.side,t.shores=0,t.out+1,way,(t.shores or 0)+1
    return p
  else
    flat=t.flat+1
    if flat>=2 then return nil,'no_gain' end
  end
  local p,h=turned(t,unit,heading,length,ahead)
  if not p then p,h=hearsay_leg(t,unit,heading,length),heading end
  if p then return depart(p,h,flat) end
  return nil,'blocked'
end

-- A trail point inside a seen turret's reach + the trip's margin is no way home.
local function prune(t)
  while #t.legs>0 and inside(t,t.legs[#t.legs]) do t.legs[#t.legs]=nil end
  local probe=t.perimeter
  if probe and probe.mark>#t.legs then probe.mark=#t.legs end
end

-- The seen turret a point is least clear of (ties: the lower unit number).
local function nearest(t,p)
  local best,room
  for _,turret in ipairs(t.turrets) do
    local r=math.sqrt(dist2(p,turret.position))-turret.reach
    if not best or r<room or r==room and turret.id<best.id then best,room=turret,r end
  end
  return best
end

-- The line at a seen turret runs to its nearest seen neighbor ahead: within
-- 60 degrees of the stepping direction and outside the anchor's own cluster
-- of 6 tiles, where paired turrets and second rows stand (ties: the lower
-- unit number). Without such a neighbor the line keeps the stepping direction.
local function course_at(t,anchor,dir)
  local best,apart
  for _,turret in ipairs(t.turrets) do
    local d={x=turret.position.x-anchor.position.x,y=turret.position.y-anchor.position.y}
    local d2=dot(d,d)
    if d2>=cluster^2 and dot(d,dir)>=0.5*math.sqrt(d2) and (not best or d2<apart or d2==apart and turret.id<best.id) then
      best,apart=turret,d2
    end
  end
  if not best then return dir end
  local length=math.sqrt(apart)
  return {x=(best.position.x-anchor.position.x)/length,y=(best.position.y-anchor.position.y)/length}
end

-- The frame where the scout stands, laid anew at every step: anchored on the
-- seen turret it is least clear of, 'along' the line there in the stepping
-- direction, 'across' out to the scout's side, which the side keeps fixed.
local function local_frame(t,probe,p)
  local anchor=nearest(t,p)
  local axis=course_at(t,anchor,probe.dir)
  return {anchor=anchor,origin=anchor.position,axis=axis,
    normal={x=probe.side*axis.y,y=-probe.side*axis.x},base=anchor.reach+t.margin}
end

local function frame(f,p)
  local d={x=p.x-f.origin.x,y=p.y-f.origin.y}
  return dot(d,f.axis),dot(d,f.normal)
end

local function place(f,along,across)
  return {x=f.origin.x+along*f.axis.x+across*f.normal.x,y=f.origin.y+along*f.axis.y+across*f.normal.y}
end

-- The perimeter point at one position along the frame: reach + the trip's
-- margin out from the anchor's line, farther out where a seen turret needs it.
local function station(t,f,along)
  local across=f.base
  for _,turret in ipairs(t.turrets) do
    local u,w=frame(f,turret.position)
    local r=turret.reach+t.margin
    if math.abs(along-u)<r then across=math.max(across,w+math.sqrt(r*r-(along-u)^2)) end
  end
  return place(f,along,across)
end

-- The line is met at the seen turret the scout is least clear of. It runs
-- toward that turret's nearest seen neighbor along the line: outside its
-- cluster and at least 60 degrees off the bearing to the scout, so a row
-- behind or in front of the line is not taken for it (ties: the lower unit
-- number). Without such a neighbor the line runs across the bearing. The
-- scout first follows the side whose next perimeter point reads the higher
-- pollution (tie: clockwise around the defended side).
local function enter(t,unit)
  local here=unit.position
  local first=nearest(t,here)
  if not first then return end
  local out={x=here.x-first.position.x,y=here.y-first.position.y}
  local away=math.sqrt(dot(out,out))
  if away==0 then return end
  local second,apart
  for _,turret in ipairs(t.turrets) do
    local d={x=turret.position.x-first.position.x,y=turret.position.y-first.position.y}
    local d2=dot(d,d)
    if d2>=cluster^2 and math.abs(dot(d,out))<=0.5*math.sqrt(d2)*away
        and (not second or d2<apart or d2==apart and turret.id<second.id) then second,apart=turret,d2 end
  end
  local normal
  if second then
    local length=math.sqrt(apart)
    normal={x=(first.position.y-second.position.y)/length,y=(second.position.x-first.position.x)/length}
    if dot(normal,out)<0 then normal={x=-normal.x,y=-normal.y} end
  else
    normal={x=out.x/away,y=out.y/away}
  end
  local axis={x=-normal.y,y=normal.x}
  local probe={steps=0,path={},mark=#t.legs}
  local function turn(side) probe.side,probe.dir=side,{x=side*axis.x,y=side*axis.y} end
  local function reading(side)
    turn(side)
    local f=local_frame(t,probe,here)
    local p=station(t,f,(frame(f,here))+step)
    if standing(unit,p) then return unit.surface.get_pollution(p) end
    return -math.huge
  end
  local clockwise,counter=reading(1),reading(-1)
  turn(counter>clockwise and -1 or 1)
  return probe
end

local function weak_point(p,span,seen)
  return {id=string.format('%d,%d',math.floor(p.x+.5),math.floor(p.y+.5)),position=point(p),span=span,seen=seen}
end

-- The book's gaps (spec 5.7.3): each stays for 36,000 ticks after it was
-- seen, or until a unit saw it covered, by a turret seen after it that no
-- unit saw gone since. Only a report can show one covered.
function trail.expire_gaps(book,tick)
  local list=book.weak_points or {}
  for i=#list,1,-1 do
    if tick-list[i].seen>bases.memory_ticks then table.remove(list,i) end
  end
end
function trail.close_gaps(book)
  local list=book.weak_points or {}
  for i=#list,1,-1 do
    local w=list[i]
    for _,d in ipairs(book.defenses) do
      if d.seen>w.seen and bases.standing(d) and trail.covered({d},w.position) then
        table.remove(list,i)
        break
      end
    end
  end
end

-- A trap ends once a unit saw gone what covered it since the trap was proven, and no
-- turret the base knows covers it (spec 5.2.7).
function trail.open_traps(book)
  local list=book.traps or {}
  for i=#list,1,-1 do
    local gone,guarded=false,false
    for _,d in ipairs(book.defenses) do
      if trail.covered({d},list[i].position) then
        guarded=guarded or bases.standing(d)
        gone=gone or math.max(d.destroyed or 0,d.unconfirmed or 0)>list[i].seen
      end
    end
    if gone and not guarded then table.remove(list,i) end
  end
end

-- Stretches less than 24 tiles apart are one weak point; an uncovered
-- objective is one weak point per position.
local function same(a,b)
  if a.span>0 and b.span>0 then return dist2(a.position,b.position)<span_min^2 end
  return a.id==b.id
end

-- The newest observation of a weak point replaces older ones and leads the
-- list. Beyond the limit the oldest uncovered objective is dropped first, so
-- an objective never pushes out a stretch; with none the oldest stretch goes.
-- False when the row was not kept.
function trail.file_weak_point(list,row,limit)
  for i=#list,1,-1 do
    if same(list[i],row) then
      if list[i].seen>row.seen then return false end
      table.remove(list,i)
    end
  end
  table.insert(list,1,row)
  if #list>limit then
    local drop=#list
    for i=#list,1,-1 do
      if list[i].span==0 then drop=i break end
    end
    table.remove(list,drop)
  end
  return list[1]==row
end

-- The stretch weak point a sighting refers to, as the list holds it now.
function trail.find_weak_point(list,w)
  for _,row in ipairs(list) do
    if row.span>0 and dist2(row.position,w.position)<span_min^2 then return row end
  end
end

-- When the scout's anchor moves on to another seen turret, the line between
-- the two is checked. A stretch of it at least 24 tiles long where no seen
-- turret's reach comes within 8 tiles, between the two turrets' cover and
-- with its middle in sight, is a weak point. Open ground past the last seen
-- turret is no evidence of one. The trip remembers what the scout knew of
-- each stretch it filed: whether it could stand at the middle, and the far
-- side of the line across from where it stood.
local function sweep(notes,probe,anchor,unit,tick)
  local t=notes.trail
  local last=probe.anchor
  probe.anchor={id=anchor.id,position=point(anchor.position),reach=anchor.reach}
  if not last or last.id==anchor.id then return end
  local a,b=last.position,anchor.position
  local length=math.sqrt(dist2(a,b))
  local e={x=(b.x-a.x)/length,y=(b.y-a.y)/length}
  local far={x=-e.y,y=e.x}
  if dot({x=unit.position.x-a.x,y=unit.position.y-a.y},far)>0 then far={x=e.y,y=-e.x} end
  local cover={}
  for _,turret in ipairs(t.turrets) do
    local d={x=turret.position.x-a.x,y=turret.position.y-a.y}
    local u,w=dot(d,e),d.x*e.y-d.y*e.x
    local r=cover_radius(turret,weak_margin)
    if w*w<r*r then
      local h=math.sqrt(r*r-w*w)
      cover[#cover+1]={lo=u-h,hi=u+h}
    end
  end
  table.sort(cover,function(p,q) return p.lo<q.lo or p.lo==q.lo and p.hi<q.hi end)
  -- The stretch starts where the earlier anchor's cover ends; it may have
  -- left the trip's caution list since.
  local from=cover_radius(last,weak_margin)
  for _,c in ipairs(cover) do
    if c.lo>=length then break end
    if c.hi>from then
      local mid={x=a.x+e.x*(from+c.lo)/2,y=a.y+e.y*(from+c.lo)/2}
      if c.lo-from>=span_min and dist2(unit.position,mid)<=units.sight(unit)^2 then
        local row=weak_point(mid,c.lo-from,tick)
        row.far=point(far)
        if trail.file_weak_point(notes.weak_points,row,weak_guard) then
          t.filed=t.filed or {}
          t.filed[row.id]={ground=ground(unit,mid),far=far}
        end
      end
      from=math.max(from,c.hi)
    end
  end
end

-- The trip's weak points as the scout knows them now: those no seen turret
-- has come to cover, and every objective in sight that no seen turret covers.
local function survey(notes,unit)
  local t=notes.trail
  local list={}
  for _,row in ipairs(notes.weak_points) do
    if not covers(t.turrets,row.position,row.span>0 and weak_margin or 0) then list[#list+1]=row end
  end
  local sight=units.sight(unit)
  for _,card in ipairs(notes.cards) do
    if dist2(unit.position,card.position)<=sight^2 and not covers(t.turrets,card.position,0) then
      trail.file_weak_point(list,weak_point(card.position,0,card.seen),weak_guard)
    end
  end
  notes.weak_points=list
end

-- The line has turned 90 degrees or more from where the probe began: from
-- the line's direction at the first step, reversed for the other side than
-- the one that took it.
local function turned(probe,axis)
  if not probe.start_dir then return false end
  local sense=probe.side==probe.start_side and 1 or -1
  return dot(axis,probe.start_dir)*sense<=slack
end

-- A station stays on the scout's side of the line. It is placed out across
-- the line where the scout stands; the line where it lies has also turned
-- less than 90 degrees from where the side began, so the scout never walks
-- round to the far side.
local function near_side(t,probe,p)
  return not turned(probe,local_frame(t,probe,p).axis)
end

-- A group walk leaves a lone scout 9 to 14 tiles short of its point. The
-- probe plans each walk from the station it planned last, so the shortfall
-- does not add up from step to step. The first station of a side, and the
-- walk after one that ended short of its station (cancelled by the re-check,
-- or stopped by a failed command), are planned from where the scout stands.
local function origin(probe,unit)
  return probe.at or unit.position
end

-- A perimeter walk keeps reach + 8 on its straight way from the planned start
-- and never comes closer to a seen turret than the scout stands now.
local function walkable(t,from,unit,p)
  return clear(t,from,p,true) and clear(t,unit.position,p,true)
end

-- The scout's views of the current side: where it stood at each full
-- inspection and turret read since the side began.
local function view(probe,p)
  probe.views=probe.views or {}
  probe.views[#probe.views+1]=point(p)
end

function trail.viewed(notes,unit)
  local t=notes.trail
  local probe=t and t.perimeter
  if probe and notes.stage=='out' then view(probe,unit.position) end
end

-- The line ahead is seen out once the scout's own views have covered reach +
-- 8 + 48 tiles past the last seen turret along the side's direction, with no
-- further turret in them: the line has ended or turned out of view. A view
-- covers the line as far ahead as the scout's sight reaches it across; a view
-- at sight or farther across from the line saw none of it and covers nothing.
-- Turrets the scout only heard of count while it has seen none itself: one of
-- another line would keep it walking.
local function seen_out(t,probe,unit)
  local d,last=probe.dir
  for _,turret in ipairs(t.turrets) do
    local u,heard=dot(turret.position,d),turret.seeded or false
    if not last or last.heard and not heard or last.heard==heard and (u>last.u or u==last.u and turret.id<last.turret.id) then
      last={u=u,turret=turret,heard=heard}
    end
  end
  if not last then return true end
  local sight,covered=units.sight(unit),-math.huge
  local a=last.turret.position
  for _,v in ipairs(probe.views or {}) do
    local x,y=v.x-a.x,v.y-a.y
    local across=x*d.y-y*d.x
    if across*across<sight*sight then covered=math.max(covered,x*d.x+y*d.y+math.sqrt(sight*sight-across*across)) end
  end
  return covered>=last.turret.reach+t.margin+stray
end

-- The next station 16 tiles along the line, until the scout has seen the
-- line out. Three steps past the last cover let the scout see the far side
-- of a 24-tile gap in a gun or laser line.
local function next_step(t,probe,unit)
  if probe.steps>=steps_per_side or seen_out(t,probe,unit) then return end
  local from=origin(probe,unit)
  local f=local_frame(t,probe,from)
  local p=station(t,f,(frame(f,from))+step)
  if not standing(unit,p) then return end
  -- Where the line bends away, the straight walk cuts toward it; the station
  -- moves out a tile at a time until the walk keeps reach + 8.
  local out=0
  while not walkable(t,from,unit,p) do
    if out==bends then return end
    out=out+1
    p={x=p.x+f.normal.x,y=p.y+f.normal.y}
    if not standing(unit,p) then return end
  end
  if not near_side(t,probe,p) then return end
  if #probe.path==0 then probe.path[1],probe.start_dir,probe.start_side=point(from),f.axis,probe.side end
  probe.started=true
  t.walk={kind='step',dir=probe.dir}
  probe.steps,probe.dir=probe.steps+1,f.axis
  return p
end

-- The scout settles at its own station: out of every seen turret's reach + 8
-- and within 8 tiles of reach + 8 from the line, judged where the next walk
-- starts. Every such walk after the first back-out counts as one of the
-- side's steps. False when the scout must move but cannot.
local function align(t,probe,unit)
  local from=origin(probe,unit)
  local f=local_frame(t,probe,from)
  local own=station(t,f,(frame(f,from)))
  if not inside(t,from) and dist2(from,own)<=aligned^2 then return end
  local counted=probe.started
  if counted and probe.steps>=steps_per_side or not (standing(unit,own) and walkable(t,from,unit,own))
      or not near_side(t,probe,own) then return false end
  if counted then probe.steps=probe.steps+1 end
  probe.started=true
  t.walk={kind='align',counted=counted}
  return own
end

-- Back along the first side's stations to where the probe began.
local function walk_back(t,probe,unit)
  local p=probe.path[probe.back-1]
  if standing(unit,p) and walkable(t,origin(probe,unit),unit,p) then
    t.walk={kind='back',index=probe.back-1}
    return point(p)
  end
end

-- The walk on along the line: settling at the station first, then the next
-- step; when a side is over, back past the probe's start to the other side.
local function advance(t,probe,unit)
  if probe.back then return walk_back(t,probe,unit) end
  local p=align(t,probe,unit)
  if p==nil then p=next_step(t,probe,unit) end
  if p then return p end
  if probe.switched then return end
  probe.switched,probe.side,probe.steps,probe.dir=true,-probe.side,0,{x=-probe.dir.x,y=-probe.dir.y}
  probe.views={}
  view(probe,unit.position)
  if #probe.path>1 then
    probe.back=#probe.path
    return walk_back(t,probe,unit)
  end
  probe.at=nil
  p=align(t,probe,unit)
  if p==nil then p=next_step(t,probe,unit) end
  return p or nil
end

-- A stretch the probe filed on either side, with ground at its middle, is
-- one to look through: the scout saw it when it filed it, and may have
-- fallen behind it or walked on to the other side since. One the trail looked
-- through on its way is none.
local function lookable(t,w)
  local filed=w.span>0 and t.filed and t.filed[w.id]
  return filed and filed.ground and not filed.looked
end

-- The first filed stretch the scout can walk to from outside every seen
-- turret's reach + 8, keeping it on the straight way from the planned start
-- and from where it stands.
local function look_target(notes,t,unit,from)
  if inside(t,from) then return end
  for _,w in ipairs(notes.weak_points) do
    if lookable(t,w) and clear(t,from,w.position) and clear(t,unit.position,w.position,true) then return w end
  end
end

-- The next perimeter point. The scout backs out of a seen turret's reach + 8,
-- looks through the first open stretch it can reach, or walks on along the
-- line: at most 8 walks to a side, then back past its start to the other
-- side. Nil when the probe is over; the reason says whether it found a weak
-- point. With the budget spent the probe is over, unless a look walk is open
-- and the trip has had fewer than its extensions: the reason is then
-- 'look_extension', and the trip notes record how many were granted and the
-- tick of the last. A trip of a 0.20 save holds the tick of its only one.
function trail.perimeter_step(notes,unit,tick,over,extensions)
  local t=notes.trail
  prune(t)
  local probe=t.perimeter
  if not probe then
    probe=enter(t,unit)
    if not probe then return nil,'blocked' end
    view(probe,unit.position)
    t.perimeter=probe
  end
  notes.weak_points=notes.weak_points or {}
  local from=origin(probe,unit)
  local f=local_frame(t,probe,from)
  if not probe.looked then sweep(notes,probe,f.anchor,unit,tick) end
  survey(notes,unit)
  local result=#notes.weak_points>0 and 'weak_point' or 'perimeter'
  if probe.looked then return nil,over and 'budget' or result end
  local w=look_target(notes,t,unit,from)
  local granted=t.extensions or t.extended and 1 or 0
  if over and (not w or granted>=extensions) then return nil,'budget' end
  if w then
    t.walk={kind='look'}
    if not over then return point(w.position),result end
    t.extensions,t.extended=granted+1,tick
    return point(w.position),'look_extension'
  end
  return advance(t,probe,unit) or nil,result
end

-- The straight way from a to b keeps reach + 8 tiles from every seen turret.
local function open_way(turrets,a,b)
  for _,turret in ipairs(turrets) do
    if segment_gap2(a,b,turret.position)<cover_radius(turret,weak_margin)^2-slack then return false end
  end
  return true
end

-- At delivery each card of the trip that lies on the far side of a stretch
-- the trip filed is tied to that weak point when the straight way from its
-- middle to the card keeps reach + 8 tiles from every turret in the trip's
-- caution list (the 64 newest it saw), wherever the scout stood when it saw
-- the card: the nearest such weak point (ties: the lower id). Cards on the
-- scout's own side are never tied. A filed gap the trail was still on its way
-- to counts like one the trip filed.
function trail.tie(notes)
  local t=notes.trail
  local filed=t and t.filed
  if not filed then return end
  local gaps={t.revisit}
  for _,w in ipairs(notes.weak_points or {}) do gaps[#gaps+1]=w end
  for _,card in ipairs(notes.cards) do
    local best,room
    for _,w in ipairs(gaps) do
      local line=w.span>0 and filed[w.id]
      local d={x=card.position.x-w.position.x,y=card.position.y-w.position.y}
      if line and dot(d,line.far)>0 and open_way(t.turrets,w.position,card.position) then
        local d2=dot(d,d)
        if not best or d2<room or d2==room and w.id<best.id then best,room=w,d2 end
      end
    end
    if best then card.weak_point={id=best.id,position=point(best.position),seen=best.seen} end
  end
end

-- The walk in flight ends. An arrival completes it: a station of the first
-- side joins the way back, and back where the probe began the scout's trail
-- forgets the first side, so the return does not walk it again; the other
-- side starts from where the scout stands. A walk that reached its point
-- leaves its station as the start of the next one. A leg that was given up
-- leaves its end among the failed ones, at most one per leg of the trip. A walk
-- cancelled by the re-check counts for nothing.
local function settle(t,arrived,position,reached)
  local walk,probe=t.walk,t.perimeter
  t.walk=nil
  if not walk then return end
  if probe then probe.at=reached and point(t.goal) or nil end
  if arrived then
    if walk.kind=='leg' and not reached then
      t.failed=t.failed or {}
      t.failed[#t.failed+1]=point(t.goal)
    elseif walk.kind=='look' then probe.looked=true
    elseif walk.kind=='step' and not probe.switched then probe.path[#probe.path+1]=point(probe.at or position)
    elseif walk.kind=='back' then
      probe.back=walk.index
      if walk.index==1 then
        for i=#t.legs,probe.mark+1,-1 do t.legs[i]=nil end
        probe.back,probe.dir,probe.at=nil,{x=-probe.start_dir.x,y=-probe.start_dir.y},nil
      end
    end
  elseif walk.kind=='leg' then t.flat,t.out,t.shores=walk.flat,t.out-1,walk.shores or t.shores
  elseif walk.kind=='step' then probe.steps,probe.dir=probe.steps-1,walk.dir
  elseif walk.kind=='align' and walk.counted then probe.steps=probe.steps-1 end
end

-- The way home is measured from where the scout stands, to the nest it goes to.
local function measure(op,unit)
  local t=op.field_notes.trail
  local h=t.homing or {changes=0}
  t.homing=h
  h.nest,h.best,h.walks=op.nest.unit_number,math.sqrt(dist2(unit.position,op.nest.position)),0
end

-- The nest a party goes home to: the nearest living member of its base outside
-- the actual reach of every turret it knows, or without one the nearest. A trail
-- keeps its choice on the whole way home, unless another becomes safer, or it is
-- to choose anew. Members its way home failed to reach are left out, until all
-- have failed. A party without a trail walks straight home: a member it reaches
-- through no known reach comes first.
function trail.answer(s,op,unit,anew)
  local notes=op.field_notes
  local t=notes.trail
  local h=t and t.homing
  local turrets=(t or notes.caution or {}).turrets or {}
  local homes=bases.homes(s,bases.get(s,op.base),unit)
  local safe=false
  for _,row in ipairs(homes) do
    row.outside=true
    for _,turret in ipairs(turrets) do
      if dist2(turret.position,row.position)<(turret.actual or turret.reach)^2-slack then row.outside=false break end
    end
    safe=safe or row.outside
  end
  local function choose(test)
    for _,row in ipairs(homes) do
      if (row.outside or not safe) and (not test or test(row)) then return row.nest end
    end
  end
  local function untried(row) return not (h and h.failed and h.failed[row.id]) end
  local nest
  if not t then
    local here=unit.position
    nest=choose(function(row) return trail.exposure(turrets,{here,row.position})==0 end)
  elseif h and not anew and h.nest==op.nest.unit_number then
    nest=choose(function(row) return row.id==h.nest and untried(row) end)
  end
  nest=nest or choose(untried)
  if not nest and h then
    h.failed=nil
    nest=choose()
  end
  op.nest=nest or op.nest
  if t and not (h and h.nest==op.nest.unit_number) then measure(op,unit) end
end

-- A walk of the way home has ended. The trip keeps the nearest the scout has
-- been to its nest, and three walks in a row that bring it less than 4 tiles
-- nearer change the way home (spec 5.8). First the go-around turns to the other
-- side, once. Then the scout makes straight for the member nearest to it. If that
-- fails too it goes to the next one, and so on, with half its margin from the
-- turrets. A trail point with a clear way still comes first: the scout knows
-- that ground, each point is offered once, and the ground on the straight way
-- may hold turrets it has not seen.
local function progress(s,op,unit)
  local h=op.field_notes.trail.homing
  if not h or h.nest~=op.nest.unit_number or math.sqrt(dist2(unit.position,op.nest.position))<=h.best-home_gain then
    return measure(op,unit)
  end
  h.walks=h.walks+1
  if h.walks<home_walks then return end
  h.changes,h.walks=h.changes+1,0
  if h.changes>=3 then
    h.failed=h.failed or {}
    h.failed[h.nest]=true
  end
  if h.changes>=2 then trail.answer(s,op,unit,true) end
end

-- The next point on the way home: the newest trail point, then the nest,
-- that the scout does not already stand at, that lies outside what the trip
-- keeps from every seen turret (kept) and that a straight walk reaches without
-- coming nearer; a scout nearer already takes a walk that never comes closer
-- than where it stands. Without such a point (R95) a scout too near backs out,
-- and any other goes around: a walk toward its next point home (the newest
-- trail point ahead that it does not stand at, else the nest), turned as a
-- trail leg turns, a leg long or, closer in, a perimeter step long; from its
-- end it chooses again. A straight walk to a point too near could cross a
-- turret's reach. With no way at all the scout stands where it is and judges
-- again on the next update. After the first change of its way home
-- (progress) the go-around tries its other side first, and after the second it
-- heads for the nest and no longer for a trail point.
local function homeward(s,op,unit)
  trail.answer(s,op,unit)
  local notes=op.field_notes
  local t=notes.trail
  local here,home=unit.position,op.nest.position
  local retreat=inside(t,here)
  for i=t.back-1,0,-1 do
    local p=i>0 and t.legs[i] or home
    if (i==0 or dist2(here,p)>passed^2 and not inside(t,p)) and clear(t,here,p,retreat,i<1 and home) then
      t.back,t.home=i,point(p)
      if i<1 then notes.stage='home' end
      return {position=point(p)}
    end
  end
  local way
  if retreat then way=back_out(t,unit)
  else
    local next_point=home
    for i=changes(t)>=2 and 0 or t.back-1,1,-1 do
      if dist2(here,t.legs[i])>passed^2 then next_point=t.legs[i] break end
    end
    local side=changes(t)>=1 and -1 or 1
    local heading=math.deg(math.atan2(next_point.y-here.y,next_point.x-here.x))
    for _,length in ipairs{leg,step} do
      for _,turn in ipairs(turns) do
        local p=toward(here,heading+side*turn,length)
        if ground(unit,p) and clear(t,here,p) then way=p break end
      end
      if way then break end
    end
  end
  t.home=way or point(here)
  return {position=point(t.home)}
end

-- The walk home in flight is still acceptable from where the scout stands.
local function home_clear(t,unit,goal,home)
  return clear(t,unit.position,goal,inside(t,unit.position),home)
end

-- A trail ends once, for its first reason: turned home for one of its own, out
-- of time or with its carrier lost on the way out. The funnel counts the ends
-- (spec 5.9.5). A line it probed to the end is a perimeter done, whether or not
-- it found a weak point, and a scan too full to judge a way from blocks it.
local ends={budget='budget',no_gain='no_gain',blocked='blocked',blind='blocked',perimeter='perimeter_done',weak_point='perimeter_done',
  objective='unguarded_target',hit='hit',water='water',lost='lost',timeout='timeout'}
function trail.finish(op,reason)
  local t=op.field_notes.trail
  if t.ended then return end
  t.ended=reason
  funnel.count('trail_end_'..ends[reason],1,op.spec.kind)
end

-- The scout turns back along its own trail and remembers why. Where it turns
-- is the trail's last endpoint.
function trail.return_home(s,op,unit,reason)
  local notes=op.field_notes
  local t=notes.trail
  local last=t.legs[#t.legs]
  if not last or dist2(unit.position,last)>passed^2 and not inside(t,unit.position) then t.legs[#t.legs+1]=point(unit.position) end
  trail.finish(op,reason)
  notes.stage,t.back,t.leaving='back',#t.legs+1,nil
  return homeward(s,op,unit)
end

-- On the walk to the nest the scout keeps judging its way from where it
-- stands (R95). A way no longer clear turns it back to choosing among its
-- trail points, where only the nest is left.
function trail.guard_home(s,op,unit)
  local notes=op.field_notes
  local t=notes.trail
  local nest=op.nest.unit_number
  trail.answer(s,op,unit)
  if nest==op.nest.unit_number then
    if home_clear(t,unit,op.nest.position,op.nest.position) then return end
    progress(s,op,unit)
  end
  notes.stage,t.back='back',1
  return homeward(s,op,unit)
end

-- The walk home along the trail would end the mission budget: the deadline
-- less a 600-tick reserve. The party walks at its group pace.
local function spent(op,t,unit,tick)
  local path={unit.position}
  for i=#t.legs,1,-1 do path[#path+1]=t.legs[i] end
  path[#path+1]=op.origin
  return tick+deadlines.length(path)/deadlines.pace(op.group.members)*return_slack+return_margin>=op.deadline-reserve
end

-- One step of a trail scout, after intelligence has filed what it sees. Out
-- and home it judges its walk from where it stands at every update (R95):
-- the engine walks a group up to 12 tiles off the straight way a check
-- approved and a unit up to 10 tiles off its group (2.1.25 megabase), so a
-- walk approved at its start is no guarantee. A walk no longer acceptable,
-- or on the way out a spent budget (judged every 60 ticks), ends where the
-- scout stands. A defended line turns the trail into a perimeter probe; once
-- a turret of it turned out to be gone, the trail goes on if it now can, and
-- with none left the probe is over. The first damage turns it home at once.
function trail.step(s,op,unit,tick,arrived,rules)
  local notes=op.field_notes
  local t=notes.trail
  if notes.stage=='back' then
    if arrived or not home_clear(t,unit,t.home or t.legs[t.back]) then
      progress(s,op,unit)
      return homeward(s,op,unit)
    end
    return
  end
  t.leaving=t.leaving and inside(t,unit.position) or nil
  if notes.hit then return trail.return_home(s,op,unit,'hit') end
  if not arrived then
    if (work.phase(tick)~=2 or not spent(op,t,unit,tick)) and clear(t,unit.position,t.goal,t.perimeter~=nil) then return end
  end
  settle(t,arrived,unit.position,arrived and not notes.stop)
  t.legs[#t.legs+1]=point(unit.position)
  -- A spent budget turns the scout home, but a perimeter probe first checks
  -- for a look walk the trip may extend its budget for.
  local over=spent(op,t,unit,tick)
  if #t.turrets==0 then t.perimeter=nil end
  if over and not t.perimeter then return trail.return_home(s,op,unit,'budget') end
  local p,reason,ahead
  if not t.perimeter or t.reopened and not over then
    p,reason,ahead=trail.plan_leg(notes,unit)
    if p then t.perimeter=nil end
    if ahead then t.water={position=ahead,seen=tick} end
  end
  t.reopened=nil
  local look=look_extensions[rules.difficulty]
  if not p and (t.perimeter or reason=='blocked') then
    p,reason=trail.perimeter_step(notes,unit,tick,over,look and look.times or 0)
  end
  if not p then return trail.return_home(s,op,unit,reason) end
  if reason=='look_extension' then
    op.deadline=op.deadline+look.ticks
    funnel.count('look_extensions',1,op.spec.kind)
  end
  t.goal=p
  return {position=point(p)}
end

return trail
