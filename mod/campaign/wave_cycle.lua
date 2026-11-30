-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7).
--
-- * The cycle. A base's wave cycle runs from one dispatched wave of the base
--   to the next. The first cycle starts when the base's first wave is
--   adopted: the base asks its composition question and buys the clutch that
--   serves its second wave; the first wave goes with its nests' own mix.
--   Every later dispatch asks the next cycle's composition and buys its
--   clutch at once, unless the base's clutch still waits for its wave. A
--   base has at most one clutch at a time.
-- * The clutch: what the main bank can pay, at most the slot gap between the
--   base's last wave (the wave just adopted in the first cycle, the wave
--   dispatched after that) and its target size, within each nest's brood
--   room, which always leaves the next scout clutch its room (R85). It
--   hatches through brood.start_assault at the base's living member nests,
--   nearest the wave's staging point first, each part no larger than can
--   hatch within one hold window. The bank pays at purchase, so the clutches
--   of all bases share one account and no credit is spent twice.
-- * Hatched, the clutch's units form a group registered as a wave whose
--   clutch field holds the tick it was bought. It walks to the staging point
--   of a staged wave of its base adopted after that tick, or to its own, and
--   holds there with renewed finite stops until the base's next adopted wave
--   joins it (waves.lua). A clutch whose base knows no witnessed target waits
--   at its nests. Its hold window counts from its formation: with no vanilla
--   group of the base by its hold deadline it goes alone, through the same
--   dispatch as any wave.
-- * Kept from the 0.20 assaults: the sector retarget (R90) and the honest
--   march estimate. Their start rule, card filter, card-window arithmetic,
--   gathering timers and cooldown are gone.
-- The wave layer depends on the cycle one way: waves hands in the services
-- the cycle uses (cycle.bind) when it loads.
local brood=require('campaign.brood')
local units=require('campaign.brood_units')
local budget=require('campaign.wave_budget')
local decisions=require('campaign.wave_decisions')
local targets=require('campaign.wave_targets')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local deadlines=require('field.deadlines')
local ordered=require('field.ordered')
local recruitment=require('field.recruitment')
local cycle={}

-- The nests' mix: the base's own spawn by evolution.
local NESTS='nests'
local STAGED={staging=true,holding=true}
-- Free units stand within 20 tiles of their nest (recruitment.free_units).
local FREE_RADIUS=20

local services
-- The wave services: register(group, base, tick), start(wave, tick, rules),
-- target_slots(rules, evolution), hold_deadline(rules, tick), slots_of(name).
function cycle.bind(given) services=given end

local function state()
  local root=storage.fed_cycle
  if not root then
    root={bases={},bought=0,alone=0,ended={},outcomes={}}
    storage.fed_cycle=root
  end
  return root
end

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end

