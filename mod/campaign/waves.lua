-- Commanded waves (spec 5.2.2): vanilla attack groups the Director commands
-- after they gather. A wave is tracked only by its group's unique_id in
-- storage.fed_waves, with its own members by unit number; is_script_driven
-- stays false on a commanded vanilla group and never names a wave.
--
-- * Next order in the completion event: the engine disbands a commanded group
--   left without a command at its next update (16-299 ticks, measured), so
--   every completion of a wave's order gives the next order in the same event:
--   the next step, a renewed hold, a re-issue (waiting as a stop of at most 60
--   ticks), the way home, or destroy(). The poll is only a safety net.
-- * Death: the last tracked member dying or leaving marks the wave, and the
--   next 15-tick check finds it dead outside the poll budget.
--   on_object_destroyed arrives 43-56 ticks later and only cleans up.
-- * A lost group (ruling T37-14): the engine can delete the group of a living wave as
--   it fails its order, and so can a script. The members no other group took form a new
--   group under the same record in the tick the Director learns of it, and get the
--   wave's order again. The second time within 600 ticks the wave walks home.
-- * Focus fire (5.2.14 points 5 and 6): while an attack step on a seen
--   turret runs, the wave's focus is that turret. Every 15-tick slot the
--   poll checks each focused wave: a turret that no longer stands gives the
--   next step (the completion usually gives it first), and a turret whose
--   health has not fallen over 300 ticks in which members hit it (waves.hit)
--   aborts the suppression: the wave files the repair rate it saw in its
--   notes, regroups to its staging point and holds there as a reserve for a
--   merge. A turret a member newly sees re-plans a wave on an
--   attack plan of any kind, at most once per 120 ticks: once it covers the
--   wave's corridor, focus steps on that corridor replace the rest of the
--   plan, a direct strike's compound order included.
-- * Razing (5.2.6, ruling T37-9): a strike the engine reports as completed is
--   done once its targets are gone. The wave attacks each one still standing in its
--   sight itself, one after another, and the poll watches these attacks as it does a
--   focus fire, without the repair abort.
-- * No headway (ruling T37-15): a strike or an attack in which the members fought for
--   1,200 ticks and brought nothing to a new lowest health is given up like a stale
--   order: nothing can hurt its target, or repair of it or of what stands before it
--   wins. The target is out for this wave, and its notes tell the base that the sector
--   is out of reach. Outside the second in a row ends the attacks. Inside none does: the
--   wave takes its next target, and once none is left it attacks what it sees again.
-- * Going on (5.2.14 point 5, rulings T37-10 and T37-11): once the steps of a wave
--   that was sent are done it looks around and takes its next target from where it
--   stands (wave_orders.further), until nothing is left it can take; then it walks
--   home. One wave looks around in a tick; the others wait for their turn in a short
--   stop, the lowest unique_id first. From the moment it stands behind a hole of a
--   defense line it is inside (wave.inside, breach.passed): it no longer regroups, a
--   turret that repair keeps up with ends only that attack, and no breach calls it
--   away.
-- * Attack chain (5.6, wave_chain): a wave that leaves with melee and ranged
--   members has a support group that follows its front. wave.members and
--   wave.slots count both groups. The wave's orders go to the front; the
--   support group gets its own from the chain. A wave that regroups, goes
--   home or dissolves ends its chain first, and when the front is gone the
--   support group goes on as the wave's group, under the same record: with
--   more than half its dispatch slots on its current step, else it
--   regroups, or without a staging point walks home.
-- * Release = dissolve: a released wave walks home to its base's nearest
--   living member nest, round the traps and turrets it knows of, and is destroyed
--   there; with home out of reach, or when the map is switched off, it is destroyed in
--   place. destroy() only unlinks the members, which then stand idle for vanilla to
--   gather again. set_autonomous() is never used.
local retry=require('field.command_retry')
local limits=require('field.command_limits')
local ordered=require('field.ordered')
local bases=require('field.bases')
local arrival=require('field.arrival')
local trail=require('field.trail')
local orders=require('campaign.wave_orders')
local deadlines=require('field.deadlines')
local map_rules=require('campaign.map_rules')
local budget=require('campaign.wave_budget')
local adoption=require('campaign.wave_adoption')
local notes=require('campaign.wave_notes')
local targets=require('campaign.wave_targets')
local wave_trail=require('campaign.wave_trail')
local decisions=require('campaign.wave_decisions')
local cycle=require('campaign.wave_cycle')
local funnel=require('field.funnel')
local breach=require('field.breach')
local crossing=require('field.line_crossing')
local contacts=require('field.contact_map')
local seen_turret=require('field.seen_turret')
local order=require('campaign.target_order')
local roster=require('campaign.wave_roster')
local chain=require('campaign.wave_chain')
local waves={limit=256,poll_budget=4,stale_ticks=3600,stale_limit=2}

local LIMIT,BUDGET,STALE,STALE_LIMIT=waves.limit,waves.poll_budget,waves.stale_ticks,waves.stale_limit
local SPACING=limits.spacing
-- A released wave that failed its walk home twice is dissolved where it stands.
local HOME_REISSUES=1
-- Waves the Director has sent at a target; the oldest goes first above the bound.
local SENT={dispatched=true,breach=true}
-- Target size base B and hold window by difficulty (5.2.4).
local BASE_SLOTS={easy=8,medium=12,hard=16,nightmare=20}
local HOLD_TICKS={easy=1800,medium=3600,hard=5400,nightmare=7200}
-- Regroup (5.2.7): half the dispatch slots lost within 1,200 ticks of the
-- first casualty.
local REGROUP_TICKS=1200
-- No completed order for 18,000 ticks makes a wave stale even while it fights.
local STALE_CEILING=18000
-- A wave on its way home came nearer when it gained 16 tiles.
local HOME_GAIN=16
-- A wave tries at most three targets for a staging point (5.2.5), and stages
-- again at most twice for one target.
local STAGING_TARGETS,RESTAGES=3,2
-- Repair abort (5.2.14): a focused turret's health has not fallen over
-- 300 ticks of attack. More than 200 ticks without a hit interrupt it: the
-- slowest attack, an artillery spitter's, comes every 150.
local REPAIR_TICKS,LULL_TICKS=300,200
-- No headway (wave.siege): over 1,200 ticks of a fight nothing fell to a new lowest
-- health. At most 64 damaged things are kept.
local SIEGE_TICKS,SIEGE_LOWS=1200,64
-- A wave whose turn to look around has come holds up the others for at most 5 ticks: its
-- stop ends late while it fights.
local TURN_TICKS=5
-- A wave that loses its group twice within 600 ticks goes on no more.
local REFORM_TICKS=600
-- Re-plan (5.2.14 point 6) at most once per 120 ticks.
local REPLAN_TICKS=order.replan_ticks

function waves.state()
  local s=storage.fed_waves
  if not s then
    s={records={},groups={},cursor=0,registrations={},marked={},released={}}
    storage.fed_waves=s
  end
  return s
end

function waves.migrate()
  waves.state()
  breach.state()
end

