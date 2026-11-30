-- Decisions on a wave (spec 5.2.9). Each has a deterministic default; Task 24
-- puts the model questions behind the same calls.
local orders=require('campaign.wave_orders')
local decisions={}

-- At its staging point: the default target, a hold only while the wave is
-- below its target size and before its hold deadline, and the default plan
-- (steps nil when no corridor leads to the target).
function decisions.at_staging(s,wave,tick)
  local hold=wave.target_slots~=nil and wave.slots<wave.target_slots and tick<wave.hold_deadline
  return {target=wave.target,hold=hold,steps=orders.plan_default(s,wave,tick)}
end

return decisions
