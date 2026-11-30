-- Research is global to the swarm. Which branch is useful is determined by
-- comparable operations at the specific observed front. Only eggs change.
local trials=require("campaign.brood_trials")
local budget=require("campaign.wave_budget")
local units=require("campaign.brood_units")
local tech=require("campaign.brood_technology")
local tactics=require("campaign.brood_manoeuvres")
local families=require("compat.enemy_families")
local groups=require("field.recruitment")
local funnel=require("field.funnel")
local arrival=require("field.arrival")
local limits=require("field.command_limits")
local bases=require("field.bases")
local nodes=units.nodes
local brood={record=trials.record,roster=trials.roster,role=units.role,is_siege=units.is_siege,siege_limit=units.siege_limit,
  birth_cost=units.birth_cost,origin=units.origin}
function brood.mix(sector,front,tick,target) return trials.evidence(sector,front,tick,target).ranged end

local function state(tick)
  local s=storage.fed_brood
  if not s then
    s={research=4,research_tick=tick,unlocked={},jobs={},scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots=0,
      spent=0,research_spent=0,failed=0}
    storage.fed_brood=s
  end
  return s
end

-- Saves from before the scout stock start without scout clutches, saves
-- from before assaults without assault clutches.
function brood.migrate()
  local s=storage.fed_brood
  if s then s.scout_jobs,s.assault_jobs=s.scout_jobs or {},s.assault_jobs or {} end
end

local function local_nest(n)
  return n and n.valid and n.active and n.unit_number and n.surface and n.surface.name=="nauvis"
    and not n.surface.peaceful_mode and not n.surface.no_enemies_mode and game and game.forces
    and n.force and n.force==game.forces.enemy and n.force.get_evolution_factor
    and families.is_nest(n.name)
end

local function branch_evidence(branch,e)
  if branch=="ranged" then return e.shortage or e.ranged==0.75 end
  if branch=="siege" or branch=="siege-ii" then return e.preferred_ranged==.75 and e.ranged==.75 end
  if branch=="runner" then return e.approach_trials>=2 end
  return branch=="armored" and e.engaged_trials>=2
end

-- Combat, scout and assault clutches share the stock limits: eight clutches,
-- 96 animals with their eggs and 16 per nest. A nest holds one clutch of each
-- kind. The room is the size of the largest clutch the nest could start.
local function clutch_load(s,nest)
  local clutches,eggs,here=0,0,s.local_count[nest.unit_number] or 0
  for _,list in ipairs{s.jobs,s.scout_jobs,s.assault_jobs or {}} do
    for id,j in pairs(list) do
      clutches=clutches+1;eggs=eggs+j.remaining
      if id==nest.unit_number then here=here+j.remaining end
    end
  end
  return clutches,eggs,here
end

local function clutch_room(s,jobs,nest)
  local clutches,eggs,here=clutch_load(s,nest)
  if jobs[nest.unit_number] or clutches>=8 then return 0 end
  return math.max(0,math.min(96-s.stock_size-eggs,16-here))
end

local function stock_room(s,jobs,nest,node)
  return clutch_room(s,jobs,nest)>=node.batch
end

local labels={
  ["incubate-ranged"]="Breed 4 reserve spitters for 4 wave credits in 15 s",
  ["incubate-runner"]="Breed 3 runner biters for 6 wave credits in 20 s",
  ["incubate-armored"]="Breed 3 armored biters for 6 wave credits in 25 s",
  ["incubate-siege"]="Breed 2 slow siege spitters for 6 wave credits in 30 s",
  ["research-runner"]="Research faster, lighter biters for 4 research points over 30 s",
  ["research-armored"]="Research tougher, slower biters for 6 research points over 40 s",
  ["research-siege"]="Research longer-ranged, slower spitters for 8 research points over 60 s",
  ["activate-runner"]="Select runner brood for future eggs at a cost of 2 research points and 15 s",
  ["activate-armored"]="Select armored brood for future eggs at a cost of 2 research points and 15 s",
  ["activate-siege"]="Select siege brood and warn defenders at a cost of 2 research points and 60 s",
  ["research-siege-ii"]="Research Siege Range II for 8 points over 60 s; a human counter is available",
  ["activate-siege-ii"]="Select Siege Range II for new eggs, warn defenders; 2 points over 60 s",
  ["incubate-siege-ii"]="Breed 2 extended siege spitters for 6 wave credits over 30 s",
  ["incubate-scout"]="Breed 2 scouts for 2 recon credits in 10 s",
  ["research-stagger"]="Research staggered approach after observed line or area fire, 6 points over 40 s",
  ["activate-stagger"]="Select staggered attacks for future waves, 2 points over 15 s",
  ["research-breach-reserve"]="Research a melee breach with a ranged reserve, 6 points over 40 s",
  ["activate-breach-reserve"]="Select breach reserve for future waves, 2 points over 15 s"
}

