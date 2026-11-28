local contacts=require("field.contact_map")
local intel=require("field.intelligence")
local engagements=require("field.engagements")
local front=require("campaign.front_recruits")
local colonies=require("campaign.colonies")
local recovery=require("campaign.local_recovery")
local brood=require("campaign.brood_units")
local groups=require("field.recruitment")
local mobilization={}
local max_sectors,lifetime=12,1800

local function visible(nest,target)
  return contacts.is_nest(nest) and nest.active and not nest.surface.peaceful_mode and
    not nest.surface.no_enemies_mode and contacts.is_objective(target) and contacts.at_nest(nest,target)
end

-- Store only animals that the normal recruiter actually selected. Several
-- targets can be reported from one sector in one draft; retain its largest
-- opportunity, preserving the first planner-ranked target in case of a tie.
function mobilization.observe(link,nest,target,units,tick,generation,front)
  if not link.session or not units or not visible(nest,target) then return end
  local memory=link.mobilization
  if not memory or memory.session~=link.session or memory.generation~=generation then
    memory={session=link.session,generation=generation,areas={}}
    link.mobilization=memory
  end
  local sector=contacts.sector(nest.position)
  local rows=memory.areas
  for i=#rows,1,-1 do
    local old=rows[i]
    if old.area==sector then
      if old.tick>tick or (old.tick==tick and old.count>=#units) then return end
      table.remove(rows,i)
      break
    end
  end
  local roster,count={},0
  for i=1,math.min(#units,180) do
    local u=units[i]
    if u.valid and u.active and u.type=="unit" and u.force==nest.force and u.surface==nest.surface and
      brood.role(u.name) and u.unit_number and u.commandable and not u.commandable.parent_group and not roster[u.unit_number] then
      roster[u.unit_number]=u
      count=count+1
    end
  end
  if count==0 then return end
  if #rows>=max_sectors then table.remove(rows,1) end
  rows[#rows+1]={area=sector,nest=nest,target=target,roster=roster,count=count,tick=tick,front=front}
end

local function available(s,row,tick,rules)
  local n,t=row.nest,row.target
  if not visible(n,t) then return false end
  local i=s.index[n.unit_number]
  return i and s.nests[i].nest==n and front.available(s,n) and engagements.target_available(s,t) and
    colonies.raid_allowed(n,tick,rules) and recovery.open(s,t,tick) and intel.raid_allowed(s,n,t,tick,rules)
end

-- All reviewed sources share one current census. Native animals always
-- belong to their spawner. Assign orphan guards to their nearest eligible
-- donor once, including the animals that must remain behind at that donor.
local function donor_limits(s,stock,rules)
  local quotas,owners={},{}
  for id,animals in pairs(stock) do
    local n=s.nests[s.index[id]].nest
    quotas[id]=-(rules.reserve and 3 or 2)-colonies.garrison(n)
    for _,u in ipairs(animals) do
      local old=owners[u.unit_number]
      local d=(u.position.x-n.position.x)^2+(u.position.y-n.position.y)^2
      if not old or d<old.d or (d==old.d and id<old.id) then owners[u.unit_number]={id=id,d=d} end
    end
  end
  for _,home in pairs(owners) do quotas[home.id]=quotas[home.id]+1 end
  return quotas,owners
end

local function collect(memory,s,tick,rules)
  local opportunities,stock,demand={},{},{}
  for i=#memory.areas,1,-1 do
    local row=memory.areas[i]
    if tick<row.tick or tick-row.tick>lifetime then
      table.remove(memory.areas,i)
    elseif available(s,row,tick,rules) then
      local op={ordinary={},siege={},size=0,target=row.target.unit_number,nest=row.nest.unit_number,row=row}
      local seen={}
      local mass=front.enabled(rules)
      local function inspect(_,id)
        local free=stock[id]
        if not free then
          free=groups.free_units(s.nests[s.index[id]].nest,nil,mass and 128 or 48)
          stock[id]=free
        end
        for _,u in ipairs(free) do
          local uid=u.unit_number
          if row.roster[uid]==u and not seen[uid] then
            local list=brood.is_siege(u.name) and op.siege or op.ordinary
            list[#list+1]=uid
            op.size=op.size+1
            seen[uid]=true
            demand[uid]=(demand[uid] or 0)+1
          end
        end
        return free
      end
      local capacity
      if mass then
        -- Capture only the current donor window allowed for this target.
        -- Its census includes actual garrisons and any newcomers. Newcomers
        -- can stay home as guards but can never add to the observed roster.
        local window=setmetatable({},{__index=inspect})
        capacity=front.capacity(s,row.nest,row.target,tick,rules,window)
      else
        local free=inspect(nil,op.nest)
        capacity=math.min(rules.recruit_limit,#free-(rules.reserve and 3 or 2)-colonies.garrison(row.nest))
      end
      op.size=math.min(op.size,capacity)
      if op.size>0 then opportunities[#opportunities+1]=op end
    end
  end
  table.sort(opportunities,function(a,b) return a.size>b.size or (a.size==b.size and a.nest<b.nest) end)
  local function less_shared(a,b) return demand[a]<demand[b] or (demand[a]==demand[b] and a<b) end
  for _,op in ipairs(opportunities) do table.sort(op.ordinary,less_shared) table.sort(op.siege,less_shared) end
  local quotas,owners=donor_limits(s,stock,rules)
  return opportunities,quotas,owners
end

-- Try subsets of the twelve observed sectors (at most six active fronts).
-- Prioritize stronger options, stop as soon as the bank and slot limits
-- are filled, and never rescan the world while comparing combinations.
local function best(ops,quota,home,room,slots,size,full_only)
  local used,goals={},{}
  local strength,components=0,0
  local path,orders={},nil
  local function visit(first,total,count)
    if total>strength or (total==strength and count<components) then
      strength,components=total,count
      if full_only and count>=2 then
        orders={}
        for i,part in ipairs(path) do
          local row=part.row
          local roster={}
          for _,id in ipairs(part.ids) do roster[id]=row.roster[id] end
          orders[i]={nest=row.nest,target=row.target,roster=roster,count=#part.ids,tick=row.tick,area=row.area,front=row.front}
        end
      end
    end
    if total>=room or count>=slots then return end
    for i=first,#ops do
      local op=ops[i]
      if total+math.min(slots-count,#ops-i+1)*op.size<strength then break end
      if not goals[op.target] then
        local added={}
        local function take(ids,limit)
          for _,id in ipairs(ids) do
            if #added>=limit then break end
            local donor=home[id].id
            if not used[id] and quota[donor]>0 then
              used[id]=true
              quota[donor]=quota[donor]-1
              added[#added+1]=id
            end
          end
        end
        local front_room=math.min(room-total,op.size)
        take(op.ordinary,front_room)
        local ordinary=#added
        take(op.siege,math.min(front_room,ordinary+math.floor(ordinary/7)))
        if #added>0 and (not full_only or #added==size) then
          goals[op.target]=true
          if full_only then path[count+1]={row=op.row,ids=added} end
          visit(i+1,total+#added,count+1)
          if full_only then path[count+1]=nil end
          goals[op.target]=nil
        end
        for _,id in ipairs(added) do
          used[id]=nil
          quota[home[id].id]=quota[home[id].id]+1
        end
        if strength==room and components==math.ceil(room/size) then return end
      end
    end
  end
  visit(1,0,0)
  return strength,components,orders
end

function mobilization.capacity(link,offer,tick,generation)
  local memory=link and link.mobilization
  local s=storage.fed_combat
  if not memory or not link.session or memory.session~=link.session or memory.generation~=generation
    or not s or not offer or offer.defense_only then return 0,0 end
  local size=offer.saving_limit or offer.recruit_limit or 0
  local room=offer.bank_room or size
  local slots=math.min(offer.free_fronts or 1,6)
  if size<=0 or room<=0 or slots<=0 then return 0,0 end
  local rules={}
  for k,v in pairs(offer) do rules[k]=v end
  rules.recruit_limit=size
  local ops,quota,home=collect(memory,s,tick,rules)
  local strength,parts=best(ops,quota,home,math.min(room,slots*size),slots,size)
  local issued_slots=math.min(slots,3,math.floor(math.min(room,storage.fed_director and storage.fed_director.credits or 0)/size))
  if size<=6 or issued_slots<2 or strength<2*size then return strength,parts end
  local _,_,orders=best(ops,quota,home,issued_slots*size,issued_slots,size,true)
  return strength,parts,orders
end

-- Recheck precisely the offered animals, their own garrisons and objectives.
-- The temporary list can be pruned by collect without editing the stored order.
function mobilization.confirm(legs,s,tick,offer)
  local rows={}
  for i,leg in ipairs(legs) do rows[i]=leg end
  local options,quota,homes=collect({areas=rows},s,tick,offer)
  if #options~=#legs then return false end
  for _,op in ipairs(options) do
    if op.size~=op.row.count then return false end
    for _,list in ipairs{op.ordinary,op.siege} do
      for _,id in ipairs(list) do
        local donor=homes[id].id
        quota[donor]=quota[donor]-1
        if quota[donor]<0 then return false end
      end
    end
  end
  return true
end

-- A concentration uses one witnessed objective and a larger local donor census.
-- Snapshot the exact animals before offering the order to either model.
local function concentration_rules(offer,limit,id,roster)
  local rules={}
  for k,v in pairs(offer) do rules[k]=v end
  rules.recruit_limit,rules.concentrated,rules.joint_id,rules.joint_roster=limit,true,id,roster
  return rules
end

local function open_anchor(s,nest,target,tick,offer,id)
  return visible(nest,target) and s.index[nest.unit_number] and front.available(s,nest,id) and
    engagements.target_available(s,target,id) and colonies.raid_allowed(nest,tick,offer) and
    recovery.open(s,target,tick) and intel.raid_allowed(s,nest,target,tick,offer)
end

function mobilization.concentrate(candidate,s,offer,tick,stock)
  local size=offer.saving_limit or offer.recruit_limit
  if not size or size<=6 or offer.defense_only or (candidate.ready or 0)<size then return end
  local slots=math.min(3,offer.free_fronts or 0,math.floor(math.min(offer.bank_room,storage.fed_director.credits)/size))
  if slots<2 or not open_anchor(s,candidate.nest,candidate.target,tick,offer) then return end
  local rules=concentration_rules(offer,slots*size)
  local count,units=front.capacity(s,candidate.nest,candidate.target,tick,rules,stock,candidate.front)
  slots=math.floor(count/size)
  if slots<2 then return end
  local legs={}
  for i=1,slots do
    local roster={}
    for j=(i-1)*size+1,i*size do local u=units[j];roster[u.unit_number]=u end
    legs[i]={nest=candidate.nest,target=candidate.target,count=size,front=candidate.front,tick=tick,
      area=contacts.sector(candidate.nest.position),roster=roster,concentrated=true,guns=candidate.guns}
  end
  return legs
end

function mobilization.confirm_concentration(legs,s,tick,offer,id)
  local first=legs[1]
  if not open_anchor(s,first.nest,first.target,tick,offer,id) or tick-first.tick>lifetime then return false end
  if first.guns then
    local _,_,guns=contacts.front_key(first.nest,first.target)
    if guns and guns>first.guns then return false end
  end
  local roster,total={},0
  for _,leg in ipairs(legs) do
    if leg.nest~=first.nest or leg.target~=first.target then return false end
    for number,unit in pairs(leg.roster) do
      if roster[number] then return false end
      roster[number]=unit
    end
    total=total+leg.count
  end
  local rules=concentration_rules(offer,total,id,roster)
  return front.capacity(s,first.nest,first.target,tick,rules,{},first.front)==total
end

return mobilization
