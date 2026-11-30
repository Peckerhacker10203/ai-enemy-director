local contacts = require("field.contact_map")
local recruitment = require("field.recruitment")
local engagements = require("field.engagements")
local session = require("inference.map_session")
local intelligence = require("field.intelligence")
local missions = require("field.missions")
local colonies = require("campaign.colonies")
local recovery = require("campaign.local_recovery")
local strategy = require("campaign.strategy_brief")
local directives=require("campaign.directives")
local actions=require("campaign.strategy_actions")
local front_recruits = require("campaign.front_recruits")
local mobilization = require("campaign.mobilization")
local joint=require("campaign.coordinated_operation")
local kinds=require("campaign.mission_kinds")
local budget=require("campaign.wave_budget")
local brood=require("campaign.brood")
local planner = {}

local industry_survey=require('field.industry_survey')
local target_purpose=require('field.target_purpose')
local origin_reports=require('field.origin_reports')
local bases=require('field.bases')
local funnel=require('field.funnel')
local assault=require('campaign.assault')

-- Keep only aggregate counts. Targets, routes and entity references never enter this history.
local function review_window(s,tick)
  local start=tick-tick%600
  local rows=s.raid_reviews
  if not rows then rows={};s.raid_reviews=rows end
  local row=rows[#rows]
  if not row or row.start_tick~=start then
    if #rows==12 then table.remove(rows,1) end
    row={start_tick=start,scans=0,origins=0,seen=0,candidate=0,menus=0,menus_with_raid=0}
    rows[#rows+1]=row
  end
  return row
end

local function count_reason(row,reason)
  row[reason]=(row[reason] or 0)+1
end

local function operations_model(link)
  return link.model_mode=='compact' and 'laya' or 'liquid'
end

-- Reconnaissance has its own slots. Raids, leads, joint operations, defense,
-- colony jobs, brood purchases and savings are fronts. Scout breeding is paid
-- from recon credits and takes no slot.
local function slot_class(v)
  if v.source=='scouts' then return 'none' end
  return kinds.is_recon(v.kind) and 'recon' or 'front'
end

local function slot_open(v,offer)
  local class=slot_class(v)
  if class=='recon' then return offer.recon_open==true end
  return class=='none' or not offer.front_gate
end

-- A front option that savings hold: not reconnaissance, wait or defense.
local function held_front(v)
  return v.id~='wait' and v.kind~='defend' and slot_class(v)=='front'
end

-- Front-only paths see no offer while fronts are gated, as before reconnaissance had slots.
local function front_offer(offer)
  if offer and not offer.front_gate then return offer end
end

local function relief_capacity(s,nest,alarm,rules)
  if nest==alarm.nest or not contacts.is_nest(nest) or not nest.active or nest.surface~=alarm.nest.surface
      or not s.index[nest.unit_number] or not contacts.at_nest(nest,alarm.attacker) then return 0 end
  local a,b=nest.position,alarm.nest.position
  if (a.x-b.x)^2+(a.y-b.y)^2>48^2 then return 0 end
  return recruitment.capacity(nest,math.min(6,rules.recruit_limit),3+colonies.garrison(nest),alarm.attacker)
end

local function relief_candidate(s,alarm,rules)
  local home=alarm.nest
  local neighbors=home.surface.find_entities_filtered{position=home.position,radius=48,type="unit-spawner",force=home.force,limit=16}
  local function distance(n)
    return (n.position.x-home.position.x)^2+(n.position.y-home.position.y)^2
  end
  table.sort(neighbors,function(a,b)
    local da,db=distance(a),distance(b)
    return da<db or (da==db and a.unit_number<b.unit_number)
  end)
  for _,n in ipairs(neighbors) do
    local count=relief_capacity(s,n,alarm,rules)
    if count>0 then
      return {id="relieve:"..home.unit_number..":"..n.unit_number..":"..alarm.attacker.unit_number,
        label=string.format("Send %d surplus defenders from nearby nest #%d to engage the attacker now.",count,n.unit_number),
        kind="defend",nest=n,target=alarm.attacker,capacity=count,defended_nest=home,alarm_episode=alarm.episode}
    end
  end
end

local function opportunity(list,s,nest,target,kind,capacity,tick)
  if not contacts.is_nest(nest) or not nest.active or nest.surface.peaceful_mode then return "inactive_origin" end
  if not engagements.target_available(s,target) then return "already_assigned" end
  local defense=kind=="defend"
  if defense then
    if not contacts.at_nest(nest,target) then return end
  elseif not contacts.confirmed(nest,target) then return "sighting_expired" end
  if capacity<1 then return "no_recruitable_surplus" end
  local prefix=defense and "defend" or "raid"
  local p,q=nest.position,target.position
  local distance=math.floor(math.sqrt((p.x-q.x)^2+(p.y-q.y)^2))
  list[#list+1]={id=prefix..":"..nest.unit_number..":"..target.unit_number,
    label=string.format("%s: %s, %d tiles, observed %d HP, %d units",prefix,target.name:sub(1,48),distance,math.ceil(target.health),capacity),
    kind=kind,nest=nest,target=target,capacity=capacity}
end

-- A draft passes its memo (intelligence.draft_memo) for base knowledge.
local function eligible(s,v,rules,tick,memo)
  if v.kind=="joint" then return joint.ready(s,v.legs,rules,tick) end
  if not rules or not contacts.is_nest(v.nest) or not v.nest.active or v.nest.surface.peaceful_mode
    or v.nest.surface.no_enemies_mode then return false end
  -- Savings hold the main bank, which scout breeding does not touch.
  if v.source=='scouts' then return brood.scout_option(v.nest,tick,rules)~=nil end
  if directives.hold(storage.fed_link,v.kind,tick,storage.fed_generation) then return false end
  if v.source=='brood' then return actions.current(v,tick,rules) end
  if v.kind=='colony' then return colonies.valid(v,tick,rules) end
  if v.source=='intel' then
    if not rules.model_missions then return false end
    if v.kind=='lead' and (rules.defense_only or not colonies.raid_allowed(v.nest,tick,rules) or
      not recovery.open(s,{position=v.final_position or v.position,surface=v.nest.surface},tick)) then return false end
    return intelligence.eligible(s,v,tick,rules,memo)
  end
  if not v.target or not v.target.valid or not engagements.target_available(s,v.target) then return false end
  if v.kind=='defend' then
    if v.defended_nest then
      return rules.reserve and engagements.has_alarm(tick) and s.alarm.nest==v.defended_nest
        and s.alarm.attacker==v.target and s.alarm.episode==v.alarm_episode
        and relief_capacity(s,v.nest,s.alarm,rules)>=v.capacity
        and recruitment.capacity(v.defended_nest,1,1,v.target)==0
    end
    return rules.reserve and engagements.has_alarm(tick) and s.alarm.nest==v.nest and s.alarm.attacker==v.target
  end
  return not rules.defense_only and (not front_recruits.enabled(rules) or front_recruits.available(s,v.nest))
    and colonies.raid_allowed(v.nest,tick,rules) and recovery.open(s,v.target,tick)
    and intelligence.raid_allowed(s,v.nest,v.target,tick,rules) and contacts.confirmed(v.nest,v.target)
end

-- Compare material changes, not every repaired HP or moved wall tile.
local function cover_band(guns,approach,front)
  if front and front:sub(-1)=='+' then return 3 end
  return math.min(2,math.max(guns or 0,approach or 0))
end

local function describe_raid(raid,front,risk,guns,approach)
  raid.front,raid.risk,raid.guns,raid.approach_guns=front,risk,guns,approach
  if guns==nil then return end
  local band=cover_band(guns,approach,front)
  local exposure=band==3 and 'Incomplete view.' or band==2 and 'High-risk attack.' or
    band==1 and 'Guarded attack.' or risk==0 and 'Low-risk attack.' or 'Obstructed attack.'
  raid.cover_band=band
  raid.raid_details=raid.raid_details or raid.label:sub(7)
  raid.label=string.format('%s %s, %d guns at goal%s. Raid: %s',exposure,raid.purpose or contacts.role(raid.target.type),guns,
    (approach or 0)>0 and (', '..approach..' on direct approach') or '',raid.raid_details)
end

local function limits(s,link,rules,tick)
  local plan=link.plan
  if not rules or not plan or tick>=(plan.enforced_until or 0) then return end
  if plan.reserve_floor then
    return nil,math.min(6,math.max(0,storage.fed_director.credits-plan.reserve_floor))
  end
  local v=plan.focus
  if v and eligible(s,v,rules,tick) then
    if v.kind=='lead' then
      if v.report and intelligence.current_report(s,v,tick) and engagements.goal_available(s,v.contact_id) then
        if front_recruits.lead_capacity(s,v,tick,rules,{})>0 then return v end
      end
    elseif v.kind=='joint' then
      return v
    elseif v.kind=='objective' then
      local amount
      if front_recruits.enabled(rules) then amount=front_recruits.capacity(s,v.nest,v.target,tick,rules,{},v.front)
      else amount=recruitment.capacity(v.nest,1,(rules.reserve and 3 or 2)+colonies.garrison(v.nest)) end
      if amount>0 then return v end
    end
  end
end

-- The goal an option pursues: its scouted card, or its live target.
local function goal_of(v)
  return v.contact_id or (v.target and v.target.valid and v.target.unit_number)
end

local function contradicts(focus,v)
  if not focus then return false end
  local goal=goal_of(focus)
  local area=contacts.sector(focus.nest.position)
  if focus.legs and v.id~=focus.id and (v.kind=='objective' or v.kind=='lead' or v.kind=='joint') and
      contacts.is_nest(v.nest) and contacts.sector(v.nest.position)==area then return true end
  if v.legs then
    for _,leg in ipairs(v.legs) do
      if contacts.is_nest(leg.nest) and contacts.sector(leg.nest.position)==area and
          (not leg.target.valid or leg.target.unit_number~=goal) then return true end
    end
  elseif (v.kind=='objective' or v.kind=='lead') and contacts.is_nest(v.nest) and contacts.sector(v.nest.position)==area then
    return goal_of(v)~=goal
  end
  return false
end

-- An unexpired plan focus or the source of current savings keeps the first front place.
local function focused(link,v,tick)
  if v.kind~='objective' and v.kind~='lead' then return false end
  local plan=link.plan
  if plan and plan.expires>=tick and contacts.is_nest(v.nest) and contacts.sector(v.nest.position)==plan.sector then
    local focus=plan.focus
    local goal=focus and goal_of(focus) or tonumber(plan.id:match('^focus:(%d+)$'))
    if goal and goal==goal_of(v) then return true end
  end
  local source=link.savings and link.savings.source
  return source~=nil and v.nest==source.nest and v.target==source.target
end

-- The reserve protects main-bank credits; reconnaissance and scout breeding are paid from recon credits.
local function reserve_option(v,available)
  if not available or v.kind=='defend' or v.id=='wait' or slot_class(v)~='front' then return v end
  -- Research consumes separate study points. Paid eggs can wait ten seconds.
  if v.source=='brood' then return not v.id:match('^incubate%-') and v or nil end
  if v.legs then
    local total=0
    for _,leg in ipairs(v.legs) do total=total+leg.count end
    return total<=available and v or nil
  end
  if available<(v.min_count or 1) then return end
  if math.max(v.capacity or 0,v.limit or 0)<=available then return v end
  local limited={}
  for k,value in pairs(v) do limited[k]=value end
  limited.capacity=v.capacity and math.min(v.capacity,available)
  limited.limit=v.limit and math.min(v.limit,available)
  local target=(v.target and v.target.valid and v.target.name) or (v.report and v.report.name) or v.job or v.kind
  limited.label=string.format('Keep the strategic reserve; send up to %d for %s (%s)',available,target,v.kind)
  return limited
end

local function wait_key(wire,brief,session_id,alarms)
  local choices={}
  for _,v in ipairs(wire) do choices[#choices+1]=v.id..' '..v.label end
  table.sort(choices)
  return table.concat({session_id or '',storage.fed_generation or 0,alarms or 0,brief,table.concat(choices,'\n')},'\n')
end

-- Long scouting starts at the polluted nests on Medium and above. Rotate
-- through them so no single nest holds the place; a nest already in the window
-- or without a stocked scout passes it to the next.
local function scent_origin(account,s,tick,priority,sighting,rules)
  if rules.difficulty=='easy' then return end
  local scented=budget.scent_origins(account,s,tick)
  for step=1,#scented do
    local slot=(account.scent_cursor+step-2)%#scented+1
    local e=scented[slot]
    if e~=priority and e~=sighting and brood.take_scout(e.nest) then
      account.scent_cursor=slot%#scented+1
      return e
    end
  end
end

-- Give a just-funded origin, a recent industry sighting and the next polluted
-- nest one place each in the normal four-nest window. The other places continue
-- rotating, and an unvisited origin gives no negative evidence about an
-- otherwise live promise.
local function origins(s,priority,tick,rules)
  local entries=priority and {priority} or {}
  -- An industry sighting is spent only on a draft that can offer its raid.
  local sighting
  if not rules.front_gate then sighting=origin_reports.take(s,tick) end
  if sighting and sighting~=priority then entries[#entries+1]=sighting end
  local scent=scent_origin(storage.fed_director,s,tick,priority,sighting,rules)
  if scent then entries[#entries+1]=scent end
  for _=1,math.min(4,#s.nests) do
    if #entries==4 then break end
    local e=s.nests[s.offer]
    s.offer=s.offer%#s.nests+1
    if e~=priority and e~=sighting and e~=scent then entries[#entries+1]=e end
  end
  for _,e in ipairs(entries) do engagements.touch(s,e.id) end
  return entries,sighting~=nil
end

-- Scouts hatch where long scouting starts: at the most polluted nest, otherwise
-- at the first nest of the origin window.
local function scout_nursery(s,tick)
  local e=budget.scent_origins(storage.fed_director,s,tick)[1] or s.nests[s.offer]
  return e and e.nest
end

function planner.scout_nursery(tick)
  return scout_nursery(engagements.state(),tick)
end

local function submit_wave(s,draft,link,tick,rules,memo)
  local brief=draft.brief
  local candidates={}
  local focus,available=limits(s,link,rules,tick)
  local found_focus,touches_focus=false,false
  for _,v in ipairs(draft.candidates) do
    if v.id=="wait" or (slot_open(v,rules) and eligible(s,v,rules,tick,memo)) then
      if contradicts(focus,v) then
        touches_focus=true
        link.last_constraint={tick=tick,plan=link.plan.reference,action=v.id,reason='competing-focus'}
      else
        local allowed=reserve_option(v,available)
        if available and allowed~=v then
          link.last_constraint={tick=tick,plan=link.plan.reference,action=v.id,reason='reserve',
            floor=link.plan.reserve_floor,available=available,offered=v.capacity or v.limit}
        end
        if allowed then candidates[#candidates+1]=allowed end
        -- The same goal offered from another member is the focus too.
        if focus and (v.id==focus.id or focus.pursuit and v.pursuit==focus.pursuit) then found_focus=true end
      end
    end
  end
  if touches_focus and not found_focus then table.insert(candidates,1,focus) end
  if #candidates<2 then return end
  if not link.savings and not (link.plan and link.plan.author=='mother-brain' and link.plan.expires>=tick) then
    for _,v in ipairs(draft.local_saves or {}) do
      if #candidates<8 and slot_open(v,rules) and storage.fed_director.credits<v.points then candidates[#candidates+1]=v end
    end
  end
  local developments=not draft.alarm and actions.brood_candidates(candidates,tick,rules) or {}
  local seen={}
  for _,v in ipairs(candidates) do seen[v.id]=true end
  for _,v in ipairs(developments) do
    if #candidates<8 and not seen[v.id] and slot_open(v,rules) and reserve_option(v,available) and eligible(s,v,rules,tick,memo) then candidates[#candidates+1]=v;seen[v.id]=true end
  end
  local using_plan
  local recommended={}
  local present={}
  for _,v in ipairs(candidates) do
    if v.nest then present[contacts.sector(v.nest.position)]=true end
    for _,leg in ipairs(v.legs or {}) do present[contacts.sector(leg.nest.position)]=true end
  end
  if not draft.alarm and link.plan and link.plan.expires>=tick and (available or present[link.plan.sector]) then
    local intent=link.plan.id
    if intent=='test-route' or intent=='verify-supply' then
      local supply_check=intent=='verify-supply'
      intent=nil
      for _,v in ipairs(candidates) do
        local plan=link.plan
        if v.nest and contacts.sector(v.nest.position)==plan.sector and (not plan.origin or v.nest.unit_number==plan.origin) then
          local same_goal=v.contact_id==plan.goal or (v.target and v.target.valid and v.target.unit_number==plan.goal)
          if plan.stage=='exploit' and same_goal and ((supply_check and (v.kind=='lead' or v.kind=='objective')) or
              (v.kind=='lead' and v.approach)) then
            intent=(supply_check and 'Follow up the observed outage using ' or 'Advance on the scout-confirmed route using ')..v.id
            recommended[v.id]=true
          elseif plan.stage=='recon' and same_goal and v.kind==(supply_check and 'survey' or 'probe') then
            intent=(supply_check and 'Verify the reported interruption using ' or 'Test the alternative approach using ')..v.id
            recommended[v.id]=true
          end
        end
      end
    elseif intent:match('^mass:') then
      intent=seen[intent] and intent or nil
      if intent then recommended[intent]=true;intent="Concentrate the available groups on the observed flank using "..intent end
    elseif intent:sub(1,6)=="focus:" then
      local target_id=intent:sub(7)
      intent=nil
      for _,v in ipairs(candidates) do
        if v.nest and contacts.sector(v.nest.position)==link.plan.sector and ((v.target and v.target.valid and tostring(v.target.unit_number)==target_id) or
            (v.report and tostring(v.report.unit_number)==target_id)) then
          intent="Favor "..v.id.." if still viable"
          recommended[v.id]=true
        end
      end
    elseif intent=='pressure' or intent=='reserve' or intent:match('^save') then
      for _,v in ipairs(candidates) do
        local here=v.nest and contacts.sector(v.nest.position)==link.plan.sector
        for _,leg in ipairs(v.legs or {}) do here=here or contacts.sector(leg.nest.position)==link.plan.sector end
        if (intent=='reserve' and (available or v.id=='wait')) or (here and (v.kind=='objective' or v.kind=='lead' or v.kind=='joint') and intent~='reserve') then
          recommended[v.id]=true
        end
      end
    end
    if intent then
      using_plan=link.plan
      if available and intent=='reserve' then intent=string.format('reserve %d credits; up to %d discretionary credits',link.plan.reserve_floor,available) end
      brief="Strategic intent: "..intent..". "..brief
    end
  end
  local wire={}
  local fronts,labels=strategy.fronts(candidates)
  local mixed=false
  local observed
  for i,v in ipairs(candidates) do
    local origin=v.nest and v.kind~="joint" and contacts.sector(v.nest.position)
    if v.kind=="joint" then
      mixed=true
      brief=brief.." "..joint.brief(v,rules)
    end
    if origin and origin~=draft.sector then mixed=true end
    if not observed and v.front and v.front:find('|',1,true) then
      observed=v.id.." "..contacts.brief(v.front)
    end
    local location=origin and (" @"..origin:sub(8)) or ""
    wire[i]={id=v.id,label=(labels[v.id] and labels[v.id].." " or "")..v.label..location..(v.front and " "..contacts.brief(v.front) or "")}
  end
  if observed then brief=brief.." Observed for "..observed.."." end
  local key=wait_key(wire,brief,link.session,s.alarms)
  local waits=s.liquid_waits or {}
  for i=#waits,1,-1 do
    if tick>=waits[i].expires then table.remove(waits,i)
    elseif waits[i].key==key then count_reason(review_window(s,tick),"explicit_hold");return end
  end
  local request=session.request("operation","front",storage.fed_generation,tick,180,brief,wire,
      mixed and "multi-front" or draft.sector,nil,nil,not mixed and candidates[1].front or nil,fronts)
  if request then
    local review=review_window(s,tick)
    review.menus=review.menus+1
    local raid,lead,joint_offer=false,false,false
    for _,v in ipairs(candidates) do
      raid=raid or v.kind=="objective"
      lead=lead or v.kind=="lead"
      if v.kind=="lead" then funnel.count("leads_offered",1,"lead") end
      if v.kind=="escort" then funnel.count("escorts_offered",1,"escort") end
      joint_offer=joint_offer or v.kind=="joint"
    end
    if raid then count_reason(review,"menus_with_raid") end
    if lead then count_reason(review,"menus_with_lead") end
    if joint_offer then count_reason(review,"menus_with_joint") end
    if draft.alarm then count_reason(review,"emergency_defense") end
    s.proposed=candidates
    s.proposed_wait_key=key
    s.proposed_alarm=draft.alarm
    s.proposed_order={order=request,plan=using_plan and using_plan.reference,
      source=using_plan and using_plan.author or operations_model(link),intent=using_plan and using_plan.id,
      stage=using_plan and using_plan.stage,recommended=recommended}
  end
end

local function defend_now(s,list,link,alarm,tick,rules)
  local full=list[1]
  local n,burst=full.capacity,alarm.burst
  local a,b=alarm.nest.position,alarm.attacker.position
  local distance=math.floor(math.sqrt((a.x-b.x)^2+(a.y-b.y)^2))
  local brief=string.format("Protect this nest from the attacker. %d hits, %d damage in %d ticks; nest has %d HP. %d available defenders. %s is %d tiles away with %d HP.",
    burst.hits,math.ceil(burst.damage),alarm.tick-burst.started,math.ceil(burst.remaining),full.defended_nest and 0 or n,
    alarm.attacker.name:sub(1,48),distance,math.ceil(alarm.attacker.health))
  if burst.damage_since_wait then
    brief=brief..string.format(" Since holding reserves, the nest took %d more damage.",math.ceil(burst.damage_since_wait))
  end
  if full.defended_nest then
    brief=brief..string.format(" Nearby nest #%d also sees the attacker and can spare %d defenders.",full.nest.unit_number,n)
  else
    full.label=string.format("Deploy %d defenders now to stop the attacker hitting this nest.",n)
  end
  if not full.defended_nest and n>=2 then
    local partial=math.ceil(n/2)
    list[#list+1]={id="screen:"..full.nest.unit_number..":"..full.target.unit_number,
      label=string.format("Engage with %d defenders now and keep %d more in reserve.",partial,n-partial),
      kind="defend",nest=full.nest,target=full.target,capacity=partial}
  end
  list[#list+1]={id="wait",label="Hold the entire reserve while the attacker remains unchallenged."}
  submit_wave(s,{brief=brief,candidates=list,sector=contacts.sector(alarm.nest.position),alarm=burst},link,tick,rules)
end

-- No entities, commands, or credits are committed while d1 is considering a wave.
-- The class tells the game thread which ledger books the party.
local function launched(id,count,class)
  if not id then return end
  session.applied("operation")
  return id,count,class
end

function planner.model_operation(offer,tick,options,gate)
  local s=engagements.state()
  if gate and tick%60==0 then count_reason(review_window(s,tick),gate) end
  local link=storage.fed_link
  directives.refresh(link,tick,storage.fed_generation,engagements.has_alarm(tick))
  local planning=link.pending and link.pending['plan:front']
  local plan_request=planning and planning.request
  local plan=session.take("plan","front",tick)
  if plan and link.plan_sector and not (link.plan and link.plan.stage) then
    local subject=link.plan_purchases and link.plan_purchases[plan]
    if subject and subject.source=='brood' then
      if actions.purchase(subject,tick,front_offer(offer)) then
        session.applied("plan")
        directives.accept(link,plan,storage.fed_generation,tick,link.plan_sector,nil,'mother-brain',plan_request)
        offer.recruit_limit=math.min(offer.recruit_limit,storage.fed_director.credits)
        -- An empty bank gates fronts; reconnaissance and a waiting plan stay.
        if offer.recruit_limit==0 then offer.front_gate,offer.free_fronts=offer.front_gate or 'no_credits',0 end
      end
    elseif not (plan=='test-route' or plan=='verify-supply') or (subject and subject.condition and
        offer and tick<subject.deadline and not engagements.has_alarm(tick) and eligible(s,subject.condition,offer,tick)) then
      directives.accept(link,plan,storage.fed_generation,tick,subject and subject.area or link.plan_sector,subject,'mother-brain',plan_request)
      session.applied("plan")
    end
    link.plan_purchases=nil
  end
  if s.joint then
    local id,count=joint.advance(s,front_offer(offer),tick)
    if id then return id,count,'front' end
    return
  end
  local chosen=session.take("operation","front",tick)
  if chosen then
    local snapshot=s.proposed
    local key=s.proposed_wait_key
    local alarm=s.proposed_alarm
    local order=s.proposed_order
    if order then order.followed=order.recommended and order.recommended[chosen]==true;order.recommended=nil end
    s.proposed_order=nil
    s.proposed,s.proposed_wait_key,s.proposed_alarm=nil,nil,nil
    -- A chosen reconnaissance option that does not launch is counted by its
    -- kind, whatever stopped it; a trail holds its origin's trail offers.
    local recon_chosen
    for _,v in ipairs(snapshot or {}) do
      if v.id==chosen and kinds.is_recon(v.kind) then recon_chosen=v end
    end
    local function unlaunched()
      funnel.count("recon_unlaunched",1,recon_chosen.kind)
      intelligence.trail_unlaunched(s,recon_chosen,tick)
    end
    if not offer or not snapshot then
      if recon_chosen then unlaunched() end
      return
    end
    if chosen=='wait' then
      session.applied("operation")
      if alarm then alarm.held_at_damage=alarm.damage end
      if key then
        local waits=s.liquid_waits or {}
        if #waits>=12 then table.remove(waits,1) end
        waits[#waits+1]={key=key,expires=tick+600}
        s.liquid_waits=waits
      end
      return
    end
    local focus,available=limits(s,link,offer,tick)
    local lead_chosen=false
    local function apply()
      for _,original in ipairs(snapshot) do
        local v=original
        if v.id==chosen then
          if v.kind=='lead' then
            funnel.count("leads_chosen",1,"lead")
            lead_chosen=true
          end
          if not slot_open(v,offer) then return end
          if contradicts(focus,v) then
            link.last_constraint={tick=tick,plan=link.plan.reference,action=v.id,reason='competing-focus',stale=true}
            return
          end
          v=reserve_option(v,available)
          if not v then return end
          if available and v.kind~='defend' then offer.recruit_limit=math.min(offer.recruit_limit,available) end
          if order and (available and v.kind~='defend' or focus and v.id==focus.id) then
            order.plan,order.source,order.intent=link.plan.reference,link.plan.author,link.plan.id
            order.followed=not link.plan.stage or order.followed
          end
        end
        if v.id==chosen and v.kind=='save' then
          local account=storage.fed_director
          if link.plan and link.plan.author=='mother-brain' and link.plan.expires>=tick then return end
          local current=not v.source or (contacts.is_nest(v.source.nest) and v.source.nest.active and contacts.is_objective(v.source.target)
            and contacts.at_nest(v.source.nest,v.source.target))
          if current and account.credits<v.points and (offer.bank_room or offer.saving_limit or 0)>=v.points then
            directives.accept(link,v.id,storage.fed_generation,tick,v.area,v.source,operations_model(link),order and order.order)
            session.applied('operation')
          end
          return
        end
        if v.id==chosen and v.kind=="joint" then
          if order then order.selected=chosen end
          local id,count=joint.accept(s,v,offer,tick,order)
          if id then
            session.cancel("plan","front")
            link.plan_purchases,s.awaiting_plan=nil,nil
          end
          return launched(id,count,'front')
        end
        if v.id==chosen and v.source=='scouts' then
          if brood.choose_scouts(v.nest,tick,offer) then session.applied("operation") end
          return
        end
        if v.id==chosen and v.source=='brood' and eligible(s,v,offer,tick) then
          if actions.purchase(v,tick,offer) then session.applied("operation") end
          return
        end
        if v.id==chosen and v.id~='wait' and eligible(s,v,offer,tick) then
          if v.kind=='objective' and v.cover_band~=nil and contacts.at_nest(v.nest,v.target) then
            local front,risk,guns,approach=contacts.front_key(v.nest,v.target)
            local rank,purpose=target_purpose.observe(v.target,v.nest)
            local changed_purpose=v.purpose~=nil and v.purpose~=purpose
            if changed_purpose or front~=v.front or cover_band(guns,approach,front)~=v.cover_band or
                math.min(6,approach or 0)~=math.min(6,v.approach_guns or 0) then
              link.last_constraint={tick=tick,action=v.id,reason=changed_purpose and 'changed-purpose' or 'changed-cover',stale=true}
              if not original.reconsidered then
                original.purpose_rank,original.purpose=rank,purpose
                describe_raid(original,front,risk,guns,approach)
                original.reconsidered=true
                submit_wave(s,{brief='Observed conditions changed. Reconsider the raid, another mission, or hold.',
                  sector=contacts.sector(v.nest.position),candidates=snapshot},link,tick,offer)
              end
              return
            end
          end
          local function dispatch(id,count)
            if id and order then
              order.selected=chosen
              local target=v.target and v.target.valid and v.target or v.report
              local can_plan=not alarm and (not link.plan or link.plan.expires<tick or (link.plan.author~='mother-brain' and not link.plan.stage))
              if can_plan and (v.kind=='probe' or v.kind=='survey') and v.contact_id then
                local intent=v.kind=='survey' and 'verify-supply' or 'test-route'
                directives.accept(link,intent,storage.fed_generation,tick,contacts.sector(v.nest.position),
                  {goal=v.contact_id,origin=v.nest.unit_number},operations_model(link),order.order)
                order.plan,order.intent,order.stage,order.followed=order.order,intent,'recon',true
              elseif can_plan and target and v.kind~='defend' then
                directives.accept(link,'focus:'..target.unit_number,storage.fed_generation,tick,contacts.sector(v.nest.position),nil,operations_model(link),order.order)
              end
              session.assign(id,order,tick,v.front)
            end
            return launched(id,count,slot_class(v))
          end
          if v.kind=='colony' then return dispatch(colonies.launch(v,offer,tick)) end
          offer.garrison=(offer.reserve and 3 or 2)+colonies.garrison(v.nest)
          if v.source=='intel' then
            local id,count=missions.launch(s,v,offer,tick)
            if id then assault.launched(s,v,id,count) end
            return dispatch(id,count)
          end
          local defense=v.kind=="defend"
          if v.capacity then
            offer.recruit_limit=math.min(offer.recruit_limit,v.capacity)
            if not defense and v.capacity>6 and offer.recruit_limit<math.ceil(v.capacity*.75) then return end
          end
          local protected=v.defended_nest and (3+colonies.garrison(v.nest))
          local id,count=engagements.launch(s,offer,tick,v.nest,v.target,v.kind,true,v.capacity,protected)
          if id and defense then s.alarm=nil end
          return dispatch(id,count)
        end
      end
    end
    local id,count,class=apply()
    -- A chosen lead that does not launch is counted, whatever stopped it.
    if lead_chosen and not id then funnel.count("leads_unlaunched",1,"lead") end
    if recon_chosen and not id then unlaunched() end
    return id,count,class
  end
  local draft=s.awaiting_plan
  if draft then
    if not offer or draft.generation~=storage.fed_generation or draft.session~=link.session then
      s.awaiting_plan=nil
    elseif plan or tick>=draft.deadline then
      s.awaiting_plan=nil
      submit_wave(s,draft,link,tick,offer)
    end
    return
  end
  -- Assaults gather, get ready and are followed on the planner's minute;
  -- a base may start one after the draft below has seen its leads.
  if tick%60==0 and offer then
    assault.update(s,tick,offer,scout_nursery(s,tick))
    assault.consider(s,tick,offer)
  end
  if tick%60~=0 or not offer or not link.roles or link.roles.operation~="ready" then return end
  local pending=link.pending["operation:front"]
  if pending and pending.expires>=tick then return end
  local list={}
  local fronts=not offer.front_gate
  if fronts and offer.reserve and engagements.has_alarm(tick) then
    local alarm=s.alarm
    local capacity=recruitment.capacity(alarm.nest,offer.recruit_limit,1,alarm.attacker)
    opportunity(list,s,alarm.nest,alarm.attacker,"defend",capacity,tick)
    if capacity==0 and alarm.burst and alarm.burst.hits>=2 and engagements.target_available(s,alarm.attacker) then
      list[1]=relief_candidate(s,alarm,offer)
    end
    if list[1] and alarm.burst and alarm.burst.hits>=2 then
      defend_now(s,list,link,alarm,tick,offer)
      return
    end
  end
  local raids,leads,recon,trails,building,nursery={},{},{},{},{},{}
  local memo=intelligence.draft_memo()
  local raiding=fronts and not offer.defense_only
  local review=review_window(s,tick)
  review.scans=review.scans+1
  if offer.defense_only then count_reason(review,"defense_only") end
  if #s.nests==0 then count_reason(review,"no_registered_origin") end
  local nurseries={}
  local stock={}
  local forecast=offer
  local watching=link.savings
  if watching and watching.review and tick-watching.review>=1800 then
    link.savings,watching=nil,nil
  end
  local priority
  if watching and watching.source then
    local n,t=watching.source.nest,watching.source.target
    local slot=contacts.is_nest(n) and s.index[n.unit_number]
    if not slot or s.nests[slot].nest~=n or not n.active or not contacts.is_objective(t)
        or not contacts.at_nest(n,t) then
      link.savings,watching=nil,nil
    elseif storage.fed_director.credits>=watching.points then priority=s.nests[slot] end
  end
  local pool_enabled=(offer.free_fronts or 0)>=2 and (offer.saving_limit or 0)>6
  local observed_origin
  if (offer.saving_limit or 0)>offer.recruit_limit then
    forecast={}
    for k,v in pairs(offer) do forecast[k]=v end
    forecast.recruit_limit=offer.saving_limit
  end
  local window=s.nests[s.offer]
  local hatchery=scout_nursery(s,tick)
  -- What a nest can send now: recruits for fronts, and scouts.
  local spares={}
  local function spare(nest)
    local row=spares[nest.unit_number]
    if not row then
      local garrison=(offer.reserve and 3 or 2)+colonies.garrison(nest)
      local capacity=recruitment.capacity(nest,offer.recruit_limit,garrison)
      -- A scout is paid from recon credits, so it needs one spare unit whatever the bank holds.
      row={capacity=capacity,scouts=offer.recon_open and (capacity>0 and capacity or recruitment.capacity(nest,1,garrison)) or 0}
      spares[nest.unit_number]=row
    end
    return row.capacity,row.scouts
  end
  -- Members of one base offer their base's missions under one identity.
  local offered_intel={}
  local checked_colonies={}
  local function colony_offers(nest)
    local id=nest.unit_number
    if checked_colonies[id] then return end
    checked_colonies[id]=true
    for _,spec in ipairs(colonies.propose(s,nest,tick,offer)) do
      if eligible(s,spec,offer,tick,memo) then building[#building+1]=spec end
    end
  end
  if not offer.defense_only or offer.model_missions then
    local entries,reported=origins(s,priority,tick,offer)
    if reported then count_reason(review,"recent_industry_sighting") end
    for _,e in ipairs(entries) do
      if contacts.is_nest(e.nest) and e.nest.active and not e.nest.surface.peaceful_mode and not e.nest.surface.no_enemies_mode then
        local area=contacts.sector(e.nest.position)
        if raiding and watching and watching.source and watching.source.nest==e.nest then
          observed_origin=e.nest
        end
        local capacity=spare(e.nest)
        if raiding and colonies.raid_allowed(e.nest,tick,offer) then
            local local_targets=contacts.model_targets(e.nest,tick)
            review.origins=review.origins+1
            review.seen=review.seen+#local_targets
            if #local_targets==0 then count_reason(review,"no_local_objective") end
            local recorded=false
            for rank,v in ipairs(local_targets) do
              if not recovery.open(s,v.entity,tick) then count_reason(review,"local_recovery")
              elseif not intelligence.raid_allowed(s,e.nest,v.entity,tick,offer) then count_reason(review,"adverse_front_history")
              else
                local previous=#raids
                local strength,selected=capacity,nil
                if front_recruits.enabled(forecast) then
                  strength,selected=front_recruits.capacity(s,e.nest,v.entity,tick,forecast,stock,v.front)
                elseif forecast~=offer then
                  strength=recruitment.capacity(e.nest,forecast.recruit_limit,(offer.reserve and 3 or 2)+colonies.garrison(e.nest))
                end
                local reason=opportunity(raids,s,e.nest,v.entity,"objective",math.min(strength,offer.recruit_limit),tick)
                if reason then count_reason(review,reason) end
                if #raids>previous then
                  review.candidate=review.candidate+1
                  local raid=raids[#raids]
                  raid.rank,raid.front,raid.ready,raid.area,raid.risk=rank,v.front,strength,area,v.risk
                  raid.guns=v.guns
                  raid.purpose_rank,raid.purpose=v.purpose_rank,v.purpose
                  -- Keep role and observed cover in the first 40 bytes when the UDP budget compacts a menu.
                  describe_raid(raid,v.front,v.risk,v.guns,v.approach_guns)
                  local book=bases.book(s,e.nest)
                  local effect=offer.experience and industry_survey.history(book,v.entity,tick)
                  if effect then raid.label=raid.label..' '..effect end
                  local opening=offer.experience and intelligence.opening_history(book,v.entity.position,tick)
                  if opening then raid.label=raid.label..' '..opening end
                  local losses=offer.experience and strategy.loss_pattern(contacts.sector(v.entity.position),v.front,tick)
                  if losses then raid.label=raid.label..' '..losses end
                  if pool_enabled and not recorded and selected and #selected>0 then
                    mobilization.observe(link,e.nest,v.entity,selected,tick,storage.fed_generation,v.front)
                    recorded=true
                  end
                elseif strength==0 and not nurseries[e.nest.unit_number] then
                  local place={kind='objective',nest=e.nest,target=v.entity,front=v.front}
                  local orders=actions.brood_candidates({place},tick,offer)
                  for _,order in ipairs(orders) do nursery[#nursery+1]=order end
                  if #orders>0 then nurseries[e.nest.unit_number]=true end
                end
              end
            end
        elseif raiding then count_reason(review,"origin_unavailable") end
        -- A base mission leaves from whichever member can send it, so every
        -- origin asks its base.
        do
          for _,spec in ipairs(intelligence.propose(s,e.nest,tick,offer,memo)) do
            local first=not offered_intel[spec.id]
            offered_intel[spec.id]=true
            if first and slot_open(spec,offer) and eligible(s,spec,offer,tick,memo) then
              -- A mission drawn from base knowledge can leave from another member.
              local _,origin_scouts=spare(spec.nest)
              -- A lead is a full raid: it takes the normal raid capacity, and
              -- more than six gather at a muster point first.
              if spec.kind=='lead' and engagements.goal_available(s,spec.contact_id) then
                local count,refusal=front_recruits.lead_capacity(s,spec,tick,offer,stock)
                if count>0 then spec.capacity,spec.limit=count,count
                else count_reason(review,refusal and 'lead_'..refusal or 'lead_no_capacity') end
                local gathered=count>0 and assault.of(s,spec.nest)
                if gathered then
                  spec.assault=true
                  spec.label=string.format("Assault with %d on reported %s (%s) at %d,%d, the weakest seen approach (%d seen guns); confirm on arrival",
                    count,spec.report.name,spec.purpose or spec.report.type,math.floor(spec.report.position.x),
                    math.floor(spec.report.position.y),gathered.exposure)
                elseif spec.report and count>6 then
                  spec.label=string.format("Muster %d for reported %s (%s) at %d,%d; confirm on arrival",count,
                    spec.report.name,spec.purpose or spec.report.type,math.floor(spec.report.position.x),math.floor(spec.report.position.y))
                end
              end
              if slot_class(spec)=='recon' then
                -- A trail or an escort carries the stocked scout its proposal
                -- required; other reconnaissance a stocked scout or a spare unit.
                if kinds.follows_trail(spec.kind) then trails[#trails+1]=spec
                elseif origin_scouts>0 or brood.take_scout(spec.nest) then recon[#recon+1]=spec end
              elseif spec.capacity then leads[#leads+1]=spec
              elseif spec.report and not nurseries[spec.nest.unit_number] then
                local orders=actions.brood_candidates({spec},tick,offer)
                for _,order in ipairs(orders) do nursery[#nursery+1]=order end
                if #orders>0 then nurseries[spec.nest.unit_number]=true end
              end
            end
          end
        end
        if fronts then colony_offers(e.nest) end
      else count_reason(review,"inactive_origin") end
    end
    if fronts and offer.model_missions and (offer.difficulty=="hard" or offer.difficulty=="nightmare") then
      for _=1,2 do
        local nest=colonies.next_origin(tick)
        if nest then colony_offers(nest) end
      end
    end
  end
  -- Breeding scouts needs neither a free front nor a recon slot.
  local scouts=brood.scout_option(hatchery,tick,offer)
  local joint_legs
  if pool_enabled then
    offer.mobilizable,offer.mobilized_fronts,joint_legs=mobilization.capacity(link,offer,tick,storage.fed_generation)
  else
    offer.mobilizable,offer.mobilized_fronts=0,0
  end
  if watching then
    directives.reconcile(link,offer,raids,observed_origin,tick,storage.fed_generation)
    if link.savings and storage.fed_director.credits>=watching.points and #list==0 then
      for _,raid in ipairs(raids) do
        local source=watching.source
        if watching.multiple or (raid.area==watching.area and raid.ready>=watching.points and
            (not source or (raid.nest==source.nest and raid.target==source.target))) then
          list[1]=raid
          break
        end
      end
    end
  end
  -- Fronts come first, then one place for reconnaissance, then building and
  -- nursery while room remains. A trail or an escort takes the reconnaissance
  -- place while one is available: short scouts never reach a distant factory.
  -- Rotate competing missions inside each pool on subsequent drafts so a
  -- permanent easy target cannot hide every other opportunity.
  table.sort(raids,function(a,b)
    if a.rank~=b.rank then return a.rank<b.rank end
    if a.risk~=b.risk then return (a.risk or 999)<(b.risk or 999) end
    if a.purpose_rank~=b.purpose_rank then return (a.purpose_rank or 0)>(b.purpose_rank or 0) end
    return a.nest.unit_number<b.nest.unit_number
  end)
  local round=1
  if window then
    round=(window.draft_round or 0)+1
    window.draft_round=round
  end
  local function draw(pools,size)
    for pass=1,3 do
      for _,pool in ipairs(pools) do
        if pass<=#pool and #list<size then
          local pick=pool[(round+pass-2)%#pool+1]
          local duplicate=false
          for _,existing in ipairs(list) do if existing.id==pick.id then duplicate=true break end end
          if not duplicate then list[#list+1]=pick end
        end
      end
    end
  end
  -- A focus takes its pool's place, so the second front place still comes from the other pool first.
  local fronts_order={raids,leads}
  for _,pool in ipairs{raids,leads} do
    for _,v in ipairs(pool) do
      if #list==0 and focused(link,v,tick) then
        list[1]=v
        if pool==raids then fronts_order={leads,raids} end
      end
    end
  end
  draw(fronts_order,2)
  draw({#trails>0 and trails or recon},#list+1)
  draw({building,nursery},3)
  if joint_legs and not engagements.has_alarm(tick) then
    local single=false
    for _,v in ipairs(list) do if v.kind=="objective" then single=true break end end
    if not single then
      local leg=joint_legs[1]
      opportunity(list,s,leg.nest,leg.target,"objective",leg.count,tick)
    end
    list[#list+1]=joint.option(joint_legs)
  end
  if pool_enabled and #raids>0 and not engagements.has_alarm(tick) then
    local anchor
    for _,v in ipairs(raids) do
      if (v.ready or 0)>=offer.saving_limit and (not anchor or (v.risk or 999)<(anchor.risk or 999)) then anchor=v end
    end
    local legs=anchor and mobilization.concentrate(anchor,s,offer,tick,stock)
    if legs then list[#list+1]=joint.option(legs) end
  end
  -- A scout or colony offer can occupy the remaining draft slots. Give the models a
  -- same-nest comparison when two different facilities are both visible and viable.
  local primary,offered=nil,{}
  for _,v in ipairs(list) do
    offered[v.id]=true
    if not primary and v.kind=='objective' and v.target and contacts.role(v.target.type)~='defense' then
      primary=v
    end
  end
  local comparable=false
  if primary then
    local alternative
    for _,v in ipairs(raids) do
      if v.nest==primary.nest and v.target~=primary.target and contacts.role(v.target.type)~='defense' then
        comparable=true
        if not alternative then alternative=v end
        if v.purpose_rank~=primary.purpose_rank then alternative=v;break end
      end
    end
    if alternative and not offered[alternative.id] then list[#list+1]=alternative end
  end
  -- Scout breeding follows the drafted missions, right before wait, while
  -- the menu stays within the host's eight options.
  if scouts and #list<=6 then list[#list+1]={id=scouts.id,label=scouts.label,source='scouts',kind='brood',nest=hatchery} end
  if #list==0 then return end
  local first=list[1]
  local area=contacts.sector(first.nest.position)
  list[#list+1]={id="wait",label="Hold units at nests"}
  draft={brief="Choose one feasible mission or hold reserves. Difficulty "..options.difficulty..".",
    candidates=list,sector=area,session=link.session,generation=storage.fed_generation,deadline=tick+45}
  if comparable then draft.brief=draft.brief..' Prefer exposed targets. At similar risk, prioritize power, then observed weapons, ammunition and turret fuel.' end
  local bank=storage.fed_director and storage.fed_director.credits or offer.recruit_limit
  local threshold,origin=directives.threshold(bank,list,offer,area)
  local multiple=offer.mobilized_fronts>=2 and offer.mobilizable>math.max(bank,offer.saving_limit or 0) and offer.mobilizable
  local local_saves={}
  if not watching and not engagements.has_alarm(tick) then
    if threshold then
      local_saves[#local_saves+1]={kind='save',id='save:'..threshold,points=threshold,area=area,
        source={nest=origin.nest,target=origin.target},label='Save '..threshold..' wave credits for a larger verified group; review once funded'}
    end
    if multiple then
      local_saves[#local_saves+1]={kind='save',id='save-fronts:'..multiple,points=multiple,area=area,
        label='Bank '..multiple..' credits to attack '..offer.mobilized_fronts..' confirmed fronts together'}
    end
  end
  draft.local_saves=local_saves
  -- Only a draft that offers a front needs a front plan or may release funded savings.
  local offers_front=false
  for _,v in ipairs(list) do offers_front=offers_front or held_front(v) end
  if offers_front and options.brain~="off" and directives.due(link,storage.fed_director,list,offer,area,tick,storage.fed_generation) then
    local front_list,front_labels,descriptions,reps=strategy.fronts(list)
    local description=string.format("Budget %d. Ready %d.",bank,offer.recruit_limit)
    local evidence,grid,panels=strategy.compare(reps,s,tick,options.experience,options.images)
    local intents={{id="pressure",label="Favor a visible objective"},{id="reserve",label="Hold at least half the bank for 600 ticks; keep six discretionary credits at most. Emergency defense is exempt."}}
    local offered={}
    local purchases={}
    for _,v in ipairs(list) do
      if v.legs and v.legs[1].concentrated then
        intents[#intents+1]={id=v.id,label=v.label}
        purchases[v.id]={area=contacts.sector(v.nest.position),focus=v}
      end
    end
    if threshold then
      local id='save:'..threshold
      intents[#intents+1]={id=id,label='Save for '..threshold..' points and a ready group; ask again then'}
      purchases[id]={nest=origin.nest,target=origin.target}
    end
    if multiple then
      intents[#intents+1]={id='save-fronts:'..offer.mobilizable,
        label=string.format('Bank %d credits for %d observed fronts; reassess when funded.',offer.mobilizable,offer.mobilized_fronts)}
    end
    for _,v in ipairs(list) do
      if (v.kind=='probe' or v.kind=='survey') and not offered[v.kind] and #intents<8 then
        local survey=v.kind=='survey'
        local id=survey and 'verify-supply' or 'test-route'
        intents[#intents+1]={id=id,label=survey and 'Hold reserve; release on witnessed factory outage or cancel on timeout.' or
          'Hold reserve while one scout tests the route; advance only after a confirmed opening.'}
        purchases[id]={area=contacts.sector(v.nest.position),origin=v.nest.unit_number,goal=v.contact_id,
          condition=v,deadline=tick+1800}
        offered[v.kind]=true
      end
      local target=v.target and v.target.valid and v.target or v.report
      if target and (v.kind=='objective' or v.kind=='lead') and not offered[target.unit_number] and #intents<8 then
        local id='focus:'..target.unit_number
        intents[#intents+1]={id=id,label=(front_labels[v.id] or '')..' '..v.label}
        purchases[id]={area=contacts.sector(v.nest.position),focus=v}
        offered[target.unit_number]=true
      end
    end
    for _,v in ipairs(list) do
      if v.source=='brood' and #intents<7 then
        intents[#intents+1]={id=v.id,label=v.label}
        purchases[v.id]=v
      end
    end
    for _,v in ipairs(actions.brood_candidates(list,tick,offer)) do
      if #intents>=7 then break end
      if not purchases[v.id] then
        intents[#intents+1]={id=v.id,label=v.label}
        purchases[v.id]=v
      end
    end
    if session.request("plan","front",storage.fed_generation,tick,1800,description,intents,area,grid,evidence,first.front,front_list,panels,descriptions) then
      directives.sent(link,list,area,tick,storage.fed_generation,offer)
      link.plan_sector,link.plan_purchases=area,purchases
      s.awaiting_plan=draft
      return
    end
  end
  if offers_front and link.savings and bank>=link.savings.points and options.brain=='off' then
    link.savings=nil
  end
  submit_wave(s,draft,link,tick,offer,memo)
end

function planner.try_operation(rules, tick)
  local s = engagements.state()
  if rules.recruit_limit < 1 then return end
  if rules.reserve and engagements.has_alarm(tick) then
    local a = s.alarm
    local id, count = engagements.launch(s,rules,tick,a.nest,a.attacker,"defend")
    if id then s.alarm=nil return id,count end
  end
  if rules.defense_only then return end
  for _=1,math.min(4,#s.nests) do
    local e = s.nests[s.offer]
    s.offer = s.offer%#s.nests+1
    if contacts.is_nest(e.nest) and e.nest.active and not e.nest.surface.peaceful_mode and not e.nest.surface.no_enemies_mode then
      -- Wave and observation cursors can diverge during cooldowns. Refresh
      -- these at most four origins to keep a busy world from starving a front.
      e.targets = contacts.structures(e.nest,tick)
      for _, t in ipairs(e.targets) do
        local id, count = engagements.launch(s,rules,tick,e.nest,t.entity,"objective")
        if id then return id,count end
      end
    end
  end
end

return planner
