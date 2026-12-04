-- Role units need no research: evolution and fairness alone field them.
local trials=require("campaign.brood_trials")
local budget=require("campaign.wave_budget")
local units=require("campaign.brood_units")
local tech=require("campaign.brood_technology")
local families=require("compat.enemy_families")
local funnel=require("field.funnel")
local arrival=require("field.arrival")
local limits=require("field.command_limits")
local bases=require("field.bases")
local ordered=require("field.ordered")
local recruitment=require("field.recruitment")
local brood={role=units.role,is_siege=units.is_siege,siege_limit=units.siege_limit,origin=units.origin}

-- Whether the fairness rule (tech.allowed to hatch, tech.kept to stay) fields
-- a role branch now. The check runs at most once per caller, and only when a
-- role unit or a clutch of role units asks.
local function fairness(rule,enemy,refresh)
  local fielded
  return function(key)
    fielded=fielded or rule(enemy,refresh)
    return fielded[key]==true
  end
end

local function state(tick)
  local s=storage.fed_brood
  if not s then
    s={scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={},born=0,spots={},
      spent=0,failed=0,lost=0}
    storage.fed_brood=s
  end
  return s
end

-- The hatch-spot cursors, by nest unit number. A 0.20 brood counted spots in
-- one number for every nest, and an older save has none: a nest starts its
-- own cursor at its area's first spot. A nest that stands no more takes its
-- cursor with it, so the store holds the living nests' cursors only.
local function tidy_cursors(s)
  if type(s.spots)~="table" then s.spots={} end
  for id,cursor in pairs(s.spots) do
    if not cursor.nest.valid then s.spots[id]=nil end
  end
end

-- Saves from before the scout stock start without scout clutches, saves
-- from before assaults without assault clutches. A 0.20 brood drops its
-- research, its unlocked and active branches, its manoeuvre, its project, its
-- queued branch clutches and its siege warning; nothing is refunded. A unit the
-- 0.20 siege-ii recall held back waits at its nest again. A 0.20 assault
-- clutch paid one main-bank credit per egg, and its eggs keep that price.
function brood.migrate()
  local s=storage.fed_brood
  if not s then return end
  s.scout_jobs,s.assault_jobs,s.lost=s.scout_jobs or {},s.assault_jobs or {},s.lost or 0
  tidy_cursors(s)
  for _,job in pairs(s.assault_jobs) do
    if not job.prices then
      job.prices={}
      for i=1,job.remaining do job.prices[i]=1 end
    end
  end
  for _,job in pairs(s.jobs or {}) do s.failed=s.failed+job.remaining end
  s.jobs,s.active,s.warning=nil,nil,nil
  s.research,s.research_tick,s.research_spent,s.unlocked=nil,nil,nil,nil
  s.maneuver,s.project,s.switch_after=nil,nil,nil
  for _,record in pairs(s.stock) do
    local u=record.unit
    if record.quarantined then
      record.quarantined=nil
      if u.valid and not u.commandable.parent_group then units.wait_at_nest(u) end
    end
  end
end

local function local_nest(n)
  return n and n.valid and n.active and n.unit_number and n.surface and n.surface.name=="nauvis"
    and not n.surface.peaceful_mode and not n.surface.no_enemies_mode and game and game.forces
    and n.force and n.force==game.forces.enemy and n.force.get_evolution_factor
    and families.is_nest(n.name)
end

-- Scout and assault clutches share the stock limits: eight clutches, 96
-- animals with their eggs and 16 per nest.
local most_clutches,most_stock,most_here=8,96,16

-- The clutches and eggs of all nests, and the animals and eggs of this one.
local function clutch_load(s,nest)
  local clutches,eggs,here=0,0,s.local_count[nest.unit_number] or 0
  for _,list in ipairs{s.scout_jobs,s.assault_jobs} do
    for id,j in pairs(list) do
      clutches=clutches+1;eggs=eggs+j.remaining
      if id==nest.unit_number then here=here+j.remaining end
    end
  end
  return clutches,eggs,here
end

-- A nest holds one clutch of each kind. The room is the size of the largest clutch the
-- nest could start.
local function clutch_room(s,jobs,nest)
  local clutches,eggs,here=clutch_load(s,nest)
  if jobs[nest.unit_number] or clutches>=most_clutches then return 0 end
  return math.max(0,math.min(most_stock-s.stock_size-eggs,most_here-here))
