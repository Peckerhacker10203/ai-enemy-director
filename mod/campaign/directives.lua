local directives={}

-- Plans weigh defense, reconnaissance and colony jobs; every attack is a
-- commanded wave (spec 5.2.12), so no plan saves for a raid or focuses one.

-- 0.20 links: savings for a raid, the mobilization roster and a plan that
-- favored, focused or massed an attack retire with the raids.
local RETIRED={'^pressure$','^focus:','^mass:','^save:','^save%-fronts:'}
function directives.migrate(link)
  if not link then return end
  link.savings,link.mobilization=nil,nil
  local plan=link.plan
  if not plan then return end
  local retired=plan.focus~=nil
  for _,pattern in ipairs(RETIRED) do retired=retired or plan.id:match(pattern)~=nil end
  if retired then link.plan=nil end
end

-- Trigger reconsideration only when evidence concerns one of the current origins.
function directives.outcome(link,area,mission,outcome,tick,reference,goal)
  if not link or not area or not mission then return end
  local plan=link.plan
  if plan and plan.reference==reference and plan.stage=='recon' and plan.sector==area then
    local confirming=plan.id=='verify-supply' and 'survey' or 'probe'
    if mission==confirming then
      if outcome=='success' and goal==plan.goal and tick<=plan.expires then
        plan.stage='exploit'
        plan.reserve_floor,plan.enforced_until=nil,nil
        plan.expires=math.min(plan.expires,tick+1800)
      else link.plan=nil end
    end
  end
  local defense=mission=='defend'
  local recon=mission=='probe' or mission=='search' or mission=='survey'
  if not ((defense and (outcome=='failure' or outcome=='partial')) or (recon and outcome=='success')) then return end
  local changes=link.front_changes or {}
  link.front_changes=changes
  for i=#changes,1,-1 do
    if changes[i].area==area then table.remove(changes,i) break end
  end
  if #changes>=32 then table.remove(changes,1) end
  changes[#changes+1]={area=area,tick=tick}
end

-- The hold lasts while the probe the plan linked is out (5.9.2): when the
-- order chosen under it is not that probe, no probe is out and the hold ends
-- at once, with its plan.
function directives.release_unfollowed(link,order)
  local plan=link.plan
  if order.hold and not order.followed and plan and plan.reference==order.hold then link.plan=nil end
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

local function signature(candidates,link,area)
  local marks={}
  local areas={}
  if area then areas[area]=true end
  for _,v in ipairs(candidates) do
    if v.area then areas[v.area]=true end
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

function directives.due(link,state,candidates,rules,area,tick,generation)
  if state.credits<1 or not rules or rules.recruit_limit<1 then return false end
  if link.plan and link.plan.stage and tick<=link.plan.expires then return false end
  if link.last_plan and tick-link.last_plan<1800 then return false end
  local key=signature(candidates,link,area)
  for _,request in ipairs(link.assessments or {}) do
    if request.area==area and request.key==key and request.session==link.session and request.generation==generation then
      return not request.answered and tick-request.tick>=3600
    end
  end
  return true
end

function directives.sent(link,candidates,area,tick,generation)
  local recent=link.assessments or {}
  local key=signature(candidates,link,area)
  for i=#recent,1,-1 do
    if recent[i].area==area and recent[i].key==key then table.remove(recent,i) end
  end
  if #recent>=12 then table.remove(recent,1) end
  recent[#recent+1]={area=area,key=key,tick=tick,generation=generation,session=link.session}
  link.assessments=recent
  link.last_plan=tick
end

-- Half the bank stays held; at most six credits are left to spare.
local function reserve_floor(funds)
  return funds-math.min(6,math.floor(funds/2))
end

-- The longest a probe's follow-up holds main-bank credits.
local HOLD_TICKS=3600

function directives.accept(link,id,generation,tick,area,source,author,reference)
  local recent=link.assessments or {}
  local request=recent[#recent]
  if (author==nil or author=='mother-brain') and request and request.session==link.session and request.generation==generation then
    request.answered=true
  end
  link.plan={id=id,expires=tick+5400,sector=area,author=author or 'mother-brain',reference=reference or ('plan:'..generation..':'..tick)}
  local plan=link.plan
  if plan.author=='mother-brain' and id=='reserve' and storage and storage.fed_director then
    plan.reserve_floor=reserve_floor(storage.fed_director.credits or 0)
    plan.enforced_until=tick+600
    plan.expires=plan.enforced_until-1
  end
  -- Reconnaissance pays from recon credits and holds no main-bank reserve. Only
  -- the Mother Brain's plan holds credits, for the follow-up of the probe it
  -- linked: until the probe's outcome or the plan's expiry releases them
  -- (outcome, refresh), at most HOLD_TICKS.
  if (id=='test-route' or id=='verify-supply') and source and source.goal then
    link.plan.stage,link.plan.goal='recon',source.goal
    link.plan.origin=source.origin
    plan.generation,plan.session=generation,link.session
    plan.expires=math.min(plan.expires,source.deadline or (tick+1800))
    if plan.author=='mother-brain' and storage and storage.fed_director then
      plan.reserve_floor=reserve_floor(storage.fed_director.credits or 0)
      plan.enforced_until=math.min(plan.expires+1,tick+HOLD_TICKS)
    end
  end
end

return directives
