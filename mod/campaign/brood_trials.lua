-- A front retains only recent, witnessed trials. Changed approaches, targets
-- or cost/strength bands must earn their own evidence before a paid upgrade.
local trials={}
local MAX_FRONTS,MAX_REPORTS,LIFETIME=64,16,36000

function trials.learning()
  local setting=settings and settings.global and settings.global["fed-experience"]
  return not setting or setting.value==true
end

local function key(sector,front)
  if type(sector)=="string" and #sector>0 and #sector<=80 and
      type(front)=="string" and #front>0 and #front<=512 then return sector.."\n"..front end
end

local function integer(n)
  return type(n)=="number" and n>=0 and n<math.huge and n%1==0
end

local function finite(n)
  return type(n)=="number" and n>=0 and n<math.huge
end

local effect_names={line=true,area=true,blocked=true,repair=true}
function trials.note(sector,front,kind,tick)
  local k=key(sector,front)
  if not k or front=="unknown" or front:find("+",1,true) or not effect_names[kind] or
      not integer(tick) or not trials.learning() then return end
  local memory=storage.fed_brood_observations
  if not memory then memory={fronts={},order={}};storage.fed_brood_observations=memory end
  local row=memory.fronts[k]
  if not row then
    if #memory.order>=MAX_FRONTS then memory.fronts[table.remove(memory.order,1)]=nil end
    row={};memory.fronts[k]=row;memory.order[#memory.order+1]=k
  end
  row[kind]=tick
end

function trials.effects(sector,front,tick)
  local k=key(sector,front)
  local memory=storage and storage.fed_brood_observations
  local row=k and memory and memory.fronts[k]
  local result={}
  if row and trials.learning() then
    for kind,seen in pairs(row) do
      if seen<=tick and tick-seen<=LIFETIME then result[kind]=true end
    end
  end
  return result
end

local function sample(r,tick)
  if r.observed~=true or r.uncertain or not integer(r.started) or not integer(tick) or tick<=r.started
      or not integer(r.melee) or not integer(r.ranged) or not integer(r.dead_melee) or not integer(r.dead_ranged)
      or r.dead_melee>r.melee or r.dead_ranged>r.ranged or not finite(r.damage)
      or not finite(r.max_health) or r.max_health<=0 or not finite(r.cost)
      or type(r.objective)~="string" or #r.objective==0 or #r.objective>64 then return end
  local size=r.melee+r.ranged
  if size<1 or r.cost<size then return end
  local initial=r.initial_health or r.max_health
  if not finite(initial) or initial<=0 or initial>r.max_health then return end
  local fraction=r.ranged/size
  local mix
  if fraction>=0.40 and fraction<=0.60 then mix="balanced"
  elseif fraction>=0.65 and fraction<=0.85 then mix="ranged" end
  -- Charge the full trial cost, including nursery surcharges. Fast clean
  -- kills, a surviving cohort and attributable net damage are distinct facts.
  local elapsed=tick-r.started
  local progress=math.min(r.damage,initial)/r.max_health
  local survival=1-(r.dead_melee+r.dead_ranged)/size
  local kill=r.destroyed==true and progress or 0
  local score=(progress*(0.64+0.12/(1+elapsed/1800))+kill*0.08)*size/r.cost+0.16*survival
  return {started=r.started,tick=tick,objective=r.objective,target=r.target_id,health=r.max_health,
    size=size,cost=r.cost,ranged=r.ranged,melee=r.melee,dead_melee=r.dead_melee,dead_ranged=r.dead_ranged,
    mix=mix,score=score,progress=progress,damage=math.min(r.damage,initial),
    destroyed=r.destroyed==true,elapsed=elapsed,initial=initial/r.max_health}
end

function trials.record(r,tick)
  if not trials.learning() or type(r)~="table" then return false end
  local k=key(r.sector,r.front)
  local row=k and sample(r,tick)
  if not row then return false end
  local memory=storage.fed_brood_trials
  if not memory then memory={fronts={},order={}};storage.fed_brood_trials=memory end
  local rows=memory.fronts[k]
  if not rows then
    if #memory.order>=MAX_FRONTS then memory.fronts[table.remove(memory.order,1)]=nil end
    memory.order[#memory.order+1]=k
    rows={};memory.fronts[k]=rows
  end
  for _,old in ipairs(rows) do
    if old.started==row.started and old.target==row.target and old.objective==row.objective then return false end
  end
  if #rows>=MAX_REPORTS then table.remove(rows,1) end
  rows[#rows+1]=row
  for kind,seen in pairs(r.effects or {}) do
    if seen then trials.note(r.sector,r.front,kind,tick) end
  end
  return true
end

local function equivalent(a,b)
  -- Entity IDs identify individual kills. A fresh radar can face the same
  -- defense and terrain as its destroyed predecessor in this sector.
  return a.objective==b.objective and math.abs((a.initial or 1)-(b.initial or 1))<=0.125
    and a.health==b.health and math.max(a.size,b.size)<=math.min(a.size,b.size)*1.125
    and math.max(a.cost,b.cost)<=math.min(a.cost,b.cost)*1.125
end

local function fresh(row,tick)
  return tick>=row.tick and tick-row.tick<=LIFETIME
end

local function evaluate(rows,tick,recent)
  local e={comparisons=0,ranged_wins=0,balanced_wins=0,melee_losses=0,samples=0}
  local used={}
  local balanced_sum,pending_balanced,ranged_run=0,0,0
  for i,row in ipairs(rows) do
    if fresh(row,tick) and (not recent or equivalent(row,recent)) then
      e.samples=e.samples+1
      e.shortage=row.ranged<row.size*0.4
      if row.mix=="balanced" then ranged_run=0 elseif row.mix=="ranged" then ranged_run=ranged_run+1 end
      if row.mix then
        local partner
        for j=i-1,1,-1 do
          local other=rows[j]
          if not used[j] and other.mix and other.mix~=row.mix and fresh(other,tick)
              and (not recent or equivalent(other,recent)) and equivalent(row,other) then
            partner=other;used[j],used[i]=true,true;break
          end
        end
        if partner then
          local balanced=row.mix=="balanced" and row or partner
          local ranged=row.mix=="ranged" and row or partner
          e.comparisons=e.comparisons+1
          if not recent then e.last_balanced,e.last_ranged=balanced,ranged end
          balanced_sum=balanced_sum+balanced.score
          if ranged.score>balanced.score+0.06 then e.ranged_wins=e.ranged_wins+1 end
          if balanced.score>ranged.score+0.06 then e.balanced_wins=e.balanced_wins+1 end
          if balanced.melee>0 and balanced.ranged>0 and
              balanced.dead_melee/balanced.melee>=balanced.dead_ranged/balanced.ranged+0.15 then
            e.melee_losses=e.melee_losses+1
          end
        end
      end
    end
  end
  if not recent then return e end
  for i,row in ipairs(rows) do
    if not used[i] and fresh(row,tick) and row.mix=="balanced" and equivalent(row,recent) then
      pending_balanced=pending_balanced+1
    end
  end
  e.ranged=0.5
  local poor=recent.mix=="ranged" and e.comparisons>0 and recent.score+0.04<balanced_sum/e.comparisons
  if e.comparisons>=2 and e.ranged_wins>=2 and e.ranged_wins>e.balanced_wins and not poor and ranged_run<3 then e.ranged=0.75
  elseif e.comparisons<2 and pending_balanced>0 then e.ranged=0.75 end
  return e
end

function trials.evidence(sector,front,tick,target)
  local k=key(sector,front)
  local memory=storage and storage.fed_brood_trials
  local rows=k and memory and memory.fronts[k]
  if rows and trials.learning() then
    -- Use the newest witnessed strength and funding band for this objective.
    -- A destroyed radar can be compared with another radar, while a passing
    -- wall in the same defensive footprint cannot inherit its trial.
    for i=#rows,1,-1 do
      local r=rows[i]
      if fresh(r,tick) and (not target or (target.valid and target.name==r.objective and target.max_health==r.health and
          target.health and math.abs(target.health/target.max_health-(r.initial or 1))<=0.125)) then
        return evaluate(rows,tick,r)
      end
    end
  end
  return {comparisons=0,ranged_wins=0,balanced_wins=0,melee_losses=0,samples=0,ranged=0.5}
end

local function public_trial(row)
  return {melee=row.melee,ranged=row.ranged,dead_melee=row.dead_melee,dead_ranged=row.dead_ranged,
    cost=row.cost,birth_cost=row.cost-row.size,duration=row.elapsed,
    confirmed_damage=row.damage or row.progress*row.health,max_health=row.health,
    initial_health=(row.initial or 1)*row.health,destroyed=row.destroyed}
end

function trials.summary(tick)
  local total={samples=0,comparisons=0,fronts=0}
  local memory=storage and storage.fed_brood_trials
  if memory and trials.learning() then
    for _,k in ipairs(memory.order) do
      local front=evaluate(memory.fronts[k],tick)
      if front.samples>0 then
        total.samples=total.samples+front.samples
        total.comparisons=total.comparisons+front.comparisons
        total.fronts=total.fronts+1
        if front.last_balanced then
          local a,b=front.last_balanced,front.last_ranged
          local completed=math.max(a.tick,b.tick)
          if not total.latest_comparison or total.latest_comparison.completed_tick<completed then
            total.latest_comparison={objective=a.objective,completed_tick=completed,
              balanced=public_trial(a),ranged_heavy=public_trial(b)}
          end
        end
      end
    end
  end
  return total
end

return trials
