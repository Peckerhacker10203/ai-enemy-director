local weapons=require('compat.weapons')
-- The path check through a witnessed wall opening (corridor.validated). The
-- crossing of a paid group through an opening and the reinforcement of
-- another through a shared or second opening retired with the raids (spec
-- 5.2.12).
local corridor={}

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

local function depth(r,p)
  return (p[r.axis]-r.plane)*r.sign
end

local function crosses(r,a,b)
  local da,db=depth(r,a),depth(r,b)
  if da>0 or db<=0 then return false end
  local at=a[r.side]+(b[r.side]-a[r.side])*(-da)/(db-da)
  return at>r.low and at<r.high
end

local function coverage(guns,p)
  local n=0
  for _,gun in ipairs(guns) do
    if weapons.covers(gun,p) then
      n=n+1
      if n>=2 then break end
    end
  end
  return n
end

local function crossfire(guns,p)
  return coverage(guns,p)>=2
end

-- The engine's path through the opening r, checked against what the
-- witness sees: within its sight, crossing the wall line once through the
-- aperture, no longer than the planned leg + 6 tiles, never through the
-- crossfire of two guns (guns), ending at the stage point. Returns the path
-- sampled every 2 tiles, or nil.
function corridor.validated(r,path,guns)
  if not path or #path==0 or #path>64 then return end
  local a=r.start
  local crossed=depth(r,a)>0
  local length=0
  local samples={}
  for _,node in ipairs(path) do
    local p=node.position
    -- Checking endpoints of every segment suffices for a convex vision disk.
    if node.needs_destroy_to_reach or distance(r.observer or r.start,p)>r.radius^2 or
      (depth(r,a)>0 and depth(r,p)<=0) then return end
    if depth(r,a)<=0 and depth(r,p)>0 then
      if not crosses(r,a,p) then return end
      crossed=true
    end
    local span=math.sqrt(distance(a,p))
    length=length+span
    if length>r.length+6 then return end
    local n=math.max(1,math.ceil(span/2))
    for i=1,n do
      local q={x=a.x+(p.x-a.x)*i/n,y=a.y+(p.y-a.y)*i/n}
      if crossfire(guns,q) then return end
      samples[#samples+1]=q
    end
    a=p
  end
  if crossed and distance(a,r.stage)<=2^2 then return samples end
end

return corridor
