local recovery={}
local facilities=require('compat.weapons').facility_roles

-- How heavily a hit of a Director attack counts for the rest after it
-- (budget.pressure).
function recovery.impact(target,damage,remaining)
  local facility=target.type=='radar' or facilities[target.type]
  if facility and remaining and remaining<=0 then return 3 end
  local health=target.max_health
  if health and health>0 and damage>=health*.35 then return 2 end
  return 1
end

return recovery
