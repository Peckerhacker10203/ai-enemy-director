-- How much of a walk lies inside seen turret reach (spec 5.2.14 point 4,
-- 5.2.6 widening): the exact length of a polyline inside the union of the
-- turrets' reach circles, each tile counted once however many reaches
-- overlap there. Pure arithmetic over ordered lists.
local exposure={}

-- The length of the walk along the path inside any turret's reach, each
-- tile once. Turrets are {position, reach}.
function exposure.length(turrets,path)
  local total=0
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    local square=dx*dx+dy*dy
    if square>0 then
      local spans={}
      for _,t in ipairs(turrets) do
        local fx,fy=a.x-t.position.x,a.y-t.position.y
        local half=fx*dx+fy*dy
        local disc=half*half-square*(fx*fx+fy*fy-t.reach^2)
        if disc>0 then
          local root=math.sqrt(disc)
          local from,to=math.max(0,(-half-root)/square),math.min(1,(-half+root)/square)
          if to>from then spans[#spans+1]={from,to} end
        end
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
      total=total+length*math.sqrt(square)
    end
  end
  return total
end

return exposure
