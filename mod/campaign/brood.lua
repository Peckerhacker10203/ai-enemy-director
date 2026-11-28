-- Research is global to the swarm. Which branch is useful is determined by
-- comparable operations at the specific observed front. Only eggs change.
local trials=require("campaign.brood_trials")
local budget=require("campaign.wave_budget")
local units=require("campaign.brood_units")
local tech=require("campaign.brood_technology")
local tactics=require("campaign.brood_manoeuvres")
local families=require("compat.enemy_families")
local groups=require("field.recruitment")
local nodes=units.nodes
local brood={record=trials.record,roster=trials.roster,role=units.role,is_siege=units.is_siege,siege_limit=units.siege_limit,
  birth_cost=units.birth_cost,origin=units.origin}
function brood.mix(sector,front,tick,target) return trials.evidence(sector,front,tick,target).ranged end

local function state(tick)
  local s=storage.fed_brood
  if not s then
    s={research=4,research_tick=tick,unlocked={},jobs={},stock={},stock_size=0,local_count={},born=0,
      spent=0,research_spent=0,failed=0}
    storage.fed_brood=s
  end
  return s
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

local function stock_room(s,nest,node)
  local jobs,eggs=0,0
  for _,j in pairs(s.jobs) do jobs=jobs+1;eggs=eggs+j.remaining end
  return not s.jobs[nest.unit_number] and jobs<8 and s.stock_size+eggs+node.batch<=96
    and (s.local_count[nest.unit_number] or 0)+node.batch<=16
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
        if stock_room(s,nest,node) and storage.fed_director.credits>=node.price*node.batch then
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

local function prune(s,allowed)
  for id,record in pairs(s.stock) do
    local u=record.unit
    if u.valid and u.force==game.forces.enemy and not allowed[units.branch(u.name)] then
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
    if not record.unit.valid then
      local n=record.origin
      local left=s.local_count[n]-1
      s.local_count[n]=left>0 and left or nil
      s.stock[id]=nil;s.stock_size=s.stock_size-1
    end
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

local function hatch(s,j,id,tick,rules,allowed)
  if not local_nest(j.nest) or tick>j.expires or not allowed[j.branch] or (units.is_siege(nodes[j.branch].name) and not rules.siege_trial)
      or (j.branch=="siege-ii" and rules.difficulty~="hard" and rules.difficulty~="nightmare") then
    s.failed=s.failed+j.remaining;s.jobs[id]=nil;return
  end
  if tick<j.due then return end
  local surface,node=j.nest.surface,nodes[j.branch]
  for _=1,j.remaining do
    local pos=surface.find_non_colliding_position(node.name,j.nest.position,12,1)
    if not pos then break end
    local u=surface.create_entity{name=node.name,position=pos,force=j.nest.force}
    if not u or not u.valid then break end
    s.stock[u.unit_number]={unit=u,origin=id,home=j.nest}
    units.wait_at_nest(u)
    s.stock_size=s.stock_size+1;s.local_count[id]=(s.local_count[id] or 0)+1
    s.born=s.born+1;j.remaining=j.remaining-1
  end
  if j.remaining==0 then s.jobs[id]=nil end
end

function brood.suspend()
  local s=storage.fed_brood
  if not s then return end
  for _,job in pairs(s.jobs) do s.failed=s.failed+job.remaining end
  s.jobs={};s.project=nil
end

function brood.update(tick,rules)
  local s=storage.fed_brood
  local allowed
  if s and (s.active or s.maneuver or s.project or next(s.stock) or next(s.jobs)) then
    allowed=tech.allowed(game.forces.enemy,true)
    prune(s,allowed)
    if s.active and not allowed[s.active] then s.active=nil end
    if s.maneuver and not allowed[s.maneuver] then s.maneuver=nil end
  end
  if not rules or not rules.experience or not rules.model_missions or not trials.learning() then
    brood.suspend()
    if storage.fed_brood then storage.fed_brood.research_tick=tick end
    return
  end
  s=state(tick)
  local periods=math.floor((tick-s.research_tick)/900)
  if periods>0 then
    s.research=math.min(24,s.research+periods)
    s.research_tick=s.research_tick+periods*900
  end
  progress_project(s,tick,rules,allowed)
  -- Nest order also determines placement when two hatcheries share open ground.
  local ids={}
  for id in pairs(s.jobs) do ids[#ids+1]=id end
  table.sort(ids)
  for _,id in ipairs(ids) do hatch(s,s.jobs[id],id,tick,rules,allowed) end
end

function brood.status(sector,front,tick,compact)
  local e={}
  if not compact then e=sector and trials.evidence(sector,front,tick) or trials.summary(tick) end
  local s=storage.fed_brood or {}
  local queued=0
  for _,j in pairs(s.jobs or {}) do queued=queued+j.remaining end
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
