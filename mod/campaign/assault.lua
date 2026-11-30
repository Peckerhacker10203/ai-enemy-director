-- Assaults (R77, operator decision): a base whose scouts found only defended
-- targets gathers a mass attack and sends it at its weakest known approach.
--
-- * Target: the base's fresh card whose lead walks into the least seen fire
--   (intel.weakest_approach). Only a march into seen fire (R76) needs one;
--   an unguarded lead goes as an ordinary lead.
-- * Size: the largest group the colony can field right now, up to the mod's
--   per-group maximum (the offer's saving_limit, the size a single front or
--   mass-front leg may take): the base's free units plus what the main bank
--   can still hatch at the base's nests (brood.start_assault: the nests' own
--   spawn by evolution, one credit per unit) and then book (one credit per
--   unit), within the brood room. Early in a game the bank and the per-group
--   maximum are small and so is the assault; late in a game they are large.
-- * Start (R93): only on a card whose window still holds the minimum
--   gathering time, the muster and the march; in the weakest approach's
--   sector the freshest such card. The muster and march are estimated when
--   the assault aims at a card, at the slowest unit any member may hatch or
--   send and its farthest member, and again only when its origin nest is
--   replaced, so a change of units does not move the card's last tick. The
--   assault hatches only at the members that estimate saw but recruits from
--   every member and neighbor allowed to send units, for more mass; the
--   estimate does not bound units from nests it did not see.
-- * Gathering, like a vanilla attack group (game.map_settings.unit_group,
--   read at runtime so map settings and other mods apply): an assault gathers
--   for at least min_group_gathering_time and is ready once its hatching is
--   done and nothing more can be funded or bred at its floor, max(7, seen
--   fire) within the per-group maximum, or at max_group_gathering_time with
--   the floor it can reach. Gathering ends on the last update the card's
--   window still takes the muster and the march (R84): there an assault that
--   cannot go full re-aims at the freshest card of its sector that holds
--   longer (R93), or else goes with the units present, even before the
--   minimum gathering time. No clutch starts that cannot hatch by then.
-- * Ready, its card's lead is offered as a muster lead (R76 with the
--   assault's floor), so the operation model still decides to launch it. While
--   it gathers, the base sends no other lead into seen fire and the card's
--   lead window stays open (intel lead_until) while the card is current.
-- * An assault aims at its sector (R90): when its card leaves the base book
--   (the target was found missing) it turns to the freshest card of the same
--   sector, or else to the weakest approach into seen fire, keeping its units,
--   eggs, clock and accounting; a ready assault gathers again on its new card.
--   When its origin nest dies or goes dormant, it estimates its card again
--   from the new origin (N-4); a ready assault gathers again there too, and
--   if its card no longer holds the muster and the march and no other card
--   of its sector does, it ends 'expired', where before it would have stayed
--   ready and sent a lead too late for its card.
-- * Unlike vanilla, assaults come on top of the native attacks, at the
--   weakest known approach, and recur: a base may start the next one 1,800
--   ticks after the previous one ended or was cancelled, however it went.
--   Danger notes and route failures never stop one.
-- * An assault is cancelled when its base is gone, no card of its sector or
--   approach into seen fire remains, its card grew older than report_ticks,
--   or its gathering ended without a unit to send. Hatched units stay in the
--   brood stock.
local intel=require('field.intelligence')
local bases=require('field.bases')
local brood=require('campaign.brood')
local fronts=require('campaign.front_recruits')
local colonies=require('campaign.colonies')
local funnel=require('field.funnel')
local ordered=require('field.ordered')
local deadlines=require('field.deadlines')
local contacts=require('field.contact_map')
local assault={}

local recur_ticks,log_rows=1800,16
assault.recur_ticks=recur_ticks

local function state()
  local a=storage.fed_assaults
  if not a then
    a={bases={},next_after={},log={},cancelled={}}
    storage.fed_assaults=a
  end
  return a
end

-- Saves from before assaults start without them; the state is made on first use.
function assault.migrate()
  local a=storage.fed_assaults
  if a then
    a.bases,a.next_after,a.log,a.cancelled=a.bases or {},a.next_after or {},a.log or {},a.cancelled or {}
  end
end

-- The base's assault, if any.
function assault.of(s,nest)
  local base=bases.of(s,nest)
  local a=base and storage.fed_assaults
  return a and a.bases[base.id]
