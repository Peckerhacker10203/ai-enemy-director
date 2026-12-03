-- Attack chains (spec 5.6): tanks draw fire, spitters and artillery fire
-- from behind them.
--
-- * The split. A wave that leaves with melee and ranged members becomes a
--   chain: its spitters and artillery (units.role ranged) move into a script
--   group made where the wave stands, the support group. Everything else,
--   runners included, stays in the wave's own group, the front, which keeps
--   every order of the wave and walks at its slowest member's pace. At most
--   one support group per wave and 64 chains; a wave above that goes whole.
-- * Arriving together. The way runs from where the wave leaves through its
--   walks to the first thing it attacks, for a breach push through the hole.
--   The front's faster pace would bring it there alone, so the wave leaves
--   with a head start of its support group: the front first waits in stops
--   of at most 600 ticks, 2,400 in all, worked out from both paces and the
--   way. The support group walks the way to its stand-off before that first
--   target, and 2 tiles before the reach of a seen turret, or the hole of a
--   push, it waits until the front has entered it. One that is not slower
--   than the front walks no farther than the front stands. Where that ground
--   is blocked it takes none inside a seen reach the front has not entered,
--   but looks up to 32 tiles back along the way.
-- * One wave. The support group is no wave of its own: its units stay the
--   wave's tracked members, so its slots, losses, sightings of a dead
--   defense and the outcome are the wave's (wave_roster finds the wave of
--   either group).
-- * Following. Every 120 ticks the support group gets its order again. Once
--   the front has its first target, that is the point on the approach that
--   lies the stand-off behind the front: the shortest range of the support
--   group's living members less 2 tiles, at most back at the start of the
--   approach. While the front fights (attacking_target or
--   attacking_distraction) it attacks the area there instead (radius the
--   stand-off, by_enemy). In a focus step (5.2.14) it makes the same attack
--   once the front attacks the turret inside its reach, so the front still
--   arrives first, and keeps to it while the turret stands.
-- * An order that changes nothing is not given again: the same attack, an
--   area within the 2 tiles of slack the stand-off leaves, a walk within its
--   own radius.
-- * Completions (5.2.2): each gives the next order in the same event: the one
--   that follows the front now, or, when that is the order just done or
--   failed, a stop of 60 ticks, before a reach only until the front enters
--   it (at least 15). A failed order is given again after the stop.
-- * The end. When the wave regroups or goes home the support group's units
--   join the front again, and the wave walks as one group. When the front
--   dies the support group becomes the wave's group: it goes on with the
--   wave's step or regroups (waves). A wave dissolved in place unlinks both.
--   set_autonomous() is never used.
--
-- Shapes: wave.support={id=unique_id, group=, slots=the wave's slots when it
-- split, from=where the front last left for an attack, step=the last order
-- given (a wave_orders step with aim=the point it was worked out for; nil
-- once it failed), issued=its command's type, order_tick=, followed=the last
-- follow step's tick, failed=the tick an order last failed, or nil}. A step
-- of the wave with head=true is a stop of the head start.
local roster=require('campaign.wave_roster')
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local units=require('campaign.brood_units')
local breach=require('field.breach')
local deadlines=require('field.deadlines')
local exposure=require('field.walk_exposure')
local seen_turret=require('field.seen_turret')
local limits=require('field.command_limits')
local chain={limit=64,follow_ticks=120,slack=2,head_ticks=600,head_stops=4,lead_radius=1,gate_ticks=15,
  back_step=4,back_steps=8}

local SLACK,WALK_RADIUS,WAIT=chain.slack,orders.walk_radius,limits.spacing
local HEAD_TICKS,HEAD_STOPS,LEAD_RADIUS,GATE_TICKS=chain.head_ticks,chain.head_stops,chain.lead_radius,chain.gate_ticks
local BACK_STEP,BACK_STEPS=chain.back_step,chain.back_steps

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function place(group) return {x=group.position.x,y=group.position.y} end

local function units_in(wave,group) return roster.among(wave,{group}) end

-- The way the front came, as its points: from where the breach call found
-- the wave through the breach, to its push point when it pushes, or from its
-- staging point along its corridor, or just its staging point or the place
-- it gathered at.
local function approach(wave)
  if wave.breach then
    return {wave.breach.from,wave.breach.point,wave.breach.pushed and wave.steps[#wave.steps].destination or nil}
  end
  local points={wave.staging or wave.origin}
  if wave.corridor then
    for i=2,#wave.corridor.path do points[i]=wave.corridor.path[i] end
  end
  return points
end

-- The point d tiles behind p: back to the start of the approach's stretch
-- nearest p and on along the approach, at most to its start.
local function behind(points,p,d)
  local stretch,nearest=1
  for i=1,#points-1 do
    local off=breach.walk_dist2(p,points[i],points[i+1])
    if not nearest or off<nearest then stretch,nearest=i,off end
  end
  for i=stretch,1,-1 do
    local q=points[i]
    local length=dist(p,q)
    if length>=d then return {x=p.x+(q.x-p.x)*d/length,y=p.y+(q.y-p.y)*d/length} end
    p,d=q,d-length
  end
  return {x=p.x,y=p.y}
end

-- The stand-off: the shortest range of the units less 2.
local function stand_off(list)
  local shortest=math.huge
  for _,unit in ipairs(list) do
    local range=unit.prototype.attack_parameters.range
    shortest=math.min(shortest,range)
  end
  return shortest-SLACK
end

-- The way to what the wave attacks first, as its points, and the ticks its
-- orders still stop on it; nil when it has none or has made that attack.
local function way(wave)
  local pushed=wave.breach and wave.breach.pushed
  local points,stops={wave.support.from,pushed and wave.breach.point or nil},0
  for i,step in ipairs(wave.steps) do
    for _,c in ipairs(step.commands or {step}) do
      local target=c.type=='attack' and seen_turret.find(c.target_id,c)
      local p=c.destination or (target and target.position)
      if c.type=='stop' then
        if i>=wave.step then stops=stops+c.ticks end
      elseif c.type=='go_to' then
        if not pushed then points[#points+1]=p end
      elseif i<wave.step then return
      elseif p then
        points[#points+1]=p
        return points,stops
      end
    end
  end
end

-- How far along the way the place nearest p lies, and its distance from p.
local function locate(points,p)
  local walked,best,off=0
  for i=1,#points-1 do
    local a,b=points[i],points[i+1]
    local dx,dy,length=b.x-a.x,b.y-a.y,dist(a,b)
    local t=length>0 and math.max(0,math.min(1,((p.x-a.x)*dx+(p.y-a.y)*dy)/length^2)) or 0
    local d=dist(p,{x=a.x+t*dx,y=a.y+t*dy})
    if not off or d<off then best,off=walked+t*length,d end
    walked=walked+length
  end
  return best,off
end

-- The point the given length along the way, at least its start.
local function point_at(points,length)
  length=math.max(length,0)
  for i=1,#points-1 do
    local a,b=points[i],points[i+1]
    local stretch=dist(a,b)
    if length<stretch then return {x=a.x+(b.x-a.x)*length/stretch,y=a.y+(b.y-a.y)*length/stretch} end
    length=length-stretch
  end
  return {x=points[#points].x,y=points[#points].y}
end

-- How far along the way each seen turret's reach begins, and the hole a push
-- goes through: there the front goes first.
local function entries(wave,points)
  local list={wave.breach and wave.breach.pushed and dist(points[1],points[2]) or nil}
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do list[#list+1]=exposure.entry(t,points) end
  return list
end

-- Where the support group walks to while the front is on its way to its first
-- target: the way's points, the length along it and how far the front has
-- come; and, before a reach, the ticks until the front enters it. Nil once the
-- front is there.
local function lead(wave,ranged)
  local points=way(wave)
  if not points then return end
  local front=wave.group
  local length,walked=deadlines.length(points),locate(points,front.position)
  if walked>=length then return end
  local pace=deadlines.pace(front.members)
  local limit,gate=length-stand_off(ranged)
  for _,entry in ipairs(entries(wave,points)) do
    if entry>walked and entry-SLACK<limit then limit,gate=entry-SLACK,entry end
  end
  if deadlines.pace(ranged)>=pace and walked<limit then limit=walked end
  return {points=points,length=limit,walked=walked},gate and (gate-walked)/pace
end

-- Ground near the point that the unit can stand on.
local function ground(name,p) return game.surfaces.nauvis.find_non_colliding_position(name,p,WALK_RADIUS,1) end

-- Ground for the support group ahead on the way, outside every seen reach the
-- front has not entered: near its place there, else farther back along the
-- way in 4-tile steps, at most 32 tiles and to its start; nil when all of it
-- is blocked.
local function ground_ahead(wave,name,ahead)
  local closed={}
  for _,t in ipairs(order.seen(storage.fed_combat,wave)) do
    local entry=exposure.entry(t,ahead.points)
    if not entry or entry>ahead.walked then closed[#closed+1]=t end
  end
  local function open(q)
    for _,t in ipairs(closed) do
      if dist(q,t.position)<t.reach then return false end
    end
    return true
  end
  for i=0,BACK_STEPS do
    local length=ahead.length-i*BACK_STEP
    local q=ground(name,point_at(ahead.points,length))
    if q and open(q) then return q end
    if length<=0 then return end
  end
end

-- The order that follows the front as it stands now; nil when either group
-- is gone. The point is ground the wave's largest unit can stand on, else
-- the front's own position. Also returns the ticks until the front opens the
-- way on, when the support group waits before a reach.
local function following(wave)
  local front,support=wave.group,wave.support
  local ranged=units_in(wave,support.group)
  if #ranged==0 or #units_in(wave,front)==0 then return end
  local state=front.state
  local fights=state==defines.group_state.attacking_target or state==defines.group_state.attacking_distraction
  local ahead,opens=lead(wave,ranged)
  local focus=wave.focus
  if focus then
    local running=support.step and support.step.target_id==focus.id
    local attack={type='attack',target_id=focus.id,name=focus.name,position=focus.position,surface=focus.surface,distraction='none'}
    if (running or (fights and not opens)) and not orders.gone(attack) then return attack end
  end
  local d=stand_off(ranged)
  if fights then ahead=nil end
  local name,p,q=order.largest(wave)
  if ahead then p,q=point_at(ahead.points,ahead.length),ground_ahead(wave,name,ahead)
  else
    p=behind(approach(wave),front.position,d)
    q=ground(name,p)
  end
  q=q or front.position
  local destination={x=q.x,y=q.y}
  if fights then return {type='attack_area',destination=destination,aim=p,radius=d,distraction='by_enemy'} end
  return {type='go_to',destination=destination,aim=p,radius=ahead and LEAD_RADIUS or WALK_RADIUS,distraction='by_damage'},opens
end

-- True when the second step would change nothing about the first.
local function same(a,b)
  if not a or a.type~=b.type or a.target_id~=b.target_id or a.radius~=b.radius then return false end
  return not a.aim or dist(a.aim,b.aim)<=(a.type=='go_to' and a.radius or SLACK)
end

-- The wave's units change to its other group and stay tracked, whenever the
-- engine reports the change: the caller counts the wave again.
local function transfer(wave,list,group)
  for _,unit in ipairs(list) do
    group.add_member(unit)
    wave.members[unit.unit_number]=true
  end
end

local function give(support,step,tick)
  support.step=step
  orders.issue(support,step,tick)
end

-- A dispatched wave's ranged members become its support group, which starts
-- with its first order. Returns wave.support, or nil when the wave does not
-- split.
function chain.split(s,wave,tick)
  if wave.support then return end
  local ranged,front={},false
  for _,unit in ipairs(roster.units(wave)) do
    if units.role(unit.name)=='ranged' then ranged[#ranged+1]=unit else front=true end
  end
  if not front or #ranged==0 then return end
  local chains=0
  for _,other in pairs(s.records) do
    if other.support then chains=chains+1 end
  end
  if chains>=chain.limit then return end
  local group=game.surfaces.nauvis.create_unit_group{position=wave.group.position,force=wave.group.force}
  wave.support={id=group.unique_id,group=group,slots=wave.slots,from=place(wave.group)}
  s.groups[wave.support.id]=wave.id
  transfer(wave,ranged,group)
  chain.follow(s,wave,tick)
  group.start_moving()
  return wave.support
end

-- The front's head start stops, before the wave's current step: what the
-- support group needs longer than the front to its stand-off before the
-- first target, or to 2 tiles before a seen reach or a hole the front
-- enters, less what the front waits anyway.
local function head_start(wave)
  local ranged=units_in(wave,wave.support.group)
  local points,stops=way(wave)
  if not points or #ranged==0 then return end
  local fast,slow=deadlines.pace(wave.group.members),deadlines.pace(ranged)
  local walked,off=locate(points,wave.support.group.position)
  local length=deadlines.length(points)
  local function longer(to,contact) return (to-walked+off)/slow-contact/fast end
  local ticks=longer(length-stand_off(ranged),length)
  for _,entry in ipairs(entries(wave,points)) do ticks=math.max(ticks,longer(entry-SLACK,entry)) end
  ticks=math.min(math.ceil(ticks-stops),HEAD_TICKS*HEAD_STOPS)
  while ticks>0 do
    table.insert(wave.steps,wave.step,{type='stop',ticks=math.min(ticks,HEAD_TICKS),distraction='by_enemy',head=true})
    ticks=ticks-HEAD_TICKS
  end
end

-- The wave leaves for an attack on its current step: as a chain when it can,
-- and a chain with its head start. True when it split.
function chain.depart(s,wave,tick)
  local formed=chain.split(s,wave,tick)
  if not wave.support then return false end
  if not formed then
    wave.support.from=place(wave.group)
    chain.follow(s,wave,tick)
  end
  head_start(wave)
  return formed~=nil
end

-- The front no longer waits for a support group: the stops of its head start
-- that are left are skipped. True when one was.
function chain.skip_head(wave)
  local first=wave.step
  while wave.steps[wave.step] and wave.steps[wave.step].head do wave.step=wave.step+1 end
  return wave.step>first
end

-- A follow step: the support group gets the order that follows the front
-- now, unless it runs that order or waits after a failure.
function chain.follow(s,wave,tick)
  local support=wave.support
  support.followed=tick
  if support.failed and tick-support.failed<WAIT then return end
  local step=following(wave)
  if not step then return end
  local command=support.group.command
  if command and command.type==support.issued and same(support.step,step) then return end
  give(support,step,tick)
end

-- True when the support group, which has the front's attack on the turret,
-- fires at it: it attacks its target and stands within its shortest range of
-- the turret, 2 tiles for the turret's size on top.
function chain.fires(wave,turret)
  local group=wave.support.group
  return group.valid and group.state==defines.group_state.attacking_target
    and dist(group.position,turret.position)<=stand_off(units_in(wave,group))+2*SLACK
end

-- The support group's order completed. As for a wave, a group that already
-- holds a command of the type last given reports an order the Director
-- replaced, and a command of another type was given by the engine: the
-- support group gets its order back. False when the event is not its own.
function chain.completed(wave,event)
  local support=wave.support
  if not support.group.valid then return false end
  local current=support.group.command
  if current and current.type==support.issued then return false end
  local tick,step,opens=event.tick,following(wave)
  if step and (current or not same(support.step,step)) then
    give(support,step,tick)
    return true
  end
  if event.result~=defines.behavior_result.success then support.step,support.failed=nil,tick end
  local ticks=opens and math.max(GATE_TICKS,math.min(WAIT,math.ceil(opens))) or WAIT
  orders.issue(support,{type='stop',ticks=ticks,distraction=step and step.type=='go_to' and 'by_damage' or 'by_enemy'},tick)
  return true
end

-- The chain ends: the support group's units join the front again, or with
-- the reason dissolved go free, and the support group is unlinked.
function chain.finish(s,wave,reason)
  local support=wave.support
  if not support then return end
  if reason~='dissolved' then transfer(wave,units_in(wave,support.group),wave.group) end
  wave.support,s.groups[support.id]=nil,nil
  if support.group.valid then support.group.destroy() end
end

-- Each check of the wave: a support group without members ends the chain.
-- When the front is gone, the support group becomes the wave's group under
-- the same record, and the slots the wave was dispatched with are returned,
-- or those it split with when it has none (called from its trail march): the
-- caller gives the wave its order.
function chain.settle(s,wave)
  local support,front=wave.support,wave.group
  if #units_in(wave,support.group)==0 then
    return chain.finish(s,wave,'dissolved')
  end
  if #units_in(wave,front)>0 then return end
  wave.group,wave.support=support.group,nil
  wave.registration=script.register_on_object_destroyed(support.group)
  s.registrations[wave.registration]=wave.id
  if front.valid then front.destroy() end
  return wave.dispatch_slots or support.slots
end

return chain
