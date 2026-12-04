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
--   and no ready clutch goes alone; it waits and may go once the pause ends. The
--   hits of the units the Director bought start that rest (cycle.strikes),
--   whatever wave they go with. Native units start none, else a map with many of
--   them would never leave it.
-- * The owed clutch. A base that cannot buy its clutch owes it, the last one
--   ordered and no more, and buys it as soon as it can: once the pause ends (ruling
--   N-9), the bank holds enough for half the target size, the base that has waited
--   longest first (rulings N-11 and N-12), its nests have room for half the target
--   size or all they can ever have, and its called clutch is gone (ruling T37-8).
--   Fighters that stand at their nests and leave no room are its clutch, so a
--   base whose only nest they fill attacks again. A clutch that ends before it was
--   sent is owed again: it died, or came home because it found no way to its
--   staging point.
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
--   spent twice. Only the units hatched for the clutch belong to it, at
--   whichever nest of their base they stand: one whose nest falls walks to
--   another and stays in its clutch, which waits for it. The fighters of a save
--   from before the wave Director (brood.inherit) are their base's first
--   clutch. One that missed its clutch goes with the base's next clutch or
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
-- * Hatched, the clutch waits at its nests (ruling N-10: at a staging point,
--   clutches that waited for a wave were shot down), and its base's next
--   adopted wave takes it along, whatever that wave's order. A clutch that
--   hatched after that wave set out is called to the wave's staging point, when
--   it gets there before the wave leaves: its units form a group registered as a
--   wave whose clutch field holds the clutch. It serves a wave adopted in or
--   after the tick it was bought, not its buyer, nor the half the buyer split
--   off. Without its wave it returns to its nests (waves.lua) and waits on.
-- * With no vanilla group of the base it goes alone, as a wave like any other,
--   once its base knows a witnessed target: after one hold window with the
--   base's target size, after three below it (ruling N-6: native waves of a
--   base come further apart than one window, and a small clutch alone wastes what
--   it cost). The wait counts from the tick it was ready, and its living units
--   count. It waited at its nests, so it holds at its staging point for no size.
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
local roster=require('campaign.wave_roster')
local funnel=require('field.funnel')
local cycle={}

-- The nests' mix: the base's own spawn by evolution.
local NESTS='nests'
-- The hold windows a ready clutch waits at its nests for a wave of its base:
-- with the target size, and below it (ruling N-6).
local FULL_WINDOWS,SMALL_WINDOWS=1,3

local services
-- The wave services: register(group, base, tick), start(wave, tick, rules),
-- host(base, clutch, units, tick), call(clutch wave, wave, tick), take(wave,
-- units), target_slots(rules, evolution), hold_deadline(rules, tick, windows),
-- slots_of(name).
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

local function target_slots(rules)
  return wave_services().target_slots(rules,game.forces.enemy.get_evolution_factor(game.surfaces.nauvis))
end

-- The credits the bank must hold for a purchase (rulings N-11 and N-12): half the
-- base's target size at the tier-1 price of one credit, at most what the bank can
-- hold.
local function enough(director,rules)
  return math.min(math.ceil(target_slots(rules)/2),budget.cap(director,rules))
end

-- No other base has waited longer for the bank (ties to the lowest id). row.waits is
-- the tick since when a base with room waits for it, whatever it orders meanwhile.
local function in_turn(base_id,row)
  for id,other in pairs(state().bases) do
    if id~=base_id and other.owed and other.waits
        and (other.waits<row.waits or (other.waits==row.waits and id<base_id)) then return false end
  end
  return true
end

-- The base buys the mix at its nests, nearest the buying wave's staging point first,
-- for at most the given slots. Whether any of it hatches.
local function buy(base_id,nests,gap,mix,nursery,by,tick,rules)
  local hatching=false
  for _,n in ipairs(nests) do
    local each=heaviest(n,base_id,mix)
    local want=each>0 and math.floor(gap/each) or 0
    if want>=1 then
      local started,_,list=brood.start_assault(n,want,tick,rules,base_id,nursery,by,mix)
      if started>0 then
        hatching=true
        for _,name in ipairs(list) do gap=gap-wave_services().slots_of(name) end
      end
    end
  end
  return hatching
