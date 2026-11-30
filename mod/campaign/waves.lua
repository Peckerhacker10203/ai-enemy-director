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
-- * Release = dissolve: a released wave walks home to its base's nearest
--   living member nest and is destroyed there; with home out of reach, or when
--   the map is switched off, it is destroyed in place. destroy() only unlinks
--   the members, which then stand idle for vanilla to gather again.
--   set_autonomous() is never used.
local retry=require('field.command_retry')
local limits=require('field.command_limits')
local ordered=require('field.ordered')
local bases=require('field.bases')
local arrival=require('field.arrival')
local orders=require('campaign.wave_orders')
local map_rules=require('campaign.map_rules')
local budget=require('campaign.wave_budget')
local adoption=require('campaign.wave_adoption')
local notes=require('campaign.wave_notes')
local targets=require('campaign.wave_targets')
local wave_trail=require('campaign.wave_trail')
local waves={limit=256,poll_budget=4,stale_ticks=3600,stale_limit=2,home_radius=8,attack_radius=16,leg_radius=8}

local LIMIT,BUDGET,STALE,STALE_LIMIT=waves.limit,waves.poll_budget,waves.stale_ticks,waves.stale_limit
local SPACING=limits.spacing
-- A released wave that failed its walk home twice is dissolved where it stands.
local HOME_REISSUES=1
-- Waves the Director has sent at a target; the oldest goes first above the bound.
local SENT={dispatched=true,engaged=true,breach=true}

function waves.state()
  local s=storage.fed_waves
  if not s then
    s={records={},cursor=0,registrations={},marked={},released={}}
    storage.fed_waves=s
  end
  return s
end

function waves.migrate()
  waves.state()
end

