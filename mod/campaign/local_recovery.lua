local recovery={}
local facilities=require('compat.weapons').facility_roles

function recovery.impact(target,damage,remaining)
  if target.type=='unit-spawner' then return 0 end
  local facility=target.type=='radar' or facilities[target.type]
  if facility and remaining and remaining<=0 then return 3 end
  local health=target.max_health
  if health and health>0 and damage>=health*.35 then return 2 end
  return 1
end

function recovery.loss(s,target,tick,duration)
  local facility=target.type=='radar' or facilities[target.type]
  if not facility and not (target.prototype and target.prototype.is_building) then return end
  local locations=s.repair_windows or {}
  s.repair_windows=locations
  for i=#locations,1,-1 do
    if locations[i].expires<=tick then table.remove(locations,i) end
  end
  local p,world=target.position,target.surface.index
  for _,place in ipairs(locations) do
    if place.surface==world and (place.x-p.x)^2+(place.y-p.y)^2<=24^2 then
      -- Repeated local losses qualify even when a modded building has no known role.
      if place.pending and place.target~=nil and place.target==target.unit_number then return end
      place.pending=nil
      place.expires=math.max(place.expires,tick+duration)
      return
    end
  end
  if #locations>=32 then table.remove(locations,1) end
  locations[#locations+1]={x=p.x,y=p.y,surface=world,target=target.unit_number,pending=not facility,
    expires=tick+(facility and duration or math.min(duration,600))}
end

function recovery.open(s,target,tick)
  for _,place in ipairs(s.repair_windows or {}) do
    if not place.pending and place.expires>tick and place.surface==target.surface.index then
      local x,y=target.position.x-place.x,target.position.y-place.y
      if x*x+y*y<=48*48 then return false end
    end
  end
  return true
end

return recovery