end

-- A scout clutch: two scouts at one recon credit each, hatching after 10 s.
local scout_batch,scout_price,scout_delay=2,1,600

-- The scout breeding option of the planner's menu.
local SCOUT_LABEL="Breed 2 scouts for 2 recon credits in 10 s"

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
  return rules.model_missions and local_nest(nest) and clutch_room(s,s.scout_jobs,nest)>=scout_batch
end

local function scout_room(s,nest,rules)
  return scout_place(s,nest,rules) and storage.fed_director.recon_credits>=scout_batch*scout_price
end

-- The scouts' tier is chosen when they hatch.
local function start_scouts(s,nest,tick,rules,funnel_key)
  if not budget.spend_recon(storage.fed_director,scout_batch*scout_price,tick,rules) then return false end
  s.scout_jobs[nest.unit_number]={nest=nest,branch="scout",remaining=scout_batch,due=tick+scout_delay,
    expires=tick+scout_delay+1800,funnel=funnel_key}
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
    -- It may have been on its way to a nest that fell (rehome).
    if record then record.homing=nil end
    units.wait_at_nest(u)
    return
  end
  record.homing={tile=arrival.home_point(home,u),since=tick,reissues=0}
  walk_home(u,record.homing)
end

-- The base a stocked animal belongs to: its home's, also once the home is gone.
local function base_of(record)
  local combat,home=storage.fed_combat,record.home
  if home.valid then return bases.of(combat,home) end
  return bases.get(combat,record.base)
end

-- A stocked fighter waits at its nest for a wave of its base. A hatchling is
-- part of its base's clutch (record.clutch) until the clutch goes, whatever
-- becomes of its nest (rehome). An inherited fighter (record.inherited) belongs
-- to no clutch and goes with any: one that the clutch left behind, and every one
-- whose group ended (rejoin): a wave, a trip, a defense or a colony party.
-- The fighters of a save from before the wave Director are the first clutch of
-- their base, as are its queued assault eggs. One left in the field walks home.
-- A fighter in a group or pledged to a trip stays with it, and a record from
-- before 0.7.3 names no home. Returns the ids of the bases with a living nest
-- that have such fighters or eggs, in order.
function brood.inherit(tick)
  local s=storage.fed_brood
  local found={}
  if not s then return found end
  for _,id in ipairs(ordered.keys(s.stock)) do
    local record=s.stock[id]
    local u=record.unit
    if record.home and u.valid and u.force==game.forces.enemy and not units.is_scout(u.name)
        and not u.commandable.parent_group and not recruitment.pledged(id) then
      record.clutch=true
      brood.release(u,tick)
      local base=base_of(record)
      if bases.home(storage.fed_combat,base,u) then found[base.id]=true end
    end
  end
  for _,job in pairs(s.assault_jobs) do
    local base=bases.of(storage.fed_combat,job.nest)
    if base then found[base.id]=true end
  end
  return ordered.keys(found)
end