end

-- The clutch of the purchase the base's cycle ordered ({buyer, from, last, tick,
-- chosen, front}), or the purchase stays owed (row.owed) until the next minute: in a
-- pause, and the base asks again after it; while its nests have no room; while the
-- bank holds too little or another base has waited longer for it. The room and the
-- fighters that stand at the nests must come to half the target size, or to all the
-- nests can have while nobody of the base is out. Where those fighters leave no room
-- they are the clutch. A clutch is the slot gap between the last wave's slots and
-- the target size, at least half the target size, as far as the bank pays. Its
-- composition is asked once, when it can be bought. One that cannot hatch, as where
-- the whole bank is less than the price of a unit, gives way to the nests' mix, and
-- where that cannot hatch either the order stays owed without a place in the line.
local function proceed(s,base_id,row,purchase,tick,rules)
  row.owed=purchase
  if rules.defense_only then
    purchase.chosen=nil
    return
  end
  local services=wave_services()
  local director=storage.fed_director
  local mix=composition.clutch(purchase.chosen)
  local target=target_slots(rules)
  local half=math.ceil(target/2)
  local from=purchase.from
  local nests=living(s,bases.get(s,base_id))
  table.sort(nests,function(a,b)
    local da,db=dist2(a.position,from),dist2(b.position,from)
    return da<db or (da==db and a.unit_number<b.unit_number)
  end)
  local nursery=budget.scout_nursery(director,s,tick)
  local by=services.hold_deadline(rules,tick)
  local room,most=brood.places(nests,nursery,by-tick)
  local free,places,slots=0,0,0
  for i,n in ipairs(nests) do
    free=free+room[i]
    slots=slots+room[i]*heaviest(n,base_id,mix)
  end
  for _,unit in ipairs((brood.free(base_id,true))) do
    places=places+1
    slots=slots+services.slots_of(unit.name)
  end
  if places+free==0 or (slots<half and places+free<most) then
    row.waits=nil
    return
  end
  if free==0 then
    brood.enlist(base_id)
    row.clutch={preset=NESTS,bought=purchase.tick,buyer=purchase.buyer}
    row.owed,row.waits=nil,nil
    return
  end
  row.waits=row.waits or tick
  if director.credits<enough(director,rules) or not in_turn(base_id,row) then return end
  if not purchase.chosen then
    purchase.chosen,purchase.front=decisions.composition(s,base_id,tick)
    if purchase.chosen then return proceed(s,base_id,row,purchase,tick,rules) end
    row.owed,row.order=nil,purchase
    return
  end
  row.waits=nil
  local gap=math.max(target-purchase.last,half)
  local preset,front=purchase.chosen,purchase.front
  if not buy(base_id,nests,gap,mix,nursery,by,tick,rules) then
    if not (mix and buy(base_id,nests,gap,nil,nursery,by,tick,rules)) then return end
    preset,front=NESTS,nil
  end
  row.owed=nil
  row.clutch={preset=preset,front=front,bought=purchase.tick,buyer=purchase.buyer}
  state().bought=state().bought+1
  funnel.count('clutches_bought',1)
end

-- The wave's base orders the next cycle's clutch; while its clutch is called the
-- order is owed. A wave whose base left the registry starts no cycle; on a map
-- without a bank the base neither asks nor buys.
local function order(s,wave,tick,rules,last)
  local base=bases.get(s,wave.base)
  if not base then return end
  local root=state()
  local row=root.bases[wave.base] or {}
  root.bases[wave.base]=row
  if not storage.fed_director then return end
  local purchase={buyer=wave.id,from=point(wave.staging or base.anchor),last=last,tick=tick}
  if cycle.called(wave.base) then row.owed=purchase
  else proceed(s,wave.base,row,purchase,tick,rules) end
