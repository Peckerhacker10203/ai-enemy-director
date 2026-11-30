local groups=require("field.recruitment")
local contacts=require("field.contact_map")
local intel=require("field.intelligence")
local colonies=require("campaign.colonies")
local brood=require("campaign.brood")
local assembly=require('campaign.assembly_point')
local bases=require('field.bases')
local deadlines=require('field.deadlines')
local front={}

function front.enabled(rules)
  return (rules.recruit_limit or 0)>6
end

function front.available(s,nest,order_id)
  for _,op in pairs(s.operations) do
    if op.kind=="objective" and op.nest==nest and not op.primary_end and
        (not order_id or op.joint_order~=order_id) then return false end
  end
  for _,op in pairs(s.missions or {}) do
    if op.large_lead and op.nest==nest then return false end
  end
  return true
end

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- The origin's base raids together: its members come first, nearest to the
-- origin first, then other registered neighbors. A witnessed parent/daughter
-- connection can contribute across a longer route. Rotate the bounded window
-- of other neighbors on launch.
local function sources(s,origin,target,tick,rules)
  local function present(n) return n~=origin and contacts.is_nest(n) and n.active and n.surface==origin.surface end
  local function allowed(n)
    return colonies.raid_allowed(n,tick,rules) and (not target or intel.report_allowed(s,n,target,tick,rules))
  end
  local function nearest(a,b) return a.d<b.d or (a.d==b.d and a.nest.unit_number<b.nest.unit_number) end
  local base=bases.of(s,origin)
  local kin,nearby={},{}
  for _,entry in ipairs(bases.members(s,base)) do
    if present(entry.nest) and allowed(entry.nest) then kin[#kin+1]={nest=entry.nest,d=distance(origin.position,entry.nest.position)} end
  end
  local sites=storage.fed_colonies and storage.fed_colonies.sites or {}
  local home=sites[origin.unit_number]
  for _,entry in ipairs(s.nests) do
    local n=entry.nest
    if present(n) and (not base or bases.of(s,n)~=base) then
      local d=distance(origin.position,n.position)
      local site=sites[n.unit_number]
      local family=home and site and (home.parent==site.id or site.parent==home.id)
      if (d<=96^2 or (family and d<=224^2)) and allowed(n) then nearby[#nearby+1]={nest=n,d=d} end
    end
  end
  table.sort(kin,nearest)
  table.sort(nearby,nearest)
  local list={origin}
  for _,row in ipairs(kin) do list[#list+1]=row.nest end
  local e=s.nests[s.index[origin.unit_number]]
  local at=(e and e.donor_cursor or 0)
  -- Vanilla nests own at most seven animals. With three guards retained,
  -- a mature 60-animal front often needs considerably more than ten donors.
  for i=1,math.min((rules.concentrated and 63 or 31)-#kin,#nearby) do list[#list+1]=nearby[(at+i-1)%#nearby+1].nest end
  return list
end

local function supply(s,origin,target,tick,rules,cache)
  local choices,sources_by_unit={},{}
  for _,n in ipairs(sources(s,origin,target,tick,rules)) do
    local free=cache[n.unit_number]
    if not free then free=groups.free_units(n,nil,128) cache[n.unit_number]=free end
    local bin={nest=n,free=free,remaining=0,melee={},ranged={},siege={}}
    choices[#choices+1]=bin
    for _,u in ipairs(free) do
      -- Native animals have a home. Assign unclaimed overlapping animals
      -- exactly once, including those that will stay home as the garrison.
      local old=sources_by_unit[u.unit_number]
      local d=distance(u.position,n.position)
      if not old or d<old.d or (d==old.d and n.unit_number<old.id) then
        sources_by_unit[u.unit_number]={d=d,id=n.unit_number}
      end
    end
  end
  for _,bin in ipairs(choices) do
    for _,u in ipairs(bin.free) do
      -- Units another assault claimed are not this nest's to send.
      if sources_by_unit[u.unit_number].id==bin.nest.unit_number and not (rules.claimed and rules.claimed[u.unit_number]) then
        local role=brood.is_siege(u.name) and "siege" or brood.role(u.name)
        bin[role][#bin[role]+1]=u
        bin.remaining=bin.remaining+1
      end
    end
    bin.remaining=math.max(0,bin.remaining-(rules.reserve and 3 or 2)-colonies.garrison(bin.nest))
  end
  return choices
end

local function select_units(s,nest,target,tick,rules,ratio,cache)
  local bins=supply(s,nest,target,tick,rules,cache or {})
  local chosen,ranged,siege,at={},0,0,1
  local function take(role)
    for offset=0,#bins-1 do
      local i=(at+offset-1)%#bins+1
      local bin=bins[i]
      local bucket=bin[role]
      while bin.remaining>0 and #bucket>0 do
        local u=table.remove(bucket)
        if not rules.joint_roster or rules.joint_roster[u.unit_number]==u then
          bin.remaining=bin.remaining-1
          at=i%#bins+1
          return u
        end
      end
    end
  end
  local function ranged_unit()
    if siege<brood.siege_limit(#chosen+1) then
      local u=take("siege")
      if u then siege=siege+1 return u end
    end
    return take("ranged")
  end
  while #chosen<rules.recruit_limit do
    local u
    if ranged<math.floor((#chosen+1)*ratio+.5) then u=ranged_unit() or take("melee")
    else u=take("melee") or ranged_unit() end
    if not u then break end
    if brood.role(u.name)=="ranged" then ranged=ranged+1 end
    chosen[#chosen+1]=u
  end
  return chosen
end

local function requested_mix(target,key,tick,rules)
  if target and key and rules.experience~=false then
    return brood.mix(contacts.sector(target.position),key,tick,target)
  end
  return .5
end

-- The ranged share a raid on the goal requests: learned from witnessed
-- trials at that front when past experience is used, else balanced.
function front.mix(target,key,tick,rules) return requested_mix(target,key,tick,rules) end

function front.capacity(s,nest,target,tick,rules,cache,key)
  if not front.available(s,nest,rules.joint_id) then return 0,{} end
  if not key and target and rules.experience~=false and storage.fed_brood_trials then
    key=contacts.front_key(nest,target)
  end
  local units=select_units(s,nest,target,tick,rules,requested_mix(target,key,tick,rules),cache)
  return #units,units
end

local function travel_ticks(spec,units)
  local from=spec.nest.position
  local length=math.sqrt(distance(from,spec.position))
  if spec.final_position then length=length+math.sqrt(distance(spec.position,spec.final_position)) end
  return math.ceil(length/deadlines.pace(units))
end

-- A lead is a raid of normal capacity that must arrive within the window
-- its card's delivery opened. Only a dated report can be confirmed after a
-- muster, so a lead without one takes at most six. A lead that walks into
-- seen fire musters first and needs at least one recruit for every seen
-- turret on its way; otherwise it is not sent ('exposed'). While the base
-- has an assault (R77) it sends no other lead into seen fire ('assault');
-- an unguarded lead goes as an ordinary lead, and the ready assault's own
-- lead needs the assault's floor.
-- The units the other gathering or ready assaults counted last (R77f): an
-- assault's own lead leaves them to those assaults.
function front.assault_claims(s,base_id)
  local root=storage.fed_assaults
  local claimed
  for id,a in pairs(root and root.bases or {}) do
    if id~=base_id and (a.state=='gathering' or a.state=='ready') then
      for _,n in ipairs(a.claims or {}) do
        claimed=claimed or {}
        claimed[n]=true
      end
    end
  end
  return claimed
end

function front.lead_capacity(s,spec,tick,rules,cache)
  local base=bases.of(s,spec.nest)
  local gathering=base and storage.fed_assaults and storage.fed_assaults.bases[base.id]
  local own=gathering and gathering.state=='ready' and gathering.card==spec.contact_id
  local exposure=intel.lead_exposure(s,spec,tick)
  if gathering and not own and exposure>0 then return 0,'assault' end
  if own then
    local shared={}
    for k,v in pairs(rules) do shared[k]=v end
    shared.claimed=front.assault_claims(s,base.id)
    rules,cache=shared,{}
  end
  local count,units=front.capacity(s,spec.nest,spec.report,tick,rules,cache,spec.front)
  if not spec.report then count=math.min(6,count) end
  if count==0 then return 0 end
  local floor=own and gathering.floor or math.max(7,exposure)
  if exposure>0 and (not spec.report or count<floor) then return 0,'exposed' end
  -- The group forms from the first selected units; only they march.
  local marching={}
  for i=1,math.min(count,#units) do marching[i]=units[i] end
  if tick+90+travel_ticks(spec,marching)<=spec.fresh_until then return count end
  return 0
end

function front.recruit(s,nest,target,tick,rules,offered,spec)
  if not front.available(s,nest,rules.joint_id) then return end
  local key=spec and spec.front or contacts.front_key(nest,target)
  local ratio=requested_mix(target,key,tick,rules)
  local selected=select_units(s,nest,target,tick,rules,ratio)
  if spec and tick+90+travel_ticks(spec,selected)>spec.fresh_until then return end
  local minimum=rules.joint_roster and offered or (offered and offered>6 and math.ceil(offered*.75) or 1)
  if #selected<minimum then return end
  local point
  if #selected>6 then
    point=assembly.choose(nest,target,selected,rules.difficulty)
  end
  local group,scout,count=groups.form(nest,selected,rules.recruit_limit,point)
  if group then
    if count<minimum then group.destroy() return end
    local e=s.nests[s.index[nest.unit_number]]
    if e and not rules.concentrated then e.donor_cursor=(e.donor_cursor or 0)+1 end
  end
  return group,scout,count,key,ratio
end

return front
