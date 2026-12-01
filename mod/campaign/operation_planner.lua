local contacts = require("field.contact_map")
local recruitment = require("field.recruitment")
local engagements = require("field.engagements")
local session = require("inference.map_session")
local intelligence = require("field.intelligence")
local missions = require("field.missions")
local colonies = require("campaign.colonies")
local strategy = require("campaign.strategy_brief")
local directives=require("campaign.directives")
local actions=require("campaign.strategy_actions")
local kinds=require("campaign.mission_kinds")
local budget=require("campaign.wave_budget")
local brood=require("campaign.brood")
local planner = {}

local origin_reports=require('field.origin_reports')
local funnel=require('field.funnel')

-- Every attack is a commanded wave (spec 5.2.12). The planner offers
-- defense, reconnaissance, colony jobs and brood purchases; it never
-- recruits idle units for an attack.

-- Keep only aggregate counts. Targets, routes and entity references never enter this history.
local function review_window(s,tick)
  local start=tick-tick%600
  local rows=s.raid_reviews
  if not rows then rows={};s.raid_reviews=rows end
  local row=rows[#rows]
  if not row or row.start_tick~=start then
    if #rows==12 then table.remove(rows,1) end
    row={start_tick=start,scans=0,menus=0}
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

-- Reconnaissance has its own slots. Defense, colony jobs and brood purchases
-- are fronts. Scout breeding is paid from recon credits and takes no slot.
local function slot_class(v)
  if v.source=='scouts' then return 'none' end
  return kinds.is_recon(v.kind) and 'recon' or 'front'
end

local function slot_open(v,offer)
  local class=slot_class(v)
  if class=='recon' then return offer.recon_open==true end
  return class=='none' or not offer.front_gate
end

-- A front option a plan can weigh: not reconnaissance, wait or defense.
local function planned_front(v)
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

-- The nest's own defense against an attacker at the nest.
local function defense(list,s,nest,target,capacity)
  if not contacts.is_nest(nest) or not nest.active or nest.surface.peaceful_mode or capacity<1
      or not engagements.target_available(s,target) or not contacts.at_nest(nest,target) then return end
  local p,q=nest.position,target.position
  local distance=math.floor(math.sqrt((p.x-q.x)^2+(p.y-q.y)^2))
  list[#list+1]={id="defend:"..nest.unit_number..":"..target.unit_number,
    label=string.format("defend: %s, %d tiles, observed %d HP, %d units",target.name:sub(1,48),distance,math.ceil(target.health),capacity),
    kind="defend",nest=nest,target=target,capacity=capacity}
end

-- A draft passes its memo (intelligence.draft_memo) for base knowledge.
local function eligible(s,v,rules,tick,memo)
  if not rules or not contacts.is_nest(v.nest) or not v.nest.active or v.nest.surface.peaceful_mode
    or v.nest.surface.no_enemies_mode then return false end
  if v.source=='scouts' then return brood.scout_option(v.nest,tick,rules)~=nil end
  if v.source=='brood' then return actions.current(v,tick,rules) end
  if v.kind=='colony' then return colonies.valid(v,tick,rules) end
  if v.source=='intel' then
    if not rules.model_missions then return false end
    return intelligence.eligible(s,v,tick,rules,memo)
  end
  if v.kind~='defend' or not v.target or not v.target.valid or not engagements.target_available(s,v.target) then return false end
  if v.defended_nest then
    return rules.reserve and engagements.has_alarm(tick) and s.alarm.nest==v.defended_nest
      and s.alarm.attacker==v.target and s.alarm.episode==v.alarm_episode
      and relief_capacity(s,v.nest,s.alarm,rules)>=v.capacity
      and recruitment.capacity(v.defended_nest,1,1,v.target)==0
  end
  return rules.reserve and engagements.has_alarm(tick) and s.alarm.nest==v.nest and s.alarm.attacker==v.target
end

-- A Mother Brain reserve plan leaves this many discretionary main-bank
-- credits while it is enforced; nil otherwise.
local function limits(link,rules,tick)
  local plan=link.plan
  if not rules or not plan or tick>=(plan.enforced_until or 0) or not plan.reserve_floor then return end
  return math.min(6,math.max(0,storage.fed_director.credits-plan.reserve_floor))
end

-- The reserve protects main-bank credits; reconnaissance and scout breeding are paid from recon credits.
local function reserve_option(v,available)
  if not available or v.kind=='defend' or v.id=='wait' or slot_class(v)~='front' then return v end
  -- Research consumes separate study points.
  if v.source=='brood' then return v end
  if available<(v.min_count or 1) then return end
  if math.max(v.capacity or 0,v.limit or 0)<=available then return v end
  local limited={}
  for k,value in pairs(v) do limited[k]=value end
  limited.capacity=v.capacity and math.min(v.capacity,available)
  limited.limit=v.limit and math.min(v.limit,available)
  local target=(v.target and v.target.valid and v.target.name) or v.job or v.kind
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
local function scent_origin(account,s,tick,sighting,rules)
  if rules.difficulty=='easy' then return end
  local scented=budget.scent_origins(account,s,tick)
  for step=1,#scented do
    local slot=(account.scent_cursor+step-2)%#scented+1
    local e=scented[slot]
    if e~=sighting and brood.take_scout(e.nest) then
      account.scent_cursor=slot%#scented+1
      return e
    end
  end
end

-- Give a recent industry sighting and the next polluted nest one place each
-- in the normal four-nest window. The other places continue rotating, and an
-- unvisited origin gives no negative evidence about an otherwise live promise.
local function origins(s,tick,rules)
  local entries={}
  -- An industry sighting is spent only on a draft with open fronts.
  local sighting
  if not rules.front_gate then sighting=origin_reports.take(s,tick) end
  if sighting then entries[#entries+1]=sighting end
  local scent=scent_origin(storage.fed_director,s,tick,sighting,rules)
  if scent then entries[#entries+1]=scent end
  for _=1,math.min(4,#s.nests) do
    if #entries==4 then break end
    local e=s.nests[s.offer]
    s.offer=s.offer%#s.nests+1
    if e~=sighting and e~=scent then entries[#entries+1]=e end
  end
  return entries,sighting~=nil
end

local function scout_nursery(s,tick)
  return budget.scout_nursery(storage.fed_director,s,tick)
end

function planner.scout_nursery(tick)
  return scout_nursery(engagements.state(),tick)
end

local function submit_wave(s,draft,link,tick,rules,memo)
  local brief=draft.brief
  local candidates={}
  local available=limits(link,rules,tick)
  for _,v in ipairs(draft.candidates) do
    if v.id=="wait" or (slot_open(v,rules) and eligible(s,v,rules,tick,memo)) then
      local allowed=reserve_option(v,available)
      if available and allowed~=v then
        link.last_constraint={tick=tick,plan=link.plan.reference,action=v.id,reason='reserve',
          floor=link.plan.reserve_floor,available=available,offered=v.capacity or v.limit}
      end
      if allowed then candidates[#candidates+1]=allowed end
    end
  end
  if #candidates<2 then return end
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
  end
  local plan=link.plan
  if not draft.alarm and plan and plan.expires>=tick and (available or present[plan.sector]) then
    local intent
    if plan.id=='test-route' or plan.id=='verify-supply' then
      local supply_check=plan.id=='verify-supply'
      for _,v in ipairs(candidates) do
        if plan.stage=='recon' and v.nest and contacts.sector(v.nest.position)==plan.sector
            and (not plan.origin or v.nest.unit_number==plan.origin) and v.contact_id==plan.goal
            and v.kind==(supply_check and 'survey' or 'probe') then
          intent=(supply_check and 'Verify the reported interruption using ' or 'Test the alternative approach using ')..v.id
          recommended[v.id]=true
        end
      end
    elseif plan.id=='reserve' then
      intent='reserve'
      for _,v in ipairs(candidates) do
        if available or v.id=='wait' then recommended[v.id]=true end
      end
      if available then intent=string.format('reserve %d credits; up to %d discretionary credits',plan.reserve_floor,available) end
    end
    if intent then
      using_plan=plan
      brief="Strategic intent: "..intent..". "..brief
    end
  end
  local wire={}
  local fronts,labels=strategy.fronts(candidates)
  local mixed=false
  local observed
  for i,v in ipairs(candidates) do
    local origin=v.nest and contacts.sector(v.nest.position)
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
    for _,v in ipairs(candidates) do
      if v.kind=="escort" then funnel.count("escorts_offered",1,"escort") end
    end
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
        if offer.recruit_limit==0 then offer.front_gate=offer.front_gate or 'no_credits' end
      end
    elseif not (plan=='test-route' or plan=='verify-supply') or (subject and subject.condition and
        offer and tick<subject.deadline and not engagements.has_alarm(tick) and eligible(s,subject.condition,offer,tick)) then
      directives.accept(link,plan,storage.fed_generation,tick,subject and subject.area or link.plan_sector,subject,'mother-brain',plan_request)
      session.applied("plan")
    end
    link.plan_purchases=nil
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
    local available=limits(link,offer,tick)
    local function apply()
      for _,original in ipairs(snapshot) do
        local v=original
        if v.id==chosen then
          if not slot_open(v,offer) then return end
          v=reserve_option(v,available)
          if not v then return end
          if available and v.kind~='defend' then
            offer.recruit_limit=math.min(offer.recruit_limit,available)
            if order then
              order.plan,order.source,order.intent=link.plan.reference,link.plan.author,link.plan.id
              order.followed=not link.plan.stage or order.followed
            end
          end
          if v.source=='scouts' then
            if brood.choose_scouts(v.nest,tick,offer) then session.applied("operation") end
            return
          end
          if not eligible(s,v,offer,tick) then return end
          if v.source=='brood' then
            if actions.purchase(v,tick,offer) then session.applied("operation") end
            return
          end
          local function dispatch(id,count)
            if id and order then
              order.selected=chosen
              local can_plan=not alarm and (not link.plan or link.plan.expires<tick or (link.plan.author~='mother-brain' and not link.plan.stage))
              if can_plan and (v.kind=='probe' or v.kind=='survey') and v.contact_id then
                local intent=v.kind=='survey' and 'verify-supply' or 'test-route'
                directives.accept(link,intent,storage.fed_generation,tick,contacts.sector(v.nest.position),
                  {goal=v.contact_id,origin=v.nest.unit_number},operations_model(link),order.order)
                order.plan,order.intent,order.stage,order.followed=order.order,intent,'recon',true
              end
              session.assign(id,order,tick,v.front)
            end
            return launched(id,count,slot_class(v))
          end
          if v.kind=='colony' then return dispatch(colonies.launch(v,offer,tick)) end
          offer.garrison=(offer.reserve and 3 or 2)+colonies.garrison(v.nest)
          if v.source=='intel' then return dispatch(missions.launch(s,v,offer,tick)) end
          -- What is left is a defense: the nest's own, a screen or a relief.
          if v.capacity then offer.recruit_limit=math.min(offer.recruit_limit,v.capacity) end
          local protected=v.defended_nest and (3+colonies.garrison(v.nest))
          local id,count=engagements.defend(s,offer,tick,v.nest,v.target,true,protected)
          if id then s.alarm=nil end
          return dispatch(id,count)
        end
      end
    end
    local id,count,class=apply()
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
  if tick%60~=0 or not offer or not link.roles or link.roles.operation~="ready" then return end
  local pending=link.pending["operation:front"]
  if pending and pending.expires>=tick then return end
  local list={}
  local fronts=not offer.front_gate
  if fronts and offer.reserve and engagements.has_alarm(tick) then
    local alarm=s.alarm
    local capacity=recruitment.capacity(alarm.nest,offer.recruit_limit,1,alarm.attacker)
    defense(list,s,alarm.nest,alarm.attacker,capacity)
    if capacity==0 and alarm.burst and alarm.burst.hits>=2 and engagements.target_available(s,alarm.attacker) then
      list[1]=relief_candidate(s,alarm,offer)
    end
    if list[1] and alarm.burst and alarm.burst.hits>=2 then
      defend_now(s,list,link,alarm,tick,offer)
      return
    end
  end
  local recon,trails,building={},{},{}
  local memo=intelligence.draft_memo()
  local review=review_window(s,tick)
  review.scans=review.scans+1
  if offer.defense_only then count_reason(review,"defense_only") end
  if #s.nests==0 then count_reason(review,"no_registered_origin") end
  local window=s.nests[s.offer]
  local hatchery=scout_nursery(s,tick)
  -- Whether a nest can send an ordinary unit as a scout: it is paid from
  -- recon credits, so one spare unit suffices whatever the bank holds.
  local spares={}
  local function spare(nest)
    local id=nest.unit_number
    if spares[id]==nil then
      spares[id]=offer.recon_open==true and recruitment.capacity(nest,1,(offer.reserve and 3 or 2)+colonies.garrison(nest))>0
    end
    return spares[id]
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
    local entries,reported=origins(s,tick,offer)
    if reported then count_reason(review,"recent_industry_sighting") end
    for _,e in ipairs(entries) do
      if contacts.is_nest(e.nest) and e.nest.active and not e.nest.surface.peaceful_mode and not e.nest.surface.no_enemies_mode then
        -- A base mission leaves from whichever member can send it, so every
        -- origin asks its base.
        for _,spec in ipairs(intelligence.propose(s,e.nest,tick,offer,memo)) do
          local first=not offered_intel[spec.id]
          offered_intel[spec.id]=true
          if first and slot_open(spec,offer) and eligible(s,spec,offer,tick,memo) then
            -- A trail or an escort carries the stocked scout its proposal
            -- required; other reconnaissance a stocked scout or a spare unit
            -- of the member it leaves from.
            if kinds.follows_trail(spec.kind) then trails[#trails+1]=spec
            elseif spare(spec.nest) or brood.take_scout(spec.nest) then recon[#recon+1]=spec end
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
  -- One place for reconnaissance, then building while room remains. A trail
  -- or an escort takes the reconnaissance place while one is available:
  -- short scouts never reach a distant factory. Rotate competing missions
  -- inside each pool on subsequent drafts so a permanent easy target cannot
  -- hide every other opportunity.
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
  draw({#trails>0 and trails or recon},#list+1)
  draw({building},3)
  -- Scout breeding follows the drafted missions, right before wait, while
  -- the menu stays within the host's eight options.
  if scouts and #list<=6 then list[#list+1]={id=scouts.id,label=scouts.label,source='scouts',kind='brood',nest=hatchery} end
  if #list==0 then return end
  local first=list[1]
  local area=contacts.sector(first.nest.position)
  list[#list+1]={id="wait",label="Hold units at nests"}
  draft={brief="Choose one feasible mission or hold reserves. Difficulty "..options.difficulty..".",
    candidates=list,sector=area,session=link.session,generation=storage.fed_generation,deadline=tick+45}
  local bank=storage.fed_director and storage.fed_director.credits or offer.recruit_limit
  -- Only a draft that offers a front needs a front plan.
  local offers_front=false
  for _,v in ipairs(list) do offers_front=offers_front or planned_front(v) end
  if offers_front and options.brain~="off" and directives.due(link,storage.fed_director,list,offer,area,tick,storage.fed_generation) then
    local front_list,_,descriptions,reps=strategy.fronts(list)
    local description=string.format("Budget %d. Ready %d.",bank,offer.recruit_limit)
    local evidence,grid,panels=strategy.compare(reps,s,tick,options.experience,options.images)
    local intents={{id="reserve",label="Hold at least half the bank for 600 ticks; keep six discretionary credits at most. Emergency defense is exempt."}}
    local offered={}
    local purchases={}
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
      directives.sent(link,list,area,tick,storage.fed_generation)
      link.plan_sector,link.plan_purchases=area,purchases
      s.awaiting_plan=draft
      return
    end
  end
  submit_wave(s,draft,link,tick,offer,memo)
end

-- Reference play only defends its nests: idle units are never recruited for
-- an attack.
function planner.try_operation(rules, tick)
  local s = engagements.state()
  if rules.recruit_limit < 1 or not (rules.reserve and engagements.has_alarm(tick)) then return end
  local a = s.alarm
  local id, count = engagements.defend(s,rules,tick,a.nest,a.attacker)
  if id then s.alarm=nil return id,count end
end

return planner
