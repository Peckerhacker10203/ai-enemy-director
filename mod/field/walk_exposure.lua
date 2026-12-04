-- How much of a walk lies inside seen turret reach (spec 5.2.14 point 4,
-- 5.2.6 widening): the exact length of a polyline inside the union of the
-- turrets' reach circles, each tile counted once however many reaches
-- overlap there; and how far a place lies from a walk. Pure arithmetic over ordered
-- lists.
local exposure={}

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

-- The squared distance from p to the straight walk a-b.
function exposure.dist2(p,a,b)
  local dx,dy=b.x-a.x,b.y-a.y
  local length=dx*dx+dy*dy
  local t=length>0 and math.max(0,math.min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/length)) or 0
  return (p.x-(a.x+t*dx))^2+(p.y-(a.y+t*dy))^2
end

-- The part of the stretch a-b inside the turret's reach, as fractions of the
-- stretch; nil when none is, or the stretch has no length.
local function inside(t,a,b)
  local dx,dy=b.x-a.x,b.y-a.y
  local square=dx*dx+dy*dy
  local fx,fy=a.x-t.position.x,a.y-t.position.y
  local half=fx*dx+fy*dy
  local disc=half*half-square*(fx*fx+fy*fy-t.reach^2)
  if disc<=0 then return end
  local root=math.sqrt(disc)
  local from,to=math.max(0,(-half-root)/square),math.min(1,(-half+root)/square)
  if to>from then return from,to end
end

-- The length of the walk along the path inside any turret's reach, each
-- tile once. Turrets are {position, reach}.
function exposure.length(turrets,path)
  local total=0
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local spans={}
    for _,t in ipairs(turrets) do
      local from,to=inside(t,a,b)
      if from then spans[#spans+1]={from,to} end
    end
    table.sort(spans,function(p,q) return p[1]<q[1] or (p[1]==q[1] and p[2]<q[2]) end)
    local reached,length=0,0
    for _,span in ipairs(spans) do
      local from=math.max(span[1],reached)
      if span[2]>from then
        length=length+span[2]-from
        reached=span[2]
      end
    end
    total=total+length*dist(a,b)
  end
  return total
end

-- The same for one turret.
function exposure.within(t,path)
  local total=0
  for i=1,#path-1 do
    local from,to=inside(t,path[i],path[i+1])
    if from then total=total+(to-from)*dist(path[i],path[i+1]) end
  end
  return total
end

-- How far along the path the walk first enters the turret's reach; nil when
-- it never does.
function exposure.entry(t,path)
  local walked=0
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local from=inside(t,a,b)
    if from then return walked+from*dist(a,b) end
    walked=walked+dist(a,b)
  end
end

return exposure
