-- The missions of the colonies (spec 5.9.3): code decides them, with or without a
-- host. Once per cycle (phase 2 of campaign.work_phases) it answers an attack on a
-- nest, else drafts what the bases could do and starts the first mission that may
-- leave now. Every attack is a commanded wave (spec 5.2.12): the planner starts
-- defense, reconnaissance, colony jobs and scout breeding, and never recruits idle
-- units for an attack.
--
-- * An attacker at a nest is met at once by every unit the nest can spare. Once it
--   hit twice and the nest has none to spare, the nearest nest that sees it too sends
--   its surplus.
-- * A draft has one place for reconnaissance, then building while room remains. A
--   trail or an escort takes the reconnaissance place while one is available: short
--   scouts never reach a distant factory. A probe takes turns with whichever of them
--   has the place. Competing missions rotate inside each pool on subsequent drafts, so
--   a permanent easy target cannot hide every other opportunity. When none of them
--   leaves, a nest breeds scouts while they are short.
-- * What holds missions back: front pacing, the last front, which colony jobs leave to
--   the defense, the unit limit, the bank and its recon credits, the recon slots, and the
--   garrison of each nest.
local contacts = require("field.contact_map")
local recruitment = require("field.recruitment")
local engagements = require("field.engagements")
local session = require("inference.map_session")
local intelligence = require("field.intelligence")
local missions = require("field.missions")
local colonies = require("campaign.colonies")
local kinds=require("campaign.mission_kinds")
local budget=require("campaign.wave_budget")
local brood=require("campaign.brood")
local origin_reports=require('field.origin_reports')
local funnel=require('field.funnel')
local planner = {}