end

-- A clutch, or a wave that may have taken one along, ended before it was sent, with
-- so many slots left: the base owes a clutch, unless it has one or ordered one since.
-- Else a base that gets no native group would never attack again. A clutch that died
-- at its nests is owed for the wave that ordered it.
local function owe(base_id,last,tick,buyer)
  local row,base=state().bases[base_id],bases.get(storage.fed_combat,base_id)
  if row and base and storage.fed_director and not (row.clutch or row.order or row.owed) then
    row.owed={buyer=buyer,from=point(base.anchor),last=last,tick=tick}
  end
end

-- The base's clutch has hatched: no egg is left, and none of its hatchlings is on
-- the way to a nest. One of which nobody lives is none any more, also when it never
-- hatched because its nests fell, and its order is owed again.
local function ready(row,base_id,tick)
  local clutch=row.clutch
  if not clutch or brood.assault_eggs(base_id)>0 then return false end
  local living,away=brood.clutch(base_id)
  if living==0 then
    row.clutch=nil
    owe(base_id,0,clutch.bought,clutch.buyer)
  end
  if living==0 or away then return false end
  clutch.ready=clutch.ready or tick
  return true
end

-- A base's first adopted wave goes with its nests' mix and starts the
-- base's first cycle: the clutch it buys serves the base's second wave. A
-- ready clutch joins the adopted wave, and the wave takes its mix.
-- The base's inherited fighters join any adopted wave, and so do hatchlings whose
-- clutch is none any more. Called before the wave's first order.
function cycle.on_adopted(s,wave,tick,rules)
  wave.mix,wave.mix_front=NESTS,nil
  if not wave.base then return end
  local row=state().bases[wave.base]
  if not row then return order(s,wave,tick,rules,wave.slots) end
  local joins=ready(row,wave.base,tick)
  local clutch=row.clutch
  local list=brood.take(wave.base,joins or not clutch)
  if #list==0 then return end
  if joins then
    row.clutch=nil
    wave.mix,wave.mix_front=clutch.preset,clutch.front
  end
  wave_services().take(wave,list)
end

-- The base's clutch that a wave called, on its way there or back: its wave
-- record, nil when there is none.
function cycle.called(base)
  local row=storage.fed_cycle and storage.fed_cycle.bases[base]
  local wave=row and row.wave and storage.fed_waves and storage.fed_waves.records[row.wave]
  return wave and wave.clutch and wave or nil
end

-- A wave of the base goes (a dispatch, or the first leg of a trail march):
-- the base orders the next cycle's clutch, unless its clutch still hatches
-- or waits for its wave, or its composition waits for its answer.
function cycle.on_dispatch(s,wave,tick,rules)
  if not wave.base then return end
  local row=state().bases[wave.base]
  if row and (row.clutch or row.order) then return end
  order(s,wave,tick,rules,wave.dispatch_slots or wave.slots)
end

-- The called clutch is back at its nests and waits there again. It is the clutch of
-- an order owed meanwhile.
function cycle.on_returned(wave,list,tick)
  brood.wait(list,tick)
  local row=state().bases[wave.base]
  if row then row.clutch,row.owed=wave.clutch,nil end
end

-- The ready clutch has waited long enough for a wave of its base to go alone
-- with the given units.
local function waited(clutch,list,tick,rules)
  local services=wave_services()
  local slots=0
  for _,unit in ipairs(list) do slots=slots+services.slots_of(unit.name) end
  local full=slots>=target_slots(rules)
  return tick>=services.hold_deadline(rules,clutch.ready,full and FULL_WINDOWS or SMALL_WINDOWS)
end

