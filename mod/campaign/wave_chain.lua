-- Attack chains (spec 5.6): tanks draw fire, spitters and artillery fire
-- from behind them.
--
-- * The split. A wave that leaves with melee and ranged members becomes a
--   chain: its spitters and artillery (units.role ranged) move into a script
--   group made where the wave stands, the support group. Everything else,
--   runners included, stays in the wave's own group, the front, which keeps
--   every order of the wave and walks at its slowest member's pace. At most
--   one support group per wave and 64 chains; a wave above that goes whole.
-- * One wave. The support group is no wave of its own: its units stay the
--   wave's tracked members, so its slots, losses, sightings of a dead
--   defense and the outcome are the wave's (wave_roster finds the wave of
--   either group).
-- * Following. Every 120 ticks the support group is ordered to the point on
--   the approach that lies its stand-off behind the front: the shortest
--   range of its living members less 2 tiles, at most back at the start of
--   the approach. While the front fights (attacking_target or
--   attacking_distraction) it attacks the area there instead (radius the
--   stand-off, by_enemy). In a focus step (5.2.14) it makes the same attack
--   once the front attacks the turret, so the front still arrives first,
--   and keeps to it while the turret stands.
-- * An order that changes nothing is not given again: the same attack, an
--   area within the 2 tiles of slack the stand-off leaves, a walk within its
--   own radius.
-- * Completions (5.2.2): each gives the next order in the same event: the one
--   that follows the front now, or, when that is the order just done or
--   failed, a stop of 60 ticks. A failed order is given again after it.
-- * The end. When the wave regroups or goes home the support group's units
--   join the front again, and the wave walks as one group. When the front
--   dies the support group becomes the wave's group and regroups (waves).
--   A wave dissolved in place unlinks both. set_autonomous() is never used.
--
-- Shapes: wave.support={id=unique_id, group=, step=the last order given
-- (a wave_orders step; nil once it failed), issued=its command's type,
-- order_tick=, followed=the last follow step's tick, failed=the tick an
-- order last failed, or nil}.
local roster=require('campaign.wave_roster')
local orders=require('campaign.wave_orders')
local order=require('campaign.target_order')
local units=require('campaign.brood_units')
local breach=require('field.breach')
local limits=require('field.command_limits')
local chain={limit=64,follow_ticks=120,slack=2}

local SLACK,WALK_RADIUS,WAIT=chain.slack,orders.walk_radius,limits.spacing

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function units_in(wave,group) return roster.among(wave,{group}) end

-- The way the front came, as its points: from where the breach call found
-- the wave through the breach, or from its staging point along its corridor,
-- or just its staging point or the place it gathered at.
local function approach(wave)
  if wave.breach then return {wave.breach.from,wave.breach.point} end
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

-- The order that follows the front as it stands now; nil when either group
-- is gone. The point is ground the wave's largest unit can stand on, else
-- the front's own position.
local function following(wave)
  local front,support=wave.group,wave.support
  local ranged=units_in(wave,support.group)
  if #ranged==0 or #units_in(wave,front)==0 then return end
  local state=front.state
  local fights=state==defines.group_state.attacking_target or state==defines.group_state.attacking_distraction
  if wave.focus then
    local running=support.step and support.step.target_id==wave.focus.id
    local attack={type='attack',target_id=wave.focus.id,distraction='none'}
    if (fights or running) and not orders.gone(attack) then return attack end
  end
  local d=stand_off(ranged)
  local p=behind(approach(wave),front.position,d)
  local q=game.surfaces.nauvis.find_non_colliding_position(order.largest(wave),p,WALK_RADIUS,1) or front.position
  local destination={x=q.x,y=q.y}
  if fights then return {type='attack_area',destination=destination,radius=d,distraction='by_enemy'} end
  return {type='go_to',destination=destination,radius=WALK_RADIUS,distraction='by_damage'}
end

-- True when the second step would change nothing about the first.
local function same(a,b)
  if not a or a.type~=b.type or a.target_id~=b.target_id or a.radius~=b.radius then return false end
  return not a.destination or dist(a.destination,b.destination)<=(a.type=='go_to' and WALK_RADIUS or SLACK)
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
  wave.support={id=group.unique_id,group=group}
  s.groups[wave.support.id]=wave.id
  transfer(wave,ranged,group)
  chain.follow(s,wave,tick)
  group.start_moving()
  return wave.support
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
  local tick,step=event.tick,following(wave)
  if step and (current or not same(support.step,step)) then
    give(support,step,tick)
    return true
  end
  if event.result~=defines.behavior_result.success then support.step,support.failed=nil,tick end
  orders.issue(support,{type='stop',ticks=WAIT,distraction=step and step.type=='go_to' and 'by_damage' or 'by_enemy'},tick)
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
-- the same record, and true is returned: the caller makes the wave fall
-- back.
function chain.settle(s,wave)
  local support,front=wave.support,wave.group
  if #units_in(wave,support.group)==0 then
    chain.finish(s,wave,'dissolved')
    return false
  end
  if #units_in(wave,front)>0 then return false end
  wave.group,wave.support=support.group,nil
  wave.registration=script.register_on_object_destroyed(support.group)
  s.registrations[wave.registration]=wave.id
  if front.valid then front.destroy() end
  return true
end

return chain