-- Unit slots come from the fed-roles mod-data table; a unit it does not list
-- (another mod's enemy) counts one slot. Prototypes never change at runtime,
-- so the table is read once.
local role_units
function waves.slots(entity)
  if role_units==nil then
    local entry=prototypes.mod_data['fed-roles']
    role_units=entry and entry.data.units or false
  end
  local row=role_units and role_units[entity.name]
  return row and row.slots or 1
end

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
end

-- The record goes; its registration stays until on_object_destroyed clears it.
local function remove(wave)
  local s=waves.state()
  s.records[wave.id]=nil
  s.marked[wave.id]=nil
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
    members[unit.unit_number]=true
    slots=slots+waves.slots(unit)
  end
  local wave={id=group.unique_id,group=group,registration=script.register_on_object_destroyed(group),base=base,
    adopted=tick,slots=slots,members=members,phase='adopted',steps={},step=1,order_tick=tick,completed=tick,stale=0}
  s.records[wave.id]=wave
  s.registrations[wave.registration]=wave.id
  return wave
end

-- The point or target that names an order for command_retry: a compound
-- order is named by its last step.
local function order_key(step)
  if step.type=='compound' then return order_key(step.commands[#step.commands]) end
  if step.destination then return {x=step.destination.x,y=step.destination.y} end
  return nil,step.target and step.target.unit_number
end

local function give(wave,step,tick)
  wave.waiting=nil
  wave.command_point,wave.target_id=order_key(step)
  orders.issue(wave,step,tick)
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

-- The wave walks home, or is dissolved in place when no home is in reach.
-- A trail march ends either way.
local function walk_home(wave,tick)
  wave.march=nil
  local tile=home_tile(wave)
  if not tile then return waves.dissolve(wave,'home_unreachable') end
  wave.phase='home'
  wave.steps,wave.step={{type='go_to',destination=tile,radius=waves.home_radius,distraction='by_damage'}},1
  waves.advance(wave,tick)
end

-- Gives the wave its current step, or sends it home once its steps are done.
function waves.advance(wave,tick)
  local step=wave.steps[wave.step]
  if not step then return walk_home(wave,tick) end
  retry.forget(wave)
  give(wave,step,tick)
end

local function next_step(wave,tick)
  wave.step=wave.step+1
  waves.advance(wave,tick)
end

-- A holding wave goes at its hold deadline with its next step.
local function go(wave,tick)
  wave.phase='dispatched'
  next_step(wave,tick)
end

-- The wave goes at its target's goal with what it has: an attack_area there.
local function attack(wave,target,tick)
  wave.target,wave.phase,wave.dispatch_slots=target,'dispatched',wave.slots
  wave.steps,wave.step={{type='attack_area',destination=target.goal,radius=waves.attack_radius,distraction='by_enemy'}},1
  waves.advance(wave,tick)
end

-- One step of the pollution-trail march becomes the wave's next order: the
-- next leg, an attack on the building it saw, or the way home.
local function march(wave,result,tick)
  if result.position then
    wave.phase='dispatched'
    wave.steps,wave.step={{type='go_to',destination=result.position,radius=waves.leg_radius,distraction='by_damage'}},1
    return waves.advance(wave,tick)
  end
  if not result.target then return walk_home(wave,tick) end
  wave.march=nil
  attack(wave,result.target,tick)
end

-- The default order (5.2.3) in the adoption tick: the base's weakest
-- witnessed sector, or the pollution trail.
local function start(wave,tick)
  local target=targets.choose(storage.fed_combat,wave,tick)
  if target.kind~='trail' then return attack(wave,target,tick) end
  wave.target=target
  march(wave,wave_trail.begin(wave,tick),tick)
end

-- Arrived home: the wave delivers its notes, the group is unlinked and its
-- units stand idle.
local function finish(wave,tick)
  notes.deliver(storage.fed_combat,wave,tick)
  wave.phase='done'
  remove(wave)
  wave.group.destroy()
end

-- The wave's current order completed: a release falls due, the walk home
-- ends, a hold is renewed until its deadline, or the next step follows.
local function proceed(wave,tick)
  if wave.release_due then return waves.release(wave,wave.release_due) end
  if wave.phase=='home' then return finish(wave,tick) end
  if wave.march then return march(wave,wave_trail.step(storage.fed_combat,wave,tick),tick) end
  if wave.phase=='holding' and wave.hold_deadline then
    if tick<wave.hold_deadline then return waves.advance(wave,tick) end
    return go(wave,tick)
  end
  next_step(wave,tick)
end

-- A failed order waits as a stop until command_retry allows its re-issue;
-- after the second re-issue failed the wave takes its next step.
local function recover(wave,tick)
  local outcome=retry.update(wave,tick,function()
    local step=wave.steps[wave.step]
    if not step then return false end
    give(wave,step,tick)
    return true
  end)
  if outcome=='exhausted' then return next_step(wave,tick) end
  if outcome=='reissued' then return end
  wave.waiting=true
  orders.issue(wave,{type='stop',ticks=SPACING-(tick-wave.retry.failed_at)},tick)
end

local function failed(wave,tick)
  if wave.release_due then return waves.release(wave,wave.release_due) end
  retry.failed(wave,'wave',tick)
  if wave.phase=='home' and wave.retry.reissues>=HOME_REISSUES then return waves.dissolve(wave,'home_unreachable') end
  recover(wave,tick)
end

-- Factorio clears a group's command before it reports the completion. A group
-- that already holds a command reports an order it replaced, and a unit's own
-- completion may carry the same number as a wave: neither is the wave's.
function waves.on_command_completed(event)
  local s=storage.fed_waves
  local wave=s and s.records[event.unit_number]
  if not (wave and wave.group.valid and not wave.group.command) then return false end
  wave.stale,wave.completed=0,event.tick
  if wave.waiting and not wave.release_due then recover(wave,event.tick)
  elseif event.result==defines.behavior_result.success then proceed(wave,event.tick)
  else failed(wave,event.tick) end
  return true
end

local function wave_of(group)
  local s=storage.fed_waves
  return s and group and group.valid and s.records[group.unique_id]
end

-- True when the group is a commanded wave.
function waves.is_wave(group)
  return wave_of(group) and true or false
end

-- A vanilla group finished gathering: adoption decides whether it becomes a
-- wave, and a new wave gets its first order in the same tick.
function waves.on_gathered(event)
  local options=map_rules.get()
  local wave=options and adoption.adopt(event.group,event.tick,budget.rules(options),waves.register,waves.is_wave)
  if wave then start(wave,event.tick) end
end

function waves.on_destroyed(event)
  local s=storage.fed_waves
  local id=s and s.registrations[event.registration_number]
  if not id then return end
  s.registrations[event.registration_number]=nil
  local wave=s.records[id]
  if wave and wave.registration==event.registration_number then remove(wave) end
end

local function lose(wave,unit)
  local number=unit.unit_number
  if not wave.members[number] then return end
  wave.members[number]=nil
  wave.slots=wave.slots-waves.slots(unit)
  waves.state().marked[wave.id]=true
end

function waves.entity_died(event)
  local commandable=event.entity.commandable
  local wave=wave_of(commandable and commandable.parent_group)
  if not wave then return end
  if wave.members[event.entity.unit_number] then notes.death(wave,event.entity,event.damage_type,waves.slots(event.entity)) end
  lose(wave,event.entity)
end

function waves.unit_removed(event)
  local wave=wave_of(event.group)
  if wave then lose(wave,event.unit) end
end

-- While the Director commands, a recon unit the engine adds to a group goes
-- back to its party; any other unit joining a wave is tracked.
function waves.unit_added(event)
  if not off_reason(map_rules.get()) and adoption.guard(event.unit,event.tick,waves.is_wave) then return end
  local wave=wave_of(event.group)
  if not wave or wave.members[event.unit.unit_number] then return end
  wave.members[event.unit.unit_number]=true
  wave.slots=wave.slots+waves.slots(event.unit)
end

-- A dead wave's record goes. It never came back, so the base learns only its
-- loss record.
function waves.dead(wave,tick)
  notes.file_loss(storage.fed_combat,wave,tick)
  wave.phase='dead'
  remove(wave)
end

-- Dissolve in place: the group is unlinked where it stands.
function waves.dissolve(wave,reason)
  count(reason)
  wave.phase='released'
  remove(wave)
  if wave.group.valid then wave.group.destroy() end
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

-- The tracked members still in the group, and their slots.
local function recount(wave)
  local present,slots={},0
  for _,unit in ipairs(wave.group.members) do
    local number=unit.unit_number
    if wave.members[number] then
      present[number]=true
      slots=slots+waves.slots(unit)
    end
  end
  wave.members,wave.slots=present,slots
end

-- Settles the wave's members: an invalid group or no tracked member left ends
-- the record, under 1 slot the wave dissolves. True while the wave stays.
local function settle(wave,tick)
  if not wave.group.valid then
    if next(wave.members)==nil then waves.dead(wave,tick) else remove(wave) end
    return false
  end
  recount(wave)
  if next(wave.members)==nil then
    waves.dead(wave,tick)
    return false
  end
  if wave.slots<1 then
    waves.dissolve(wave,'small')
    return false
  end
  return true
end

-- A budgeted visit: the members are settled, the wave observes and delivers,
-- and a stale wave gets its next step or is released.
local function check(wave,tick)
  if not settle(wave,tick) then return end
  local g=wave.group
  local s=storage.fed_combat
  notes.observe(s,wave,tick)
  notes.deliver(s,wave,tick)
  -- Stale: finished without a command, or 3,600 ticks without a completed order
  -- since the last completion or the last stale verdict. Only a completion
  -- resets the count, so a wave stale twice in a row had none in between.
  local quiet=math.max(wave.completed,wave.stale_tick or wave.completed)
  if (g.state==defines.group_state.finished and not g.command) or tick-quiet>=STALE then
    wave.stale,wave.stale_tick=wave.stale+1,tick
    if wave.phase=='home' then return waves.dissolve(wave,'home_unreachable') end
    if wave.stale>=STALE_LIMIT then return waves.release(wave,'stale') end
    return proceed(wave,tick)
  end
end

-- Safety net, every 15-tick slot: every wave a member event marked has its
-- members settled, then at most 4 records round-robin by unique_id get the
-- full check (with the scan and the delivery). A marked wave stays in the
-- round-robin, so every wave gets a full check within ceil(n/4) slots.
-- Returns the visits made.
function waves.poll(tick,rules)
  local s=waves.state()
  local n=0
  for _,id in ipairs(ordered.keys(s.marked)) do
    s.marked[id]=nil
    local wave=s.records[id]
    if wave then
      settle(wave,tick)
      n=n+1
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
      check(wave,tick)
      n=n+1
    end
  end
  return n
end

-- Decisions due every 60 ticks: a holding wave past its hold deadline goes.
function waves.decide(tick,rules)
  local s=waves.state()
  for _,id in ipairs(ordered.keys(s.records)) do
    local wave=s.records[id]
    if wave and wave.phase=='holding' and wave.hold_deadline and tick>=wave.hold_deadline then go(wave,tick) end
  end
end

function waves.status()
  local s=storage.fed_waves
  local status={commanded=0,holding=0,engaged=0,breaches=0,released={}}
  if not s then return status end
  for _,wave in pairs(s.records) do
    status.commanded=status.commanded+1
    if wave.phase=='holding' then status.holding=status.holding+1
    elseif wave.phase=='engaged' then status.engaged=status.engaged+1
    elseif wave.phase=='breach' then status.breaches=status.breaches+1 end
  end
  for reason,n in pairs(s.released) do status.released[reason]=n end
  return status
end

return waves