-- Keep only aggregate counts. Targets, routes and entity references never enter this history.
local function review_window(s,tick)
  local start=tick-tick%600
  local rows=s.raid_reviews
  if not rows then rows={};s.raid_reviews=rows end
  local row=rows[#rows]
  if not row or row.start_tick~=start then
    if #rows==12 then table.remove(rows,1) end
    row={start_tick=start,scans=0}
    rows[#rows+1]=row
  end
  return row
end

local function count_reason(row,reason)
  row[reason]=(row[reason] or 0)+1
end

-- Reconnaissance has its own slots; colony jobs are fronts.
local function slot_class(v) return kinds.is_recon(v.kind) and 'recon' or 'front' end

local function slot_open(v,offer)
  if slot_class(v)=='recon' then return offer.recon_open==true end
  return not offer.front_gate
end

-- The nearest nest within 48 tiles that sees the alarm's attacker too and can spare
-- defenders above its garrison, with their number and the garrison.
local function relief(s,alarm,rules)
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
    if n~=home and n.active and s.index[n.unit_number] and contacts.at_nest(n,alarm.attacker) then
      local garrison=3+colonies.garrison(n)
      local count=recruitment.capacity(n,math.min(6,rules.recruit_limit),garrison,alarm.attacker)
      if count>0 then return n,count,garrison end
    end
  end
end

-- The defense against the alarm's attacker: the group's id and its size.
local function defend(s,offer,tick)
  local alarm=s.alarm
  local nest=alarm.nest
  local id,count=engagements.defend(s,offer,tick,nest,alarm.attacker,true)
  if not id and alarm.burst.hits>=2 then
    local donor,spare,garrison=relief(s,alarm,offer)
    if donor then
      nest=donor
      offer.recruit_limit=spare
      id,count=engagements.defend(s,offer,tick,nest,alarm.attacker,true,garrison)
    end
  end
  if not id then return end
  session.assign(id,'defend:'..nest.unit_number..':'..alarm.attacker.unit_number,tick)
  s.alarm=nil
  return id,count
end

-- Whether the mission may leave now. A draft passes its memo
-- (intelligence.draft_memo) for base knowledge.
local function eligible(s,v,rules,tick,memo)
  if not contacts.is_nest(v.nest) or not v.nest.active or v.nest.surface.peaceful_mode
    or v.nest.surface.no_enemies_mode then return false end
  if v.kind=='colony' then return colonies.valid(v,tick,rules) end
  return rules.model_missions and intelligence.eligible(s,v,tick,rules,memo)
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

-- The turn of a place of the drafts of a window, or of the whole map, from 1.
local function turn(of,place)
  if not of then return 1 end
  of[place]=(of[place] or 0)+1
  return of[place]
end

-- The candidate of the list that has the turn of the place, nil for an empty list. An empty
-- list takes no turn.
local function pick(list,of,place)
  if #list>0 then return list[(turn(of,place)-1)%#list+1] end
end

-- The missions the bases could start now, in the order they are tried: one for
-- reconnaissance, then up to three places with building. Reconnaissance takes its turns
-- over the drafts in which it is open and has a candidate: its slot opens once in 30
-- drafts, so a turn in every draft would come to the same candidate again and again.
-- The turn is one for the whole map: between two slots the window of nests moves on, so
-- a turn of its own for each window would take the first candidate of a window nobody
-- has drafted before, and on a map of many nests the probes, which stand last, would
-- never leave.
local function draft(s,offer,tick)
  local recon,trails,probes,building={},{},{},{}
  local memo=intelligence.draft_memo()
  local review=review_window(s,tick)
  review.scans=review.scans+1
  if offer.defense_only then count_reason(review,"defense_only") end
  if #s.nests==0 then count_reason(review,"no_registered_origin") end
  local window=s.nests[s.offer]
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
            elseif spare(spec.nest) or brood.take_scout(spec.nest) then
              local pool=spec.kind=='probe' and probes or recon
              pool[#pool+1]=spec
            end
          end
        end
        if offer.building_open then colony_offers(e.nest) end
      else count_reason(review,"inactive_origin") end
    end
    if offer.building_open and offer.model_missions and (offer.difficulty=="hard" or offer.difficulty=="nightmare") then
      for _=1,2 do
        local nest=colonies.next_origin(tick)
        if nest then colony_offers(nest) end
      end
    end
  end
  local round=turn(window,'draft_round')
  local scouting=#trails>0 and trails or recon
  for _,spec in ipairs(probes) do scouting[#scouting+1]=spec end
  local list={}
  list[1]=pick(scouting,s,'recon_turn')
  for pass=0,math.min(#building,3-#list)-1 do list[#list+1]=building[(round+pass-1)%#building+1] end
  return list
end

-- Starts the mission: the group's id and its size, or nil.
local function start(s,v,offer,tick)
  if v.kind=='colony' then return colonies.launch(v,offer,tick) end
  offer.garrison=(offer.reserve and 3 or 2)+colonies.garrison(v.nest)
  return missions.launch(s,v,offer,tick)
end

-- What leaves now: the party's id, its size and the ledger that books it (recon or
-- front). Without an offer nothing does; gate is why the fronts are closed.
function planner.launch(offer,tick,gate)
  local s=engagements.state()
  if gate then count_reason(review_window(s,tick),gate) end
  if not offer then return end
  if not offer.front_gate and offer.reserve and engagements.has_alarm(tick) then
    local id,count=defend(s,offer,tick)
    if id then
      count_reason(review_window(s,tick),'emergency_defense')
      return id,count,'front'
    end
  end
  for _,v in ipairs(draft(s,offer,tick)) do
    if v.kind=='escort' then funnel.count('escorts_offered',1,'escort') end
    local id,count=start(s,v,offer,tick)
    if id then
      count_reason(review_window(s,tick),'launched')
      session.assign(id,v.id,tick)
      return id,count,slot_class(v)
    end
    -- Reconnaissance that does not leave is counted by its kind, whatever
    -- stopped it; a trail holds its origin's trail offers.
    if slot_class(v)=='recon' then
      funnel.count('recon_unlaunched',1,v.kind)
      intelligence.trail_unlaunched(s,v,tick)
    end
  end
  -- Breeding scouts is paid from recon credits and takes no slot.
  brood.top_up_scouts(tick,offer,planner.scout_nursery(tick))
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
