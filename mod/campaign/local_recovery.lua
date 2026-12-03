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

return recovery
