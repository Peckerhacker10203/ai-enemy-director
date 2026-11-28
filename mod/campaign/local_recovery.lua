local recovery={}
local facilities={radar=true,['mining-drill']=true,boiler=true,generator=true,['electric-pole']=true}

function recovery.loss(s,target,tick,duration)
  if not facilities[target.type] then return end
  local locations=s.repair_windows or {}
  s.repair_windows=locations
  for i=#locations,1,-1 do
    if locations[i].expires<=tick then table.remove(locations,i) end
  end
  if #locations>=32 then table.remove(locations,1) end
  locations[#locations+1]={x=target.position.x,y=target.position.y,surface=target.surface.index,expires=tick+duration}
end

function recovery.open(s,target,tick)
  for _,place in ipairs(s.repair_windows or {}) do
    if place.expires>tick and place.surface==target.surface.index then
      local x,y=target.position.x-place.x,target.position.y-place.y
      if x*x+y*y<=48*48 then return false end
    end
  end
  return true
end

return recovery
