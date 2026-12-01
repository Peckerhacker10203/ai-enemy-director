-- Wave orders: turns a wave step into one engine command, and builds the
-- steps of the take-over (spec 5.2.4, 5.2.5, 5.2.7). A step is
-- {type="go_to"|"attack_area"|"attack"|"stop"|"compound", destination=,
-- radius=, target=, distraction=, ticks=, commands=}: distraction names a
-- defines.distraction ("none", "by_enemy", "by_damage", "by_anything"), ticks
-- is a stop's ticks_to_wait, and a compound step lists its steps in commands
-- and runs them as one return_last command.
--
-- Every walk the Director gives is cut into legs the wave walks in at most
-- 3,000 ticks at its group pace, so each order completes well inside the
-- 3,600 ticks after which a wave counts as stale. A leg's end point is a
-- standable tile in a generated chunk; where there is none, the next leg is
-- longer.
local deadlines=require('field.deadlines')
local bases=require('field.bases')
local staging=require('campaign.wave_staging')
local targets=require('campaign.wave_targets')
local trail=require('field.trail')
local orders={leg_ticks=3000,walk_radius=8,attack_radius=16,hold_ticks=600,split_slots=150,split_delay=60}

local COMMANDS={go_to='go_to_location',attack_area='attack_area',attack='attack',stop='stop',compound='compound'}
local LEG_TICKS,WALK_RADIUS,ATTACK_RADIUS=orders.leg_ticks,orders.walk_radius,orders.attack_radius

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function command(step)
  local c={type=defines.command[COMMANDS[step.type]],distraction=step.distraction and defines.distraction[step.distraction]}
  if step.type=='compound' then
    c.structure_type=defines.compound_command.return_last
    c.commands={}
    for i,sub in ipairs(step.commands) do c.commands[i]=command(sub) end
  elseif step.type=='stop' then c.ticks_to_wait=step.ticks
  elseif step.type=='attack' then c.target=step.target
  else c.destination,c.radius=step.destination,step.radius end
  return c
end

-- One set_command per step; the wave's order clock starts at the tick. The
-- wave remembers the type it gave, so a command of another type found on
-- its group later is the engine's.
function orders.issue(wave,step,tick)
  local c=command(step)
  wave.group.set_command(c)
  wave.order_tick,wave.issued=tick,c.type
end

-- The wave's largest tracked member by collision box (ties to the lower unit
-- number): the unit a staging point must have room for.
function orders.largest(wave)
  local best,area
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] then
      local box=unit.prototype.collision_box
      local a=(box.right_bottom.x-box.left_top.x)*(box.right_bottom.y-box.left_top.y)
      if not best or a>area or (a==area and unit.unit_number<best.unit_number) then best,area=unit,a end
    end
  end
  return best and best.name
end

