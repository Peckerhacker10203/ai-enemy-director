-- The wave cycle and Director clutches (spec 5.2.11, 5.5.4, 5.9.7).
--
-- * The cycle. A base's wave cycle runs from one dispatched wave of the base
--   to the next. The first cycle starts when the base's first wave is
--   adopted: the base asks its composition question and buys the clutch that
--   serves its second wave; the first wave goes with its nests' own mix.
--   Every later dispatch (the first leg of a trail march included) asks
--   the next cycle's composition, unless the base's clutch still waits for
--   its wave or its composition for its answer. A base has at most one
--   clutch and one composition question at a time.
-- * The composition question (5.5.3, 5.2.13): when the operation model can
--   take it (wave_decisions), the base asks its menu and buys the clutch of
--   the answer, or of the default once the 300-tick window has passed;
--   otherwise it buys the default at once. The clutch counts as bought in
--   the tick the cycle asked, so a wave adopted while the answer comes
--   still meets it.
-- * The 0.20 pause: while the budget holds to defense (rules.defense_only:
--   the grace period and the rest after a heavy attack) no clutch is bought
--   and no ready clutch goes alone (waves.lua); it waits and may go once the
--   pause ends. The attacks of the Director's own units start that rest
--   (cycle.strikes): a wave that carries units of a clutch is funded, whatever
--   it merges with or splits into. Waves of native units alone start none,
--   else a map with many of them would never leave it.
-- * The clutch: the chosen composition's units (composition.clutch: the
--   preset's roles at their fielded tiers, by share; the nests' own spawn for
--   the nests' mix), as many as the main bank pays at their fed-roles prices,
--   at most the slot gap between the base's last wave (the wave just adopted
--   in the first cycle, the wave dispatched after that) and its target size,
--   but never less than half the target size (ruling N-4: a base whose groups
--   are already large still adds the units it chose), within each nest's brood
--   room, which always leaves the next scout clutch its room (R85). It
--   hatches through brood.start_assault at the base's living member nests,
--   nearest the buying wave's staging point first (nearest the base anchor in
--   the first cycle, whose wave has no staging point yet at adoption), each
--   part no larger than can hatch within one hold window. The bank pays at
--   purchase, so the clutches of all bases share one account and no credit is
--   spent twice. Only the units hatched for the clutch belong to it: stocked
--   units of the same name standing at the nest at purchase stay out. The
--   fighters inherited from a save from before the wave Director
--   (brood.inherit) are their base's first clutch, at whichever of its nests
--   they stand. One that missed it goes with the base's next clutch or
--   adopted wave that can take it, and so does every stocked fighter that came
--   home from a group that ended.
-- * Trials (5.5.5): the clutch keeps the front its composition was chosen
--   for (the menu's front), and so does the wave that takes it (mix_front),
--   unless that wave carries a front of its own.
--   Such a wave records its composition's outcome there once: a failure
--   when it is destroyed or regroups without a destroyed target, a success
--   when it comes home after destroying one. A destroyed target is a turret
--   its survivors saw gone (wave_notes). A wave without a chosen
--   composition (the nests' mix by default) records nothing.
-- * Hatched, the clutch's units form a group registered as a wave whose
--   clutch field holds the tick it was bought and whose buyer field names the
--   wave that bought it. It walks to the staging point of a staged wave of
--   its base adopted in or after that tick (not the buyer, nor the half the
--   buyer split off), or to its own, and holds there with renewed finite
--   stops until the base's next adopted wave joins it (waves.lua). A hatched
--   clutch whose base knows no witnessed target waits at its nests and joins
--   the next adopted wave of its base, whatever that wave's order. Its hold
--   counts from its formation: with no vanilla group of the base it goes
--   alone, through the same dispatch as any wave, after one hold window with
--   the base's target size, and after three below it (ruling N-6: native
--   waves of a base come further apart than one window, and a small clutch
--   alone wastes what it cost).
-- * Kept from the 0.20 assaults: the sector retarget (R90) and the pause.
--   Their start rule, card filter, card-window arithmetic, march estimate,
--   gathering timers and cooldown are gone.
-- The wave layer depends on the cycle one way: waves hands in the services
-- the cycle uses (cycle.bind) when it loads; every use asserts the binding.
local brood=require('campaign.brood')
local units=require('campaign.brood_units')
local composition=require('campaign.composition')
local budget=require('campaign.wave_budget')
local decisions=require('campaign.wave_decisions')
local targets=require('campaign.wave_targets')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local ordered=require('field.ordered')
local recruitment=require('field.recruitment')
local roster=require('campaign.wave_roster')
local funnel=require('field.funnel')
local cycle={}

-- The nests' mix: the base's own spawn by evolution.
local NESTS='nests'
local STAGED={staging=true,holding=true}
-- Free units stand within 20 tiles of their nest (recruitment.free_units).
local FREE_RADIUS=20

local services
-- The wave services: register(group, base, tick), start(wave, tick, rules),
-- take(wave, units), target_slots(rules, evolution), hold_deadline(rules,
-- tick), slots_of(name).
function cycle.bind(given) services=given end

local function wave_services()
  return assert(services,'campaign.waves binds the cycle services when it loads; require it before using the cycle')
end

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

local function heaviest_of(names)
  local most=0
  for _,name in ipairs(names) do most=math.max(most,wave_services().slots_of(name)) end
  return most
end

-- The heaviest slots of a unit the nest can hatch for the base now: of the
-- composition's mix, else of the nest's own spawn.
local function heaviest(nest,base_id,mix)
  if not mix then return heaviest_of(brood.assault_spawn(nest,base_id)) end
  local names={}
  for i,row in ipairs(mix) do names[i]=row.unit end
  return heaviest_of(names)
end

-- The stocked units born at the nest under the names, within the free-unit
-- radius, by unit number. The scan names the units and has no count limit,
-- so other units crowding a nest never hide them.
local function stocked(nest,names)
  local list={}
  local nearby=nest.surface.find_entities_filtered{position=nest.position,radius=FREE_RADIUS,force=nest.force,
    type='unit',name=names}
  table.sort(nearby,function(a,b) return a.unit_number<b.unit_number end)
  for _,unit in ipairs(nearby) do
    if units.origin(unit)==nest.unit_number then list[#list+1]=unit end
  end
  return list
end

-- The distinct names of a unit list, in list order.
local function names_of(list)
  local names,seen={},{}
  for _,name in ipairs(list) do
    if not seen[name] then
      seen[name]=true
      names[#names+1]=name
    end
  end
  return names
end

-- The base buys the next cycle's clutch of the chosen preset for the
-- purchase its cycle ordered ({buyer, from, last, front, tick}): the slot
-- gap between the last wave's slots and the target size, at least half the
-- target size, as far as the bank pays. A base that left the registry, a map
-- without a bank and the budget's hold to defense buy nothing.
local function buy(s,base_id,row,purchase,chosen,tick,rules)
  local base=bases.get(s,base_id)
  -- The bank as it stands after its due income and cap; a map without a
  -- bank pays nothing, as brood spending does.
  local director=storage.fed_director
  if not base or not director or rules.defense_only then return end
  local services=wave_services()
  local root=state()
  local mix=composition.clutch(chosen)
  budget.advance(director,rules,tick,s)
  local target=services.target_slots(rules,game.forces.enemy.get_evolution_factor(game.surfaces.nauvis))
  local gap=math.max(target-purchase.last,math.ceil(target/2))
  local from=purchase.from
  local nests=living(s,base)
  table.sort(nests,function(a,b)
    local da,db=dist2(a.position,from),dist2(b.position,from)
    return da<db or (da==db and a.unit_number<b.unit_number)
  end)
  local nursery=budget.scout_nursery(director,s,tick)
  local by=services.hold_deadline(rules,tick)
  local clutch={preset=chosen,front=purchase.front,bought=purchase.tick,buyer=purchase.buyer,due=tick,nests={}}
  for _,n in ipairs(nests) do
    local each=heaviest(n,base_id,mix)
    local want=each>0 and math.floor(gap/each) or 0
    if want>=1 then
      local started,due,list=brood.start_assault(n,want,tick,rules,base_id,nursery,by,mix)
      if started>0 then
        -- Stocked units of these names already at the nest are not the clutch's.
        local older={}
        for _,unit in ipairs(stocked(n,names_of(list))) do older[unit.unit_number]=true end
        clutch.nests[n.unit_number]={nest=n,units=list,older=older}
        clutch.due=math.max(clutch.due,due)
        for _,name in ipairs(list) do gap=gap-services.slots_of(name) end
      end
    end
  end
  if next(clutch.nests) then
    row.clutch=clutch
    root.bought=root.bought+1
    funnel.count('clutches_bought',1)
  end
end

-- The wave's base orders the next cycle's clutch: it asks its composition
-- and buys once the answer or the default decides, or buys the default at
-- once when nothing was asked. A wave whose base left the registry starts
-- no cycle; while the budget holds to defense, or on a map without a bank,
-- the base neither asks nor buys.
local function order(s,wave,tick,rules,last)
  local base=bases.get(s,wave.base)
  if not base or rules.defense_only then return end
  local root=state()
  local row=root.bases[wave.base] or {}
  root.bases[wave.base]=row
  if not storage.fed_director then return end
  local purchase={buyer=wave.id,from=point(wave.staging or base.anchor),last=last,tick=tick}
  local chosen
  chosen,purchase.front=decisions.composition(s,wave.base,tick)
  if chosen then return buy(s,wave.base,row,purchase,chosen,tick,rules) end
  row.order=purchase
end

-- The clutch's units: at each of its nests, the free units hatched there for
-- it under the names that nest hatched, none that stood stocked at purchase,
-- newest first: a survivor of an earlier clutch that came home after the
-- purchase is older than the clutch's own. The base's inherited fighters go with
-- them, and such a survivor is one.
local function hatched(clutch,base_id)
  local list={}
  for _,number in ipairs(ordered.keys(clutch.nests)) do
    local part=clutch.nests[number]
    local nest=part.nest
    if nest.valid then
      local wanted={}
      for _,name in ipairs(part.units) do wanted[name]=(wanted[name] or 0)+1 end
      local candidates=stocked(nest,names_of(part.units))
      for i=#candidates,1,-1 do
        local unit=candidates[i]
        if not part.older[unit.unit_number] and (wanted[unit.name] or 0)>0 and recruitment.eligible(unit,nest) then
          wanted[unit.name]=wanted[unit.name]-1
          list[#list+1]=unit
        end
      end
    end
  end
  for _,unit in ipairs(brood.take_heirs(base_id)) do list[#list+1]=unit end
  return list
end

-- The clutch has hatched: past its due tick with no egg left. The first clutch
-- of a migrated base, which no wave bought, also waits for the inherited
-- fighters still on their way home.
local function ready(clutch,base_id,tick)
  return tick>=clutch.due and brood.assault_eggs(base_id)==0 and (clutch.buyer~=nil or not brood.heirs_away(base_id))
end

-- A base's first adopted wave goes with its nests' mix and starts the
-- base's first cycle: the clutch it buys serves the base's second wave. A
-- hatched clutch still waiting at its nests (its base knew no target) joins
-- the adopted wave whatever that wave's order, and the wave takes its mix.
-- Inherited fighters join it too, unless they wait for the base's first clutch.
-- Called before the wave's first order.
function cycle.on_adopted(s,wave,tick,rules)
  wave.mix,wave.mix_front=NESTS,nil
  if not wave.base then return end
  local row=state().bases[wave.base]
  if not row then return order(s,wave,tick,rules,wave.slots) end
  local clutch=row.clutch
  local list
  if clutch and ready(clutch,wave.base,tick) then
    row.clutch=nil
    list=hatched(clutch,wave.base)
    if #list>0 then wave.mix,wave.mix_front=clutch.preset,clutch.front end
  elseif not clutch or clutch.buyer then
    list=brood.take_heirs(wave.base)
  end
  if list and #list>0 then
    wave_services().take(wave,list)
    wave.funded=true
  end
end

-- The base's ready clutch, registered as a wave and on its way to its
-- staging point or holding there; nil when there is none.
function cycle.clutch_wave(s,base)
  local row=storage.fed_cycle and storage.fed_cycle.bases[base]
  local wave=row and row.wave and storage.fed_waves and storage.fed_waves.records[row.wave]
  return wave and wave.clutch and STAGED[wave.phase] and bases.get(s,base) and wave or nil
end

-- A wave of the base goes (a dispatch, or the first leg of a trail march):
-- the base orders the next cycle's clutch, unless its clutch still hatches
-- or waits for its wave, or its composition waits for its answer. A clutch
-- going alone is counted.
function cycle.on_dispatch(s,wave,tick,rules)
  local root=state()
  if wave.clutch then
    root.alone=root.alone+1
    wave.clutch=nil
  end
  if not wave.base then return end
  local row=root.bases[wave.base]
  if row and (row.clutch or row.order or cycle.clutch_wave(s,wave.base)) then return end
  order(s,wave,tick,rules,wave.dispatch_slots or wave.slots)
end

-- The hatched clutch forms a group where its first unit stands and starts as
-- a wave of its base.
local function form(row,base_id,clutch,list,tick,rules)
  local services=wave_services()
  local first=list[1]
  local group=first.surface.create_unit_group{position=first.position,force=first.force}
  for _,unit in ipairs(list) do group.add_member(unit) end
  local wave=services.register(group,base_id,tick)
  wave.clutch,wave.buyer,wave.mix,wave.mix_front=clutch.bought,clutch.buyer,clutch.preset,clutch.front
  wave.funded=true
  row.wave=wave.id
  funnel.count('clutch_waves',1)
  services.start(wave,tick,rules)
end

-- The hit is a Director attack on a player's building: the attacker belongs to
-- a funded wave.
function cycle.strikes(unit,target)
  local wave=roster.of(unit)
  return wave~=nil and wave.funded==true and contacts.strikes(unit,target)
end

-- Every 60 ticks, after the brood hatched: a base whose composition is
-- decided (answered, or past its window) buys its clutch, and a hatched
-- clutch forms its wave once its base has a witnessed target. A base that
-- left the registry ends its cycle and its question; its stocked units stay
-- at their nests.
function cycle.update(s,tick,rules)
  local root=storage.fed_cycle
  if not root then return end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    local clutch=row.clutch
    if not bases.get(s,id) then
      if row.order then decisions.close('mix',id) end
      root.bases[id]=nil
    elseif row.order then
      local chosen=decisions.mix(id,tick)
      if chosen then
        local purchase=row.order
        row.order=nil
        buy(s,id,row,purchase,chosen,tick,rules)
      end
    elseif clutch and ready(clutch,id,tick) and targets.candidates(s,id,tick)[1] then
      row.clutch=nil
      local list=hatched(clutch,id)
      if #list>0 then form(row,id,clutch,list,tick,rules) end
    end
  end
end

-- A wave the operation model turned to another target (wave_decisions)
-- turns there ('turned'). R90: a wave aims at its sector, not at one card.
-- While its base's book
-- holds its card the wave keeps it ('kept', with the book's current copy);
-- when the card left the book (the target was found missing) the wave turns
-- to the freshest current card of the same sector that is no lured one, else
-- to its base's first candidate for the wave's slots, which may be an outpost
-- ('turned'). Nil when neither exists. Only targets taken from the book are checked: a card
-- the wave found on its own trail is its own witness.
function cycle.retarget(s,wave,tick)
  local turn=decisions.turn(wave)
  if turn then
    wave.target=turn
    return 'turned'
  end
  local target=wave.target
  local base=target and target.kind=='sector' and bases.get(s,wave.base)
  if not base then return 'kept' end
  local fresh
  local lured=targets.lured(base.book,tick)
  for _,card in ipairs(base.book.cards or {}) do
    if card.id==target.card.id then
      target.card=card
      return 'kept'
    end
    if not lured[card.id] and contacts.sector(card.position)==target.sector and card.seen<=tick and tick-card.seen<=targets.card_ticks
        and (not fresh or card.seen>fresh.seen or (card.seen==fresh.seen and card.id<fresh.id)) then
      fresh=card
    end
  end
  if fresh then
    wave.target={kind='sector',card=fresh,sector=target.sector,goal=point(fresh.position)}
  else
    decisions.leave(wave)
    wave.target=targets.candidates(s,wave.base,tick,wave.slots)[1]
    if not wave.target then return end
  end
  return 'turned'
end

-- Whether the wave's survivors saw a turret of their notes gone.
local function destroyed_target(wave)
  for _,d in ipairs(wave.notes and wave.notes.defenses or {}) do
    if d.destroyed then return true end
  end
  return false
end

-- A wave's outcome ('destroyed', 'regrouped' or 'done') is counted, and a
-- wave with a chosen composition records its trial at that composition's
-- front, once.
function cycle.on_outcome(s,wave,outcome,tick)
  local outcomes=state().outcomes
  outcomes[outcome]=(outcomes[outcome] or 0)+1
  local front=wave.mix_front
  if not front then return end
  local hit=destroyed_target(wave)
  local trial
  if outcome=='destroyed' or (outcome=='regrouped' and not hit) then trial='failure'
  elseif outcome=='done' and hit then trial='success' end
  if trial then
    wave.mix_front=nil
    composition.record(s,wave.base,front,wave.mix,trial,tick)
  end
end

-- Saves from before the wave Director have no cycle yet: every in-flight 0.20
-- assault ends with reason migrated and the card windows they held open close.
-- An assault booked no credit of its own, so nothing is refunded or left
-- booked. The fighters a base inherits and its queued eggs are its first
-- clutch, the nests' mix nobody chose and no wave bought: it joins the base's
-- next wave.
function cycle.migrate()
  if storage.fed_cycle then return end
  local root,s=state(),storage.fed_combat
  for _ in pairs(storage.fed_assaults and storage.fed_assaults.bases or {}) do
    root.ended.migrated=(root.ended.migrated or 0)+1
  end
  storage.fed_assaults=nil
  for _,book in ipairs(bases.books(s)) do
    for _,card in ipairs(book.cards or {}) do card.assault_until=nil end
  end
  for _,id in ipairs(brood.inherit(game.tick)) do
    root.bases[id]={clutch={preset=NESTS,bought=game.tick,due=game.tick,nests={}}}
  end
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