-- The base's fighters that wait for a wave, by unit number: the inherited ones,
-- and with clutch the hatchlings of its clutch.
local function waiting(base_id,clutch)
  local stock=storage.fed_brood and storage.fed_brood.stock or {}
  local list={}
  for _,id in ipairs(ordered.keys(stock)) do
    local record=stock[id]
    if (record.inherited or (clutch and record.clutch)) and record.unit.valid and record.unit.force==game.forces.enemy then
      local base=base_of(record)
      if base and base.id==base_id then list[#list+1]=record end
    end
  end
  return list
end

-- The number of living hatchlings of the base's clutch, and whether one of them
-- walks to its nest, or lost its nest and has not been sent to another yet. One of
-- a tier that is not fielded now cannot go (brood.free) and does not count.
function brood.clutch(base_id)
  local living,away=0,false
  local fair=fairness(tech.allowed,game.forces.enemy)
  for _,record in ipairs(waiting(base_id,true)) do
    local branch=units.branch(record.unit.name)
    if record.clutch and (not branch or fair(branch)) then
      living=living+1
      away=away or record.homing~=nil or not record.home.valid
    end
  end
  return living,away
end

-- The base's inherited fighters, and with clutch those of its clutch, that are
-- free at their nests, and the records of the others.
function brood.free(base_id,clutch)
  local list,rest={},{}
  local allowed
  for _,record in ipairs(waiting(base_id,clutch)) do
    if not allowed and units.branch(record.unit.name) then allowed=tech.allowed(game.forces.enemy) end
    if not record.homing and record.home.valid and recruitment.eligible(record.unit,record.home,nil,allowed) then
      list[#list+1]=record.unit
    else rest[#rest+1]=record end
  end
  return list,rest
end

-- The fighters that are free at the base's nests are its clutch.
function brood.enlist(base_id)
  for _,unit in ipairs((brood.free(base_id,true))) do
    local record=storage.fed_brood.stock[unit.unit_number]
    record.clutch,record.inherited=true,nil
  end
end

-- Hands a wave the free ones. With any of them the clutch has gone: what it
-- leaves behind (in a fight, with a party, or of a tier that is not fielded now)
-- goes with a later clutch or wave.
function brood.take(base_id,clutch)
  local list,rest=brood.free(base_id,clutch)
  if #list==0 then return list end
  local stock=storage.fed_brood.stock
  for _,unit in ipairs(list) do stock[unit.unit_number].inherited,stock[unit.unit_number].clutch=nil,nil end
  for _,record in ipairs(rest) do record.inherited,record.clutch=true,nil end
  return list
end

-- A clutch that comes back waits at its nests again.
function brood.wait(list,tick)
  for _,unit in ipairs(list) do
    local record=storage.fed_brood.stock[unit.unit_number]
    if record then
      record.clutch=true
      brood.release(unit,tick)
    end
  end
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
local unborn={scout_jobs={},assault_jobs={},stock={},stock_size=0,local_count={}}

function brood.scout_option(nest,tick,rules)
  local s=storage.fed_brood or unborn
  if scout_room(s,nest,rules) and scout_stock(s)<scout_ceiling then
    return {id="incubate-scout",label=SCOUT_LABEL}
  end
end

-- Recon credits that only a scout clutch may spend: its price until one
-- clutch's worth of scouts, at most the minimum, is stocked or queued, while a
-- clutch could start at the nursery, so reconnaissance cannot starve the first
-- clutch. Topping the stock up to the minimum then competes with
-- reconnaissance. Where no clutch can start, such as on a peaceful map,
-- nothing is held back.
function brood.scout_reserve(rules,nursery)
  local s=storage.fed_brood or unborn
  return scout_stock(s)<math.min(rules.scout_minimum,scout_batch) and scout_place(s,nursery,rules)
    and scout_batch*scout_price or 0
end

function brood.choose_scouts(nest,tick,rules)
  return brood.scout_option(nest,tick,rules)~=nil and start_scouts(state(tick),nest,tick,rules,"scouts_hatched_model")
end

-- Assault clutches (R77) hatch a mix of units split by weight (largest
-- remainder, ties in mix order). By default the mix is what the nest itself
-- spawns at the current evolution, as a vanilla spawner does: each of its
-- result units is weighted by its spawn points, linearly between points and
-- held at the end values, so assault strength grows with evolution from
-- small to behemoth units. Only units with a known role (melee, ranged or
-- recon) are hatched, and a role unit only while the fairness rule fields
-- its role-tier. A Director composition gives its own
-- mix (composition.clutch). A unit costs its fed-roles price in main-bank
-- credits and takes the nest's spawn cooldown at the current evolution
-- (spawn_cooldown.min at 0, .max at 1).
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

-- Whether an assault clutch of the nest may hatch the unit.
local function hatchable(nest)
  local fair=fairness(tech.allowed,nest.force)
  return function(name)
    local branch=units.branch(name)
    if branch then return fair(branch) end
    return units.role(name)~=nil
  end
end

-- The nest's own spawn now: {{unit, w}} in result-unit order.
local function spawn_mix(nest)
  local evolution=nest.force.get_evolution_factor(nest.surface)
  local fielded=hatchable(nest)
  local mix={}
  for _,d in ipairs(nest.prototype.result_units or {}) do
    local w=fielded(d.unit) and spawn_weight(d.spawn_points,evolution) or 0
    if w>0 then mix[#mix+1]={unit=d.unit,w=w} end
  end
  return mix
end

-- The units an assault of the nest marches with besides its free units:
-- what the nest can hatch now at the current evolution, and what the
-- assault's clutches will hatch.
function brood.assault_spawn(nest,id)
  local names={}
  for _,row in ipairs(spawn_mix(nest)) do names[#names+1]=row.unit end
  -- Only the slowest of them counts, so the walk order decides nothing.
  local s=storage.fed_brood
  for _,j in pairs(s and s.assault_jobs or {}) do
    if j.assault==id then for _,name in ipairs(j.units) do names[#names+1]=name end end
  end
  return names
end

-- count units of the mix, split by weight: largest remainder, ties in mix
-- order. The remainders are kept as multiples of the total weight, so whole
-- weights (a composition's shares in percent) split exactly. Nil for an
-- empty mix.
local function split(mix,count)
  local total=0
  for _,r in ipairs(mix) do total=total+r.w end
  if total==0 then return end
  local rows,given={},0
  for i,r in ipairs(mix) do
    local n=math.floor(count*r.w/total)
    rows[i]={unit=r.unit,n=n,rest=count*r.w-n*total,i=i}
    given=given+n
  end
  local order={}
  for i,r in ipairs(rows) do order[i]=r end
  table.sort(order,function(a,b) if a.rest~=b.rest then return a.rest>b.rest end return a.i<b.i end)
  for i=1,count-given do order[i].n=order[i].n+1 end
  local list={}
  for _,r in ipairs(rows) do for _=1,r.n do list[#list+1]=r.unit end end
  return list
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
  local slots,stock,own=most_clutches-clutches-1,most_stock-s.stock_size-eggs-scout_batch,most_here-here
  if nest==nursery then own=own-scout_batch end
  if slots<1 then return 0 end
  return math.max(0,math.min(stock,own))
end

-- The ticks the nest takes for an egg of an assault clutch. At runtime
-- spawn_cooldown.min is the cooldown at evolution 0 and .max at evolution 1
-- (2.0.77 and 2.1.25 read min=360, max=150 for biter spawners).
local function hatch_ticks(nest)
  local cooldown=nest.prototype.spawn_cooldown
  return cooldown.min+(cooldown.max-cooldown.min)*nest.force.get_evolution_factor(nest.surface)
end

-- The room of a base's nests for one purchase that hatches within the ticks: the
-- largest assault clutch each of them could start now, in the given order, and the
-- most places all of them can have while no fighter of the base is out. Scouts, and
-- fighters of a tier that is not fielded now, keep their places, and so do, of the
-- map's limit, the fighters of other bases that are in no group.
function brood.places(nests,nursery,ticks)
  local s=storage.fed_brood or unborn
  local fair=fairness(tech.allowed,game.forces.enemy)
  local own,kept,left={},{},most_stock-scout_batch
  for _,n in ipairs(nests) do own[n.unit_number],kept[n.unit_number]=true,0 end
  for _,record in pairs(s.stock) do
    local u,origin=record.unit,record.origin
    local branch=u.valid and units.branch(u.name)
    local stays=u.valid and (units.is_scout(u.name) or (branch and not fair(branch)))
    if stays and own[origin] then kept[origin]=kept[origin]+1 end
    if stays or (u.valid and not own[origin] and not u.commandable.parent_group) then left=left-1 end
  end
  local slots,stock=most_clutches-1,most_stock-scout_batch-s.stock_size
  for id,j in pairs(s.scout_jobs) do
    if own[id] then kept[id]=kept[id]+j.remaining end
    slots,stock,left=slots-1,stock-j.remaining,left-j.remaining
  end
  for id,j in pairs(s.assault_jobs or {}) do
    slots,stock=slots-1,stock-j.remaining
    if not own[id] then left=left-j.remaining end
  end
  local room,most={},0
  for i,n in ipairs(nests) do
    local hatching=math.floor(ticks/hatch_ticks(n))
    local now=slots>0 and math.max(0,math.min(brood.assault_room(n,nursery),hatching,stock)) or 0
    if now>0 then slots,stock=slots-1,stock-now end
    room[i]=now
    if i<most_clutches then
      local here=most_here-kept[n.unit_number]-(n==nursery and scout_batch or 0)
      most=most+math.max(0,math.min(here,hatching))
    end
  end
  return room,math.min(most,math.max(0,left))
end

-- Eggs queued in the clutches of one assault.
function brood.assault_eggs(id)
  local s=storage.fed_brood
  local eggs=0
  for _,j in pairs(s and s.assault_jobs or {}) do if j.assault==id then eggs=eggs+j.remaining end end
  return eggs
end

-- Starts an assault clutch at the nest: up to count units of the mix (the
-- nest's own spawn when none is given), no more than the brood room holds
-- and can hatch by the given tick, and the most of them the main bank pays
-- at their fed-roles prices. The bank pays at once; each egg keeps its price.
-- Returns the clutch size, its due tick and its units.
function brood.start_assault(nest,count,tick,rules,id,nursery,by,mix)
  local s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  local director=storage.fed_director
  local each=hatch_ticks(nest)
  count=math.min(count,brood.assault_room(nest,nursery),math.floor((by-tick)/each))
  if count<1 or not director then return 0 end
  mix=mix or spawn_mix(nest)
  for n=count,1,-1 do
    local list=split(mix,n)
    if not list then return 0 end
    local prices,cost={},0
    for i,name in ipairs(list) do
      prices[i]=units.price(name)
      cost=cost+prices[i]
    end
    if budget.spend_brood(director,cost,tick,rules) then
      local due=tick+math.ceil(n*each)
      s.spent=s.spent+cost
      s.assault_jobs[nest.unit_number]={nest=nest,units=list,prices=prices,remaining=n,due=due,expires=due+1800,assault=id}
      return n,due,list
    end
  end
  return 0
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
  for _,id in ipairs(ordered.keys(s.stock)) do
    local record=s.stock[id]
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

-- A stocked fighter whose group ended stands or wanders where it was left, and
-- nothing takes it there: it goes home, inherited unless its clutch still waits.
-- One in a fight goes once the fight is over.
local function rejoin(id,record,tick)
  local u,home=record.unit,record.home
  local ai=u.commandable
  if units.is_scout(u.name) or record.homing or not (home and home.valid) or ai.parent_group or ai.distraction_command
      or units.standby(u,ai.command) or recruitment.pledged(id) then return end
  record.inherited=not record.clutch or nil
  brood.release(u,tick)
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

local function prune(s,kept,tick)
  for _,id in ipairs(ordered.keys(s.stock)) do
    local record=s.stock[id]
    local u=record.unit
    local branch=u.valid and units.branch(u.name)
    if branch and u.force==game.forces.enemy and not kept(branch) then
      -- Joining a fresh faction, reversing research or lowering the
      -- difficulty can make a fielded unit unfair, even while it marches.
      u.destroy()
      s.retired=(s.retired or 0)+1
    end
    if not record.unit.valid then forget(s,id,record)
    elseif record.unit.force==game.forces.enemy then
      rehome(s,id,record,tick)
      rejoin(id,record,tick)
    end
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

-- Each hatchling takes the next spot whose search finds joined ground. A nest
-- keeps one cursor, shared by every clutch it hatches, scouts and role units
-- alike, so the hatchlings of one nest start from distinct spots. The cursor
-- runs through the area's spots in turn, so a spot comes round again only
-- after a full cycle, and by then an earlier hatchling may still stand on it,
-- as units do not block the search. A hatchery with no such spot in a whole
-- cycle is blocked, and a blocked hatchery keeps its clutch until the clutch
-- expires.
local function hatch_position(s,surface,name,nest,area)
  local cursor=s.spots[nest.unit_number]
  if not cursor then
    cursor={nest=nest,at=0}
    s.spots[nest.unit_number]=cursor
  end
  for _=1,area.count do
    local pos=surface.find_non_colliding_position(name,spot(nest.position,area,cursor.at),area.radius,area.spacing)
    cursor.at=(cursor.at+1)%area.count
    if pos and joined(surface,nest.position,area,pos) then return pos end
  end
end

-- The clutch's queued eggs fail: an assault clutch's main-bank credits for
-- them are lost, as nothing is refunded.
local function fail(s,j)
  s.failed=s.failed+j.remaining
  for i=1,j.prices and j.remaining or 0 do s.lost=s.lost+j.prices[i] end
end

-- An assault clutch names its units and their prices; an egg whose role-tier
-- the fairness rule no longer fields fails. A scout clutch hatches the scout
-- of the current evolution.
local function hatch(s,jobs,id,tick,rules,fair)
  local j=jobs[id]
  if not local_nest(j.nest) or tick>j.expires then
    fail(s,j);jobs[id]=nil;return
  end
  if tick<j.due then return end
  local surface=j.nest.surface
  local area=spawning_area(j.nest)
  if not area then return end
  if j.units then
    local kept,prices={},{}
    for i=1,j.remaining do
      local branch=units.branch(j.units[i])
      if branch and not fair(branch) then
        s.failed,s.lost=s.failed+1,s.lost+j.prices[i]
      else
        kept[#kept+1],prices[#prices+1]=j.units[i],j.prices[i]
      end
    end
    j.units,j.prices,j.remaining=kept,prices,#kept
  end
  local scout=not j.units and units.scout_name(j.nest.force.get_evolution_factor(surface),rules.difficulty=="nightmare")
  for _=1,j.remaining do
    local name=scout or j.units[j.remaining]
    local pos=hatch_position(s,surface,name,j.nest,area)
    if not pos then break end
    -- Other mods hear of hatched units as of any script-built entity; the
    -- Director's own registration handler ignores units.
    local u=surface.create_entity{name=name,position=pos,force=j.nest.force,raise_built=true}
    if not u or not u.valid then break end
    local base=bases.of(storage.fed_combat,j.nest)
    s.stock[u.unit_number]={unit=u,origin=id,home=j.nest,base=base and base.id,clutch=j.assault~=nil or nil}
    units.wait_at_nest(u)
    s.stock_size=s.stock_size+1;s.local_count[id]=(s.local_count[id] or 0)+1
    s.born=s.born+1;j.remaining=j.remaining-1
    if j.funnel then funnel.count(j.funnel,1,"scout") end
  end
  if j.remaining==0 then jobs[id]=nil end
end

-- Nest order also determines placement when two hatcheries share open ground.
local function hatch_all(s,jobs,tick,rules,fair)
  local ids={}
  for id in pairs(jobs) do ids[#ids+1]=id end
  table.sort(ids)
  for _,id in ipairs(ids) do hatch(s,jobs,id,tick,rules,fair) end
end

local function cancel(s,jobs)
  for _,job in pairs(jobs) do fail(s,job) end
end

function brood.suspend()
  local s=storage.fed_brood
  if not s then return end
  cancel(s,s.scout_jobs);cancel(s,s.assault_jobs or {})
  s.scout_jobs,s.assault_jobs={},{}
end

-- Scouts hatch at the given nursery whether or not past experience is used.
function brood.update(tick,rules,nursery)
  local s=storage.fed_brood
  local fair=fairness(tech.allowed,game.forces.enemy,true)
  if s and (next(s.stock) or next(s.scout_jobs) or next(s.assault_jobs or {})) then
    prune(s,fairness(tech.kept,game.forces.enemy,true),tick)
    bring_home(s,tick)
  end
  if not rules or not rules.model_missions then
    brood.suspend()
    return
  end
  s=state(tick)
  s.assault_jobs=s.assault_jobs or {}
  tidy_cursors(s)
  hatch_all(s,s.scout_jobs,tick,rules,fair)
  hatch_all(s,s.assault_jobs,tick,rules,fair)
  brood.ensure_scouts(tick,rules,nursery)
end

-- The brood's state and the composition trials: of one base's target sector
-- when a base is given, else of every front; none when compact.
function brood.status(base,sector,tick,compact)
  local e={}
  if not compact then e=base and trials.evidence(base,sector,tick) or trials.summary(tick) end
  local s=storage.fed_brood or {}
  local queued=0
  for _,jobs in ipairs{s.scout_jobs or {},s.assault_jobs or {}} do
    for _,j in pairs(jobs) do queued=queued+j.remaining end
  end
  return {queued=queued,
    -- scout_stock reads the stock and jobs a brood not yet born lacks (unborn).
    scouts=scout_stock(storage.fed_brood or unborn),
    born=s.born or 0,stock=s.stock_size or 0,spent=s.spent or 0,
    failed=s.failed or 0,lost=s.lost or 0,retired=s.retired or 0,samples=e.samples,fronts=e.fronts,successes=e.successes,
    failures=e.failures}
end

return brood
