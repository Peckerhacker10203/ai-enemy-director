-- The pollution-trail march (spec 5.2.3, step 4): a wave with no witnessed
-- target walks toward rising pollution exactly as a trail scout does. Its
-- observing member (wave_notes) probes: legs as long as the probe distance,
-- 32 tiles or the member's own sight when that is shorter, so pollution is
-- read only inside its vision; five probes at most 90 degrees from the mean
-- heading; every leg keeps reach + 8 from every turret the wave's members have
-- seen. The first player building a member sees becomes the wave's target.
-- Where a leg would end in water the march follows the shore, as the scout
-- does, for at most four detour legs (trail.plan_leg). The march ends when the
-- trail stops gaining, when no leg leads on past water, ungenerated chunks or a
-- defended line, after twelve legs, or at the mission deadline. Then the wave
-- attacks the weakest turret its members saw that still stands (ruling N-1):
-- behind a line of turrets lies the factory. Without one it turns home. It
-- files no note of the water that ended its march, as a scout's report does:
-- its members note the water they see (wave_notes).
--
-- wave.march = {trail=t, deadline=tick}: the trail scout's notes shape, so
-- the trail planner reads it unchanged.
local trail=require('field.trail')
local deadlines=require('field.deadlines')
local contacts=require('field.contact_map')
local bases=require('field.bases')
local units=require('campaign.brood_units')
local notes=require('campaign.wave_notes')
local targets=require('campaign.wave_targets')
local order=require('campaign.target_order')
local wave_trail={leg=32}

local function length(unit) return math.min(wave_trail.leg,units.sight(unit)) end

local function at(position,card)
  return {target={kind='trail',card=card,sector=contacts.sector(position),goal={x=position.x,y=position.y}}}
end

-- The end of the march: {target=} for the weakest turret the wave's members
-- saw, else {home=true}.
local function ending(s,wave,tick)
  local turret=order.weakest(s,wave,tick)
  return turret and at(turret.position) or {home=true}
end

-- Starts the march and returns its first step: {position=} for the first leg,
-- or the march's end when no ground around the wave leads anywhere.
function wave_trail.begin(s,wave,tick)
  local unit=notes.observer(wave)
  if not unit then return {home=true} end
  local march={}
  local start=trail.begin({scout=unit,spec={kind='trail'},field_notes=march},nil,tick,length(unit))
  if not start.position then return ending(s,wave,tick) end
  march.deadline=deadlines.at(trail.route,deadlines.pace(wave.group.members),tick)
  wave.march=march
  return start
end

-- The march's next step after a leg: {target=} for the best card the wave's
-- notes hold, or, when a delivery already handed its cards to the base, the
-- base's first candidate; the march's end when the trail ends; else {position=}
-- of the next leg. A card that may be a decoy (contacts.lured) comes after
-- the base's first candidate, unless that one may be a decoy or out of reach. A
-- wave its
-- poll visit scanned in this tick is not scanned again.
function wave_trail.step(s,wave,tick)
  local march=wave.march
  local own=notes.of(wave)
  if own.scanned~=tick then notes.observe(s,wave,tick) end
  local card,decoy=own.cards[1],false
  if card then
    local base=bases.get(s,wave.base)
    decoy=base~=nil and contacts.lured(own.cards,bases.lures(base.book,tick))[card.id]==true
  end
  local witnessed=(not card or decoy) and targets.candidates(s,wave.base,tick,wave.slots)[1]
  if witnessed and not (card and witnessed.last) then return {target=witnessed} end
  if card then return at(card.position,card) end
  local unit=notes.observer(wave)
  if not unit then return {home=true} end
  if tick>=march.deadline then return ending(s,wave,tick) end
  local seen={}
  for _,d in ipairs(own.defenses) do
    if not d.destroyed then seen[#seen+1]=d end
  end
  trail.sight(march,seen)
  local p=trail.plan_leg(march,unit,length(unit))
  if not p then return ending(s,wave,tick) end
  return {position=p}
end

return wave_trail
