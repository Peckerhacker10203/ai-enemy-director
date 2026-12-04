-- Staging points and approach corridors (spec 5.2.5). The caller names
-- the seen turrets: what the wave counts as standing (target_order.seen). A
-- wave stages out of their reach + 12 tiles and attacks from there.
--
-- * Direct: on the straight line from the base anchor to the goal, the point
--   nearest the goal that lies outside every seen reach + 12 (to a tile),
--   moved onto ground the wave's largest unit can stand on
--   (find_non_colliding_position, radius 8) in a generated chunk and still
--   outside reach + 12. Where that search finds no ground (the point lies in
--   a lake), it steps back along the line toward the base in 8-tile steps, at
--   most 16 steps and never past the base; with none there is no direct
--   staging point. A corridor search makes at most 1 + 16 + 2 position
--   searches (staging.searches).
-- * Traps (ruling T37-12): the staging point lies 12 tiles before the traps of the base
--   that the line enters, or as many as there are up to its anchor; one that reaches the
--   anchor moves none. A walk that enters one carries the slots lost there as exposure.
--   While the base knows of traps, the path to a flank leads by the direct staging point,
--   where the wave holds.
-- * Flanks: the point of the line outside every seen reach + 12 rotated 60 degrees
--   around the goal to the left and to the right of a unit facing the goal from it (map
--   y points south), made standable the same way. Where the line enters a trap, the
--   stand-off grows in 8-tile steps, at most to the direct one, up to the first outside
--   the traps from which the approach loses the fewest slots in them. Over 120 tiles
--   the steps are longer: at most 16 stand-offs are looked at on one side. So a trap far
--   before the goal does not make the way round it longer than it must be, and no
--   approach is longer than twice the straight line. A flank exists only on standable
--   ground and when its approach (anchor, flank, goal) is less exposed than the direct
--   one: it enters fewer seen turrets' reach, or as many with fewer tiles in traps; or
--   when there is no direct staging point.
-- * The way home (ruling T37-16) goes round by a flank of the same kind: the line from
--   the base to where the wave stands, rotated around the wave, up to its whole length.
--   Seen turrets count there as traps do.
-- * A corridor is {staging=, path=, exposure=, trapped=the tiles in traps}.
local bases=require('field.bases')
local trail=require('field.trail')
local traps=require('field.traps')
local exposure=require('field.walk_exposure')
local staging={stand_off=12,search=8,flank=60,step_back=8,steps=16}
staging.searches=1+staging.steps+2

local STAND_OFF,SEARCH,FLANK,STEP_BACK,STEPS=staging.stand_off,staging.search,staging.flank,staging.step_back,staging.steps
-- The stand-offs looked at for a flank on one side, at most.
local STAND_OFFS=16

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

local function clear(seen,p)
  for _,t in ipairs(seen) do
    if dist2(t.position,p)<(t.reach+STAND_OFF)^2 then return false end
  end
  return true
end

local function generated(surface,p)
  return surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
end

-- A standable, generated, clear position within 8 tiles of p, or nil.
local function standable(unit_name,p,seen)
  local surface=game.surfaces.nauvis
  local q=surface.find_non_colliding_position(unit_name,p,SEARCH,1)
  if q and generated(surface,q) and clear(seen,q) then return {x=q.x,y=q.y} end
end

-- The line from the goal back to the anchor: its length and the point d
-- tiles from the goal.
local function line(anchor,goal)
  local dx,dy=anchor.x-goal.x,anchor.y-goal.y
  local length=math.sqrt(dx*dx+dy*dy)
  return length,function(d)
    if length==0 then return {x=goal.x,y=goal.y} end
    return {x=goal.x+dx*d/length,y=goal.y+dy*d/length}
  end
end

