-- Staging points and approach corridors (spec 5.2.5). Seen turrets are the
-- base book's defense sightings that no survivor saw destroyed; a wave
-- stages out of their reach + 12 tiles and attacks from there.
--
-- * Direct: on the straight line from the base anchor to the goal, the point
--   nearest the goal that lies outside every seen reach + 12 (to a tile),
--   moved onto ground the wave's largest unit can stand on
--   (find_non_colliding_position, radius 8) in a generated chunk and still
--   outside reach + 12. Without such ground there is no direct staging.
-- * Flanks: the line's clear point rotated 60 degrees around the goal to the
--   left and to the right of a unit facing the goal from it (map y points
--   south), at the same stand-off distance, made standable the same way. A flank exists only on standable ground and when
--   its approach (anchor, flank, goal) enters fewer seen turrets' reach than
--   the direct approach, or when there is no direct staging point.
-- * A corridor is {staging=, path=, exposure=}.
local bases=require('field.bases')
local trail=require('field.trail')
-- P0 (2026-11-30): a hold renewed in stops of at most 600 ticks keeps every
-- member on both engines, so both engines hold long; no fallback is built.
local staging={HOLD_STRATEGY={['2.0']='long',['2.1']='long'},stand_off=12,search=8,flank=60}

local STAND_OFF,SEARCH,FLANK=staging.stand_off,staging.search,staging.flank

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

-- The point of the line from the goal back to the anchor, checked a tile
-- apart, nearest the goal outside every seen reach + 12; nil when none is.
local function clear_point(anchor,goal,seen)
  local dx,dy=anchor.x-goal.x,anchor.y-goal.y
  local length=math.sqrt(dx*dx+dy*dy)
  for d=0,math.floor(length) do
    local p=length==0 and {x=goal.x,y=goal.y} or {x=goal.x+dx*d/length,y=goal.y+dy*d/length}
    if clear(seen,p) then return p end
  end
end

-- The direct staging point (or nil) and the line's clear point.
local function direct(anchor,goal,unit_name,seen)
  local first=clear_point(anchor,goal,seen)
  if first then return standable(unit_name,first,seen),first end
end

local function rotate(goal,p,degrees)
  local r=math.rad(degrees)
  local x,y=p.x-goal.x,p.y-goal.y
  return {x=goal.x+x*math.cos(r)-y*math.sin(r),y=goal.y+x*math.sin(r)+y*math.cos(r)}
end

local function corridor(anchor,point,goal,seen)
  local path={anchor,point,goal}
  return {staging=point,path=path,exposure=trail.exposure(seen,path)}
end

-- The direct staging point toward the goal, or nil.
function staging.point(s,base_id,goal,unit_name,seen)
  local base=bases.get(s,base_id)
  return base and (direct(base.anchor,goal,unit_name,seen))
end

-- The direct, left and right corridors that exist.
function staging.corridors(s,base_id,goal,unit_name,seen)
  local base=bases.get(s,base_id)
  local result={}
  if not base then return result end
  local point,first=direct(base.anchor,goal,unit_name,seen)
  if not first then return result end
  if point then result.direct=corridor(base.anchor,point,goal,seen) end
  for _,side in ipairs{{'left',FLANK},{'right',-FLANK}} do
    local q=standable(unit_name,rotate(goal,first,side[2]),seen)
    if q then
      local c=corridor(base.anchor,q,goal,seen)
      if not result.direct or c.exposure<result.direct.exposure then result[side[1]]=c end
    end
  end
  return result
end

return staging