end

local function card_of(s,a)
  local base=bases.get(s,a.base)
  for _,card in ipairs(base and base.book.cards or {}) do
    if card.id==a.card then return card end
  end
end

local function note(a,row)
  local log=state().log
  if #log>=log_rows then table.remove(log,1) end
  row.base,row.card,row.target,row.exposure,row.started,row.sector=a.base,a.card,a.target_name,a.exposure,a.started,a.sector
  row.retargets,row.reaims=a.retargets,a.reaims
  log[#log+1]=row
end

local function close(s,a,tick)
  local card=card_of(s,a)
  if card then card.assault_until=nil end
  local root=state()
  root.bases[a.base]=nil
  root.next_after[a.base]=tick+recur_ticks
end

local function cancel(s,a,tick,reason)
  local root=state()
  root.cancelled[reason]=(root.cancelled[reason] or 0)+1
  funnel.count('assaults_cancelled',1,'lead')
  note(a,{ended=tick,outcome='cancelled',reason=reason,size=a.count})
  close(s,a,tick)
end

local function living_members(s,base)
  local list={}
  for _,e in ipairs(bases.members(s,base)) do
    if e.nest.valid and e.nest.active then list[#list+1]=e.nest end
  end
  return list
end

-- A front from the base: an operation or a lead that left from one of its members.
local function front_active(s,base)
  local member={}
  for _,e in ipairs(bases.members(s,base)) do member[e.nest.unit_number]=true end
  for _,op in pairs(s.operations) do
    if op.nest and op.nest.valid and member[op.nest.unit_number] then return true end
  end
  for _,trip in pairs(s.missions or {}) do
    if trip.spec.kind=='lead' and trip.base==base.id then return true end
  end
  return false
end

local function counting_rules(rules,claimed)
  local r={}
  for k,v in pairs(rules) do r[k]=v end
  r.recruit_limit=rules.saving_limit or rules.recruit_limit
  r.claimed=claimed
  return r
end

-- Free units the base can send now for the assault's goal, at most the
-- per-group maximum, leaving the units earlier assaults claimed; the counted
-- units are claimed in turn. One update scans each nest once (the cache).
local function free(s,a,tick,rules,claimed,cache)
  local count,units=fronts.capacity(s,a.nest,a.report,tick,counting_rules(rules,claimed),cache,a.front)
  a.claims={}
  for i,u in ipairs(units) do
    claimed[u.unit_number]=true
    a.claims[i]=u.unit_number
  end
  return count,units
end

-- A member nest whose units the assault can count: its origin, or a member
-- that may raid and report on the goal (the sources of front_recruits).
local function countable(s,a,n,tick,rules)
  return n==a.nest or (colonies.raid_allowed(n,tick,rules) and intel.report_allowed(s,n,a.report,tick,rules))
end

local function countable_members(s,a,tick,rules)
  local list={}
  for _,n in ipairs(living_members(s,bases.get(s,a.base))) do
    if countable(s,a,n,tick,rules) then list[#list+1]=n end
  end
  return list
end

-- The members an assault hatches at: those its card's estimate saw (N-4), as
-- far as they can still be counted.
local function breeding_members(s,a,tick,rules)
  local seen={}
  for _,id in ipairs(a.breeders) do seen[id]=true end
  local list={}
  for _,n in ipairs(countable_members(s,a,tick,rules)) do
    if seen[n.unit_number] then list[#list+1]=n end
  end
  return list
end

-- Hatch toward the target: what the bank can still hatch and book, within the
-- brood room, split by the learned mix of the goal over the nests whose own
-- spawn has the wanted role, nearest the origin first.
local function breed(s,a,tick,rules,count,eggs,cap,nursery,credits,by)
  local want=math.min(cap-count-eggs,math.floor((credits-count-eggs)/2))
  if want<=0 then return end
  local members=breeding_members(s,a,tick,rules)
  local function d(n) return (n.position.x-a.nest.position.x)^2+(n.position.y-a.nest.position.y)^2 end
  table.sort(members,function(x,y) return d(x)<d(y) or (d(x)==d(y) and x.unit_number<y.unit_number) end)
  local mix=fronts.mix(a.report,a.front,tick,rules)
  local used={}
  while want>0 do
    local role=a.ranged<mix*(a.ranged+a.melee+1) and 'ranged' or 'melee'
    local pick
    for pass=1,2 do
      for _,n in ipairs(members) do
        if not used[n.unit_number] and brood.assault_room(n,nursery)>0 and (pass==2 or brood.assault_role(n)==role) then pick=n break end
      end
      if pick then break end
    end
    if not pick then return end
    used[pick.unit_number]=true
    local started,due,list=brood.start_assault(pick,want,tick,rules,a.base,nursery,by)
    if started>0 then
      want=want-started
      a.due=math.max(a.due or 0,due)
      for _,name in ipairs(list) do
        if brood.role(name)=='ranged' then a.ranged=a.ranged+1 else a.melee=a.melee+1 end
      end
    end
  end
end

-- The largest group fundable now: free units, eggs, and what the bank can
-- still hatch and book within the brood room, up to the per-group maximum.
local function target_size(s,a,tick,rules,count,eggs,nursery,credits)
  local cap=rules.saving_limit or 0
  local room=0
  for _,n in ipairs(breeding_members(s,a,tick,rules)) do room=room+brood.assault_room(n,nursery) end
  local fundable=math.max(0,math.floor((credits-count-eggs)/2))
  return math.min(cap,count+eggs+math.min(room,fundable))
end

-- The muster and the march of the assault's lead for its card (I-2), taken
-- when the assault aims at the card and again when its origin nest is
-- replaced: the muster until the farthest unit can arrive at the origin from
-- any member that may send units or hatch them (R82), the march by the
-- deadline estimate a mission takes for its planned route (origin, the gap
-- or approach its card is tied to, the target; x1.4 + 600, longer than the
-- straight walk a lead's capacity check times against its card's
-- freshness), both at the group pace of the slowest unit it may march with:
-- its free units, and what any of those members can hatch now or is
-- hatching for it. The members it saw are the only ones the assault hatches
-- at. It recruits from every member and neighbor allowed to send units, for
-- more mass (ruled), so a unit the estimate never saw (freed later, from a
-- nest it did not see, farther or slower), or a slower unit that evolution
-- opens to those members, can make the lead arrive after its card's
-- freshness: R87 confirms the target on sight, and a lead past its card's
-- freshness turns home unconfirmed.
local function estimate(s,a,tick,rules,units)
  local origin=a.nest.position
  local speed,far=math.huge,0
  for _,u in ipairs(units) do
    speed=math.min(speed,u.prototype.speed)
    far=math.max(far,math.sqrt((u.position.x-origin.x)^2+(u.position.y-origin.y)^2))
  end
  local breeders={}
  for _,n in ipairs(countable_members(s,a,tick,rules)) do
    breeders[#breeders+1]=n.unit_number
    for _,name in ipairs(brood.assault_spawn(n,a.base)) do speed=math.min(speed,prototypes.entity[name].speed) end
    far=math.max(far,math.sqrt((n.position.x-origin.x)^2+(n.position.y-origin.y)^2))
  end
  local pace=speed<math.huge and deadlines.group_pace(speed) or nil
  local path={origin}
  if a.via then path[#path+1]=a.via end
  path[#path+1]=a.report.position
  return deadlines.muster_walk(far,pace),pace and deadlines.at(deadlines.length(path),pace,0) or 0,breeders
end

-- The estimate an approach would take as the assault's card.
local function estimate_for(s,a,v,tick,rules,units)
  return estimate(s,{base=a.base,nest=v.nest,report=v.report,via=v.final_position and v.position},tick,rules,units)
end

-- The assault takes the approach v (R77 at its start, R90 on a retarget,
-- R93 on a re-aim, N-4 when its origin is replaced): its card, target,
-- sector, origin, route, the floor its seen fire sets and the muster, march
-- and members estimated for it. The card it leaves no longer holds a lead
-- window for it (M-1).
local function aim(s,a,v,exposure,rules,muster,march,breeders)
  local left=card_of(s,a)
  if left then left.assault_until=nil end
  a.card,a.target_name,a.sector,a.nest,a.report,a.front=v.contact_id,v.report.name,contacts.sector(v.report.position),v.nest,v.report,v.front
  a.via=v.final_position and {x=v.position.x,y=v.position.y}
  a.exposure,a.floor=exposure,math.min(math.max(7,exposure),rules.saving_limit)
  a.muster,a.march,a.breeders=muster,march,breeders
end

-- The assault aims at v and counts its free units for it: the units it
-- claimed before are released, and the card is estimated from the units it
-- counts now, before the update decides on it (N-2). A ready assault gathers
-- again, so the last-update rules judge it against its new estimate and
-- floor (I-1); it was counted ready once, also when it was saved ready
-- before counted_ready was kept (N-3).
local function retake(s,a,v,exposure,tick,rules,claimed,cache)
  aim(s,a,v,exposure,rules)
  for _,u in ipairs(a.claims or {}) do claimed[u]=nil end
  local count,units=free(s,a,tick,rules,claimed,cache)
  a.muster,a.march,a.breeders=estimate(s,a,tick,rules,units)
  if a.state=='ready' then a.counted_ready,a.state,a.ready=true,'gathering',nil end
  return count,units
end

-- An assault aims at its sector, not at one entity (R90). When its card
-- leaves the base book (the target was found missing), it turns to the
-- freshest card the base holds in the same sector, or else to the base's
-- weakest approach into seen fire. It keeps its units, eggs, gathering clock
-- and accounting; the last-update rule then follows the new card. Nil when
-- neither exists: the assault is cancelled.
local function retarget(s,a,base,tick,rules,claimed,cache)
  local n=living_members(s,base)[1]
  local v,exposure=intel.sector_approach(s,n,tick,rules,a.sector)
  if not (v and v.report) then
    v,exposure=intel.weakest_approach(s,n,tick,rules)
    if not (v and v.report and exposure>0) then return end
  end
  if not colonies.raid_allowed(v.nest,tick,rules) then return end
  local count,units=retake(s,a,v,exposure,tick,rules,claimed,cache)
  a.retargets=(a.retargets or 0)+1
  return card_of(s,a),count,units
end

-- When its origin nest dies or goes dormant, the assault takes its card's
-- approach from the origin the base now sends it from, and the card is
-- estimated again from there (N-4). A ready assault gathers again, so the
-- last-update rules judge it against the new estimate: when the card's last
-- tick has passed and no card of its sector holds, it ends 'expired'. A card
-- that yields no approach from a member that may raid keeps its estimate; it
-- ends as any card does.
local function reorigin(s,a,base,tick,rules,claimed,cache,count,units)
  local v,exposure=intel.sector_approach(s,living_members(s,base)[1],tick,rules,a.sector,
    function(_,_,card) return card.id==a.card end)
  if not (v and colonies.raid_allowed(v.nest,tick,rules)) then return count,units end
  return retake(s,a,v,exposure,tick,rules,claimed,cache)
end

-- The last tick the card's window still takes the muster and the march: the
-- window holds through the longest gathering, the muster and the march, and
-- 1,800 ticks for the operation model, but never past the card's freshness.
local function last_tick(card,started,unit_group,muster,march)
  local until_tick=started+unit_group.max_group_gathering_time+muster+march+recur_ticks
  return math.min(until_tick,card.seen+bases.report_ticks)-muster-march,until_tick
end

-- On its last update an assault that cannot go yet re-aims at the freshest
-- card of its sector whose window still takes the muster and the march past
-- this update (R93), keeping its units, eggs, clock and accounting as R90
-- does. Nil when there is none.
local function reaim(s,a,base,tick,rules,unit_group,units)
  local timed={}
  local function holds(v,_,card)
    if card.id==a.card then return false end
    local muster,march,breeders=estimate_for(s,a,v,tick,rules,units)
    timed[card.id]={muster,march,breeders}
    return tick+60<=last_tick(card,a.started,unit_group,muster,march)
  end
  local v,exposure=intel.sector_approach(s,living_members(s,base)[1],tick,rules,a.sector,holds)
  if not (v and v.report and colonies.raid_allowed(v.nest,tick,rules)) then return end
  local e=timed[v.contact_id]
  aim(s,a,v,exposure,rules,e[1],e[2],e[3])
  a.reaims=(a.reaims or 0)+1
  return true
end

-- The launched party is followed by its own table: a regrouped party keeps
-- it under a new id, and a lead handed over to an operation keeps its id.
local function track(s,a,tick)
  local trip=a.trip
  local operation=s.operations[trip.id]
  if operation then a.operation=operation end
  local op=(s.missions or {})[trip.id]==trip and trip or operation
  if op then
    a.hits=math.max(a.hits or 0,op.hits or 0)
    a.damage=math.max(a.damage or 0,op.damage or 0)
    a.destroyed=a.destroyed or op.lethal_hit==true
    return
  end
  -- The party's own death counts, on the march and after its handover.
  local deaths=(a.trip.deaths or 0)+(a.operation and a.operation.deaths or 0)
  funnel.count('assaults_ended',1,'lead')
  local outcome=a.operation and 'attacked' or 'repelled'
  note(a,{ended=tick,outcome=outcome,size=a.size,hits=a.hits or 0,damage=a.damage or 0,
    destroyed=a.destroyed or false,survivors=math.max(0,a.size-deaths)})
  close(s,a,tick)
end

-- Once every 60 ticks with the current offer and the scout nursery: gather,
-- mark ready, follow launched assaults to their end, cancel what can no
-- longer go. Gathering and ready assaults share one account, in base order:
-- the credits an earlier one needs to book its army (free units and eggs)
-- and the free units it counted are not this one's.
function assault.update(s,tick,rules,nursery)
  local root=storage.fed_assaults
  if not (root and next(root.bases)) then return end
  local unit_group=game.map_settings.unit_group
  local claimed,reserved,cache={},0,{}
  for _,id in ipairs(ordered.keys(root.bases)) do
    local a=root.bases[id]
    local base=bases.get(s,id)
    if a.state=='launched' then track(s,a,tick)
    elseif not base or #living_members(s,base)==0 then cancel(s,a,tick,'base')
    else
      local moved=not (a.nest.valid and a.nest.active)
      if moved then a.nest=living_members(s,base)[1] end
      local count,units=free(s,a,tick,rules,claimed,cache)
      local card=card_of(s,a)
      if not card then card,count,units=retarget(s,a,base,tick,rules,claimed,cache)
      elseif moved then count,units=reorigin(s,a,base,tick,rules,claimed,cache,count,units) end
      if not card then cancel(s,a,tick,'target')
      elseif tick-card.seen>bases.report_ticks then cancel(s,a,tick,'stale')
      else
        -- Assaults from before the estimate and its members were kept per
        -- card take them now.
        if not a.breeders then a.muster,a.march,a.breeders=estimate(s,a,tick,rules,units) end
        local last
        last,card.assault_until=last_tick(card,a.started,unit_group,a.muster,a.march)
        local eggs=brood.assault_eggs(id)
        if a.state=='gathering' then
          -- Gathering is over at the maximum gathering time or at the last
          -- update before the last tick, whichever comes first (R84): under
          -- vanilla settings the card's 9,600 ticks end long before the
          -- 36,000 of the longest gathering. No clutch starts that could
          -- not hatch by then.
          local credits=storage.fed_director.credits-reserved
          -- No breeding while the colony holds to defense, as for all brood.
          -- The last update is the last 60-tick update at or before the last tick (M-2).
          if not rules.defense_only then breed(s,a,tick,rules,count,eggs,rules.saving_limit or 0,nursery,credits,last-(last-tick)%60) end
          credits=storage.fed_director.credits-reserved
          eggs=brood.assault_eggs(id)
          a.count,a.goal=count,target_size(s,a,tick,rules,count,eggs,nursery,credits)
          local gathered=tick-a.started
          local full=eggs==0 and count>=a.goal
          -- Full at its floor it goes after the minimum gathering time. At
          -- the maximum gathering time it goes with the floor it can reach
          -- this cycle (the bank and brood room may never reach seven early
          -- in a game). On the last update its card holds, an assault that
          -- cannot go full at its floor, or whose card's last tick has
          -- already passed, re-aims at a fresher card of its sector if one
          -- holds longer (R93); otherwise it goes with the units present,
          -- whatever eggs are still due (R84 revised), even before the
          -- minimum gathering time: the witness window outranks vanilla's
          -- minimum gathering.
          local maxed=gathered>=unit_group.max_group_gathering_time
          local last_update=tick+60>last
          local going=full and count>=a.floor and tick<=last
          if last_update and not maxed and not going and reaim(s,a,base,tick,rules,unit_group,units) then
            a.count=count
          else
            local late=maxed or last_update
            local reachable=math.max(1,math.min(a.floor,last_update and count or a.goal))
            if (gathered>=unit_group.min_group_gathering_time or last_update) and tick<=last
                and ((full and count>=a.floor) or (late and count>=reachable)) then
              a.state,a.ready,a.floor=('ready'),tick,math.min(a.floor,count)
              if not a.counted_ready then funnel.count('assaults_ready',1,'lead') end
              a.counted_ready=true
            elseif late and eggs==0 then cancel(s,a,tick,'expired')
            end
          end
        elseif tick>card.assault_until then cancel(s,a,tick,'expired')
        else a.count=count end
        if root.bases[id]==a then reserved=reserved+count+eggs end
      end
      -- An assault cancelled in this pass reserves nothing and claims no unit.
      if root.bases[id]~=a then for _,n in ipairs(a.claims or {}) do claimed[n]=nil end end
    end
  end
end

-- After the draft's leads: a base without an assault, a front or a recent
-- assault, whose weakest approach lies in seen fire, starts one. Only an
-- approach whose card still takes the minimum gathering time, the muster and
-- the march counts, by the estimates the last-update rule uses; in the
-- weakest approach's sector the freshest such card is taken (R93).
function assault.consider(s,tick,rules)
  if not rules.model_missions or rules.defense_only or (rules.saving_limit or 0)<1 then return end
  local root=storage.fed_assaults or {bases={},next_after={}}
  for _,id in ipairs(ordered.keys(root.next_after)) do
    if tick>=root.next_after[id] then root.next_after[id]=nil end
  end
  for _,id in ipairs(ordered.keys(s.bases or {})) do
    local base=s.bases[id]
    local members=living_members(s,base)
    if not root.bases[id] and tick>=(root.next_after[id] or 0) and #members>0 and #base.book.cards>0
        and not front_active(s,base) then
      local cache,timed={},{}
      local function holds(w,fire,card)
        if fire<=0 or not w.report then return false end
        local _,units=fronts.capacity(s,w.nest,w.report,tick,counting_rules(rules,{}),cache,w.front)
        local muster,march,breeders=estimate_for(s,{base=id},w,tick,rules,units)
        timed[card.id]={muster,march,breeders}
        return tick+game.map_settings.unit_group.min_group_gathering_time<=last_tick(card,tick,game.map_settings.unit_group,muster,march)
      end
      -- Only a base whose weakest approach lies in seen fire assaults; an
      -- unguarded one goes as an ordinary lead.
      local v,exposure=intel.weakest_approach(s,members[1],tick,rules)
      if v and exposure>0 then v,exposure=intel.weakest_approach(s,members[1],tick,rules,holds) else v=nil end
      if v then v,exposure=intel.sector_approach(s,members[1],tick,rules,contacts.sector(v.report.position),holds) end
      if v and colonies.raid_allowed(v.nest,tick,rules) then
        root=state()
        local a={base=id,started=tick,state='gathering',ranged=0,melee=0}
        local e=timed[v.contact_id]
        aim(s,a,v,exposure,rules,e[1],e[2],e[3])
        root.bases[id]=a
        funnel.count('assaults_started',1,'lead')
      end
    end
  end
end

-- A launched lead of the assault's card: the assault follows it to its end.
function assault.launched(s,v,id,count)
  local a=v.kind=='lead' and assault.of(s,v.nest)
  if not (a and a.state=='ready' and a.card==v.contact_id) then return end
  a.state,a.op,a.size,a.trip=('launched'),id,count,s.missions[id]
  local card=card_of(s,a)
  if card then card.assault_until=nil end
  funnel.count('assaults_launched',1,'lead')
  note(a,{launched=id,size=count,gathered=a.ready-a.started})
end

function assault.status()
  local a=storage.fed_assaults
  if not a then return end
  local active={}
  for _,id in ipairs(ordered.keys(a.bases)) do
    local row=a.bases[id]
    active[#active+1]={base=id,state=row.state,card=row.card,target=row.target_name,sector=row.sector,exposure=row.exposure,floor=row.floor,
      goal=row.goal,count=row.count,size=row.size,started=row.started,retargets=row.retargets,reaims=row.reaims}
  end
  return {active=active,log=a.log,cancelled=a.cancelled}
end

return assault
