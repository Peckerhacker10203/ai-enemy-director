-- A front retains only recent, witnessed trials. Changed approaches, targets
-- or paid group sizes must earn their own evidence before a paid upgrade.
local trials={}
local units=require('campaign.brood_units')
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

local effect_names={line=true,area=true,blocked=true,repair=true,mixed_finish=true,clustered_losses=true}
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

local ratios={melee=.25,balanced=.5,ranged=.75}
-- Compare health and prototype/quality distribution inside each role so the
-- melee/ranged ratio can change while an unrelated evolution jump cannot win.
function trials.roster(members)
  local roster={}
  for _,unit in ipairs(members) do
    local role=units.role(unit.name)
    if not role or not unit.health or not unit.max_health or unit.max_health<=0 then return end
    local bucket=roster[role] or {count=0,health=0,types={}}
    roster[role]=bucket
    local name=unit.name..'/'..(unit.quality and unit.quality.name or 'normal')
    bucket.count=bucket.count+1
    bucket.health=bucket.health+unit.health/unit.max_health
    bucket.types[name]=(bucket.types[name] or 0)+1
  end
  return roster
end

local function similar_roster(a,b)
  if not a or not b then return a==b end
  for _,role in ipairs{'melee','ranged'} do
    local x,y=a[role],b[role]
    if not x or not y then
      if x~=y then return false end
    else
      if math.abs(x.health/x.count-y.health/y.count)>.125 then return false end
      local overlap=0
      for name,count in pairs(x.types) do overlap=overlap+math.min(count/x.count,(y.types[name] or 0)/y.count) end
      if overlap<.85 then return false end
    end
  end
  return true
end

local function composition(ranged,size)
  local fraction=ranged/size
  if fraction>=.15 and fraction<=.35 then return "melee" end
  if fraction>=.40 and fraction<=.60 then return "balanced" end
  if fraction>=.65 and fraction<=.85 then return "ranged" end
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
  if not integer(r.approach_losses or 0) or not integer(r.engaged_losses or 0)
      or (r.approach_losses or 0)+(r.engaged_losses or 0)>r.dead_melee then return end
  -- Charge the full trial cost, including nursery surcharges. Fast clean
  -- kills, a surviving cohort and attributable net damage are distinct facts.
  local elapsed=tick-r.started
  local progress=math.min(r.damage,initial)/r.max_health
  local survival=1-(r.dead_melee+r.dead_ranged)/size
  local kill=r.destroyed==true and progress or 0
  local score=(progress*(0.64+0.12/(1+elapsed/1800))+kill*0.08)*size/r.cost+0.16*survival
  return {started=r.started,tick=tick,objective=r.objective,target=r.target_id,health=r.max_health,
    size=size,cost=r.cost,ranged=r.ranged,melee=r.melee,dead_melee=r.dead_melee,dead_ranged=r.dead_ranged,
    approach_losses=r.approach_losses,engaged_losses=r.engaged_losses,roster=r.roster,
    mix=composition(r.ranged,size),requested_ranged=r.requested_ranged,score=score,progress=progress,damage=math.min(r.damage,initial),
    destroyed=r.destroyed==true,elapsed=elapsed,initial=initial/r.max_health}
end

function trials.record(r,tick)
  if not trials.learning() or type(r)~="table" or type(r.front)~="string" or
      r.front=="unknown" then return false end
  local k=key(r.sector,r.front)
  local row=k and sample(r,tick)
  if not row then return false end
  row.partial=r.front:sub(-1)=="+"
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
  return true,row.score
end

local function equivalent(a,b)
  -- Entity IDs identify individual kills. A fresh radar can face the same
  -- defense and terrain as its destroyed predecessor in this sector.
  return (not (a.partial or b.partial) or (a.partial and b.partial and a.target and a.target==b.target))
    and a.objective==b.objective and math.abs((a.initial or 1)-(b.initial or 1))<=0.125
    and a.health==b.health and a.size==b.size and a.cost==b.cost and similar_roster(a.roster,b.roster)
end

local function fresh(row,tick)
  return tick>=row.tick and tick-row.tick<=LIFETIME
end

local function empty_evidence()
  return {comparisons=0,ranged_wins=0,melee_wins=0,balanced_wins=0,melee_losses=0,samples=0,
    approach_trials=0,engaged_trials=0,preferred_ranged=.5,ranged=.5}
end

-- Each heavy mix gets its own comparison against balanced controls. Within that
-- comparison one wave can only be used once. A shared baseline can support both
-- contrasts, but adding melee-heavy victories never unlocks ranged research.
local function compare_arm(rows,mixes,arm,e)
  local a={pairs=0,wins=0,losses=0,advantage=0,baseline=0,last=0}
  local used={}
  for i,row in ipairs(rows) do
    local mix=mixes[i]
    if mix==arm then a.last=i end
    if mix==arm or mix=="balanced" then
      for j=i-1,1,-1 do
        if not used[j] and mixes[j]~=mix and (mixes[j]==arm or mixes[j]=="balanced")
            and equivalent(row,rows[j]) then
          used[j],used[i]=true,true
          local heavy=mix==arm and row or rows[j]
          local control=mix=="balanced" and row or rows[j]
          local delta=heavy.score-control.score
          a.pairs=a.pairs+1
          a.baseline=a.baseline+control.score
          a.advantage=a.advantage+delta
          if delta>.06 then a.wins=a.wins+1 elseif delta<-.06 then a.losses=a.losses+1 end
          if arm=="ranged" and control.melee>0 and control.ranged>0 and
              control.dead_melee/control.melee>=control.dead_ranged/control.ranged+.15 then
            e.melee_losses=e.melee_losses+1
            if (control.approach_losses or 0)/control.melee>=.15 then e.approach_trials=e.approach_trials+1 end
            if (control.engaged_losses or 0)/control.melee>=.15 then e.engaged_trials=e.engaged_trials+1 end
          end
          if not e.completed or row.tick>=e.completed then
            e.completed,e.last_balanced,e.last_heavy,e.last_mix=row.tick,control,heavy,arm
          end
          break
        end
      end
    end
  end
  e.comparisons=e.comparisons+a.pairs
  e.balanced_wins=e.balanced_wins+a.losses
  e[arm.."_wins"]=a.wins
  if a.pairs>0 then a.advantage=a.advantage/a.pairs; a.baseline=a.baseline/a.pairs end
  return a
