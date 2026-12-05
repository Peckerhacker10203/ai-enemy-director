local director = {}

local difficulty = {
  easy =      {fronts=1, recon=1, recon_cap=4,  scouts=1, recovery=120, route=false, reserve=false},
  medium =    {fronts=1, recon=2, recon_cap=6,  scouts=2, recovery=90,  route=true,  reserve=false},
  hard =      {fronts=2, recon=2, recon_cap=8,  scouts=2, recovery=60,  route=true,  reserve=true},
  nightmare = {fronts=3, recon=3, recon_cap=10, scouts=3, recovery=30,  route=true,  reserve=true}
}

local contacts = require("field.contact_map")
local wave_settings = require("campaign.wave_settings")
local income_period = 1800
local census_interval = 120
local census_batch = 8
local census_lifetime = 6 * income_period
local scent_rows = 8
local min_wave_spacing = 300
local opening_size = 6
local recruitment=require('field.recruitment')
local open_ground=require('field.open_ground')
local bases=require('field.bases')
local colonies=require('campaign.colonies')
director.income_period=income_period

function director.rules(options)
  local tier = difficulty[options.difficulty] or difficulty.medium
  local rules = {
    difficulty = options.difficulty,
    experience = options.experience,
    front_limit = tier.fronts,
    recon_limit = tier.recon,
    recon_cap = tier.recon_cap,
    scout_minimum = tier.scouts,
    recovery_ticks = tier.recovery * 60,
    alternate_route = tier.route,
    reserve = tier.reserve,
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
    next_wave = tick, booked = {}, pressure_count = 0, operations = 0, spent = 0,
    recon_credits = 0, recon_booked = {}, scent = {}, scent_cursor = 1
  }
end

-- Saves from before the reconnaissance ledger start it empty. Their in-flight
-- reconnaissance moves over at the next reconciliation (release_missing).
-- The census fills an empty scent list within one pass over the registry.
function director.migrate(state)
  state.recon_credits=state.recon_credits or 0
  state.recon_booked=state.recon_booked or {}
  state.scent=state.scent or {}
  state.scent_cursor=state.scent_cursor or 1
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

local function recon_parties(state)
  local parties=0
  for _ in pairs(state.recon_booked) do parties=parties+1 end
  return parties
end

local function usable(n)
  return contacts.is_nest(n) and n.active and not n.surface.peaceful_mode and not n.surface.no_enemies_mode
end

-- A census reading counts while it is no older than the census lifetime.
local function current(stamp,tick)
  return stamp.tick<=tick and tick-stamp.tick<census_lifetime
end

-- A scent row stands while its nest is live in the registry and its reading
-- is as current as the income census requires.
local function scent_entry(registry,row,tick)
  local slot=registry.index[row.id]
  local entry=slot and registry.nests[slot]
  if entry and current(row,tick) and usable(entry.nest) then return entry end
end

-- A scout can walk away from the nest over its ground. Ground does not close
-- once open; closed ground is read again with the census lifetime, so
-- landfill can open an island.
local function leaves(entry,tick)
  local ground=entry.ground
  if not (ground and (ground.open or current(ground,tick))) then
    ground={tick=tick,open=open_ground.leaves(entry.nest)}
    entry.ground=ground
  end
  return ground.open
end