-- The go_to legs of a walk from the group's position to the point.
function orders.walk(wave,to,distraction)
  local from=wave.group.position
  local length=dist(from,to)
  local legs=math.ceil(length/(deadlines.pace(wave.group.members)*LEG_TICKS))
  local name=legs>1 and orders.largest(wave)
  local surface=game.surfaces.nauvis
  local steps={}
  for i=1,legs-1 do
    local p={x=from.x+(to.x-from.x)*i/legs,y=from.y+(to.y-from.y)*i/legs}
    local q=name and surface.find_non_colliding_position(name,p,WALK_RADIUS*2,1)
    if q and surface.is_chunk_generated{x=math.floor(q.x/32),y=math.floor(q.y/32)} then
      steps[#steps+1]={type='go_to',destination={x=q.x,y=q.y},radius=WALK_RADIUS,distraction=distraction}
    end
  end
  steps[#steps+1]={type='go_to',destination={x=to.x,y=to.y},radius=WALK_RADIUS,distraction=distraction}
  return steps
end

-- A walk that ends in an attack: the go_to legs of a walk to the point, the
-- last replaced by attack_area there with the radius and distraction.
function orders.strike(wave,to,radius,distraction)
  local steps=orders.walk(wave,to,'by_damage')
  steps[#steps]={type='attack_area',destination={x=to.x,y=to.y},radius=radius,distraction=distraction}
  return steps
end

-- R86: on the way through a weak point the wave attacks only within an
-- area that never reaches into a seen turret's reach (at most 16 tiles, at
-- least 1).
local function through_radius(p,seen)
  local radius=ATTACK_RADIUS
  for _,t in ipairs(seen) do radius=math.min(radius,dist(t.position,p)-t.reach) end
  return math.max(1,math.floor(radius))
end

-- The dispatch: one compound return_last order, a go_to the corridor's
-- staging point (by_damage, radius 8), through the corridor's weak point if
-- it has one, then attack_area at the goal (radius 16, by_enemy) as in R81.
function orders.dispatch_steps(wave,corridor,target)
  local commands={{type='go_to',destination=corridor.staging,radius=WALK_RADIUS,distraction='by_damage'}}
  local w=corridor.weak_point
  if w then commands[2]={type='attack_area',destination=w.position,radius=w.radius,distraction='by_enemy'} end
  commands[#commands+1]={type='attack_area',destination=target.goal,radius=ATTACK_RADIUS,distraction='by_enemy'}
  return {{type='compound',commands=commands}}
end

-- The wave's default corridor to its target: the direct one, or with none
-- the least exposed flank (ties to the left); nil when none exists.
function orders.approach(s,wave)
  local c=staging.corridors(s,wave.base,wave.target.goal,orders.largest(wave),targets.seen(s,wave.base))
  local corridor=c.direct
  if not corridor then
    corridor=c.left
    if c.right and (not corridor or c.right.exposure<corridor.exposure) then corridor=c.right end
  end
  return corridor
end

-- The default plan: the default corridor, through the target card's weak
-- point while the book holds it. nil when no corridor exists. Task 20
-- replaces the body.
function orders.plan_default(s,wave,tick)
  local corridor=orders.approach(s,wave)
  if not corridor then return end
  local base=bases.get(s,wave.base)
  local seen=targets.seen(s,wave.base)
  local card=wave.target.card
  local w=base and card and card.weak_point and trail.find_weak_point(base.book.weak_points or {},card.weak_point)
  if w then corridor.weak_point={position={x=w.position.x,y=w.position.y},radius=through_radius(w.position,seen)} end
  wave.corridor=corridor
  return orders.dispatch_steps(wave,corridor,wave.target)
end

-- The wave holds: a stop of 600 ticks (by_enemy), renewed in each
-- completion until it goes, then the given steps.
function orders.hold(wave,steps)
  wave.phase='holding'
  wave.steps,wave.step={{type='stop',ticks=orders.hold_ticks,distraction='by_enemy'}},1
  for _,step in ipairs(steps) do wave.steps[#wave.steps+1]=step end
end

-- Moves the donor's tracked units into the host, by unit number, while both
-- groups stay valid; an emptied donor group is destroyed (it only unlinks).
-- The host keeps the earlier hold start. Returns the units moved.
function orders.merge(host,donor,tick)
  local units={}
  for _,unit in ipairs(donor.group.members) do
    if unit.valid and donor.members[unit.unit_number] then units[#units+1]=unit end
  end
  table.sort(units,function(a,b) return a.unit_number<b.unit_number end)
  local moved=0
  for _,unit in ipairs(units) do
    if not (host.group.valid and donor.group.valid) then break end
    donor.members[unit.unit_number]=nil
    host.members[unit.unit_number]=true
    host.group.add_member(unit)
    moved=moved+1
  end
  if donor.hold_from and (not host.hold_from or donor.hold_from<host.hold_from) then host.hold_from=donor.hold_from end
  if donor.group.valid and host.group.valid and next(donor.members)==nil then donor.group.destroy() end
  return moved
end

-- A wave above 150 slots splits: a new group at its position takes the
-- highest-numbered tracked units until it holds half the slots. The new wave
-- (registered through register(group, base, tick), the wave layer's
-- service) shares the target, staging point and dispatch, and waits 60 ticks
-- before its first step. slots(unit) counts a unit's slots. Returns the new
-- wave, or nil when the wave is not above 150 slots.
function orders.split(wave,tick,register,slots)
  if wave.slots<=orders.split_slots then return end
  local units={}
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] then units[#units+1]=unit end
  end
  table.sort(units,function(a,b) return a.unit_number>b.unit_number end)
  local group=game.surfaces.nauvis.create_unit_group{position=wave.group.position,force=wave.group.force}
  local moved=0
  for _,unit in ipairs(units) do
    if moved>=wave.slots/2 then break end
    wave.members[unit.unit_number]=nil
    group.add_member(unit)
    moved=moved+slots(unit)
  end
  local second=register(group,wave.base,tick)
  second.target,second.staging,second.corridor,second.hold_from=wave.target,wave.staging,wave.corridor,wave.hold_from
  second.phase='dispatched'
  second.steps,second.step={{type='stop',ticks=orders.split_delay,distraction='by_enemy'}},1
  for i=wave.step,#wave.steps do second.steps[#second.steps+1]=wave.steps[i] end
  return second
end

-- Regroup (5.2.7): back to the staging point without fighting on the way,
-- then hold there as a reserve.
function orders.regroup(wave)
  wave.phase,wave.arrival='regrouping','reserve'
  wave.steps,wave.step=orders.walk(wave,wave.staging,'none'),1
end

return orders