-- Unit slots come from the fed-roles mod-data table; a unit it does not list
-- (another mod's enemy) counts one slot. Prototypes never change at runtime,
-- so the table is read once.
local role_units
function waves.slots_of(name)
  if role_units==nil then
    local entry=prototypes.mod_data['fed-roles']
    role_units=entry and entry.data.units or false
  end
  local row=role_units and role_units[name]
  return row and row.slots or 1
end

function waves.slots(entity) return waves.slots_of(entity.name) end

-- Why the Director does not command waves now, or nil when it does.
local function off_reason(options)
  local nauvis=game.surfaces.nauvis
  if not (options and options.enabled and options.recruitment=='free-units') or game.simulation then return 'disabled' end
  if options.reference then return 'reference' end
  if not nauvis or nauvis.peaceful_mode then return 'peaceful' end
end

local function count(reason)
  local released=waves.state().released
  released[reason]=(released[reason] or 0)+1
  funnel.count('waves_released',1)
end

-- The record goes; its registration stays until on_object_destroyed clears it.
local function remove(wave)
  local s=waves.state()
  s.records[wave.id]=nil
  s.marked[wave.id]=nil
  for id,key in pairs(s.groups) do
    if key==wave.id then s.groups[id]=nil end
  end
end

-- A wave whose living members all stand in other groups ends like a wave at its end
-- (done): the cycle records its outcome.
local function vanish(wave,tick)
  cycle.on_outcome(storage.fed_combat,wave,'done',tick)
  remove(wave)
end

-- Bound: above 256 records the oldest wave is released once its current
-- order completes: the oldest sent at a target, else the oldest in any phase
-- (ties by unique_id). A wave already walking home or due for release is not
-- chosen again.
local function bound(s)
  local sent,any
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if not wave.release_due and wave.phase~='home' then
      if SENT[wave.phase] and (not sent or wave.adopted<sent.adopted) then sent=wave end
      if not any or wave.adopted<any.adopted then any=wave end
    end
  end
  local oldest=sent or any
  if oldest then oldest.release_due='bound' end
end

function waves.register(group,base,tick)
  local s=waves.state()
  if table_size(s.records)>=LIMIT then bound(s) end
  local members,slots={},0
  for _,unit in ipairs(group.members) do
    members[unit.unit_number]=unit
    slots=slots+waves.slots(unit)
  end
  local wave={id=group.unique_id,group=group,registration=script.register_on_object_destroyed(group),base=base,
    adopted=tick,origin={x=group.position.x,y=group.position.y},slots=slots,members=members,phase='adopted',steps={},
    step=1,completed=tick,stale=0}
  s.records[wave.id]=wave
  s.registrations[wave.registration]=wave.id
  return wave
end

-- The point or target that names an order for command_retry: a compound
-- order is named by its last step.
local function order_key(step)
  if step.type=='compound' then return order_key(step.commands[#step.commands]) end
  if step.destination then return {x=step.destination.x,y=step.destination.y} end
  return nil,step.target_id
end

-- The ticks without a fight after which the order counts as stale: 3,600, and for a way
-- longer than a leg as long as a party gets for it (deadlines).
local function patience(wave,step)
  local way,pace={wave.group.position},deadlines.pace(wave.group.members)
  for _,c in ipairs(step.commands or {step}) do way[#way+1]=c.destination or c.position end
  local length=deadlines.length(way)
  return length/pace>orders.leg_ticks and deadlines.at(length,pace,0) or STALE
end

-- An attack step makes its turret or building the wave's focus, watched from the
-- tick.
local function give(wave,step,tick)
  wave.waiting,wave.turn,wave.patience=nil,nil,patience(wave,step)
  wave.command_point,wave.target_id=order_key(step)
  wave.focus=step.type=='attack' and {id=step.target_id,name=step.name,position=step.position,surface=step.surface,tick=tick,
    distraction=step.distraction,raze=step.raze} or nil
  orders.issue(wave,step)
end

-- The wave's lowest-numbered tracked member still in its group.
local function leader(wave)
  local best
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] and (not best or unit.unit_number<best.unit_number) then best=unit end
  end
  return best
end

local function home_tile(wave)
  local s=storage.fed_combat
  local base=bases.get(s,wave.base)
  local unit=base and leader(wave)
  local nest=unit and bases.home(s,base,unit)
  return nest and arrival.home_point(nest,unit)
end

-- The tracked members still in the wave's groups, and their slots.
local function recount(wave)
  local present,slots={},0
  for _,unit in ipairs(roster.units(wave)) do
    present[unit.unit_number]=unit
    slots=slots+waves.slots(unit)
  end
  wave.members,wave.slots=present,slots
end

-- Units join the wave's group and are tracked by it.
local function take(wave,list)
  for _,unit in ipairs(list) do
    wave.group.add_member(unit)
    wave.members[unit.unit_number]=unit
  end
  recount(wave)
end

-- A wave that walks back does so as one group.
local function end_chain(wave,reason)
  if not wave.support then return end
  chain.finish(waves.state(),wave,reason)
  recount(wave)
end

-- The wave walks home in legs without fighting, so it leaves the fight it is
-- in and its notes arrive (ruling N-2), or is dissolved in place when no home is
-- in reach. A trail march, a breach or a chain ends either way. It goes round the traps
-- and turrets it knows of (ruling T37-16, wave_orders.homeward), or straight. wave.left
-- is what is left of its way at the last look or completed leg. A called clutch
-- stays one on its way back, whatever sent it, and waits at its nests again.
local function walk_home(wave,tick,straight)
  wave.march,wave.breach=nil,nil
  end_chain(wave,'home')
  local tile=home_tile(wave)
  if not tile then return waves.dissolve(wave,'home_unreachable') end
  wave.phase='home'
  wave.steps,wave.step=orders.homeward(storage.fed_combat,wave,tile,straight),1
  wave.left=orders.left(wave,1)
  waves.advance(wave,tick)
end

-- The wave does not get on with its way home: it leaves the way round for the straight
-- one, and is dissolved where it stands when that is the one it is on.
local function home_blocked(wave,tick)
  if wave.steps[wave.step].around then return walk_home(wave,tick,true) end
  waves.dissolve(wave,'home_unreachable')
end

-- A breach order (5.2.6): a widen is attack_area at the seen turret and a
-- wait attack_area at the breach (radius 12, by_damage), a push
-- attack_area at its point (16, by_enemy), each at the end of the walk
-- there; a hold is a stop of 600 ticks where the wave stands.
local function breach_steps(wave,order)
  if order.kind=='hold' then return {{type='stop',ticks=orders.hold_ticks,distraction='by_enemy'}} end
  if order.kind=='push' then return orders.strike(wave,orders.strike_at(order.position)) end
  return orders.strike(wave,{type='attack_area',destination=order.position,radius=breach.widen_radius,distraction='by_damage'})
end

local onward,inside

-- Gives the wave its current step; an attack on a turret that no longer
-- stands is skipped, and for a wave that is inside the one through its hole. Once its
-- steps are done a wave at a breach takes its next breach order, and after that a wave
-- that was sent goes on to its next target; any other wave walks home.
function waves.advance(wave,tick)
  local step=wave.steps[wave.step]
  while step and (orders.gone(step) or step.through and inside(wave,tick)) do
    wave.step=wave.step+1
    step=wave.steps[wave.step]
  end
  if not step and wave.breach then
    local order=breach.next(storage.fed_combat,wave,tick)
    if order then wave.steps,wave.step=breach_steps(wave,order),1 end
    step=wave.steps[wave.step]
  end
  if not step then
    if SENT[wave.phase] then return onward(wave,tick) end
    return walk_home(wave,tick)
  end
  retry.forget(wave)
  give(wave,step,tick)
end

local function next_step(wave,tick)
  wave.step=wave.step+1
  waves.advance(wave,tick)
end

-- Target size (5.2.4): min(max_unit_group_size, round(B x (1 + 3 x
-- evolution))).
function waves.target_slots(rules,evolution)
  local size=math.floor(BASE_SLOTS[rules.difficulty]*(1+3*evolution)+0.5)
  return math.min(game.map_settings.unit_group.max_unit_group_size,size)
end

-- The end of a hold that counts from the tick: one window, or so many.
function waves.hold_deadline(rules,from,windows)
  return from+(windows or 1)*HOLD_TICKS[rules.difficulty]
end

local function evolution() return game.forces.enemy.get_evolution_factor(game.surfaces.nauvis) end
-- The map's rules with the budget's pause (defense_only) at the tick.
local function rules_now(tick) return budget.wave_rules(storage.fed_director,budget.rules(map_rules.get()),tick) end

-- The wave's target size and hold deadline under the current rules; a
-- reserve holds to its deadline whatever its size, and a clutch that waited at
-- its nests for a wave of its base (waited) needs no size more.
local function refresh(wave,rules,evo)
  if not wave.hold_from then return end
  if not wave.reserve then wave.target_slots=wave.waited and 0 or waves.target_slots(rules,evo) end
  wave.hold_deadline=waves.hold_deadline(rules,wave.hold_from)
end

local on_target

-- A wave counts as dispatched once, at the first order that sends it out: a
-- dispatch from its staging point or the first leg of a trail march (a
-- baseless wave attacks only after its trail's first leg).
local function dispatched(wave)
  if wave.sent then return end
  wave.sent=true
  funnel.count('waves_dispatched',1)
end

-- The wave leaves on its current step, as a chain when it has melee and
-- ranged members, with a head start of its support group.
local function leave(wave,tick)
  dispatched(wave)
  inside(wave,tick,true)
  if chain.depart(waves.state(),wave,tick) then recount(wave) end
  waves.advance(wave,tick)
end

-- A wave that was sent is inside from the first look that finds it behind a hole: as it
-- leaves, when it came through one on the walk to its staging point.
inside=function(wave,tick,leaves)
  if not wave.inside and SENT[wave.phase] then
    wave.inside=breach.passed(storage.fed_combat,wave,tick,leaves)
    if wave.inside then wave.track=nil end
  end
  return wave.inside~=nil
end

-- The ticks the wave waits until it may look around, nil when it is its turn: no wave
-- looked in this tick, and none with a lower unique_id waits for it (wave.turn, the tick
-- its stop ends, less than 5 ticks ago). Each wave it waits for takes a tick.
local function queued(wave,tick)
  local s,before=waves.state(),0
  for id,other in pairs(s.records) do
    if id<wave.id and other.turn and tick-other.turn<TURN_TICKS then before=before+1 end
  end
  if s.looked==tick or before>0 then return before+1 end
  s.looked=tick
end

-- The wave's steps are done: it goes on to the next target around it, out of a breach
-- as well, or walks home. The target it came for stays the one it stages for
-- (wave.aim), and the first casualty counts anew for its regroup. While other waves look
-- it stops and fights back.
onward=function(wave,tick)
  local wait=queued(wave,tick)
  if wait then
    wave.steps,wave.step={{type='stop',ticks=wait,distraction='by_enemy'}},1
    waves.advance(wave,tick)
    wave.turn=tick+wait
    return
  end
  local option=orders.further(storage.fed_combat,wave,inside(wave,tick),tick)
  if not option then return walk_home(wave,tick) end
  wave.phase,wave.breach,wave.breach_sector,wave.first_casualty='dispatched',nil,nil,nil
  wave.aim=wave.aim or wave.target
  wave.steps,wave.step=orders.take(wave,option),1
  leave(wave,tick)
end

-- The way its base sends the wave (wave.way): the hole it knows that the walk along the
-- points leads through, or none.
local function send_through(wave,points,tick)
  local p=breach.led(storage.fed_combat,wave,points,tick)
  wave.way=p and {position=p}
end

-- The wave leaves with what it has on its current steps and counts as
-- dispatched: a wave too large for one group splits (wave_orders), the second
-- group 60 ticks behind on the same steps and the same breach. The base's next cycle
-- starts under the rules.
local function launch(wave,tick,rules)
  wave.first_casualty=nil
  local w=wave.corridor and wave.corridor.weak_point
  if w and not wave.breach then wave.way={position={x=w.position.x,y=w.position.y}}
  elseif wave.corridor and not wave.breach then
    local points={wave.group.position}
    for i=2,#wave.corridor.path do points[i]=wave.corridor.path[i] end
    send_through(wave,points,tick)
  end
  local second=orders.split(wave,tick,waves.register,waves.slots)
  if second then
    recount(wave)
    -- The split half of a wave is that wave for the clutch it buys now. The
    -- front its mix was chosen for (mix_front) stays with the wave alone, so
    -- one purchase records one composition outcome.
    second.dispatch_slots,second.mix,second.half_of=second.slots,wave.mix,wave.id
    if wave.breach then
      second.phase,second.redirected,second.breach=wave.phase,wave.redirected,breach.copy(wave.breach)
      second.breach_sector=wave.breach_sector
    end
    if wave.way then second.way={position=wave.way.position,slots=second.slots} end
    second.track=wave.track and crossing.copy(wave.track)
    leave(second,tick)
  end
  wave.dispatch_slots=wave.slots
  if wave.way then wave.way.slots=wave.slots end
  cycle.on_dispatch(storage.fed_combat,wave,tick,rules)
  leave(wave,tick)
end

-- The wave goes at its target's goal with what it has: an attack_area there.
-- Only a wave without a base, or whose base is gone, attacks so: it has no line to
-- stage on. So does one whose march led it inside: it does not turn back.
local function attack(wave,target,tick)
  wave.target,wave.phase,wave.dispatch_slots=target,'dispatched',wave.slots
  wave.steps,wave.step={orders.strike_at(target.goal)},1
  leave(wave,tick)
end

-- No corridor leads from the wave's base to its target.
local function no_corridor(wave,tick)
  if bases.get(storage.fed_combat,wave.base) then return waves.release(wave,'no_staging') end
  attack(wave,wave.target,tick)
end

-- A holding wave goes with its next step: a reserve walks home, a wave the
-- operation model turned or whose card left its base's book turns first
-- (cycle.retarget; checked is true when the caller just did that), a wave
-- that waited to merge takes the default plan of a wave that goes, then it leaves.
local function go(wave,tick,rules,checked)
  if wave.reserve then return walk_home(wave,tick) end
  if not checked and not on_target(wave,tick) then return end
  if wave.merging then
    local steps=orders.plan_default(storage.fed_combat,wave,tick,true)
    if not steps then return no_corridor(wave,tick) end
    orders.hold(wave,steps)
  end
  wave.phase='dispatched'
  wave.step=wave.step+1
  launch(wave,tick,rules)
end

local STAGED={staging=true,holding=true,regrouping=true}
-- Waves that have not left their staging point.
local STAYING={staging=true,holding=true}
local HOLDING={holding=true}
-- Waves on their way to a staging point.
local COMING={staging=true,regrouping=true}
-- Waves merge only when they hold at staging points within 16 tiles.
local MERGE_NEAR=16

-- A Director clutch serves its base's next cycle: it meets only a wave
-- adopted in or after the tick the clutch was bought, never the wave that
-- bought it or the half that wave split off. The clutch of a migrated brood has
-- no buyer (cycle.migrate).
local function serves(clutch,wave)
  return wave.adopted>=clutch.bought and not (clutch.buyer and (wave.id==clutch.buyer or wave.half_of==clutch.buyer))
end

local function joins(a,b)
  if a.clutch then return serves(a.clutch,b) end
  return not b.clutch or serves(b.clutch,a)
end

-- The target a wave came for and stages for, also while its plan strikes a
-- peripheral one.
local function stages_for(wave) return wave.aim or wave.target end

-- Another wave of the base in one of the phases that stages for the same target
-- sector (the lowest unique_id); with near, only one whose staging point lies within
-- that many tiles of the wave's. A called clutch has any sector: it looks for a wave
-- whatever the sector, and a wave meets one near its point. A wave whose group the
-- engine took apart keeps its record until the next check and is none.
local function fellow(wave,phases,near)
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local other=s.records[id]
    if other~=wave and other.group.valid and other.base==wave.base and other.staging and phases[other.phase]
        and other.target and (wave.clutch or near and other.clutch or stages_for(other).sector==stages_for(wave).sector) and joins(wave,other)
        and (not near or (other.staging.x-wave.staging.x)^2+(other.staging.y-wave.staging.y)^2<=near^2) then
      return other
    end
  end
end

-- The wave's own staging point: for the given target, else for the base's
-- next candidates in the default order, at most three targets in all. The
-- wave keeps the target it found one for; nil when none has one.
local function own_staging(wave,target,tick)
  local tried,taken=0,{}
  local function try(t)
    if t.card then taken[t.card.id]=true end
    tried,wave.target=tried+1,t
    local corridor=orders.approach(storage.fed_combat,wave)
    return corridor and corridor.staging
  end
  local point=try(target)
  if point then return point end
  for _,c in ipairs(targets.candidates(storage.fed_combat,wave.base,tick,wave.slots)) do
    if tried>=STAGING_TARGETS then return end
    if not taken[c.card.id] then
      point=try(c)
      if point then return point end
    end
  end
end

-- The ticks a group of the units takes from one point to another at its pace.
local function walk_ticks(units,from,to) return deadlines.length{from,to}/deadlines.pace(units) end

-- The tick the wave leaves its staging point: as it arrives with its target size,
-- else at its hold deadline.
local function leaves(wave,tick)
  if not (wave.target_slots and wave.slots>=wave.target_slots) then return wave.hold_deadline end
  return tick+(wave.phase=='staging' and walk_ticks(wave.group.members,wave.group.position,wave.staging) or 0)
end

-- The wave of the base that a clutch of the given units, which stand together
-- with the first of them, can join at its staging point before it leaves (the
-- lowest unique_id).
local function host(base,clutch,units,tick)
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if wave.base==base and wave.group.valid and STAYING[wave.phase] and not wave.clutch and not wave.release_due
        and serves(clutch,wave) and tick+walk_ticks(units,units[1].position,wave.staging)<=leaves(wave,tick) then
      return wave
    end
  end
end

-- A Director clutch and its base's next wave meet whatever their sectors
-- (5.2.11): the clutch takes the wave's target and walks to its staging point.
-- The merged wave keeps the wave's hold.
local function call(clutch,wave,tick)
  clutch.target,clutch.staging,clutch.hold_from,clutch.restaged=stages_for(wave),wave.staging,wave.hold_from,nil
  clutch.phase,clutch.arrival='staging','staging'
  clutch.steps,clutch.step=orders.walk(clutch,wave.staging,'by_damage'),1
  waves.advance(clutch,tick)
end

-- A called clutch does not wait at a staging point without its wave (ruling
-- N-10): it walks on while a wave it may join is on its way to the point or holds
-- there, else to another it still reaches in time, else back to its nests. With
-- stands it is at the point and needs an order: it holds while the wave comes.
-- One without a living member waits for its check.
local function follow(clutch,tick,stands)
  if next(clutch.members)==nil then return end
  if fellow(clutch,STAYING,MERGE_NEAR) then
    if not stands then return end
    orders.hold(clutch,{})
    return waves.advance(clutch,tick)
  end
  local wave=host(clutch.base,clutch.clutch,roster.units(clutch),tick)
  if wave then return call(clutch,wave,tick) end
  walk_home(clutch,tick)
end

-- The clutch called to the wave's staging point.
local function clutch_for(wave)
  local clutch=cycle.called(wave.base)
  return clutch and STAYING[clutch.phase] and clutch.group.valid and joins(wave,clutch)
    and clutch.staging.x==wave.staging.x and clutch.staging.y==wave.staging.y and clutch or nil
end

-- The wave leaves its own order for a breach order.
local function take_breach(wave,order)
  decisions.leave(wave)
  wave.march,wave.arrival,wave.phase=nil,nil,'breach'
  wave.steps,wave.step=breach_steps(wave,order),1
end

-- The wave takes a breach order (5.2.6) in place of its own: a wave not
-- sent yet (on its way to or holding at its staging point, or just adopted)
-- leaves with it as its dispatch. The clutch called to its staging point goes to
-- the breach with it as its part, while the entry takes another wave.
local function to_breach(wave,order,tick,rules)
  local entry=breach.entry(wave.breach.entry)
  local clutch=STAGED[wave.phase] and entry.waves<breach.waves_per_entry and clutch_for(wave)
  if clutch then clutch.clutch=nil end
  take_breach(wave,order)
  if wave.sent then leave(wave,tick) else launch(wave,tick,rules) end
  if not clutch then return end
  take_breach(clutch,breach.join(clutch,entry,tick))
  clutch.dispatch_slots=clutch.slots
  leave(clutch,tick)
end

-- The walk to its staging point leads the wave through a hole, or none.
local function send_staging(wave,tick)
  send_through(wave,{wave.group.position,wave.staging},tick)
  if wave.way then wave.way.slots=wave.slots end
end

-- The wave walks to the staging point of its target (5.2.5): the one a wave
-- of its base already uses for that sector, else its own; a target without one
-- gives way to the next candidate. With no standable staging point for any of
-- three targets the wave is released.
local function stage(wave,target,tick,rules)
  wave.target,wave.aim,wave.march,wave.first_casualty,wave.restaged=target,nil,nil,nil,nil
  local other=fellow(wave,STAGED)
  if other then wave.target,wave.staging=stages_for(other),other.staging
  else wave.staging=own_staging(wave,target,tick) end
  if not wave.staging then return waves.release(wave,'no_staging') end
  send_staging(wave,tick)
  wave.hold_from=wave.adopted
  refresh(wave,rules,evolution())
  wave.phase,wave.arrival='staging','staging'
  wave.steps,wave.step=orders.walk(wave,wave.staging,'by_damage'),1
  waves.advance(wave,tick)
end

-- One step of the pollution-trail march becomes the wave's next order: the
-- next leg, the target it found, or the way home.
local function march(wave,result,tick)
  if result.position then
    -- The first leg of a trail march is the wave's dispatch for its cycle.
    local first=wave.phase~='dispatched'
    wave.phase='dispatched'
    wave.steps,wave.step={orders.leg(wave,result.position,'by_damage')},1
    if first then
      dispatched(wave)
      cycle.on_dispatch(storage.fed_combat,wave,tick,rules_now(tick))
    end
    return waves.advance(wave,tick)
  end
  if not result.target then return walk_home(wave,tick) end
  wave.march=nil
  if not inside(wave,tick) and bases.get(storage.fed_combat,wave.base) then return stage(wave,result.target,tick,rules_now(tick)) end
  attack(wave,result.target,tick)
end

-- The target that has become clearly weaker than the wave's own (targets.weaker) and has
-- a staging point, or nil. It stays at one the operation model or its plan chose.
local function weaker(wave,tick)
  local s,own=storage.fed_combat,wave.target
  if not own or (wave.aim and wave.aim~=own) or decisions.chose(wave,tick) then return end
  local other=targets.weaker(s,wave,tick,order.seen(s,wave))
  if not other then return end
  wave.target=other
  local corridor=orders.approach(s,wave)
  wave.target=own
  return corridor and corridor.staging and other or nil
end

-- R90 (cycle.retarget): a wave whose card left its base's book turns to
-- another card and walks to that target's staging point, and so does one for which
-- another target has become clearly weaker; with no witnessed target left it
-- marches the pollution trail. True when the wave keeps its target.
on_target=function(wave,tick)
  local turn=cycle.retarget(storage.fed_combat,wave,tick)
  if turn=='kept' then
    local other=weaker(wave,tick)
    if not other then return true end
    decisions.leave(wave)
    wave.target,turn=other,'turned'
  end
  if turn=='turned' then stage(wave,wave.target,tick,rules_now(tick))
  else
    wave.target={kind='trail'}
    march(wave,wave_trail.begin(storage.fed_combat,wave,tick),tick)
  end
  return false
end

-- The default order (5.2.3) in the adoption tick: a breach in reach, which
-- the wave joins at once, a new weaker outpost, the base's weakest
-- witnessed sector, or the pollution trail.
local function start(wave,tick,rules)
  local target=targets.choose(storage.fed_combat,wave,tick,rules)
  if target.kind=='breach' then
    wave.target=target
    return to_breach(wave,breach.join(wave,breach.entry(target.entry),tick),tick,rules)
  end
  if target.kind~='trail' then return stage(wave,target,tick,rules) end
  wave.target=target
  march(wave,wave_trail.begin(storage.fed_combat,wave,tick),tick)
end

-- The wave leaves its staging point for another, chosen by the same rule, and
-- goes there without fighting. It stages for the target it came for, also when
-- its plan strikes a peripheral one. What else of its base is on its way to the
-- old point for that sector comes to the new one. The hold runs on. False when
-- there is no other staging point. wave.restaged counts the times for this target;
-- it is set once the wave's staging point is one it was moved to.
local function restage(wave,tick)
  local old,struck=wave.staging,wave.target
  local target=stages_for(wave)
  local point=own_staging(wave,target,tick)
  if not point then
    wave.target=struck
    return false
  end
  local kept=wave.target==target
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local other=s.records[id]
    if other~=wave and other.group.valid and other.base==wave.base and COMING[other.phase]
        and other.staging.x==old.x and other.staging.y==old.y and stages_for(other).sector==target.sector then
      if not kept then decisions.leave(other) end
      other.target,other.aim,other.staging,other.restaged=wave.target,nil,point,other.restaged or 0
      if other.arrival~='reserve' then send_staging(other,tick) end
      other.steps,other.step=other.arrival=='reserve' and orders.withdraw(other,point) or orders.walk(other,point,'by_damage'),1
      waves.advance(other,tick)
    end
  end
  if not kept then decisions.leave(wave) end
  wave.aim,wave.restaged=nil,kept and (wave.restaged or 0)+1 or 0
  wave.staging,wave.phase,wave.arrival=point,'staging','staging'
  wave.steps,wave.step=orders.withdraw(wave,point),1
  waves.advance(wave,tick)
  return true
end

-- The wave holds on, unless a turret it has learned of reaches its staging
-- point (ruling N-3) or the place where it stands, which after a march lies on
-- the turret's side of the point: then it stages again, at most twice for its
-- target, and after that it goes. With renew its stop is given again.
local function stay(wave,tick,rules,renew)
  local seen=order.seen(storage.fed_combat,wave)
  if trail.in_reach(seen,wave.staging) or trail.in_reach(seen,wave.group.position) then
    if (wave.restaged or 0)<RESTAGES and restage(wave,tick) then return end
    decisions.leave(wave)
    return go(wave,tick,rules)
  end
  if renew then waves.advance(wave,tick) end
end

-- At the staging point (5.2.9, 5.2.14 point 7): a wave whose card left the
-- book turns first (R90); it holds on its plan while wave_decisions says so
-- (its wave question, else the default: below target size before
-- the deadline, or while its plan waits to merge), then goes on it; with no
-- corridor left the wave is released, or attacks when its base is gone.
local function at_staging(wave,tick,rules)
  if not on_target(wave,tick) then return end
  wave.aim=wave.target
  local d=decisions.at_staging(storage.fed_combat,wave,tick)
  if not d.staged then return no_corridor(wave,tick) end
  if d.hold then return stay(wave,tick,rules,true) end
  go(wave,tick,rules,true)
end

-- The wave takes its decision where it stands: a called clutch follows its wave, a
-- reserve holds to its deadline, any other wave takes the staging decision.
local function decide_here(wave,tick,rules)
  if wave.clutch then return follow(wave,tick,true) end
  refresh(wave,rules,evolution())
  if wave.reserve then
    orders.hold(wave,{})
    return stay(wave,tick,rules,true)
  end
  at_staging(wave,tick,rules)
end

-- A wave with the front its mix was chosen for (mix_front) records that
-- purchase's outcome, so a donor's front goes with its mix to a host without
-- one. When both carry a front the host keeps its own, and the donor's
-- purchase ends without a trial: the merged wave's result cannot be
-- separated. A host that was a clutch is none any more: it takes the target of the
-- wave, and the size of any wave.
local function take_mix(host,donor)
  if donor.mix_front and not host.mix_front then host.mix,host.mix_front=donor.mix,donor.mix_front end
  if host.clutch then host.target=stages_for(donor) end
  host.clutch,host.waited=nil,nil
end

-- Arrived at the staging point, or back at it to regroup as a reserve. A
-- wave of the base holding there for the same sector, or a called clutch and a wave
-- it serves whatever their sectors, merges with it: the smaller into the larger
-- (ties into the older), and the donor's notes go to the host, which keeps the
-- earlier hold deadline and counts as sent only when both were. If a group turns
-- invalid mid-merge, the other wave keeps what it holds, its own notes included. The
-- wave that stays takes the staging decision, which replaces any hold it had.
local function arrive(wave,tick)
  local rules=rules_now(tick)
  if wave.arrival=='reserve' then
    wave.reserve,wave.hold_from,wave.target_slots,wave.breach_sector=true,tick,nil,nil
  end
  wave.arrival,wave.way=nil,nil
  local other=fellow(wave,HOLDING,MERGE_NEAR)
  local stays=wave
  if other then
    local host,donor=other,wave
    if wave.slots>other.slots or (wave.slots==other.slots and wave.id<other.id) then host,donor=wave,other end
    local from=math.min(host.hold_from,donor.hold_from)
    orders.merge(host,donor,tick)
    if host.group.valid then
      if not donor.group.valid or next(donor.members)==nil then
        host.hold_from,host.sent=from,host.sent and donor.sent
        notes.absorb(storage.fed_combat,host,donor)
        take_mix(host,donor)
        donor.phase='merged'
        funnel.count('waves_merged',1)
        remove(donor)
      end
      stays=host
    else
      vanish(host,tick)
      stays=donor
    end
    recount(stays)
    stays.reserve,stays.target=nil,stages_for(stays)
  end
  decide_here(stays,tick,rules)
end

-- Arrived home: the wave delivers its notes, the group is unlinked and its
-- units stand idle. A clutch that came back waits at its nests again.
local function finish(wave,tick)
  notes.deliver(storage.fed_combat,wave,tick)
  if not wave.clutch then cycle.on_outcome(storage.fed_combat,wave,'done',tick) end
  wave.phase='done'
  remove(wave)
  local units=roster.units(wave)
  wave.group.destroy()
  if wave.clutch then cycle.on_returned(wave,units,tick) end
end

-- A holding wave waits while wave_decisions holds it: a reply that may come, its
-- answer, or the default.
local function waits(wave,tick,rules)
  return decisions.hold(storage.fed_combat,wave,tick)
end

-- The wave's current order completed: a release falls due, the march takes
-- its next step, a hold is renewed until the wave goes, the next leg of a
-- walk follows, the walk home ends, or the wave arrives where it walked to.
local function proceed(wave,tick)
  if wave.release_due then return waves.release(wave,wave.release_due) end
  if wave.march then return march(wave,wave_trail.step(storage.fed_combat,wave,tick),tick) end
  if wave.phase=='holding' and wave.clutch then return follow(wave,tick,true) end
  if wave.phase=='holding' and wave.hold_deadline then
    local rules=rules_now(tick)
    if waits(wave,tick,rules) then return stay(wave,tick,rules,true) end
    return go(wave,tick,rules)
  end
  if wave.phase=='home' then
    if not wave.steps[wave.step+1] then return finish(wave,tick) end
    wave.left=orders.left(wave,wave.step+1)
  end
  if wave.steps[wave.step+1] then return next_step(wave,tick) end
  if wave.arrival then return arrive(wave,tick) end
  next_step(wave,tick)
end

-- The wave's strike completed: the attacks on what it left standing come next.
local function strike_on(wave)
  local step=wave.steps[wave.step]
  if not step then return end
  for i,attack in ipairs(orders.left_standing(storage.fed_combat,wave,step)) do table.insert(wave.steps,wave.step+i,attack) end
end

-- The order that failed for good was the wave's walk to its staging point or its
-- strike at its target: its sector is out of reach. A called clutch walks to a wave,
-- not to a target.
local function cut_off(wave)
  local step,goal=wave.steps[wave.step],wave.target and wave.target.goal
  if wave.clutch or not (step and goal) then return false end
  if wave.phase=='staging' then return wave.steps[wave.step+1]==nil end
  local strike=step.commands and step.commands[#step.commands] or step
  return strike.type=='attack_area' and strike.destination.x==goal.x and strike.destination.y==goal.y
end

-- The wave's order failed for good. A trail march ends with it (ruling N-1), as
-- at its deadline. A wave that does not reach the staging point it was moved to
-- takes its decision where it stands, and moves no more for its target (ruling
-- N-3). Any other wave takes its next step, and one that could not get to its
-- target notes the sector (ruling T37-2).
local function give_up(wave,tick)
  if wave.march then
    wave.march.deadline=tick
    return march(wave,wave_trail.step(storage.fed_combat,wave,tick),tick)
  end
  if wave.phase=='staging' and wave.restaged and not wave.steps[wave.step+1] then
    local p=wave.group.position
    wave.staging,wave.restaged,wave.arrival={x=p.x,y=p.y},RESTAGES,nil
    return decide_here(wave,tick,rules_now(tick))
  end
  orders.give_up(wave,wave.steps[wave.step])
  if cut_off(wave) then bases.note_unreachable(notes.of(wave),wave.target.sector,tick) end
  next_step(wave,tick)
end

-- A failed order waits as a stop until command_retry allows its re-issue; after
-- the second re-issue failed the wave gives it up.
local function recover(wave,tick)
  local outcome=retry.update(wave,tick,function()
    local step=wave.steps[wave.step]
    if not step or orders.gone(step) then return false end
    give(wave,step,tick)
    return true
  end)
  if outcome=='exhausted' then return give_up(wave,tick) end
  if outcome=='reissued' then return end
  wave.waiting=true
  orders.issue(wave,{type='stop',ticks=SPACING-(tick-wave.retry.failed_at)})
end

-- A failed order is retried; a failed attack on a turret that no longer
-- stands has done its work, and the wave takes its next step.
local function failed(wave,tick)
  if wave.release_due then return waves.release(wave,wave.release_due) end
  local step=wave.steps[wave.step]
  if step and orders.gone(step) then return next_step(wave,tick) end
  retry.failed(wave,'wave',tick)
  if wave.phase=='home' and wave.retry.reissues>=HOME_REISSUES then return home_blocked(wave,tick) end
  recover(wave,tick)
end

local settle

-- Factorio clears a group's command before it reports the completion. A group
-- that already holds a command of the type the Director last gave it reports
-- an order the Director replaced, and a unit's own completion may carry the
-- same number as a wave: neither is the wave's. A command of another type was
-- given by the engine, which replaced the wave's order: the wave gets its
-- order back. Only the command's type is compared; its destination is never
-- read. A group that is gone with the event has its wave settled at once.
function waves.on_command_completed(event)
  local wave=roster.wave(event.unit_number)
  if not wave then return false end
  local own=wave.support and wave.support.id==event.unit_number and wave.support.group or wave.group
  if not own.valid then
    settle(wave,event.tick)
    return true
  end
  if own~=wave.group then return chain.completed(wave,event) end
  if own.unique_id~=event.unit_number then return false end
  local current=wave.group.command
  if current and current.type==wave.issued then return false end
  -- The stop in which it waited for its turn to look around completes nothing.
  if not wave.turn then wave.stale=0 end
  wave.completed=event.tick
  if current then
    if wave.waiting then recover(wave,event.tick) else waves.advance(wave,event.tick) end
  elseif wave.waiting and not wave.release_due then recover(wave,event.tick)
  elseif event.result==defines.behavior_result.success then
    strike_on(wave)
    proceed(wave,event.tick)
  else failed(wave,event.tick) end
  return true
end

local function wave_of(group)
  return group and group.valid and roster.wave(group.unique_id)
end

-- True when the group is a commanded wave or its support group.
function waves.is_wave(group)
  return wave_of(group) and true or false
end

-- A vanilla group finished gathering: adoption decides whether it becomes a
-- wave, and a new wave gets its first order in the same tick. A group that
-- belongs to a wave already (a support group that starts) is none.
function waves.on_gathered(event)
  if waves.is_wave(event.group) then return end
  local options=map_rules.get()
  local wave=options and adoption.adopt(event.group,event.tick,budget.rules(options),waves.register,waves.is_wave)
  if not wave then return end
  funnel.count('waves_adopted',1)
  local rules=budget.wave_rules(storage.fed_director,budget.rules(options),event.tick)
  cycle.on_adopted(storage.fed_combat,wave,event.tick,rules)
  start(wave,event.tick,rules)
end

-- A wave's group is gone: the next check ends the wave with its outcome, or
-- lets its support group take over.
function waves.on_destroyed(event)
  local s=storage.fed_waves
  local id=s and s.registrations[event.registration_number]
  if not id then return end
  s.registrations[event.registration_number]=nil
  local wave=s.records[id]
  if not (wave and wave.registration==event.registration_number) then return end
  s.marked[id]=true
end

local function lose(wave,unit)
  local number=unit.unit_number
  if not wave.members[number] then return end
  wave.members[number]=nil
  wave.slots=wave.slots-waves.slots(unit)
  waves.state().marked[wave.id]=true
end

-- A unit died: a tracked member of a wave is lost. Any other entity is a
-- player defense, which may be a breach (5.2.6).
function waves.entity_died(event)
  if event.entity.type~='unit' then
    breach.record(event)
    return
  end
  local commandable=event.entity.commandable
  local wave=wave_of(commandable and commandable.parent_group)
  if not wave then return end
  if wave.members[event.entity.unit_number] then
    notes.death(wave,event.entity,event.damage_type,waves.slots(event.entity))
    if wave.phase=='dispatched' and not wave.first_casualty then wave.first_casualty=event.tick end
  end
  lose(wave,event.entity)
end

-- A unit left a group of a wave. One that stands in the wave's other group
-- by now (a chain formed or ended) has not left the wave.
function waves.unit_removed(event)
  local wave=wave_of(event.group)
  if not wave then return end
  local commandable=event.unit.commandable
  local now=commandable and commandable.parent_group
  if now and now.valid and now.unique_id~=event.group.unique_id and wave_of(now)==wave then return end
  lose(wave,event.unit)
end

-- While the Director commands, a recon unit the engine adds to a group goes
-- back to its party; any other unit joining a wave is tracked.
function waves.unit_added(event)
  if not off_reason(map_rules.get()) and adoption.guard(event.unit,event.tick,waves.is_wave) then return end
  local wave=wave_of(event.group)
  if not wave or wave.members[event.unit.unit_number] then return end
  wave.members[event.unit.unit_number]=event.unit
  wave.slots=wave.slots+waves.slots(event.unit)
end

-- A dead wave's record goes. It never came back, so the base learns only its
-- loss record.
function waves.dead(wave,tick)
  notes.file_loss(storage.fed_combat,wave,tick)
  cycle.on_outcome(storage.fed_combat,wave,'destroyed',tick)
  wave.phase='dead'
  remove(wave)
end

-- The outcome a wave dissolved in place reports to the cycle: under one
-- slot it was destroyed, with its home out of reach it is at its end
-- (done), both with a loss record of its dead, and a switch of the map rules
-- ends it without a verdict.
local DISSOLVED={small='destroyed',home_unreachable='done'}

-- Dissolve in place: the wave's groups are unlinked where they stand. A called
-- clutch whose group cannot get home stays the clutch of its base; its units go
-- there singly.
function waves.dissolve(wave,reason)
  count(reason)
  chain.finish(waves.state(),wave,'dissolved')
  if DISSOLVED[reason] then notes.file_loss(storage.fed_combat,wave,game.tick) end
  local returning=wave.clutch and reason=='home_unreachable' and roster.units(wave)
  if not returning then cycle.on_outcome(storage.fed_combat,wave,DISSOLVED[reason] or 'dissolved',game.tick) end
  wave.phase='released'
  remove(wave)
  if wave.group.valid then wave.group.destroy() end
  if returning then cycle.on_returned(wave,returning,game.tick) end
end

function waves.release(wave,reason)
  count(reason)
  wave.release_due=nil
  walk_home(wave,game.tick)
end

function waves.dissolve_all(reason)
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do waves.dissolve(s.records[id],reason) end
end

-- The Director commands waves only on an enabled map with free units, outside
-- reference mode, on a Nauvis outside peaceful mode. Otherwise every wave is
-- dissolved in place in this tick with the reason, and false is returned.
function waves.switch(options)
  local reason=off_reason(options)
  if not reason then return true end
  if storage.fed_waves and next(storage.fed_waves.records) then waves.dissolve_all(reason) end
  return false
end

-- The wave falls back as one group: to its staging point without fighting
-- on the way, where it holds as a reserve (5.2.7). A breach ends.
local function regroup(wave,tick)
  cycle.on_outcome(storage.fed_combat,wave,'regrouped',tick)
  end_chain(wave,'regroup')
  wave.breach=nil
  orders.regroup(wave)
  waves.advance(wave,tick)
end

-- What lives of a wave whose group is gone, and stands in no other, forms its new
-- group. True when there is one.
local function reform(wave)
  if wave.group.valid then return false end
  local units=roster.free(wave)
  local first=units[1]
  if not first then return false end
  local s=waves.state()
  for id,key in pairs(s.groups) do
    if key==wave.id and not (wave.support and wave.support.id==id) then s.groups[id]=nil end
  end
  wave.group=game.surfaces.nauvis.create_unit_group{position=first.position,force=first.force}
  wave.registration=script.register_on_object_destroyed(wave.group)
  s.groups[wave.group.unique_id],s.registrations[wave.registration]=wave.id,wave.id
  take(wave,units)
  return true
end

-- The new group of a wave gets its order: the one the wave has, or the second time
-- within 600 ticks the way home. A group the engine has deleted twice on its way home
-- is dissolved in place. True while the wave goes on.
local function resume(wave,tick)
  local group,again=wave.group,wave.reformed and tick-wave.reformed<REFORM_TICKS
  wave.reformed=tick
  if again and wave.phase=='home' then waves.dissolve(wave,'home_unreachable')
  elseif again then waves.release(wave,'group_lost')
  elseif wave.waiting then recover(wave,tick)
  else waves.advance(wave,tick) end
  if group.valid then group.start_moving() end
  return not again
end

-- Settles the wave's members: a group that is gone is formed anew, no tracked member
-- left ends the record, under 1 slot the wave dissolves. A chain whose front is gone
-- counts as one wave (5.6): with more than half its dispatch slots the
-- support group takes over the current step, else the wave falls back. A
-- front whose support group is gone waits no longer for it. True while the
-- wave goes on with its order.
settle=function(wave,tick)
  local formed=reform(wave)
  local whole=wave.support and chain.settle(waves.state(),wave)
  if not wave.group.valid then
    if roster.living(wave) then vanish(wave,tick) else waves.dead(wave,tick) end
    return false
  end
  recount(wave)
  if next(wave.members)==nil then
    waves.dead(wave,tick)
    return false
  end
  if wave.slots<1 then
    -- Inside the call radius the wave tells its base what it saw first.
    notes.deliver(storage.fed_combat,wave,tick,true)
    waves.dissolve(wave,'small')
    return false
  end
  if whole and wave.slots<=whole/2 and not inside(wave,tick) then
    if wave.staging then regroup(wave,tick) else walk_home(wave,tick) end
    return false
  end
  local skipped=not wave.support and chain.skip_head(wave)
  if formed then return resume(wave,tick) end
  if whole then orders.take_over(wave) end
  if whole or skipped then waves.advance(wave,tick) end
  return true
end

-- Re-plan (5.2.14 point 6): a wave on an attack plan whose members saw a new
-- turret works out its corridor again, at most once per 120 ticks; the
-- focus steps replace its plan from the first plan step not yet done. A
-- running step is replaced by a new order only when the first focus step is
-- another one: an attack on the same turret runs on, its repair watch
-- included. Without any the wave is done with this target at once.
local function replan(wave,tick)
  if not wave.replan or (wave.replanned and tick-wave.replanned<REPLAN_TICKS) then return end
  wave.replan,wave.replanned=nil,tick
  local first
  for i=wave.step,#wave.steps do
    if wave.steps[i].plan then
      first=i
      break
    end
  end
  local steps=first and orders.replan(storage.fed_combat,wave,wave.steps[first],tick)
  if not steps then return end
  local old=wave.steps[first]
  for i=#wave.steps,first,-1 do wave.steps[i]=nil end
  for _,step in ipairs(steps) do wave.steps[#wave.steps+1]=step end
  if not steps[1] then
    wave.step=#wave.steps+1
    return waves.advance(wave,tick)
  end
  if first==wave.step and (old.type~=steps[1].type or old.target_id~=steps[1].target_id) then waves.advance(wave,tick) end
end

-- The engine's state of a valid group: it attacks its target or what
-- distracted it.
local function attacking(group)
  return group.valid and (group.state==defines.group_state.attacking_target or group.state==defines.group_state.attacking_distraction)
end

-- The wave's order is stale: it goes on without it, and after the second in a row home.
-- A wave that fights inside never goes home for it.
local function stale(wave,tick,fights)
  wave.stale_tick=tick
  if not (fights and inside(wave,tick)) then
    wave.stale=wave.stale+1
    if wave.stale>=STALE_LIMIT then return waves.release(wave,'stale') end
  end
  orders.give_up(wave,wave.steps[wave.step],fights)
  proceed(wave,tick)
end

-- The wave fights on its order (a visit of every slot): true once it made no headway for
-- 1,200 ticks. The time starts with the order's first fight, and again after a lull.
local function stuck(wave,tick)
  local step=wave.steps[wave.step]
  if not orders.strikes(step) then return false end
  local siege=wave.siege
  if not siege or siege.step~=step or tick-siege.last>LULL_TICKS then
    siege={step=step,from=tick,lows={}}
    wave.siege=siege
  end
  siege.last=tick
  return tick-siege.from>=SIEGE_TICKS
end

-- The wave gives up an order without headway. A building beside its target says nothing
-- about the target's sector, and neither does the hole it was called to.
local function lift(wave,tick)
  local focus,target=wave.focus,wave.target
  if target and target.sector and not wave.breach and not (focus and focus.raze and not (target.card and target.card.id==focus.id)) then
    bases.note_unreachable(notes.of(wave),target.sector,tick)
  end
  stale(wave,tick,true)
end

-- A budgeted visit: the members are settled, the wave observes and delivers
-- (a new turret seen asks a wave on an attack plan to re-plan), and a stale
-- wave gets its next step or is released.
local function check(wave,tick)
  if not settle(wave,tick) then return end
  local g=wave.group
  local s=storage.fed_combat
  inside(wave,tick)
  if #notes.observe(s,wave,tick)>0 and wave.plan then wave.replan=true end
  notes.deliver(s,wave,tick)
  if wave.replan then replan(wave,tick) end
  -- Stale: finished without a command, or 3,600 ticks (more on a long way, patience) with
  -- neither a completed order nor a slot that saw the group fight (state
  -- attacking_target or attacking_distraction, the engine's state of the wave
  -- itself), counted since the last completion or the last stale verdict.
  -- Inside one attack_area the group passes through moving between targets,
  -- so a seen fight refreshes this quiet clock. No completed order for
  -- 18,000 ticks makes a wave stale in any state. Only a completion resets
  -- the count, so a wave stale twice in a row had none in between. A stale
  -- walk home gets its leg again while it comes nearer; else it ends in place.
  local quiet=math.max(wave.completed,wave.stale_tick or wave.completed)
  local idle=(g.state==defines.group_state.finished and not g.command) or tick-math.max(quiet,wave.fought or quiet)>=(wave.patience or STALE)
  if idle or tick-quiet>=STALE_CEILING then
    if wave.phase~='home' then return stale(wave,tick,not idle) end
    wave.stale,wave.stale_tick=wave.stale+1,tick
    local left=orders.left(wave,wave.step)
    if left>wave.left-HOME_GAIN then return home_blocked(wave,tick) end
    wave.left=left
    waves.advance(wave,tick)
  end
end

-- Regroup (5.2.7): a dispatched wave, not pushing a breach nor inside, that lost half
-- its dispatch slots within 1,200 ticks of its first casualty walks back to
-- its staging point without fighting and holds there as a reserve.
local function regroup_due(wave,tick)
  return wave.phase=='dispatched' and wave.staging~=nil and wave.first_casualty~=nil and wave.dispatch_slots~=nil
    and tick-wave.first_casualty<=REGROUP_TICKS and wave.slots<=wave.dispatch_slots/2 and not inside(wave,tick)
end

-- The repair abort (5.2.14): the wave files the repair rate it saw for the
-- turret's class (the damage its members did to the turret plus the health
-- the turret gained, per second), regroups to its staging point and holds
-- there as a reserve for a merge. One that is inside takes its next step instead.
local function abort(wave,e,focus,tick)
  local class,rate=order.repair(e,focus.dealt+e.health-focus.health,tick-focus.tick)
  notes.of(wave).repair[class]={rate=rate,tick=tick}
  wave.focus=nil
  if inside(wave,tick) then return next_step(wave,tick) end
  regroup(wave,tick)
end

-- What a hit does to the siege: a new lowest health of the thing is headway, and so is
-- its end.
local function headway(siege,event)
  local id,health=event.entity.unit_number,event.final_health
  local low=siege.lows[id]
  if health<=0 then siege.lows[id]=nil
  elseif low and health>=low or not low and table_size(siege.lows)>=SIEGE_LOWS then return
  else siege.lows[id]=health end
  siege.from=event.tick
end

-- A member of a wave hit an entity: what it does to the wave's focused turret
-- is the watch's clock. A group that attacks a turret behind a wall reads the
-- same while it still tears the wall down. A building it destroyed inside is kept as a
-- fact of its way in.
function waves.hit(event)
  local wave=roster.of(event.cause)
  if wave and event.final_health<=0 and contacts.is_objective(event.entity) and contacts.role(event.entity.type)~='defense'
    and inside(wave,event.tick) then
    wave.inside.razed=true
  end
  if wave and wave.siege and event.entity.unit_number then headway(wave.siege,event) end
  local focus=wave and wave.focus
  if focus and focus.id==event.entity.unit_number then
    focus.hit,focus.dealt=event.tick,(focus.dealt or 0)+event.final_damage_amount
  end
end

-- The focus watch, every 15-tick slot: the focused turret gone gives the
-- next step; while the group attacks its target, a chain's support group
-- joins the attack; and a turret that members hit and whose health has not
-- fallen over 300 ticks aborts the suppression, not the razing of a building. The
-- 300 ticks start with the first hit, and again after a lull of 200. Returns the
-- follow steps given.
local function watch(wave,tick)
  local focus=wave.focus
  local e=seen_turret.find(focus.id,focus)
  if not e then
    next_step(wave,tick)
    return 0
  end
  local followed=0
  if wave.support and wave.group.state==defines.group_state.attacking_target then
    chain.follow(waves.state(),wave,tick)
    followed=1
  end
  if focus.raze then return followed end
  if not focus.hit or tick-focus.hit>LULL_TICKS then focus.health=nil
  elseif not focus.health or e.health<focus.health then
    focus.health,focus.tick,focus.dealt=e.health,tick,0
  elseif tick-focus.tick>=REPAIR_TICKS then abort(wave,e,focus,tick) end
  return followed
end

-- Safety net, every 15-tick slot: every wave a member event marked, or whose group
-- is gone, has its members settled (and regroups when due), then at most 4 records
-- round-robin by unique_id get the full check (with the scan and the
-- delivery), then every wave that fights is noted (a fight reads otherwise
-- for 2 ticks of every 30, which every visit of a wave may meet), its fight without
-- headway is given up, and every focused wave's turret is watched. A marked wave stays
-- in the round-robin, so every wave gets a full check within ceil(n/4) slots. Returns
-- the number of distinct waves visited and the follow steps the watch gave.
function waves.poll(tick,rules)
  local s=waves.state()
  local visited,n={},0
  for id,wave in pairs(s.records) do
    if not (wave.group.valid and (not wave.support or wave.support.group.valid)) then s.marked[id]=true end
  end
  for _,id in ipairs(ordered.keys(s.marked)) do
    s.marked[id]=nil
    local wave=s.records[id]
    if wave then
      visited[id],n=true,n+1
      if settle(wave,tick) and regroup_due(wave,tick) then regroup(wave,tick) end
    end
  end
  local ids=ordered.keys(s.records)
  local first=1
  for i,id in ipairs(ids) do
    if id>s.cursor then first=i break end
  end
  for i=0,math.min(BUDGET,#ids)-1 do
    local id=ids[(first-1+i)%#ids+1]
    s.cursor=id
    local wave=s.records[id]
    if wave then
      if not visited[id] then visited[id],n=true,n+1 end
      check(wave,tick)
    end
  end
  local followed=0
  for _,id in ipairs(ids) do
    local wave=s.records[id]
    if wave and wave.group.valid then
      if wave.phase=='home' then wave.track=nil
      elseif not wave.inside then
        breach.track(wave)
        if STAGED[wave.phase] then wave.track.from=nil end
      end
      local fighting=attacking(wave.group)
      if fighting then wave.fought=tick end
      if fighting and stuck(wave,tick) then lift(wave,tick)
      elseif wave.focus then followed=followed+watch(wave,tick) end
    end
  end
  return n,followed
end

-- Decisions due every 60 ticks: each holding wave's target size and hold
-- deadline follow the current difficulty and evolution, and a holding wave
-- that no longer waits goes, and one under a turret moves off. A called clutch
-- follows its wave. One whose group is gone waits for its check.
function waves.decide(tick,rules)
  local s=waves.state()
  local evo
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if wave and wave.clutch and STAYING[wave.phase] and wave.group.valid then follow(wave,tick)
    elseif wave and wave.phase=='holding' and wave.group.valid then
      if wave.hold_from then
        evo=evo or evolution()
        refresh(wave,rules,evo)
      end
      if wave.hold_deadline then
        if waits(wave,tick,rules) then stay(wave,tick,rules) else go(wave,tick,rules) end
      end
    end
  end
end

-- The field work, every call (each 60 ticks): the witnesses take their
-- decided moves, the breach queue calls its next entry, and the waves it
-- reaches take their breach orders; then each chain takes its follow step
-- when 120 ticks have passed since its last.
-- Returns the work done: the breach entries processed and the follow steps.
function waves.field(tick,rules)
  local done={breach=0,follow=0}
  for _,row in ipairs(breach.update(storage.fed_combat,tick,rules)) do to_breach(row.wave,row.order,tick,rules) end
  -- An entry that calls no wave is processed too.
  if breach.state().processed==tick then done.breach=1 end
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if wave.support and tick-wave.support.followed>=chain.follow_ticks then
      chain.follow(s,wave,tick)
      done.follow=done.follow+1
    end
  end
  return done
end

-- The wave is in a fight when its group, or its chain's support group,
-- attacks its target or what distracted it.
local function fights(wave)
  return attacking(wave.group) or (wave.support~=nil and attacking(wave.support.group))
end

function waves.status()
  local s=storage.fed_waves
  local status={commanded=0,holding=0,engaged=0,breaches=0,released={},cycle=cycle.status()}
  if not s then return status end
  for _,wave in pairs(s.records) do
    status.commanded=status.commanded+1
    if wave.phase=='holding' then status.holding=status.holding+1
    elseif wave.phase=='breach' then status.breaches=status.breaches+1
    elseif fights(wave) then status.engaged=status.engaged+1 end
  end
  for reason,n in pairs(s.released) do status.released[reason]=n end
  return status
end

-- Another wave of the base walks to a staging point within 16 tiles of
-- the wave's for its sector, where they would merge (5.2.14 merge).
local function coming(wave) return fellow(wave,COMING,MERGE_NEAR)~=nil end

cycle.bind{register=waves.register,start=start,host=host,call=call,take=take,target_slots=waves.target_slots,
  hold_deadline=waves.hold_deadline,slots_of=waves.slots_of}
order.bind{slots_of=waves.slots_of,coming=coming}

return waves
