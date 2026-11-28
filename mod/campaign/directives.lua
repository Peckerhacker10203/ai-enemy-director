local directives={}

local function ready_capacity(candidates,area,source)
  local best,origin=0,nil
  for _,v in ipairs(candidates) do
    if v.kind=='objective' and (not v.area or not area or v.area==area)
        and (not source or (v.nest==source.nest and v.target==source.target)) then
      local capacity=v.ready or v.capacity or 0
      if capacity>best then best,origin=capacity,v end
    end
  end
  return best,origin
end

function directives.threshold(credits,candidates,rules,area)
  local capacity,origin=ready_capacity(candidates,area)
  local attainable=math.min(rules.saving_limit or rules.recruit_limit,capacity)
  local threshold=math.min(attainable,math.max(credits+1,math.ceil(credits*1.5)))
  if threshold>credits then return threshold,origin end
end

function directives.reconcile(link,rules,candidates,observed_origin,tick,generation)
  local watch=link.savings
  if not watch then return end
  local available=watch.multiple and rules.mobilizable or rules.saving_limit
  if watch.session~=link.session or watch.generation~=generation or tick>=watch.expires
    or (available and available<watch.points)
    or (watch.source and observed_origin==watch.source.nest and
        ready_capacity(candidates,watch.area,watch.source)<watch.points) then
    link.savings=nil
  end
end