end

local function evaluate(rows,tick,recent)
  local e=empty_evidence()
  local eligible,mixes={},{}
  local last,run=nil,0
  for _,row in ipairs(rows) do
    if fresh(row,tick) and (not recent or equivalent(row,recent)) then
      eligible[#eligible+1]=row
      -- Prior saves kept the actual counts even when the melee-heavy class did not exist.
      local mix=composition(row.ranged,row.size)
      mixes[#eligible]=mix
      run=mix==last and run+1 or 1
      last=mix
    end
  end
  e.samples=#eligible
  local ranged=compare_arm(eligible,mixes,"ranged",e)
  local melee=compare_arm(eligible,mixes,"melee",e)
  if not recent then return e end
  e.partial=recent.partial==true
  if recent.requested_ranged then
    e.shortage=recent.ranged<math.floor(recent.size*recent.requested_ranged+.5)
  else
    e.shortage=not last and recent.ranged<recent.size*.4
  end
  local function supported(a) return a.wins>=2 and a.wins>a.losses and a.advantage>.06 end
  local winner
  if supported(ranged) then winner="ranged" end
  if supported(melee) and (not winner or melee.advantage>ranged.advantage or
      (melee.advantage==ranged.advantage and melee.last<ranged.last)) then winner="melee" end
  if winner then e.preferred_ranged=ratios[winner] end
  e.ranged=e.preferred_ranged
  if last==winner and winner then
    local arm=winner=="ranged" and ranged or melee
    if run>=3 or recent.score+.04<arm.baseline then e.ranged=.5 end
  elseif not winner and run==1 and last=="ranged" and ranged.pairs==1 and melee.last==0 then
    -- The first balanced control can also test the other, as yet unseen arm.
    e.ranged=.25
  elseif not winner and run==1 and last=="melee" and melee.pairs==1 and ranged.last==0 then
    e.ranged=.75
  elseif last=="balanced" then
    -- Fill both trial arms. Once established, revisit the least recently
    -- exercised heavy mix after periodic balanced controls.
    local probe
    if ranged.pairs<2 or melee.pairs<2 then
      probe=ranged.pairs<=melee.pairs and "ranged" or "melee"
    elseif run>=3 or (winner and #eligible-math.min(ranged.last,melee.last)>=5) then
      probe=ranged.last<=melee.last and "ranged" or "melee"
    end
    if probe then e.ranged=ratios[probe] end
  end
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
    local known=not target or target.valid==true or (target.valid==nil and integer(target.seen)
      and integer(target.fresh_until) and tick>=target.seen and tick<=target.fresh_until)
    if not known then return empty_evidence() end
    for i=#rows,1,-1 do
      local r=rows[i]
      if fresh(r,tick) and (not target or (target.name==r.objective and (not r.partial or target.unit_number==r.target) and target.max_health==r.health and
          target.health and math.abs(target.health/target.max_health-(r.initial or 1))<=0.125)) then
        return evaluate(rows,tick,r)
      end
    end
  end
  return empty_evidence()
end

local function public_trial(row)
  return {melee=row.melee,ranged=row.ranged,dead_melee=row.dead_melee,dead_ranged=row.dead_ranged,
    approach_losses=row.approach_losses,engaged_losses=row.engaged_losses,
    cost=row.cost,birth_cost=row.cost-row.size,duration=row.elapsed,
    utility=row.score,partial_view=row.partial==true,damage_per_credit=(row.damage or row.progress*row.health)/row.cost,
    survivor_count=row.size-row.dead_melee-row.dead_ranged,
    confirmed_damage=row.damage or row.progress*row.health,max_health=row.health,
    initial_health=(row.initial or 1)*row.health,destroyed=row.destroyed}
end

function trials.summary(tick)
  local total={samples=0,comparisons=0,fronts=0,melee_wins=0,ranged_wins=0,balanced_wins=0}
  local memory=storage and storage.fed_brood_trials
  if memory and trials.learning() then
    for _,k in ipairs(memory.order) do
      local front=evaluate(memory.fronts[k],tick)
      if front.samples>0 then
        total.samples=total.samples+front.samples
        total.comparisons=total.comparisons+front.comparisons
        total.melee_wins=total.melee_wins+front.melee_wins
        total.ranged_wins=total.ranged_wins+front.ranged_wins
        total.balanced_wins=total.balanced_wins+front.balanced_wins
        total.fronts=total.fronts+1
        if front.last_balanced then
          local a,b=front.last_balanced,front.last_heavy
          local completed=math.max(a.tick,b.tick)
          if not total.latest_comparison or total.latest_comparison.completed_tick<completed then
            total.latest_comparison={objective=a.objective,completed_tick=completed,
              balanced=public_trial(a),[front.last_mix.."_heavy"]=public_trial(b)}
          end
        end
      end
    end
  end
  return total
end

return trials