-- The traps of the base that do not reach its anchor, each with the 12 tiles a wave
-- stages before it, or as many as the line's last tile before the anchor is away.
local function ahead(base)
  local list={}
  for _,c in ipairs(traps.circles(base.book)) do
    local d=math.sqrt(dist2(c.position,base.anchor))-1
    if d>c.reach then
      c.reach=math.min(d,c.reach+STAND_OFF)
      list[#list+1]=c
    end
  end
  return list
end

-- The direct staging point (or nil) and the distances from the goal of the line's clear
-- point, before every trap, and of its point outside every seen reach + 12 alone, both
-- checked a tile apart. From the clear point it steps back toward the base until a
-- search finds ground.
local function direct(base,goal,unit_name,seen)
  local anchor,shut=base.anchor,ahead(base)
  local length,at=line(anchor,goal)
  local near
  for d=0,math.floor(length) do
    local p=at(d)
    if clear(seen,p) then
      near=near or d
      if exposure.length(shut,{anchor,p})==0 then
        for step=0,STEPS do
          if d+step*STEP_BACK>length then break end
          local q=standable(unit_name,at(d+step*STEP_BACK),seen)
          if q then return q,d,near end
        end
        return nil,d,near
      end
    end
  end
end

local function rotate(goal,p,degrees)
  local r=math.rad(degrees)
  local x,y=p.x-goal.x,p.y-goal.y
  return {x=goal.x+x*math.cos(r)-y*math.sin(r),y=goal.y+x*math.sin(r)+y*math.cos(r)}
end

-- The path from the base by the point to the goal, or on from where the wave holds.
local function way(base,holds,p,goal)
  return holds and {base.anchor,holds,p,goal} or {base.anchor,p,goal}
end

-- The point beside the goal, the degrees round it, for at most 16 stand-offs from the
-- nearer to the farther, with the fewest slots lost in traps and, given the turrets that
-- fire on the way, the fewest of those; then with the fewest tiles in traps.
local function beside(base,goal,degrees,near,far,seen,holds,fire)
  local _,at=line(base.anchor,goal)
  local best,least,fewest
  local last=math.min(STAND_OFFS-1,math.floor((far-near)/STEP_BACK))
  local step=last<STAND_OFFS-1 and STEP_BACK or (far-near)/last
  for i=0,last do
    local p=rotate(goal,at(near+i*step),degrees)
    if clear(seen,p) then
      local path=way(base,holds,p,goal)
      local lost,trapped=traps.exposure(base.book,path)
      local firing=(not best or lost<=least) and trail.near_walk(fire or {},path,0,best and least-lost)
      if firing then
        lost=lost+#firing
        if not best or lost<least or trapped<fewest then best,least,fewest=p,lost,trapped end
        if lost==0 and trapped==0 then break end
      end
    end
  end
  return best or rotate(goal,at(far),degrees)
end

-- The exposure of the walk along the path, and its tiles in traps of the base.
function staging.exposure(base,path,seen)
  local lost,trapped=traps.exposure(base.book,path)
  return trail.exposure(seen,path)+lost,trapped
end

local function corridor(base,point,goal,seen,holds)
  local path=way(base,holds,point,goal)
  local exposed,trapped=staging.exposure(base,path,seen)
  return {staging=point,path=path,exposure=exposed,trapped=trapped}
end

-- True when the one corridor is less exposed than the other.
function staging.safer(a,b)
  if a.exposure~=b.exposure then return a.exposure<b.exposure end
  return a.trapped<b.trapped
end

-- The direct staging point toward the goal, or nil.
function staging.point(s,base_id,goal,unit_name,seen)
  local base=bases.get(s,base_id)
  return base and (direct(base,goal,unit_name,seen))
end

-- The direct, left and right corridors that exist.
function staging.corridors(s,base_id,goal,unit_name,seen)
  local base=bases.get(s,base_id)
  local result={}
  if not base then return result end
  local point,far,near=direct(base,goal,unit_name,seen)
  if not far then return result end
  if point then result.direct=corridor(base,point,goal,seen) end
  local holds=(base.book.traps or {})[1] and point
  for _,side in ipairs{{'left',FLANK},{'right',-FLANK}} do
    local q=standable(unit_name,beside(base,goal,side[2],near,far,seen,holds),seen)
    if q then
      local c=corridor(base,q,goal,seen,holds)
      if not result.direct or staging.safer(c,result.direct) then result[side[1]]=c end
    end
  end
  return result
end

-- The corridor on which a wave at the point gets home round what lies on the straight
-- way, the less exposed of the two flanks (ties to the left), or nil: the straight way is
-- free, or no flank is less exposed. Two position searches at most.
function staging.around(base,from,unit_name,seen)
  local best={exposure=(staging.exposure(base,{base.anchor,from},seen))}
  if best.exposure==0 then return end
  local length=line(base.anchor,from)
  for _,degrees in ipairs{FLANK,-FLANK} do
    local p=beside(base,from,degrees,STEP_BACK,length,seen,nil,seen)
    local q=standable(unit_name,p,seen)
    local c=q and corridor(base,q,from,seen)
    if c and c.exposure<best.exposure then best=c end
  end
  return best.staging and best
end

return staging