local function option(result,action,branch)
  local id=action.."-"..branch
  result[#result+1]={id=id,action=action,branch=branch,label=labels[id]}
end

function brood.options(nest,sector,front,tick,rules,target,refresh)
  local result={}
  if not rules or not rules.model_missions or not rules.experience or rules.defense_only
    or not local_nest(nest) or not storage.fed_director or not trials.learning() then return result end
  local e=trials.evidence(sector,front,tick,target)
  local effects=trials.effects(sector,front,tick)
  -- A bounded view can tune tomorrow's roster against the same machine, but it
  -- cannot certify a new swarm-wide research branch.
  if e.partial or (e.samples==0 and not next(effects)) then return result end
  local s=state(tick)
  local evolution=nest.force.get_evolution_factor(nest.surface)
  local allowed=tech.allowed(nest.force,refresh)
  local hard=rules.difficulty=="hard" or rules.difficulty=="nightmare"
  local between=not next(storage.fed_director.booked or {})
  if hard and not s.project and storage.fed_director.credits>=3 then
    for _,branch in ipairs{"stagger","breach-reserve"} do
      if allowed[branch] and s.maneuver~=branch and tactics.evidenced(branch,effects,nest,target) then
        if not s.unlocked[branch] and s.research>=6 then option(result,"research",branch)
        elseif s.unlocked[branch] and between and s.research>=2 and tick>=(s.switch_after or 0) then
          option(result,"activate",branch)
        end
      end
    end
  end
  for _,branch in ipairs{"siege-ii","siege","runner","armored","ranged"} do
    local node=nodes[branch]
    local special=branch=="siege-ii"
    local advanced=e.samples>0 and s.unlocked.siege and hard and (next(effects) or tactics.distinct_defense(front))
    if e.samples>0 and allowed[branch] and evolution>=node.evolution and branch_evidence(branch,e)
      and (not special or advanced) and (not units.is_siege(node.name) or rules.siege_trial) then
      if branch=="ranged" or (s.active==branch and not (s.project and s.project.action=="activate" and nodes[s.project.branch])) then
        if stock_room(s,s.jobs,nest,node) and storage.fed_director.credits>=node.price*node.batch then
          option(result,"incubate",branch)
        end
      elseif not s.project then
        if not s.unlocked[branch] and s.research>=node.research then option(result,"research",branch)
        elseif s.unlocked[branch] and s.research>=2 and tick>=(s.switch_after or 0) and (not special or between) then
          option(result,"activate",branch)
        end
      end
    end
  end
  return result
end

function brood.choose(id,nest,sector,front,tick,rules,target)
  for _,o in ipairs(brood.options(nest,sector,front,tick,rules,target,true)) do
    if o.id==id then
      local s,node=state(tick),nodes[o.branch]
      if o.action=="incubate" then
        local cost=node.batch*node.price
        if not budget.spend_brood(storage.fed_director,cost,tick,rules) then return false end
        s.spent=s.spent+cost
        s.jobs[nest.unit_number]={nest=nest,branch=o.branch,remaining=node.batch,
          due=tick+node.delay,expires=tick+node.delay+1800}
      else
        local study=o.action=="research"
        local siege=node and units.is_siege(node.name)
        local cost=study and (node and node.research or 6) or 2
        local delay=study and (node and node.study or 2400) or (siege and 3600 or 900)
        s.research=s.research-cost
        s.research_spent=s.research_spent+cost
        s.project={branch=o.branch,action=o.action,due=tick+delay,nest=nest}
        if not study and siege then
          game.print({"enemy-director-brood."..o.branch.."-warning",prototypes.entity[node.name].attack_parameters.range})
          s.warning=tick
        end
      end
      return true
    end
  end
  return false
end

-- The colony keeps a minimum scout stock and Liquid may top it up to six. Scout
-- clutches are paid from recon credits when they start and, as basic colony
-- function, run whether or not past experience is used.
local scout_ceiling=6

-- Living scouts homed at a living nest, at home or out with a party, and queued scout eggs.
local function scout_stock(s)
  local count=0
  for _,record in pairs(s.stock) do
    local u=record.unit
    if u.valid and units.is_scout(u.name) and record.home.valid then count=count+1 end
  end
  for _,j in pairs(s.scout_jobs) do count=count+j.remaining end
  return count
end

-- A scout clutch could start at the nest but for its price: model missions
-- run, the nest is a living local nest on a map that lets it hatch, and the
-- brood has room for the clutch.
local function scout_place(s,nest,rules)
  return rules.model_missions and local_nest(nest) and stock_room(s,s.scout_jobs,nest,nodes.scout)
end

local function scout_room(s,nest,rules)
  local node=nodes.scout
  return scout_place(s,nest,rules) and storage.fed_director.recon_credits>=node.batch*node.price
end

local function start_scouts(s,nest,tick,rules,funnel_key)
  local node=nodes.scout
  if not budget.spend_recon(storage.fed_director,node.batch*node.price,tick,rules) then return false end
  s.scout_jobs[nest.unit_number]={nest=nest,branch="scout",remaining=node.batch,due=tick+node.delay,
    expires=tick+node.delay+1800,funnel=funnel_key}
  return true
end

local guard_area,homeward_ticks=20,3600
local function distance2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- Stocked scouts of a nest that are in no party, stand in its guard area and
-- are not walking home, by unit number.
function brood.scouts(nest)
  local list={}
  local s=storage and storage.fed_brood
  if not (s and nest and nest.valid) then return list end
  for _,record in pairs(s.stock) do
    local u=record.unit
    if record.origin==nest.unit_number and u.valid and units.is_scout(u.name) and not u.commandable.parent_group
        and not record.homing and distance2(u.position,nest.position)<=guard_area^2 then
      list[#list+1]=u
    end
  end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

-- The caller admits the scout to its party at once; a scout in a party is not offered again.
function brood.take_scout(nest)
  return brood.scouts(nest)[1]
end

local function walk_home(u,homing)
  homing.failed_at,homing.walked=nil,nil
  u.commandable.set_command{type=defines.command.go_to_location,destination=homing.tile,radius=2,
    distraction=defines.distraction.none}
end

-- A scout that leaves its party alive waits at its nest again, as when it
-- hatched. Outside the nest's guard area it first walks to the nest's home
-- tile on its own; it still counts toward the stock but is not offered.
function brood.release(u,tick)
  local s=storage.fed_brood
  local record=s and s.stock[u.unit_number]
  local home=record and record.home
  if not (home and home.valid and home.surface==u.surface) or distance2(u.position,home.position)<=guard_area^2 then
    units.wait_at_nest(u)
    return
  end
  record.homing={tile=arrival.home_point(home,u),since=tick,reissues=0}
  walk_home(u,record.homing)
end

-- The home walk of a released scout reports its own command result. The
-- event names a unit or a group; a stocked unit that still holds a command
-- did not report. A walk that succeeds more than 10 tiles from the home tile
-- is walked again, like a failed one.
function brood.command_completed(event)
  local s=storage.fed_brood
  local record=s and event.unit_number and s.stock[event.unit_number]
  local homing=record and record.homing
  local u=record and record.unit
  if not homing or event.was_distracted or not u.valid or u.commandable.command then return end
  local result=event.result
  if result==defines.behavior_result.success then
    if distance2(u.position,homing.tile)<=10^2 then homing.walked=true else homing.walked,homing.failed_at=nil,event.tick end
  elseif result==defines.behavior_result.fail or result==defines.behavior_result.deleted then
    homing.walked,homing.failed_at=nil,event.tick
  end
end

function brood.ensure_scouts(tick,rules,nest)
  local s=state(tick)
  return scout_room(s,nest,rules) and scout_stock(s)<rules.scout_minimum
    and start_scouts(s,nest,tick,rules,"scouts_hatched_auto") or false
end

-- Read-only: a menu question never creates the brood state.
local unborn={jobs={},scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={}}

function brood.scout_option(nest,tick,rules)
  local s=storage.fed_brood or unborn
  if scout_room(s,nest,rules) and scout_stock(s)<scout_ceiling then
    return {id="incubate-scout",label=labels["incubate-scout"]}
  end
end

-- Recon credits that only a scout clutch may spend: its price until one
-- clutch's worth of scouts, at most the minimum, is stocked or queued, while a
-- clutch could start at the nursery, so reconnaissance cannot starve the first
-- clutch. Topping the stock up to the minimum then competes with
-- reconnaissance. Where no clutch can start, such as on a peaceful map,
-- nothing is held back.
function brood.scout_reserve(rules,nursery)
  local node=nodes.scout
  local s=storage.fed_brood or unborn
  return scout_stock(s)<math.min(rules.scout_minimum,node.batch) and scout_place(s,nursery,rules)
    and node.batch*node.price or 0
end

function brood.choose_scouts(nest,tick,rules)
  return brood.scout_option(nest,tick,rules)~=nil and start_scouts(state(tick),nest,tick,rules,"scouts_hatched_model")
end

-- Assault clutches (R77) hatch what the nest itself spawns at the current
-- evolution, as a vanilla spawner does: each of its result units is weighted
-- by its spawn points, linearly between points and held at the end values,
-- and a clutch is split by those weights (largest remainder, ties in list
-- order), so assault strength grows with evolution from small to behemoth
-- units. Only units with a known melee or ranged role are hatched. A unit
-- costs one main-bank credit and takes the nest's spawn cooldown at the
-- current evolution (spawn_cooldown.min at 0, .max at 1).
local function spawn_weight(points,evolution)
  local before,after
  for _,p in ipairs(points) do
    if p.evolution_factor<=evolution then before=p elseif not after then after=p end
  end
  if not before then return after and after.weight or 0 end
  if not after then return before.weight end
  local f=(evolution-before.evolution_factor)/(after.evolution_factor-before.evolution_factor)
  return before.weight+(after.weight-before.weight)*f
end

-- The units an assault of the nest marches with besides its free units:
-- what the nest can hatch now at the current evolution, and what the
-- assault's clutches will hatch.
function brood.assault_spawn(nest,id)
  local evolution=nest.force.get_evolution_factor(nest.surface)
  local names={}
  for _,d in ipairs(nest.prototype.result_units or {}) do
    if units.role(d.unit) and spawn_weight(d.spawn_points,evolution)>0 then names[#names+1]=d.unit end
  end
  -- Only the slowest of them counts, so the walk order decides nothing.
  local s=storage.fed_brood
  for _,j in pairs(s and s.assault_jobs or {}) do
    if j.assault==id then for _,name in ipairs(j.units) do names[#names+1]=name end end
  end
  return names
end

local function spawn_list(nest,count)
  local evolution=nest.force.get_evolution_factor(nest.surface)
  local rows,total={},0
  for i,d in ipairs(nest.prototype.result_units or {}) do
    local w=units.role(d.unit) and spawn_weight(d.spawn_points,evolution) or 0
    if w>0 then rows[#rows+1]={unit=d.unit,w=w,i=i} total=total+w end
  end
  if total==0 then return end
  local given=0
  for _,r in ipairs(rows) do
    r.n=math.floor(count*r.w/total) r.rest=count*r.w/total-r.n given=given+r.n
  end
  local order={}
  for i,r in ipairs(rows) do order[i]=r end
  table.sort(order,function(a,b) if a.rest~=b.rest then return a.rest>b.rest end return a.i<b.i end)
  for i=1,count-given do order[i].n=order[i].n+1 end
  local list={}
  for _,r in ipairs(rows) do for _=1,r.n do list[#list+1]=r.unit end end
  return list
end

-- The role a nest's assault clutch would hatch now: the role of its heaviest spawn.
function brood.assault_role(nest)
  local list=local_nest(nest) and spawn_list(nest,1)
  return list and units.role(list[1])
end

-- The largest assault clutch the nest could start now. An assault always
-- leaves the next scout clutch its room (R85): one clutch slot, one scout
-- batch of the stock and, at the nursery, one scout batch of the nest's own
-- room. Assault units hold that room until they die, so the reserve holds
-- whatever the scout stock is now.
function brood.assault_room(nest,nursery)
  local s=storage.fed_brood or unborn
  if not local_nest(nest) or (s.assault_jobs or {})[nest.unit_number] then return 0 end
  local clutches,eggs,here=clutch_load(s,nest)
  local batch=nodes.scout.batch
  local slots,stock,own=8-clutches-1,96-s.stock_size-eggs-batch,16-here
  if nest==nursery then own=own-batch end
  if slots<1 then return 0 end
  return math.max(0,math.min(stock,own))
end

-- Eggs queued in the clutches of one assault.
function brood.assault_eggs(id)
  local s=storage.fed_brood
  local eggs=0
  for _,j in pairs(s and s.assault_jobs or {}) do if j.assault==id then eggs=eggs+j.remaining end end
  return eggs
end

-- Starts an assault clutch of up to count units at the nest, paid from the
-- main bank, no larger than can hatch by the given tick. Returns the clutch
-- size and its due tick.
function brood.start_assault(nest,count,tick,rules,id,nursery,by)
  local s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  local cooldown=nest.prototype.spawn_cooldown
  local evolution=nest.force.get_evolution_factor(nest.surface)
  -- At runtime spawn_cooldown.min is the cooldown at evolution 0 and .max at
  -- evolution 1 (2.0.77 and 2.1.25 read min=360, max=150 for biter spawners).
  local each=cooldown.min+(cooldown.max-cooldown.min)*evolution
  count=math.min(count,brood.assault_room(nest,nursery),math.floor((by-tick)/each))
  local list=count>0 and spawn_list(nest,count)
  if not list or not budget.spend_brood(storage.fed_director,count,tick,rules) then return 0 end
  local due=tick+math.ceil(count*each)
  s.spent=s.spent+count
  s.assault_jobs[nest.unit_number]={nest=nest,units=list,remaining=count,due=due,expires=due+1800,assault=id}
  return count,due,list
end

local function owns_paid_group(combat,group,unit_id)
  if not combat then return false end
  for _,op in pairs(combat.operations or {}) do
    if op.recruits and op.recruits[unit_id] then
      if op.group==group then return groups.owned(op) end
      local b=op.battle or {}
      if b.reserve and b.reserve.group==group then return groups.owned(b.reserve) end
      if b.rescue and b.rescue.group==group then return groups.owned(b.rescue) end
    end
  end
  local trip=combat.missions and combat.missions[group.unique_id]
  if not (trip and trip.group==group and trip.recruits and trip.recruits[unit_id] and groups.owned(trip)) then return false end
  if trip.large_lead then
    for _,member in ipairs(group.members) do if not trip.recruits[member.unit_number] then return false end end
  end
  return true
end

local function recall_paid(record)
  local unit=record.unit
  local ai=unit.commandable
  if not ai then return end
  local group=ai.parent_group
  if group then
    if not owns_paid_group(storage.fed_combat,group,unit.unit_number) then return end
    -- Joining then releasing a temporary group unlinks this one individual,
    -- without changing the movement or budget of its previous paid cohort.
    local returning=unit.surface.create_unit_group{position=unit.position,force=unit.force}
    if not returning then return end
    returning.add_member(unit)
    returning.destroy()
    if ai.parent_group then return end
  end
  if record.quarantined and ai.command and ai.command.distraction==defines.distraction.none then return end
  record.quarantined=true
  local home=record.home
  if home and home.valid and home.surface==unit.surface and
      (home.position.x-unit.position.x)^2+(home.position.y-unit.position.y)^2>64 then
    ai.set_command{type=defines.command.go_to_location,destination=home.position,radius=6,distraction=defines.distraction.none}
  else
    ai.set_command{type=defines.command.stop,distraction=defines.distraction.none,ticks_to_wait=2147480000}
  end
end

-- The stock and its per-nest count stop counting an animal.
local function forget(s,id,record)
  local n=record.origin
  local left=s.local_count[n]-1
  s.local_count[n]=left>0 and left or nil
  s.stock[id]=nil;s.stock_size=s.stock_size-1
end

-- A walking scout reaches home within 7 tiles of the home tile, or within 10
-- once its walk completed: a lone walker is its own group centre. A walk that
-- failed is given again on the command-retry limits. A scout that cannot get
-- home in time leaves the stock as a plain, harmless unit, so the minimum
-- stock hatches a replacement.
local function bring_home(s,tick)
  for id,record in pairs(s.stock) do
    local u,homing=record.unit,record.homing
    if homing and u.valid then
      local d=distance2(u.position,homing.tile)
      if d<=7^2 or (homing.walked and d<=10^2) then
        record.homing=nil
        units.wait_at_nest(u)
      elseif tick-homing.since>=homeward_ticks or (homing.failed_at and homing.reissues>=limits.reissues) then
        forget(s,id,record)
        u.commandable.set_command{type=defines.command.stop}
      elseif homing.failed_at and tick-homing.failed_at>=limits.spacing then
        homing.reissues=homing.reissues+1
        walk_home(u,homing)
      end
    end
  end
end

-- A stocked animal belongs to its home's base. When the home dies it moves
-- to the living member of that base nearest to it and, outside a party,
-- walks there; with no member left it leaves the stock as a plain unit once
-- it is in no party. A record from before 0.7.3 names no home.
local function rehome(s,id,record,tick)
  local combat=storage.fed_combat
  local u,home=record.unit,record.home
  if not home then return end
  if home.valid then
    local base=bases.of(combat,home)
    record.base=base and base.id or record.base
    return
  end
  local free=not u.commandable.parent_group
  local nest=bases.home(combat,bases.get(combat,record.base),u)
  if not nest then
    if free then forget(s,id,record) end
    return
  end
  local old,new=record.origin,nest.unit_number
  local left=s.local_count[old]-1
  s.local_count[old]=left>0 and left or nil
  s.local_count[new]=(s.local_count[new] or 0)+1
  record.origin,record.home=new,nest
  if free then brood.release(u,tick) end
end

local function prune(s,allowed,tick)
  for id,record in pairs(s.stock) do
    local u=record.unit
    local branch=u.valid and units.branch(u.name)
    if branch and u.force==game.forces.enemy and not allowed[branch] then
      -- Joining a fresh faction or reversing research can make a previously
      -- fair unit impossible to counter, even if it is already marching.
      if prototypes.entity[units.nodes["siege-ii"].name] then
        recall_paid(record)
      else
        u.destroy()
        s.retired=(s.retired or 0)+1
      end
    elseif u.valid and record.quarantined and u.force==game.forces.enemy and not u.commandable.parent_group then
      record.quarantined=nil
      units.wait_at_nest(u)
    end
    if not record.unit.valid then forget(s,id,record)
    elseif record.unit.force==game.forces.enemy then rehome(s,id,record,tick) end
  end
end

local function progress_project(s,tick,rules,allowed)
  local p=s.project
  if not p then return end
  local node=nodes[p.branch]
  local extra=not node or p.branch=="siege-ii"
  if not local_nest(p.nest) or not allowed[p.branch] or (node and units.is_siege(node.name) and not rules.siege_trial)
      or (extra and rules.difficulty~="hard" and rules.difficulty~="nightmare") then
    s.project=nil
  elseif tick>=p.due then
    if p.action=="research" then s.unlocked[p.branch]=true
    elseif extra and next(storage.fed_director.booked or {}) then return
    else
      if node then s.active=p.branch else s.maneuver=p.branch end
      s.switch_after=tick+1800
    end
    s.project=nil
  end
end

-- Hatchlings are placed in the nest's spawning area (R88), as the engine
-- places a spawner's own units: within its prototype's spawning radius of
-- the nest's edge (2.1.25 base spawners declare radius 2 and spacing 1 and
-- spawn about 4.7 tiles from their centre; 2.0.77 declares 10 and 3). Units
-- do not block each other's placement, so a clutch searched from one point
-- hatched on one tile, and units stacked exactly on one tile never move
-- (2.1 megabase: 12 of 19 and 14 of 41 assault units stood on one tile
-- through the whole muster, R82). Each hatchling therefore starts from its
-- own spot: rings one spacing apart from the area's rim inward, and on each
-- ring spots at least one spacing apart. Every spawner prototype declares
-- both values; a spacing below one tile is raised to one tile (R82), and a
-- radius below the spacing still holds one ring. An entity without them is
-- no spawner, and the engine never spawns units there either: nil.
local function spawning_area(nest)
  local proto=nest.prototype
  local radius,spacing=proto.spawning_radius,proto.spawning_spacing
  if not (radius and spacing) then return end
  spacing=math.max(1,spacing)
  radius=math.max(spacing,radius)
  local inner=proto.radius
  local rings,count={},0
  for k=0,math.ceil(radius/spacing-1e-9)-1 do
    local r=inner+radius-k*spacing
    -- Spots whose chord is the spacing; the rounding allowance keeps the
    -- six spots of a ring whose radius is the spacing itself.
    local slots=math.max(1,math.floor(math.pi/math.asin(math.min(1,spacing/(2*r)))+1e-9))
    rings[#rings+1]={r=r,slots=slots}
    count=count+slots
  end
  return {inner=inner,outer=inner+radius,radius=radius,spacing=spacing,rings=rings,count=count}
end

-- The n-th spot of the area, cycling through all of them.
local function spot(p,area,n)
  n=n%area.count
  for k,ring in ipairs(area.rings) do
    if n<ring.slots then
      -- Each ring is turned by a further share of a spot, so the rings'
      -- first spots do not line up on one ray.
      local angle=2*math.pi*(n+(k-1)/#area.rings)/ring.slots
      return {x=p.x+ring.r*math.cos(angle),y=p.y+ring.r*math.sin(angle)}
    end
    n=n-ring.slots
  end
end

-- A found position counts when it lies within the area and dry ground joins
-- it to the nest's edge, checked tile by tile along the straight line: a
-- unit found across water (on a lake island, say) could never walk home.
-- The engine keeps positions on a 1/256-tile grid, so a spot on the rim may
-- come back up to 1/128 tile farther out.
local function joined(surface,c,area,pos)
  local dx,dy=pos.x-c.x,pos.y-c.y
  local d=math.sqrt(dx*dx+dy*dy)
  if d>area.outer+1/128 then return false end
  for step=area.inner,d,1 do
    if surface.get_tile(math.floor(c.x+dx*step/d),math.floor(c.y+dy*step/d)).collides_with('water_tile') then return false end
  end
  return not surface.get_tile(math.floor(pos.x),math.floor(pos.y)).collides_with('water_tile')
end

-- Each hatchling takes the next spot whose search finds joined ground; the
-- spot count runs on across hatchlings, clutches and nests, so the
-- hatchlings of one clutch start from distinct spots. One counter serves
-- every nest, so a later clutch can come round to a spot an earlier
-- hatchling still stands on, and units do not block the search. A hatchery
-- with no such spot in a whole cycle is blocked, and a blocked hatchery
-- keeps its clutch until the clutch expires.
local function hatch_position(s,surface,name,nest,area)
  for _=1,area.count do
    local pos=surface.find_non_colliding_position(name,spot(nest.position,area,s.spots),area.radius,area.spacing)
    s.spots=s.spots+1
    if pos and joined(surface,nest.position,area,pos) then return pos end
  end
end

-- An assault clutch names its units (the nest's own spawn); other clutches
-- hatch their branch's unit.
local function hatch(s,jobs,id,tick,rules,allowed)
  local j=jobs[id]
  local node=nodes[j.branch]
  if not local_nest(j.nest) or tick>j.expires or (node and (not allowed[j.branch] or (units.is_siege(node.name) and not rules.siege_trial)
      or (j.branch=="siege-ii" and rules.difficulty~="hard" and rules.difficulty~="nightmare"))) then
    s.failed=s.failed+j.remaining;jobs[id]=nil;return
  end
  if tick<j.due then return end
  local surface=j.nest.surface
  local area=spawning_area(j.nest)
  if not area then return end
  for _=1,j.remaining do
    local name=j.units and j.units[j.remaining] or node.name
    local pos=hatch_position(s,surface,name,j.nest,area)
    if not pos then break end
    -- Other mods hear of hatched units as of any script-built entity; the
    -- Director's own registration handler ignores units.
    local u=surface.create_entity{name=name,position=pos,force=j.nest.force,raise_built=true}
    if not u or not u.valid then break end
    local base=bases.of(storage.fed_combat,j.nest)
    s.stock[u.unit_number]={unit=u,origin=id,home=j.nest,base=base and base.id}
    units.wait_at_nest(u)
    s.stock_size=s.stock_size+1;s.local_count[id]=(s.local_count[id] or 0)+1
    s.born=s.born+1;j.remaining=j.remaining-1
    if j.funnel then funnel.count(j.funnel,1,"scout") end
  end
  if j.remaining==0 then jobs[id]=nil end
end

-- Nest order also determines placement when two hatcheries share open ground.
local function hatch_all(s,jobs,tick,rules,allowed)
  local ids={}
  for id in pairs(jobs) do ids[#ids+1]=id end
  table.sort(ids)
  for _,id in ipairs(ids) do hatch(s,jobs,id,tick,rules,allowed) end
end

local function cancel(s,jobs)
  for _,job in pairs(jobs) do s.failed=s.failed+job.remaining end
end

function brood.suspend()
  local s=storage.fed_brood
  if not s then return end
  cancel(s,s.jobs);cancel(s,s.scout_jobs);cancel(s,s.assault_jobs or {})
  s.jobs,s.scout_jobs,s.assault_jobs,s.project={},{},{},nil
end

-- Scouts hatch at the given nursery whether or not past experience is used.
-- Combat brood learns from experience and stops without it.
function brood.update(tick,rules,nursery)
  local s=storage.fed_brood
  local allowed
  if s and (s.active or s.maneuver or s.project or next(s.stock) or next(s.jobs) or next(s.scout_jobs)
      or next(s.assault_jobs or {})) then
    allowed=tech.allowed(game.forces.enemy,true)
    prune(s,allowed,tick)
    bring_home(s,tick)
    if s.active and not allowed[s.active] then s.active=nil end
    if s.maneuver and not allowed[s.maneuver] then s.maneuver=nil end
  end
  if not rules or not rules.model_missions then
    brood.suspend()
    if s then s.research_tick=tick end
    return
  end
  s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  -- Saves from before R88 count hatch spots on from their births.
  s.spots=s.spots or s.born
  hatch_all(s,s.scout_jobs,tick,rules,allowed)
  hatch_all(s,s.assault_jobs,tick,rules,allowed)
  brood.ensure_scouts(tick,rules,nursery)
  if not rules.experience or not trials.learning() then
    cancel(s,s.jobs)
    s.jobs,s.project,s.research_tick={},nil,tick
    return
  end
  local periods=math.floor((tick-s.research_tick)/900)
  if periods>0 then
    s.research=math.min(24,s.research+periods)
    s.research_tick=s.research_tick+periods*900
  end
  progress_project(s,tick,rules,allowed)
  hatch_all(s,s.jobs,tick,rules,allowed)
end

function brood.status(sector,front,tick,compact)
  local e={}
  if not compact then e=sector and trials.evidence(sector,front,tick) or trials.summary(tick) end
  local s=storage.fed_brood or {}
  local queued=0
  for _,jobs in ipairs{s.jobs or {},s.scout_jobs or {},s.assault_jobs or {}} do
    for _,j in pairs(jobs) do queued=queued+j.remaining end
  end
  local unlocked={}
  for _,branch in ipairs{"runner","armored","siege","siege-ii","stagger","breach-reserve"} do
    if s.unlocked and s.unlocked[branch] then unlocked[#unlocked+1]=branch end
  end
  return {research=s.research or 0,active=s.active or "none",maneuver=s.maneuver or "none",unlocked=unlocked,queued=queued,
    born=s.born or 0,stock=s.stock_size or 0,spent=s.spent or 0,research_spent=s.research_spent or 0,
    failed=s.failed or 0,retired=s.retired or 0,comparisons=e.comparisons,ranged=e.ranged,samples=e.samples,fronts=e.fronts,
    preferred_ranged=e.preferred_ranged,melee_wins=e.melee_wins,ranged_wins=e.ranged_wins,balanced_wins=e.balanced_wins,
    latest_comparison=e.latest_comparison,warning=s.warning,project=s.project and (s.project.action.."-"..s.project.branch),
    due=s.project and s.project.due}
end

return brood
