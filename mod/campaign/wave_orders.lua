-- Wave orders: turns a wave step into one engine command, and builds the
-- steps of the take-over (spec 5.2.4, 5.2.5, 5.2.7, 5.2.14). A step is
-- {type="go_to"|"attack_area"|"attack"|"stop"|"compound", destination=,
-- radius=, target_id=, name=, position=, surface=, distraction=, ticks=,
-- commands=, plan=, strike=, raze=}: distraction names a defines.distraction ("none",
-- "by_enemy", "by_damage", "by_anything"), target_id is the unit number of
-- the seen turret an attack step kills and name, position and surface (its
-- name) the place it was seen at (seen_turret finds the entity there when
-- the step is given), ticks is a
-- stop's ticks_to_wait, a compound step lists its steps in commands and runs
-- them as one return_last command, and plan marks the steps of an attack
-- plan from its compound dispatch or its focus fire on, which a re-plan
-- replaces. strike marks the attack_area that goes at targets, not at a place on
-- the way, and raze the attack on a building it left standing (orders.left_standing).
--
-- A walk is cut into legs the wave walks in at most 3,000 ticks at its group pace, so
-- each completes well inside the 3,600 ticks after which a wave counts as stale. An
-- attack or a dispatch with a longer way gets more time (waves). A leg's end point is a
-- standable tile in a generated chunk; where there is none, the next leg is longer.
local deadlines=require('field.deadlines')
local bases=require('field.bases')
local exposure=require('field.walk_exposure')
local notes=require('campaign.wave_notes')
local contacts=require('field.contact_map')
local seen_turret=require('field.seen_turret')
local staging=require('campaign.wave_staging')
local targets=require('campaign.wave_targets')
local order=require('campaign.target_order')
local roster=require('campaign.wave_roster')
local orders={leg_ticks=3000,walk_radius=8,attack_radius=order.attack_radius,hold_ticks=600,split_slots=150,split_delay=60,
  raze_near=64,aside_limit=64}

local COMMANDS={go_to='go_to_location',attack_area='attack_area',attack='attack',stop='stop',compound='compound'}
local LEG_TICKS,WALK_RADIUS,ATTACK_RADIUS=orders.leg_ticks,orders.walk_radius,orders.attack_radius
local RAZE_NEAR,ASIDE=orders.raze_near,orders.aside_limit
-- How far a group spreads per root of its members, and the search for ground.
local SPREAD,LEG_SEARCH=1.4,4

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function command(step)
  local c={type=defines.command[COMMANDS[step.type]],distraction=step.distraction and defines.distraction[step.distraction]}
  if step.type=='compound' then
    c.structure_type=defines.compound_command.return_last
    c.commands={}
    for i,sub in ipairs(step.commands) do c.commands[i]=command(sub) end
  elseif step.type=='stop' then c.ticks_to_wait=step.ticks
  elseif step.type=='attack' then c.target=seen_turret.find(step.target_id,step)
  else c.destination,c.radius=step.destination,step.radius end
  return c
end

-- One set_command per step. The wave remembers the type it gave, so a command
-- of another type found on its group later is the engine's.
function orders.issue(wave,step)
  local c=command(step)
  wave.group.set_command(c)
  wave.issued=c.type
end

-- The go_to legs of a walk to the point from the group's position, or from another point;
-- one leg for a group with a member that cannot move.
function orders.walk(wave,to,distraction,from)
  from=from or wave.group.position
  local length,pace=dist(from,to),deadlines.pace(wave.group.members)
  local legs=pace>0 and math.ceil(length/(pace*LEG_TICKS)) or 1
  local name=legs>1 and order.largest(wave)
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