-- The ready clutch leaves its nests when a wave of its base calls it, or alone
-- when its wait is over: its free units form a group where the first of them
-- stands.
local function send(s,base_id,row,tick,rules)
  local services,clutch=wave_services(),row.clutch
  local list=brood.free(base_id,true)
  if #list==0 then return end
  local host=services.host(base_id,clutch,list,tick)
  if not host and (rules.defense_only or not waited(clutch,list,tick,rules) or not targets.candidates(s,base_id,tick)[1]) then return end
  row.clutch=nil
  brood.take(base_id,true)
  local first=list[1]
  local group=first.surface.create_unit_group{position=first.position,force=first.force}
  for _,unit in ipairs(list) do group.add_member(unit) end
  local wave=services.register(group,base_id,tick)
  wave.mix,wave.mix_front=clutch.preset,clutch.front
  funnel.count('clutch_waves',1)
  if host then
    wave.clutch,row.wave=clutch,wave.id
    return services.call(wave,host,tick)
  end
  local root=state()
  root.alone=root.alone+1
  wave.waited=true
  services.start(wave,tick,rules)
end

-- The hit is a Director attack on a player's building: the attacker is a unit the
-- Director bought and goes with a wave.
function cycle.strikes(unit,target)
  return roster.of(unit)~=nil and units.origin(unit)~=nil and contacts.strikes(unit,target)
end

-- Every 60 ticks, after the brood hatched: a base whose composition is
-- decided (answered, or past its window) and one that owes a clutch buy it when
-- they can, and a ready clutch is called by a wave or goes alone. A base that left
-- the registry ends its cycle and its question; its stocked units stay at their nests.
function cycle.update(s,tick,rules)
  local root=storage.fed_cycle
  if not root then return end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    if not bases.get(s,id) then
      if row.order then decisions.close('mix',id) end
      root.bases[id]=nil
    elseif row.order then
      local chosen=decisions.mix(id,tick)
      if chosen then
        local purchase=row.order
        row.order,purchase.chosen=nil,chosen
        proceed(s,id,row,purchase,tick,rules)
      end
    elseif row.owed then
      if not cycle.called(id) then proceed(s,id,row,row.owed,tick,rules) end
    elseif ready(row,id,tick) then send(s,id,row,tick,rules) end
  end
end

-- A wave the operation model turned to another target (wave_decisions)
-- turns there ('turned'). R90: a wave aims at its sector, not at one card.
-- While its base's book holds its card the wave keeps it ('kept', with the
-- book's current copy); when the card left the book (the target was found
-- missing) the wave turns to the freshest current card of the same sector that
-- is no lured one, else to its base's first candidate for the wave's slots,
-- which may be an outpost ('turned'). Nil when neither exists. Only targets
-- taken from the book are checked: a card the wave found on its own trail is
-- its own witness.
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
    decisions.again(wave,tick)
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

-- A wave's outcome ('destroyed', 'regrouped', 'done' or 'dissolved') is counted,
-- and a wave with a chosen composition records its trial at that composition's
-- front, once. One that was never sent has ordered no clutch for the next cycle.
function cycle.on_outcome(s,wave,outcome,tick)
  local outcomes=state().outcomes
  outcomes[outcome]=(outcomes[outcome] or 0)+1
  if not wave.sent then owe(wave.base,wave.slots,tick) end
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
    root.bases[id]={clutch={preset=NESTS,bought=game.tick}}
  end
end

function cycle.status()
  local root=storage.fed_cycle
  local status={hatching=0,waiting=0,bought=0,alone=0,ended={},outcomes={}}
  if not root then return status end
  for _,id in ipairs(ordered.keys(root.bases)) do
    local row=root.bases[id]
    if row.clutch and not row.clutch.ready then status.hatching=status.hatching+1
    elseif row.clutch or cycle.called(id) then status.waiting=status.waiting+1 end
  end
  status.bought,status.alone=root.bought,root.alone
  for reason,n in pairs(root.ended) do status.ended[reason]=n end
  for outcome,n in pairs(root.outcomes) do status.outcomes[outcome]=n end
  return status
end

return cycle
