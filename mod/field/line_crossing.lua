-- Where a party crossed a defense line (rulings T37-11 and T37-12). It is behind the line
-- once it stands on the other side of it than before, and came through a hole when it
-- crossed there: between the next wall, gate or turret still standing on either side of
-- the hole, or at most 6 tiles beside.
--
-- * The track is the party's places, at least 2 tiles apart, oldest first: 64 at most,
--   and the first always stays. It tells the side the party came from.
-- * The line runs through the hole as the walls, gates and turrets lie that stand within
--   12 tiles of it, else within 24 (their main axis). Where nothing is left of it, or
--   what is has no direction, it lies across the way to the hole, and the hole is as wide
--   as it is known to be.
local contacts=require('field.contact_map')
local crossing={step=2,limit=64,reach=24,near=12,beside=6,behind=3}

local STEP,LIMIT,REACH,NEAR,BESIDE,BEHIND=crossing.step,crossing.limit,crossing.reach,crossing.near,crossing.beside,crossing.behind
local LINE={'turret','ammo-turret','electric-turret','fluid-turret','wall','gate'}

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- Adds the place to the track. True when the party moved.
function crossing.note(track,p)
  local last=track[#track]
  if last and dist2(last,p)<STEP^2 then return false end
  track[#track+1]={x=p.x,y=p.y}
  if #track>LIMIT then table.remove(track,2) end
  return true
end

-- Nothing lies near the track: only the last place is kept.
function crossing.cut(track)
  track[1]=track[#track]
  for i=#track,2,-1 do track[i]=nil end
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

-- What stands of the line around the hole: the points within 24 tiles of it, relative to
-- it, and those within 12.
local function standing(p)
  local list,near={},{}
  for _,e in ipairs(game.surfaces.nauvis.find_entities_filtered{position=p,radius=REACH,type=LINE}) do
    if contacts.player_defense(e) then
      local q={x=e.position.x-p.x,y=e.position.y-p.y}
      list[#list+1]=q
      if q.x^2+q.y^2<=NEAR^2 then near[#near+1]=q end
    end
  end
  return list,near
end

-- The direction of the line through the hole and the edges of the hole along it. The
-- edges are infinite where nothing stands within 24 tiles.
local function line(p,width,from)
  local list,near=standing(p)
  local u=axis(near) or axis(list)
  if not u then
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
function crossing.of(track,hole)
  local p,last=hole.position,track[#track]
  local u,low,high,list=line(p,hole.width or 0,track[1])
  if not u then return end
  local function side(q) return (q.y-p.y)*u.x-(q.x-p.x)*u.y end
  local now=side(last)
  if side(track[1])*now>0 or math.abs(now)<=BEHIND then return end
  for i=#track-1,1,-1 do
    local a,b=track[i],track[i+1]
    local da,db=side(a),side(b)
    if da*now<=0 then
      local t=da/(da-db)
      local q={x=a.x+(b.x-a.x)*t,y=a.y+(b.y-a.y)*t}
      local along=(q.x-p.x)*u.x+(q.y-p.y)*u.y
      if math.abs(along)>REACH then return end
      if along>=low-BESIDE and along<=high+BESIDE then return 'through',q end
      return between(list,u,along) and 'beside' or nil,q
    end
  end
end

return crossing