-- One leg that brings the group's centre to its end point. The engine ends a
-- group's walk once its centre is the radius and 1.4 tiles times the root of its
-- members from the destination (both engines, 13 to 235 members, within a tile):
-- 28 tiles for 220 units, nearly a whole leg of a trail march. So the order goes
-- that far past the end point, or to the last spot before it where the largest
-- member can stand.
function orders.leg(wave,to,distraction)
  local group=wave.group
  local from,surface=group.position,game.surfaces.nauvis
  local length=dist(from,to)
  local name=order.largest(wave)
  local destination=to
  local past=WALK_RADIUS+SPREAD*math.sqrt(#group.members)
  while past>0 and length>0 do
    local p={x=to.x+(to.x-from.x)*past/length,y=to.y+(to.y-from.y)*past/length}
    local q=surface.is_chunk_generated{x=math.floor(p.x/32),y=math.floor(p.y/32)}
      and surface.find_non_colliding_position(name,p,LEG_SEARCH,1)
    if q then
      destination={x=q.x,y=q.y}
      break
    end
    past=past-2*LEG_SEARCH
  end
  return {type='go_to',destination=destination,radius=WALK_RADIUS,distraction=distraction}
end

-- The walk of a wave that moves off to the point without fighting. Its centre
-- comes all the way: a group that stops short of the point, as a walk ends,
-- stands on the side it left.
function orders.withdraw(wave,to)
  local steps=orders.walk(wave,to,'none')
  steps[#steps]=orders.leg(wave,to,'none')
  return steps
end

-- The walk home to the tile without fighting, round the traps of the base and the
-- turrets the wave knows of (wave_staging.around): the legs to the flank are marked
-- around, and its centre comes all the way there, or it turns for home too near to what
-- it goes round. Straight where there is no such way, and without a search when told so.
function orders.homeward(s,wave,tile,straight)
  local base=not straight and bases.get(s,wave.base)
  local name=base and order.largest(wave)
  local p=wave.group.position
  local way=name and staging.around(base,{x=p.x,y=p.y},name,order.seen(s,wave))
  if not way then return orders.walk(wave,tile,'none') end
  local steps=orders.withdraw(wave,way.staging)
  for _,step in ipairs(steps) do step.around=true end
  for _,step in ipairs(orders.walk(wave,tile,'none',way.staging)) do steps[#steps+1]=step end
  return steps
end

-- The length of the walk the group has before it from the step on.
function orders.left(wave,from)
  local way={wave.group.position}
  for i=from,#wave.steps do way[#way+1]=wave.steps[i].destination end
  return deadlines.length(way)
end

-- A walk that ends in an attack: the go_to legs of a walk to the point, over the given
-- place if there is one, the last replaced by the attack_area there.
function orders.strike(wave,attack,through)
  local steps=through and orders.walk(wave,through,'by_damage') or {}
  for _,step in ipairs(orders.walk(wave,attack.destination,'by_damage',through)) do steps[#steps+1]=step end
  steps[#steps]=attack
  return steps
end

-- The strike at the goal: attack_area (radius 16, by_enemy) as in R81.
function orders.strike_at(goal)
  return {type='attack_area',destination={x=goal.x,y=goal.y},radius=ATTACK_RADIUS,distraction='by_enemy',strike=true}
end

-- A strike of the wave's plan.
local function planned(goal)
  local step=orders.strike_at(goal)
  step.plan=true
  return step
end

-- The walk to the corridor's staging point (by_damage, radius 8).
local function to_staging(corridor)
  return {type='go_to',destination={x=corridor.staging.x,y=corridor.staging.y},radius=WALK_RADIUS,distraction='by_damage'}
end

-- The dispatch: one compound return_last order, a go_to the corridor's
-- staging point, through the corridor's weak point if it has one, then the
-- strike at the goal.
function orders.dispatch_steps(wave,corridor,target)
  local commands={to_staging(corridor)}
  local w=corridor.weak_point
  if w then commands[2]={type='attack_area',destination=w.position,radius=w.radius,distraction='by_enemy'} end
  commands[#commands+1]=orders.strike_at(target.goal)
  return {{type='compound',commands=commands,plan=true}}
end

-- The wave's default corridor to its target: the direct one, or with none
-- the least exposed flank (ties to the left); nil when none exists. A turret
-- that only the wave's own notes hold, seen on its march, counts as well.
function orders.approach(s,wave)
  local c=staging.corridors(s,wave.base,wave.target.goal,order.largest(wave),order.seen(s,wave))
  local corridor=c.direct
  if not corridor then
    corridor=c.left
    if c.right and (not corridor or staging.safer(c.right,corridor)) then corridor=c.right end
  end
  return corridor
end

-- True for an attack step whose turret no longer stands: it is skipped.
function orders.gone(step)
  return step.type=='attack' and not seen_turret.find(step.target_id,step)
end

-- True for an order that attacks: a step of any kind with an attack in it.
function orders.strikes(step)
  for _,c in ipairs(step and (step.commands or {step}) or {}) do
    if c.type=='attack' or c.type=='attack_area' then return true end
  end
  return false
end

-- The targets a wave does not go for again (wave.aside, the 64 newest): {id=} of a
-- building that was its goal or that it gave up, {position=} of a strike that could not
-- reach its place or had no end, with everything within 16 tiles of it. A turret seen is a
-- target like a building once the wave goes on.
local function set_aside(wave,row)
  wave.aside=wave.aside or {}
  table.insert(wave.aside,row)
  if #wave.aside>ASIDE then table.remove(wave.aside,1) end
end

local function means(row,card) return row.id==card.id or row.position and dist(row.position,card.position)<=ATTACK_RADIUS end

-- Whether the wave has set the card aside, and whether only for lack of headway.
local function aside(wave,card)
  local any,held=false,true
  for _,row in ipairs(wave.aside or {}) do
    if means(row,card) then any,held=true,held and row.held end
  end
  return any,any and held
end

-- The strike or the razing the step stands for has failed for good, is stale or makes no
-- headway. What it fought for without end (held) counts again once nothing else is left
-- (orders.further).
function orders.give_up(wave,step,held)
  local last=step and step.commands and step.commands[#step.commands] or step
  if not (last and (last.raze or last.strike)) then return end
  set_aside(wave,{id=last.target_id,position=last.destination,held=held})
  local goal=wave.target and wave.target.card
  for _,row in ipairs(held and wave.aside or {}) do
    if row.id and row.id==(last.target_id or goal and goal.id) then row.held=true end
  end
end

-- What the wave gave up without headway among the rows {card=, held=} is a target again.
local function take_back(wave,rows)
  for i=#wave.aside,1,-1 do
    for _,row in ipairs(rows) do
      if means(wave.aside[i],row.card) then
        table.remove(wave.aside,i)
        break
      end
    end
  end
end

-- The cards a wave knows, once each: those in its own notes, then those in its
-- base's book, less those it saw missing and those it has set aside. With a tick the
-- turrets its members saw standing are in the list too, and what it sees then and gave up
-- only for lack of headway; second the ids of the latter.
local function known_cards(s,wave,tick)
  local base,own=bases.get(s,wave.base),wave.notes or {}
  local list,known,again={},{},{}
  for _,cards in ipairs{own.cards or {},base and base.book.cards or {},tick and own.defenses or {}} do
    for _,card in ipairs(cards) do
      if not (known[card.id] or card.destroyed or own.missing and own.missing[card.id]) then
        local out,held=aside(wave,card)
        if not out or held and card.seen==tick then
          known[card.id]=true
          again[card.id]=out or nil
          list[#list+1]=card
        end
      end
    end
  end
  return list,again
end

-- The order in which a wave razes: the rows {card=, d=} at its goal first, then by
-- purpose rank, distance, lower id.
local function in_raze_order(rows)
  table.sort(rows,function(a,b)
    if a.goal~=b.goal then return a.goal==true end
    local ra,rb=a.card.purpose_rank or 0,b.card.purpose_rank or 0
    if ra~=rb then return ra>rb end
    if a.d~=b.d then return a.d<b.d end
    return a.card.id<b.card.id
  end)
  return rows
end

-- What the strike that the engine reports as completed left standing (ruling
-- T37-9). An attack_area is one round of attacks: the engine ends it when the members
-- have struck once (both engines, 60 to 120 ticks), whatever still stands, while an
-- attack on an entity goes on round by round until that is gone. So the wave attacks
-- each target within the strike's 16 tiles that a member sees standing: the building at
-- its own goal, then the cards of its base and of its own notes, in the order of the
-- razing. The members turn on a turret or a player that comes into their reach
-- (by_enemy) as in the strike, and then on the building again; with no distraction
-- they let a turret shoot them. Returns the attack steps, none for another order.
function orders.left_standing(s,wave,step)
  local strike=step.commands and step.commands[#step.commands] or step
  if not strike.strike then return {} end
  local goal,rows,known=wave.target and wave.target.goal,{},{}
  local function add(sighting)
    local d=dist(sighting.position,strike.destination)
    if d<=ATTACK_RADIUS and not known[sighting.id] then
      known[sighting.id]=true
      rows[#rows+1]={card=sighting,d=d,goal=goal~=nil and contacts.on_spot(sighting.position,goal)}
    end
  end
  if wave.target and wave.target.card then add(wave.target.card) end
  for _,card in ipairs(known_cards(s,wave)) do add(card) end
  -- A march without a card ends at a turret.
  for _,d in ipairs(wave.notes and wave.notes.defenses or {}) do
    if goal and contacts.on_spot(d.position,goal) then add(d) end
  end
  local members,steps=roster.units(wave),{}
  for _,row in ipairs(in_raze_order(rows)) do
    for _,unit in ipairs(members) do
      local seen,e=contacts.look(unit,row.card)
      if e and contacts.strikes(unit,e) then
        steps[#steps+1]={type='attack',target_id=e.unit_number,name=e.name,position={x=e.position.x,y=e.position.y},
          surface=unit.surface.name,distraction='by_enemy',plan=step.plan,raze=true}
      end
      if seen then break end
    end
  end
  return steps
end

-- Where a wave goes on once its steps are done (5.2.14 point 5, rulings T37-10 and
-- T37-11, WS-1): it looks around, and the cards and turrets it knows within 64 tiles,
-- seen within 36,000 ticks, are its next targets in the razing order, the turrets after
-- the buildings (target_order.further chooses). It takes the way there like a
-- peripheral strike; with a low chance it does not stop for the turrets. Each is its
-- goal once, but with nothing else left it goes again for what it sees and gave up
-- without headway. Returns a plan option (orders.take), or nil when nothing is left.
function orders.further(s,wave,tick)
  local own=notes.of(wave)
  if own.scanned~=tick then notes.observe(s,wave,tick) end
  -- Without a member nobody looked.
  if own.scanned~=tick then return end
  local from,rows=wave.group.position,{}
  local cards,again=known_cards(s,wave,tick)
  for _,card in ipairs(cards) do
    local d=dist(card.position,from)
    if d<=RAZE_NEAR and card.seen<=tick and tick-card.seen<=targets.card_ticks then
      rows[#rows+1]={card=card,d=d,held=again[card.id],turret=card.reach~=nil,target={kind='further',card=card,
        sector=contacts.sector(card.position),goal={x=card.position.x,y=card.position.y}}}
    end
  end
  local option=order.further(s,wave,in_raze_order(rows),tick)
  if not option then return end
  if option.held then take_back(wave,rows) end
  option.kind='peripheral'
  if option.corridor.estimate.band=='low' then option.steps={planned(option.target.goal)}
  else option.steps=orders.plan_steps(wave,option) end
  set_aside(wave,{id=option.target.card.id})
  return option
end

-- Focus fire (5.2.14 point 5) on the corridor: a per-entity attack
-- (distraction none) on each turret of its set in the estimate's focus
-- order, then through its weak point if it has one (a step with through=true, which a
-- wave that came in there skips), and the objective's
-- attack_area (radius 16, by_enemy).
function orders.focus_steps(wave,corridor)
  local steps,seen={},{}
  for _,t in ipairs(corridor.set) do seen[t.id]=t end
  for _,id in ipairs(corridor.estimate.focus) do
    local t=seen[id]
    steps[#steps+1]={type='attack',target_id=id,name=t.name,position={x=t.position.x,y=t.position.y},
      surface=wave.group.surface.name,distraction='none',plan=true}
  end
  local w=corridor.weak_point
  if w then
    steps[#steps+1]={type='attack_area',destination={x=w.position.x,y=w.position.y},radius=w.radius,distraction='by_enemy',
      plan=true,through=true}
  end
  steps[#steps+1]=planned(corridor.path[#corridor.path])
  return steps
end

-- The steps of a plan option (target_order.options):
-- * a direct strike, or an option whose corridor has no suppression set,
--   is the compound dispatch (5.2.5);
-- * a suppression or breach walks to its corridor's staging point
--   (by_damage, radius 8), then takes the focus steps;
-- * a peripheral strike walks in legs toward its target, then takes the
--   focus steps (the last leg is the first of them);
-- * waiting to merge has no steps: the wave holds.
function orders.plan_steps(wave,option)
  if option.kind=='merge' then return {} end
  local c=option.corridor
  local goal=c.path[#c.path]
  if option.kind=='direct' or (#c.set==0 and option.kind~='peripheral') then
    return orders.dispatch_steps(wave,c,{goal=goal})
  end
  local steps
  if option.kind=='peripheral' then
    steps=orders.walk(wave,goal,'by_damage')
    steps[#steps]=nil
  else steps={to_staging(c)} end
  for _,step in ipairs(orders.focus_steps(wave,c)) do steps[#steps+1]=step end
  return steps
end

-- The wave takes the plan option: its corridor, a peripheral strike's
-- target, and whether it holds to merge. Returns the option's steps
-- (orders.further gives its own).
function orders.take(wave,option)
  wave.plan,wave.merging=option.kind,option.kind=='merge' or nil
  if option.corridor then wave.corridor=option.corridor end
  if option.target then wave.target=option.target end
  return option.steps or orders.plan_steps(wave,option)
end

-- The default plan (5.2.14 point 7): the steps of the default option
-- (target_order), which the wave takes; nil when no corridor leads to its
-- target. A wave that goes now (leaving) is offered no wait to merge, and one
-- the operation model sent at its target (sent) no peripheral strike.
function orders.plan_default(s,wave,tick,leaving,sent)
  local _,option=order.options(s,wave,tick,leaving,sent)
  return option and orders.take(wave,option)
end

-- True once a wave on the compound dispatch has its corridor's staging point
-- behind it: it stands nearer the corridor from there to the goal than the
-- way there from the staging point it held at.
local function past_staging(wave,corridor)
  local p,path=wave.group.position,corridor.path
  local to=corridor.staging
  local way,past=exposure.dist2(p,wave.staging,to),false
  for i=2,#path-1 do
    past=past or path[i].x==to.x and path[i].y==to.y
    if past and exposure.dist2(p,path[i],path[i+1])<=way then return true end
  end
  return false
end

-- The wave's current step for a group that takes it over on the way: the
-- compound dispatch without the walk to the staging point behind it.
function orders.take_over(wave)
  local step=wave.steps[wave.step]
  if step.type~='compound' or not past_staging(wave,wave.corridor) then return end
  local commands={}
  for i=2,#step.commands do commands[i-1]=step.commands[i] end
  wave.steps[wave.step]={type='compound',commands=commands,plan=true}
end

-- A re-plan (5.2.14 point 6) of a wave on an attack plan, whatever its kind: it
-- takes its own corridor worked out again as it counts the turrets now. Returns
-- the focus steps that replace its plan from the given step on, or nil when no
-- standing turret joined the corridor's set: then the plan stands. With a low
-- chance it stands too for a wave that is inside or went on to a further
-- target: it goes on for what it can destroy (ruling T37-11). In place of the
-- compound dispatch (a direct strike, or a breach without a set) the wave first
-- walks to the corridor's staging point unless that lies behind it.
function orders.replan(s,wave,step,tick)
  local known={}
  for _,t in ipairs(wave.corridor.set) do known[t.id]=true end
  local corridor=order.refresh(s,wave,wave.corridor,tick)
  wave.corridor=corridor
  local steps,joined={},false
  if step.type=='compound' and not past_staging(wave,corridor) then steps[1]=to_staging(corridor) end
  for _,focus in ipairs(orders.focus_steps(wave,corridor)) do
    if not orders.gone(focus) then
      steps[#steps+1]=focus
      if focus.type=='attack' and not known[focus.target_id] then joined=true end
    end
  end
  if joined and not (corridor.estimate.band=='low' and (wave.inside or wave.target.kind=='further')) then return steps end
end

-- The wave holds: a stop of 600 ticks, renewed in each completion until it
-- goes, then the given steps. It only fights back (by_damage): a unit sees as
-- far as a staging point lies from a gun turret, and would leave for it.
function orders.hold(wave,steps)
  wave.phase='holding'
  wave.steps,wave.step={{type='stop',ticks=orders.hold_ticks,distraction='by_damage'}},1
  for _,step in ipairs(steps) do wave.steps[#wave.steps+1]=step end
end

-- Moves the donor's tracked units into the host, by unit number, while both
-- groups stay valid; an emptied donor group is destroyed (it only unlinks).
-- The host plans again with the units it has now. Returns the units moved.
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
    host.members[unit.unit_number]=unit
    host.group.add_member(unit)
    moved=moved+1
  end
  host.planned=nil
  if donor.group.valid and host.group.valid and next(donor.members)==nil then donor.group.destroy() end
  return moved
end

-- A wave above 150 slots, or of more units than max_unit_group_size, splits: a
-- new group at its position takes the highest-numbered tracked units until it
-- holds half the slots. The new wave (registered through register(group, base,
-- tick), the wave layer's service) shares the target, staging point and
-- dispatch, and waits 60 ticks before its first step. Each half plans again with
-- the units it has. slots(unit) counts a unit's slots. Returns the new wave, or
-- nil when the wave is not above either.
function orders.split(wave,tick,register,slots)
  local most=game.map_settings.unit_group.max_unit_group_size
  if wave.slots<=orders.split_slots and table_size(wave.members)<=most then return end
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
  second.aim=wave.aim
  second.plan,wave.planned=wave.plan,nil
  second.phase='dispatched'
  second.steps,second.step={{type='stop',ticks=orders.split_delay,distraction='by_enemy'}},1
  for i=wave.step,#wave.steps do second.steps[#second.steps+1]=wave.steps[i] end
  return second
end

return orders
