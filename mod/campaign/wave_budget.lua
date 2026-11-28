local director = {}

local difficulty = {
  easy =      {fronts=1, chase=120, recovery=120, route=false, reserve=false, feint=false},
  medium =    {fronts=1, chase=180, recovery=90,  route=true,  reserve=false, feint=false},
  hard =      {fronts=2, chase=240, recovery=60,  route=true,  reserve=true,  feint=false},
  nightmare = {fronts=3, chase=300, recovery=30,  route=true,  reserve=true,  feint=true}
}

local contacts = require("field.contact_map")
local wave_settings = require("campaign.wave_settings")
local income_period = 1800
local census_interval = 120
local census_batch = 8
local census_lifetime = 6 * income_period
local min_wave_spacing = 300
local opening_size = 6
local recruitment=require('field.recruitment')
local colonies=require('campaign.colonies')

function director.rules(options)
  local tier = difficulty[options.difficulty] or difficulty.medium
  local rules = {
    difficulty = options.difficulty,
    experience = options.experience,
    siege_trial = options.siege_trial == true,
    front_limit = tier.fronts,
    chase_ticks = tier.chase,
    recovery_ticks = tier.recovery * 60,
    alternate_route = tier.route,
    reserve = tier.reserve,
    feint = tier.feint and options.feints == true,
    dynamic_pauses = options.dynamic_pauses
  }
  for _,option in ipairs(wave_settings) do
    local value=options.economy and options.economy[option.key] or option.default
    rules[option.key]=math.min(option.max,math.max(option.min,math.floor(value)))
  end
  if not options.economy then
    -- Keep the original pure-Lua rules for callers that supply no map economy.
    rules.credit_cap,rules.recruit_max,rules.active_limit=12,opening_size,18
  end
  rules.front_limit=options.difficulty=='nightmare' and rules.max_fronts or math.min(tier.fronts,rules.max_fronts)
  return rules
end

function director.new(tick,rules)
  return {
    credits = rules and math.min(rules.start_credits,rules.credit_cap) or 12,
    income_tick = tick, grace_until = tick + 600,
    next_wave = tick, booked = {}, pressure_count = 0, operations = 0, spent = 0
  }
end

local function ramp(first,last,progress)
  first=math.min(first,last)
  return first+math.floor((last-first)*progress/100)
end

function director.cap(state,rules)
  -- Even a zero-balance opening must have storage for its first replenishment.
  return ramp(math.max(rules.start_credits,opening_size),rules.credit_cap,state.maturity or 0)
end

local function ledger(state)
  local fronts,units=0,0
  for _,count in pairs(state.booked) do
    fronts=fronts+1
    -- Pre-upgrade booleans are reconciled against the actual groups before launch.
    units=units+(type(count)=='number' and count or opening_size)
  end
  return fronts,units
end

function director.active_units(state)
  local _,units=ledger(state)
  return units
end

local function usable(n)
  return contacts.is_nest(n) and n.active and not n.surface.peaceful_mode and not n.surface.no_enemies_mode
end