-- The most polluted nests a scout can walk away from, best first, ties by
-- unit number: a trail from an island or a closed shore never reaches the
-- factory. The rows of the nests a batch sampled are replaced by its
-- readings; other rows stay while they stand.
local function rank_scent(state,registry,sampled,rows,tick)
  for _,row in ipairs(state.scent) do
    if not sampled[row.id] and scent_entry(registry,row,tick) then rows[#rows+1]=row end
  end
  table.sort(rows,function(a,b)
    if a.value~=b.value then return a.value>b.value end
    return a.id<b.id
  end)
  local kept={}
  for _,row in ipairs(rows) do
    if #kept==scent_rows then break end
    if leaves(scent_entry(registry,row,tick),tick) then kept[#kept+1]=row end
  end
  state.scent=kept
end

-- Remember local sightings across batches. With 512 registered nests the
-- running map revisits every location within 7,680 ticks. A stopped director
-- cannot use old sightings to collect income when it resumes. A nest that went
-- without its death event leaves its base here.
local function observe_nests(state,registry,rules,tick,payday)
  local nests=registry and registry.nests
  if not nests or #nests==0 then return 0 end
  if not payday and tick-(state.census_tick or state.income_tick)<census_interval then return 0 end
  local slot=math.min(state.census_next or 1,#nests)
  local sampled,scent={},{}
  for _=1,math.min(census_batch,#nests) do
    local entry=nests[slot]
    local n=entry.nest
    entry.census,entry.air=nil,nil
    if not n.valid then bases.remove(registry,entry.id) end
    if usable(n) then
      sampled[n.unit_number]=true
      if n.surface.get_pollution then
        -- Income reads the capped value; the scent list ranks the raw reading.
        local raw=n.surface.get_pollution(n.position)
        entry.air={tick=tick,value=math.min(100,raw)}
        if raw>0 then scent[#scent+1]={id=n.unit_number,value=raw,tick=tick} end
      end
      if colonies.raid_allowed(n,tick,rules) then
        local units=recruitment.free_units(n,nil,48)
        if #units>0 then entry.census={tick=tick,units=units} end
      end
    end
    slot=slot%#nests+1
  end
  state.census_next,state.census_tick=slot,tick
  rank_scent(state,registry,sampled,scent,tick)
  if not payday then return 0 end
  local pollution=0
  for _,entry in ipairs(nests) do
    local air=entry.air
    if air and current(air,tick) and usable(entry.nest) then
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
    if sample and (not current(sample,tick) or not usable(n)) then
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
    -- Reconnaissance has its own trickle. It is not a share of the main income.
    state.recon_credits=state.recon_credits+periods
  end
  state.credits=math.min(director.cap(state,rules),state.credits)
  state.recon_credits=math.min(rules.recon_cap,state.recon_credits)
end

-- Long scouting starts where the factory's pollution reaches the colony: the
-- registry entries of the standing scent rows, best first.
function director.scent_origins(state,registry,tick)
  local origins={}
  for _,row in ipairs(state.scent) do
    local entry=scent_entry(registry,row,tick)
    if entry then origins[#origins+1]=entry end
  end
  return origins
end

-- Scouts hatch where long scouting starts: at the most polluted nest,
-- otherwise at the first nest of the origin window.
function director.scout_nursery(state,registry,tick)
  local e=director.scent_origins(state,registry,tick)[1] or registry.nests[registry.offer]
  return e and e.nest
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

-- Charge a whole amount to one account of the ledger after its income is due.
local function spend(state,account,amount,tick,rules)
  if not state or type(amount)~='number' or amount<1 or amount%1~=0 then return false end
  director.advance(state,rules,tick,storage and storage.fed_combat)
  if amount>state[account] then return false end
  state[account]=state[account]-amount
  return true
end

function director.spend_brood(state,amount,tick,rules)
  if not spend(state,'credits',amount,tick,rules) then return false end
  state.brood_spent=(state.brood_spent or 0)+amount
  return true
end

-- Scout clutches are paid from recon credits, like the missions that use them.
function director.spend_recon(state,amount,tick,rules)
  return spend(state,'recon_credits',amount,tick,rules)
end

function director.phase(state, rules, tick)
  if not rules.dynamic_pauses or not state.peak_tick then return "build" end
  local age = tick - state.peak_tick
  if age < 60 then return "peak" end
  if age < 180 then return "fade" end
  if age < 180 + rules.recovery_ticks then return "rest" end
  return "build"
end

-- The budget holds to defense in the grace period and outside the build
-- phase (the peak, fade and rest after a heavy attack of the Director).
function director.defense_only(state,rules,tick)
  return tick<state.grace_until or director.phase(state,rules,tick)~="build"
end

-- The rules the wave layer decides under: the map's rules with the budget's
-- pause (defense_only), which pauses Director clutches as it paused the 0.20
-- assaults. Without a bank nothing pauses.
function director.wave_rules(state,rules,tick)
  local paced={}
  for key,value in pairs(rules) do paced[key]=value end
  paced.defense_only=state~=nil and director.defense_only(state,rules,tick)
  return paced
end

-- A hit of a Director attack counts by its impact, within a second only the
-- heaviest one. Impacts of three in all, with no gap above 600 ticks, start the
-- pause.
function director.pressure(state, tick, rules, impact)
  impact=impact or 1
  if rules and director.phase(state,rules,tick)~="build" then return end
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

-- Fronts and reconnaissance are offered separately. The front ledger books
-- defense and colony jobs; Director clutches pay the main bank when they are
-- bought (spend_brood); every attack is a commanded wave. A gated front keeps
-- the offer alive while a recon slot and a recon credit above the reserve are
-- free; the gate is returned with it. Front pacing, the unit limit and the
-- main bank never gate reconnaissance. The recon reserve holds credits that
-- only a scout clutch may spend (brood.scout_reserve). Building is open while a
-- colony job would leave one more front free: where units defend their nests (reserve)
-- the last front is theirs, so there no colony builds with one front in all.
function director.offer(state, rules, tick, active_count, alarm, recon_active, recon_reserve)
  director.advance(state,rules,tick,storage and storage.fed_combat)
  local booked,units=ledger(state)
  local defense_only = director.defense_only(state, rules, tick)
  local logistics = tick>=state.grace_until and rules.model_missions
  local front_gate
  local fronts=math.max(active_count,booked)
  if fronts>=rules.front_limit then front_gate="all_fronts_committed"
  elseif units>=rules.active_limit then front_gate="animal_limit"
  elseif state.credits==0 then front_gate="no_credits"
  elseif tick<state.next_wave then front_gate="wave_cooldown"
  elseif defense_only and not logistics and not (rules.reserve and alarm) then front_gate="recovery_or_grace" end
  local free_recon=math.max(0,rules.recon_limit-math.max(recon_active or 0,recon_parties(state)))
  local reserve=recon_reserve or 0
  local recon_open=free_recon>0 and state.recon_credits>reserve
  if front_gate and not recon_open then return nil,front_gate end
  local offer = {}
  for key, value in pairs(rules) do offer[key] = value end
  offer.defense_only = defense_only
  offer.model_missions = logistics
  local size=ramp(opening_size,rules.recruit_max,state.maturity or 0)
  -- A party spends only the existing balance, within the bank's room and
  -- the unit limit. Recruitment must still verify the physical surplus.
  local room=math.max(0,math.min(director.cap(state,rules),rules.active_limit-units))
  offer.front_gate=front_gate
  offer.building_open=not front_gate and (not rules.reserve or fronts+1<rules.front_limit)
  offer.free_recon=free_recon
  offer.recon_open=recon_open
  offer.recon_reserve=reserve
  offer.recruit_limit = math.min(size,room,state.credits)
  return offer,front_gate
end

-- The game thread creates the group and books its actual members in the same update.
function director.book(state, id, count, tick, offer)
  if not offer or offer.front_gate or not id or state.booked[id] or state.recon_booked[id] or type(count)~='number'
     or count<1 or count%1~=0 or tick<state.next_wave or count>offer.recruit_limit or count>state.credits then return false end
  local fronts,units=ledger(state)
  if fronts>=offer.front_limit or units+count>offer.active_limit then return false end
  state.credits = state.credits - count
  state.booked[id] = count
  state.operations = state.operations + 1
  state.spent = state.spent + count
  state.next_wave = tick + min_wave_spacing
  return true
end

-- Scouts are paid from recon credits above the offer's reserve, escorts from
-- the main bank. A recon booking does not pace fronts and is not an operation.
-- The offer's recon_open counts live reconnaissance; the ledger count covers
-- bookings since the offer.
function director.book_recon(state, id, scouts, offer, escorts)
  escorts=escorts or 0
  if not offer or not offer.recon_open or not id or state.booked[id] or state.recon_booked[id] or type(scouts)~='number'
     or scouts<1 or scouts%1~=0 or type(escorts)~='number' or escorts<0 or escorts%1~=0 then return false end
  if recon_parties(state)>=offer.recon_limit or scouts>state.recon_credits-offer.recon_reserve
     or escorts>state.credits then return false end
  state.recon_credits = state.recon_credits - scouts
  state.credits = state.credits - escorts
  state.recon_booked[id] = scouts + escorts
  return true
end

-- A party that the engine re-forms under a new group keeps its booking.
function director.rebook(state, old, new)
  for _,bookings in ipairs{state.booked,state.recon_booked} do
    if bookings[old] then bookings[new],bookings[old]=bookings[old],nil end
  end
end

-- A booking follows its party: it stays in the ledger of the class in which
-- the party is live and is released once the party is gone. Front bookings
-- of reconnaissance launched before the ledger split move to the recon ledger.
function director.release_missing(state, live, live_recon)
  for _,bookings in ipairs{state.booked,state.recon_booked} do
    for id,paid in pairs(bookings) do
      local home,count=state.booked,live[id]
      if not count and live_recon then home,count=state.recon_booked,live_recon[id] end
      if not count or home~=bookings then bookings[id]=nil end
      -- Pre-upgrade booleans are kept until the group reports its paid size.
      if count then home[id]=type(count)=='number' and count or paid end
    end
  end
end

return director