local function living(s,base)
  local list={}
  for _,e in ipairs(bases.members(s,base)) do
    if e.nest.valid and e.nest.active then list[#list+1]=e.nest end
  end
  return list
end

-- The heaviest slots of a unit the nest can hatch for the base now.
local function heaviest(nest,base_id)
  local most=0
  for _,name in ipairs(brood.assault_spawn(nest,base_id)) do most=math.max(most,services.slots_of(name)) end
  return most
end

-- The base asks its composition and buys the next cycle's clutch: the slot
-- gap between the last wave's slots and the target size, as far as the bank
-- pays. A wave whose base left the registry starts no cycle.
local function buy(s,wave,tick,rules,last)
  local base=bases.get(s,wave.base)
  if not base then return end
  local root=state()
  local row=root.bases[wave.base] or {}
  root.bases[wave.base]=row
  row.preset=decisions.composition(s,wave.base,tick)
  -- The bank as it stands after its due income and cap; a map without a
  -- bank pays nothing, as brood spending does.
  local director=storage.fed_director
  if not director then return end
  budget.advance(director,rules,tick,s)
  local gap=services.target_slots(rules,game.forces.enemy.get_evolution_factor(game.surfaces.nauvis))-last
  local from=wave.staging or base.anchor
  local nests=living(s,base)
  table.sort(nests,function(a,b)
    local da,db=dist2(a.position,from),dist2(b.position,from)
    return da<db or (da==db and a.unit_number<b.unit_number)
  end)
  local nursery=budget.scout_nursery(director,s,tick)
  local by=services.hold_deadline(rules,tick)
  local clutch={preset=row.preset,bought=tick,due=tick,nests={}}
  for _,n in ipairs(nests) do
    local each=heaviest(n,wave.base)
    local want=each>0 and math.min(director.credits,math.floor(gap/each)) or 0
    if want>=1 then
      local started,due,list=brood.start_assault(n,want,tick,rules,wave.base,nursery,by)
      if started>0 then
        clutch.nests[n.unit_number]={nest=n,units=list}
        clutch.due=math.max(clutch.due,due)
        for _,name in ipairs(list) do gap=gap-services.slots_of(name) end
      end
    end
  end
  if next(clutch.nests) then
    row.clutch=clutch
    root.bought=root.bought+1
  end
end

-- A base's first adopted wave goes with its nests' mix and starts the
-- base's first cycle: the clutch it buys serves the base's second wave.
function cycle.on_adopted(s,wave,tick,rules)
  wave.mix=NESTS
  if wave.base and not state().bases[wave.base] then buy(s,wave,tick,rules,wave.slots) end
end

-- The base's ready clutch, registered as a wave and on its way to its
-- staging point or holding there; nil when there is none.
function cycle.clutch_wave(s,base)
  local row=storage.fed_cycle and storage.fed_cycle.bases[base]
  local wave=row and row.wave and storage.fed_waves and storage.fed_waves.records[row.wave]
  return wave and wave.clutch and STAGED[wave.phase] and bases.get(s,base) and wave or nil
end

-- A wave of the base goes: the next cycle's clutch is bought at once, unless
-- the base's clutch still waits for its wave. A clutch going alone is counted.
function cycle.on_dispatch(s,wave,tick,rules)
  local root=state()
  if wave.clutch then
    root.alone=root.alone+1
    wave.clutch=nil
  end
  if not wave.base then return end
  local row=root.bases[wave.base]
  if row and (row.clutch or cycle.clutch_wave(s,wave.base)) then return end
  buy(s,wave,tick,rules,wave.dispatch_slots)
end

-- The clutch's units: at each of its nests, the free stocked units born
-- there under the names that nest hatched for it, found within the free-unit
-- radius of recruitment. The scan names the clutch's units and has no count
-- limit, so other units crowding a nest never hide them.
local function hatched(clutch)
  local list={}
  for _,number in ipairs(ordered.keys(clutch.nests)) do
    local part=clutch.nests[number]
    local nest=part.nest
    if nest.valid then
      local wanted,names={},{}
      for _,name in ipairs(part.units) do
        if not wanted[name] then names[#names+1]=name end
        wanted[name]=(wanted[name] or 0)+1
      end
      local nearby=nest.surface.find_entities_filtered{position=nest.position,radius=FREE_RADIUS,force=nest.force,
        type='unit',name=names}
      table.sort(nearby,function(a,b) return a.unit_number<b.unit_number end)
      for _,unit in ipairs(nearby) do
        if units.origin(unit)==number and (wanted[unit.name] or 0)>0 and recruitment.eligible(unit,nest) then
          wanted[unit.name]=wanted[unit.name]-1
          list[#list+1]=unit
        end
      end
    end
  end
  return list
end

-- The hatched clutch forms a group where its first unit stands and starts as
-- a wave of its base.
local function form(row,base_id,clutch,list,tick,rules)
  local first=list[1]
  local group=first.surface.create_unit_group{position=first.position,force=first.force}
  for _,unit in ipairs(list) do group.add_member(unit) end
  local wave=services.register(group,base_id,tick)
  wave.clutch,wave.mix=clutch.bought,clutch.preset
  row.wave=wave.id
  services.start(wave,tick,rules)
end

-- Every 60 ticks, after the brood hatched: a clutch with no egg left forms
-- its wave once its base has a witnessed target. A base that left the
-- registry ends its cycle; its stocked units stay at their nests.
function cycle.update(s,tick,rules)
  local root=storage.fed_cycle
  if not root then return end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    local clutch=row.clutch
    if not bases.get(s,id) then root.bases[id]=nil
    elseif clutch and tick>=clutch.due and brood.assault_eggs(id)==0 and targets.candidates(s,id,tick)[1] then
      row.clutch=nil
      local list=hatched(clutch)
      if #list>0 then form(row,id,clutch,list,tick,rules) end
    end
  end
end

-- R90: a wave aims at its sector, not at one card. While its base's book
-- holds its card the wave keeps it ('kept', with the book's current copy);
-- when the card left the book (the target was found missing) the wave turns
-- to the freshest current card of the same sector, else to the base's
-- weakest target ('turned'). Nil when neither exists. Only targets taken
-- from the book are checked: a card the wave found on its own trail is its
-- own witness.
function cycle.retarget(s,wave,tick)
  local target=wave.target
  local base=target and target.kind=='sector' and bases.get(s,wave.base)
  if not base then return 'kept' end
  local fresh
  for _,card in ipairs(base.book.cards or {}) do
    if card.id==target.card.id then
      target.card=card
      return 'kept'
    end
    if contacts.sector(card.position)==target.sector and card.seen<=tick and tick-card.seen<=targets.card_ticks
        and (not fresh or card.seen>fresh.seen or (card.seen==fresh.seen and card.id<fresh.id)) then
      fresh=card
    end
  end
  if fresh then
    wave.target={kind='sector',card=fresh,sector=target.sector,goal=point(fresh.position)}
  else
    wave.target=targets.candidates(s,wave.base,tick)[1]
    if not wave.target then return end
  end
  return 'turned'
end

-- The honest march estimate in ticks: the muster until the farthest of the
-- units and the base's living member nests can reach the base anchor, then
-- the walk from the anchor to the goal (x1.4 + 600), both at the group pace
-- of the slowest unit the wave may contain: its units and what any member
-- nest can hatch now or is hatching for the base. 0 when no unit is known.
function cycle.estimate(s,base_id,goal,list,tick)
  local base=bases.get(s,base_id)
  if not base then return 0 end
  local origin=base.anchor
  local speed,far=math.huge,0
  for _,unit in ipairs(list) do
    speed=math.min(speed,unit.prototype.speed)
    far=math.max(far,math.sqrt(dist2(unit.position,origin)))
  end
  for _,n in ipairs(living(s,base)) do
    for _,name in ipairs(brood.assault_spawn(n,base_id)) do speed=math.min(speed,prototypes.entity[name].speed) end
    far=math.max(far,math.sqrt(dist2(n.position,origin)))
  end
  if speed==math.huge then return 0 end
  local pace=deadlines.group_pace(speed)
  return deadlines.muster_walk(far,pace)+deadlines.at(deadlines.length{origin,goal},pace,tick)-tick
end

-- A wave's outcome ('destroyed', 'regrouped' or 'done'); Task 23 feeds it to
-- the composition trials.
function cycle.on_outcome(s,wave,outcome,tick)
  local outcomes=state().outcomes
  outcomes[outcome]=(outcomes[outcome] or 0)+1
end

-- 0.20 saves: every in-flight assault ends with reason migrated. Their
-- hatched and gathered units stay at their nests, their queued eggs still
-- hatch there, and the card windows they held open close. An assault booked
-- no credit of its own, so nothing is refunded or left booked.
function cycle.migrate()
  local old=storage.fed_assaults
  if not old then return end
  local ended=state().ended
  for _ in pairs(old.bases or {}) do ended.migrated=(ended.migrated or 0)+1 end
  for _,book in ipairs(bases.books(storage.fed_combat)) do
    for _,card in ipairs(book.cards or {}) do card.assault_until=nil end
  end
  storage.fed_assaults=nil
end

function cycle.status()
  local root=storage.fed_cycle
  local status={hatching=0,waiting=0,bought=0,alone=0,ended={},outcomes={}}
  if not root then return status end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    if row.clutch then status.hatching=status.hatching+1 end
    if row.wave and storage.fed_waves and storage.fed_waves.records[row.wave] and storage.fed_waves.records[row.wave].clutch then
      status.waiting=status.waiting+1
    end
  end
  status.bought,status.alone=root.bought,root.alone
  for reason,n in pairs(root.ended) do status.ended[reason]=n end
  for outcome,n in pairs(root.outcomes) do status.outcomes[outcome]=n end
  return status
end

return cycle
