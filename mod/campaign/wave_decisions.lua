-- Decisions on a wave (spec 5.2.9). Each has a deterministic default; Task 24
-- puts the model questions behind the same calls.
local orders=require('campaign.wave_orders')
local composition=require('campaign.composition')
local decisions={}

-- At its staging point: the default target, a hold only while the wave is
-- below its target size and before its hold deadline, and the default plan
-- (steps nil when no corridor leads to the target).
function decisions.at_staging(s,wave,tick)
  local hold=wave.target_slots~=nil and wave.slots<wave.target_slots and tick<wave.hold_deadline
  return {target=wave.target,hold=hold,steps=orders.plan_default(s,wave,tick)}
end

-- The composition of the base's next clutch (5.5.3) and the front it is
-- chosen for: by default the top-ranked preset at the front of the base's
-- default target, which leads the base's composition menu.
function decisions.composition(s,base,tick)
  local options,_,front=composition.options(s,base,tick)
  return options[1].preset,front
end

return decisions
