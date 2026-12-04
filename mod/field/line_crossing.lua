-- Where a party crossed a defense line (rulings T37-11 and T37-12). It is behind the line
-- once it stands on the other side of it than it came from, and came through a hole when it
-- crossed there: between the next wall, gate or turret still standing on either side of
-- the hole, or at most 6 tiles beside.
--
-- * The track is the party's places from where it set out, at least 2 tiles apart, 64 at
--   most. Above that the place goes that the track bends least without, so it keeps its
--   shape, however long it is.
-- * The line runs through the hole as the walls, gates and turrets lie that stand within
--   12 tiles of it, else within 38 (their main axis). Where nothing is left of it, or
--   what is has no direction, it lies across the way to the hole, and the hole is as wide
--   as it is known to be. There only the way since the party was sent counts (track.from,
--   the place it left): what it walked past before is a razed place behind it.
-- * The line ends where nothing stands any more. Who goes round its end, or round a corner,
--   crosses no line there, only its extension. So the side a party came from is the one it
--   first crossed the line from.
local contacts=require('field.contact_map')
local exposure=require('field.walk_exposure')
-- reach: how far beside the hole a party comes in through it, which is also how near
-- another hole counts as the same breach (breach.near). off: how far beside the hole it
-- crosses the line at all: through such another one. view: what is seen of the line, 8
-- tiles more.
local crossing={step=2,limit=64,reach=24,near=12,beside=6,behind=3}
crossing.off=crossing.reach+crossing.beside
crossing.view=crossing.off+8

local STEP,LIMIT,REACH,NEAR,BESIDE,BEHIND=crossing.step,crossing.limit,crossing.reach,crossing.near,crossing.beside,crossing.behind
local OFF,VIEW=crossing.off,crossing.view
local LINE={'turret','ammo-turret','electric-turret','fluid-turret','wall','gate'}

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- How far, squared, the place between two others lies from the walk without it.
local function bend(track,i)
  if i>1 and i<#track then track[i].bend=exposure.dist2(track[i],track[i-1],track[i+1]) end
end

-- Adds the place to the track. True when the party moved.
function crossing.note(track,p)
  local last=track[#track]
  if last and dist2(last,p)<STEP^2 then return false end
  track[#track+1]={x=p.x,y=p.y}
  bend(track,#track-1)
  if #track>LIMIT then
    local drop=2
    for i=3,#track-1 do
      if track[i].bend<track[drop].bend then drop=i end
    end
    table.remove(track,drop)
    bend(track,drop-1)
    bend(track,drop)
  end
  return true
end

-- The same track for a party that splits off.
function crossing.copy(track)
  local own={}
  for i,q in ipairs(track) do own[i]={x=q.x,y=q.y,bend=q.bend} end
  return own
end

-- The direction of the points' main axis, or nil: fewer than two, or no direction.
local function axis(list)
  if #list<2 then return end
  local x,y=0,0
  for _,q in ipairs(list) do x,y=x+q.x,y+q.y end
  x,y=x/#list,y/#list
  local xx,yy,xy=0,0,0
  for _,q in ipairs(list) do
    xx,yy,xy=xx+(q.x-x)^2,yy+(q.y-y)^2,xy+(q.x-x)*(q.y-y)
  end
  if 2*math.sqrt((xx-yy)^2+4*xy^2)<xx+yy then return end
  local angle=math.atan2(2*xy,xx-yy)/2
  return {x=math.cos(angle),y=math.sin(angle)}
end

-- What stands of the line around the hole: the points in view, relative to it, and those
-- within 12 tiles.
local function standing(p)
  local list,near={},{}
  for _,e in ipairs(game.surfaces.nauvis.find_entities_filtered{position=p,radius=VIEW,type=LINE}) do
    if contacts.player_defense(e) then
      local q={x=e.position.x-p.x,y=e.position.y-p.y}
      list[#list+1]=q
      if q.x^2+q.y^2<=NEAR^2 then near[#near+1]=q end
    end
  end
  return list,near
end

-- Where the party came to the hole from: its last place more than 24 tiles from it before
-- it was nearest, else its first.
local function approach(track,p)
  local index,off=1
  for i=1,#track-1 do
    local d=exposure.dist2(p,track[i],track[i+1])
    if not off or d<off then index,off=i,d end
  end
  for i=index,1,-1 do
    if dist2(track[i],p)>REACH^2 then return track[i] end
  end
  return track[1]
end

-- The direction of the line through the hole and the edges of the hole along it. The
-- edges are infinite where nothing stands in view.
local function line(p,width,track)
  local list,near=standing(p)
  local u=axis(near) or axis(list)
  if not u then
    local from=approach(track,p)
    local length=math.sqrt(dist2(from,p))
    if length==0 then return end
    return {x=-(p.y-from.y)/length,y=(p.x-from.x)/length},-width/2,width/2
  end
  local low,high=-math.huge,math.huge
  for _,q in ipairs(list) do
    local along=q.x*u.x+q.y*u.y
    if math.abs(q.y*u.x-q.x*u.y)<=BEHIND then
      if along<0 then low=math.max(low,along) else high=math.min(high,along) end
    end
  end
  return u,low,high,list
end

-- The line goes on past the place along it, on the side it lies of the hole.
local function between(list,u,place)
  for _,q in ipairs(list or {}) do
    if math.abs(q.y*u.x-q.x*u.y)<=BEHIND and (q.x*u.x+q.y*u.y-place)*place>0 then return true end
  end
  return false
end

-- How the track crossed the line the hole {position, width} lies in: 'through' the hole,
-- or 'beside' it through the same line, where some other hole must be, with the place;
-- nil when the party does not stand more than 3 tiles behind it, or went round its end.
-- The last crossing decides.
function crossing.of(track,hole)
  local p=hole.position
  local u,low,high,list=line(p,hole.width or 0,track)
  if not u then return end
  local function side(q) return (q.y-p.y)*u.x-(q.x-p.x)*u.y end
  local now=side(track[#track])
  if math.abs(now)<=BEHIND or not list and track.from and side(track.from)*now>0 then return end
  -- The side the party is on, the one it first crossed the line from, and its last crossing.
  local at,from,how,place=side(track[1])
  for i=2,#track do
    local a,b=track[i-1],track[i]
    local da,db=side(a),side(b)
    if at*db<0 then
      local t=da/(da-db)
      place={x=a.x+(b.x-a.x)*t,y=a.y+(b.y-a.y)*t}
      local along=(place.x-p.x)*u.x+(place.y-p.y)*u.y
      how=math.abs(along)<=REACH and along>=low-BESIDE and along<=high+BESIDE and 'through'
        or math.abs(along)<=OFF and between(list,u,along) and 'beside' or nil
      if how then from=from or at end
    end
    if db~=0 then at=db end
  end
  if how and from*now<0 then return how,place end
end

return crossing