-- Remember local sightings across batches. With 512 registered nests the
-- running map revisits every location within 7,680 ticks. A stopped director
-- cannot use old sightings to collect income when it resumes.
local function observe_nests(state,registry,rules,tick,payday)
  local nests=registry and registry.nests
  if not nests or #nests==0 then return 0 end
  if not payday and tick-(state.census_tick or state.income_tick)<census_interval then return 0 end
  local slot=math.min(state.census_next or 1,#nests)
  for _=1,math.min(census_batch,#nests) do
    local entry=nests[slot]
    local n=entry.nest
    entry.census,entry.air=nil,nil
    if usable(n) then
      if n.surface.get_pollution then
        entry.air={tick=tick,value=math.min(100,n.surface.get_pollution(n.position))}
      end
      if colonies.raid_allowed(n,tick,rules) then
        local units=recruitment.free_units(n,nil,48)
        if #units>0 then entry.census={tick=tick,units=units} end
      end
    end
    slot=slot%#nests+1
  end
  state.census_next,state.census_tick=slot,tick
  if not payday then return 0 end
  local pollution=0
  for _,entry in ipairs(nests) do
    local air=entry.air
    if air and air.tick<=tick and tick-air.tick<census_lifetime and usable(entry.nest) then
      pollution=math.max(pollution,air.value)
    end
  end
  return math.floor(pollution)
end

-- A mobile unit can occur in two nests' sightings or already belong to a
-- paid wave. Recheck eligibility and current proximity before counting it.
local function observed_surplus(registry,rules,tick)
  local seen,strength={},0
  for _,entry in ipairs(registry and registry.nests or {}) do
    local sample,n=entry.census,entry.nest
    if sample and (tick<sample.tick or tick-sample.tick>=census_lifetime or not usable(n)) then
      entry.census=nil
    elseif sample and colonies.raid_allowed(n,tick,rules) then
      local surplus=-(rules.reserve and 3 or 2)-colonies.garrison(n)
      local p=n.position
      for _,u in ipairs(sample.units) do
        if u.valid and u.surface==n.surface and not seen[u.unit_number] and recruitment.eligible(u,n) then
          local q=u.position
          if (p.x-q.x)^2+(p.y-q.y)^2<=20^2 then
            seen[u.unit_number]=true
            surplus=surplus+1
          end
        end
      end
      strength=strength+math.max(0,surplus)
      if strength>=rules.recruit_max then break end
    end
  end
  return strength
end

local function approach(current,target,step)
  return math.min(current+step,math.max(current-step,target))
end

function director.advance(state,rules,tick,registry)
  local periods=math.floor((tick-state.income_tick)/income_period)
  local maturity=state.maturity or 0
  local pollution=state.local_pollution or 0
  local losses=state.recent_losses or 0
  local reading=observe_nests(state,registry,rules,tick,periods>0)
  if periods>0 then
    -- When the simulation resumes after an idle gap there is no observation
    -- for the missed periods. Only the base income can accrue for them.
    local skipped=periods-1
    if skipped>0 then
      maturity=math.max(0,maturity-5*skipped)
      pollution=math.max(0,pollution-25*skipped)
      losses=math.max(0,losses-skipped)
      state.credits=math.min(director.cap(state,rules),state.credits+rules.income*skipped)
    end
    state.income_tick=state.income_tick+periods*income_period
    local strength=observed_surplus(registry,rules,tick)+director.active_units(state)
    local target=math.min(100,math.max(0,math.floor(100*(strength-opening_size)/math.max(1,rules.recruit_max-opening_size))))
    maturity=approach(maturity,target,5)
    pollution=approach(pollution,reading,25)
    state.maturity=maturity
    state.local_pollution=pollution
    local income=rules.income+math.floor(2*rules.income*maturity/100)
      +math.floor(rules.pollution_income*pollution/100)+math.floor(rules.loss_income*losses/4)
    state.last_income=income
    state.credits=state.credits+income
    state.recent_losses=math.max(0,losses-1)
  end
  state.credits=math.min(director.cap(state,rules),state.credits)
end

-- The dying nest must be registered. A second living observer in sight, or
-- its own recent close-range alarm, is evidence that the loss was observed.
function director.nest_lost(state,registry,n,tick,rules)
  if not state or not registry or not usable(n) then return false end
  local slot=registry.index[n.unit_number]
  local entry=slot and registry.nests[slot]
  if not entry or entry.nest~=n or entry.loss_recorded then return false end
  local alarm=registry.alarm
  local witnessed=alarm and alarm.nest==n and tick>=alarm.tick and tick-alarm.tick<=360
  if not witnessed then
    for _,other in ipairs(registry.nests) do
      local observer=other.nest
      if observer~=n and not other.loss_recorded and usable(observer) and observer.surface==n.surface then
        local dx,dy=n.position.x-observer.position.x,n.position.y-observer.position.y
        if dx*dx+dy*dy<=36^2 then witnessed=true break end
      end
    end
  end
  if not witnessed then return false end
  director.advance(state,rules,tick,registry)
  entry.loss_recorded=true
  state.recent_losses=math.min(4,(state.recent_losses or 0)+1)
  return true
end

function director.spend_brood(state,amount,tick,rules)
  if not state or type(amount)~='number' or amount<1 or amount%1~=0 then return false end
  director.advance(state,rules,tick,storage and storage.fed_combat)
  if amount>state.credits then return false end
  state.credits=state.credits-amount
  state.brood_spent=(state.brood_spent or 0)+amount
  return true
end

function director.phase(state, rules, tick)
  if not rules.dynamic_pauses or not state.peak_tick then return "build" end
  local age = tick - state.peak_tick
  if age < 60 then return "peak" end
  if age < 180 then return "fade" end
  if age < 180 + rules.recovery_ticks then return "rest" end
  return "build"
end

function director.pressure(state, tick, rules, impact)
  impact=impact or 1
  if impact<=0 or (rules and director.phase(state,rules,tick)~="build") then return end
  local previous=0
  if state.last_pressure and tick-state.last_pressure<60 then
    previous=state.pressure_weight or 1
    if previous>=impact then return end
  else
    if not state.last_pressure or tick-state.last_pressure>600 then state.pressure_count=0 end
    state.last_pressure=tick
  end
  state.pressure_weight=impact
  state.pressure_count=state.pressure_count+impact-previous
  if state.pressure_count >= 3 then
    state.peak_tick = tick
    state.pressure_count = 0
  end
end

function director.offer(state, rules, tick, active_count, alarm)
  director.advance(state,rules,tick,storage and storage.fed_combat)
  local booked,units=ledger(state)
  if math.max(active_count,booked)>=rules.front_limit then return nil,"all_fronts_committed" end
  if units>=rules.active_limit then return nil,"animal_limit" end
  if state.credits==0 then return nil,"no_credits" end
  if tick<state.next_wave then return nil,"wave_cooldown" end
  local defense_only = tick < state.grace_until or director.phase(state, rules, tick) ~= "build"
  local logistics = tick>=state.grace_until and rules.model_missions
  if defense_only and not logistics and not (rules.reserve and alarm) then return nil,"recovery_or_grace" end
  local offer = {}
  for key, value in pairs(rules) do offer[key] = value end
  offer.defense_only = defense_only
  offer.model_missions = logistics
  local size=ramp(opening_size,rules.recruit_max,state.maturity or 0)
  -- Planning may look ahead to an achievable group while spending only the
  -- existing balance. Recruitment must still verify the physical surplus.
  offer.bank_room=math.min(director.cap(state,rules),rules.active_limit-units)
  if rules.income+rules.pollution_income+rules.loss_income==0 then
    offer.bank_room=math.min(offer.bank_room,state.credits)
  end
  offer.free_fronts=rules.front_limit-math.max(active_count,booked)
  offer.saving_limit=math.min(size,offer.bank_room)
  offer.recruit_limit = math.min(offer.saving_limit,state.credits)
  return offer
end

-- The game thread creates the group and books its actual members in the same update.
function director.book(state, id, count, tick, offer)
  if not offer or not id or state.booked[id] or type(count)~='number' or count<1 or count%1~=0
     or tick<state.next_wave or count>offer.recruit_limit or count>state.credits then return false end
  local fronts,units=ledger(state)
  if fronts>=offer.front_limit or units+count>offer.active_limit then return false end
  state.credits = state.credits - count
  state.booked[id] = count
  state.operations = state.operations + 1
  state.spent = state.spent + count
  state.next_wave = tick + min_wave_spacing
  return true
end

function director.release_missing(state, live)
  for id in pairs(state.booked) do
    local count=live[id]
    if not count then state.booked[id]=nil
    elseif type(count)=='number' then state.booked[id]=count end
  end
end

return director