-- Trigger reconsideration only when evidence concerns one of the current origins.
function directives.outcome(link,area,mission,outcome,tick,reference,goal)
  if not link or not area or not mission then return end
  local plan=link.plan
  if plan and plan.reference==reference and plan.stage and plan.sector==area then
    local confirming=plan.id=='verify-supply' and 'survey' or 'probe'
    if plan.stage=='recon' and mission==confirming then
      if outcome=='success' and goal==plan.goal and tick<=plan.expires then
        plan.stage='exploit'
        plan.reserve_floor,plan.enforced_until=nil,nil
        plan.expires=math.min(plan.expires,tick+1800)
      else link.plan=nil end
    elseif plan.stage=='exploit' and (mission=='raid' or mission=='lead') then
      link.plan=nil
    end
  end
  local combat=mission=='raid' or mission=='defend'
  local recon=mission=='probe' or mission=='search' or mission=='survey'
  if not ((combat and (outcome=='failure' or outcome=='partial')) or (recon and outcome=='success')) then return end
  local changes=link.front_changes or {}
  link.front_changes=changes
  for i=#changes,1,-1 do
    if changes[i].area==area then table.remove(changes,i) break end
  end
  if #changes>=32 then table.remove(changes,1) end
  changes[#changes+1]={area=area,tick=tick}
end

-- A missing scout is not evidence of an opening. Release the bank when the
-- observation deadline passes, a real nest alarm intervenes, or the map changes.
function directives.refresh(link,tick,generation,alarm)
  local plan=link.plan
  if plan and plan.stage and (alarm or tick>plan.expires or
      (plan.generation and plan.generation~=generation) or (plan.session and plan.session~=link.session)) then
    link.plan=nil
  end
end

local function signature(candidates,rules,link,area)
  local marks={}
  local areas={}
  if area then areas[area]=true end
  if rules and (rules.mobilized_fronts or 0)>1 then
    marks[1]='fronts/'..rules.mobilized_fronts..'/'..math.floor(rules.mobilizable/10)
  end
  for _,v in ipairs(candidates) do
    if v.area then areas[v.area]=true end
    for _,leg in ipairs(v.legs or {}) do
      if leg.area then areas[leg.area]=true end
    end
    if v.id~='wait' then
      marks[#marks+1]=table.concat({v.id,v.front or '',v.capacity and math.floor(v.capacity/10) or ''},'|')
    end
  end
  for _,change in ipairs(link.front_changes or {}) do
    if areas[change.area] then marks[#marks+1]='observed/'..change.area..'/'..change.tick end
  end
  table.sort(marks)
  return table.concat(marks,';')
end

function directives.hold(link,area,kind,credits,tick,generation)
  local watch=link and link.savings
  if not watch or watch.session~=link.session or watch.generation~=generation or tick>=watch.expires
    or kind=='defend' then return false end
  if credits>=watch.points then return true end
  if kind=='scout' or kind=='probe' or kind=='relay' or kind=='search' then
    local account=storage and storage.fed_director
    return account and (account.spent or 0)>(watch.spent or 0)
  end
  return true
end

function directives.due(link,state,candidates,rules,area,tick,generation)
  if state.credits<1 or not rules or rules.recruit_limit<1 then return false end
  if link.plan and link.plan.stage and tick<=link.plan.expires then return false end
  local watch=link.savings
  if watch and watch.session==link.session and watch.generation==generation and tick<watch.expires then
    if state.credits<watch.points or (watch.review and tick-watch.review<=1800) then return false end
    if watch.multiple then return (rules.mobilizable or 0)>=watch.points and ready_capacity(candidates)>0 end
    return watch.area==area and ready_capacity(candidates,area,watch.source)>=watch.points
  end
  if link.last_plan and tick-link.last_plan<1800 then return false end
  local key=signature(candidates,rules,link,area)
  for _,request in ipairs(link.assessments or {}) do
    if request.area==area and request.key==key and request.session==link.session and request.generation==generation then
      return not request.answered and tick-request.tick>=3600
    end
  end
  return true
end

function directives.sent(link,candidates,area,tick,generation,rules)
  local recent=link.assessments or {}
  local key=signature(candidates,rules,link,area)
  for i=#recent,1,-1 do
    if recent[i].area==area and recent[i].key==key then table.remove(recent,i) end
  end
  if #recent>=12 then table.remove(recent,1) end
  recent[#recent+1]={area=area,key=key,tick=tick,generation=generation,session=link.session}
  link.assessments=recent
  link.last_plan=tick
  if link.savings and (link.savings.multiple or link.savings.area==area) then link.savings.review=tick end
end

function directives.accept(link,id,generation,tick,area,source,author,reference)
  local recent=link.assessments or {}
  local request=recent[#recent]
  if (author==nil or author=='mother-brain') and request and request.session==link.session and request.generation==generation then
    request.answered=true
  end
  if link.savings and link.savings.review then link.savings=nil end
  local multiple=id:match('^save%-fronts:(%d+)$')
  local target=multiple or id:match('^save:(%d+)$')
  if target then
    local account=storage and storage.fed_director
    local lifetime=5400
    if multiple and account then
      local income=math.max(1,account.last_income or 2)
      local periods=math.ceil(math.max(0,tonumber(target)-(account.credits or 0))/income)
      lifetime=math.min(36000,math.max(lifetime,1800*(periods+1)))
    end
    link.savings={points=tonumber(target),expires=tick+lifetime,area=area,generation=generation,session=link.session,
      spent=account and account.spent or 0,multiple=multiple~=nil,source=source}
  end
  link.plan={id=id,expires=tick+5400,sector=area,author=author or 'mother-brain',reference=reference or ('plan:'..generation..':'..tick)}
  local plan=link.plan
  if plan.author=='mother-brain' then
    if id=='reserve' and storage and storage.fed_director then
      local funds=storage.fed_director.credits or 0
      plan.reserve_floor=funds-math.min(6,math.floor(funds/2))
      plan.enforced_until=tick+600
    elseif source and source.focus then
      plan.focus=source.focus
      plan.enforced_until=tick+600
    end
    if plan.enforced_until then plan.expires=plan.enforced_until-1 end
  end
  if (id=='test-route' or id=='verify-supply') and source and source.goal then
    link.plan.stage,link.plan.goal='recon',source.goal
    link.plan.origin=source.origin
    plan.generation,plan.session=generation,link.session
    plan.expires=math.min(plan.expires,source.deadline or (tick+1800))
    plan.enforced_until=plan.expires+1
    local account=storage and storage.fed_director
    plan.reserve_floor=math.max(0,(account and account.credits or 0)-1)
  end
end

return directives
