-- Field notes belong to the animal carrying them. A nest stores only coordinates
-- and dated observations, never remote LuaEntity handles.
local contacts = require("field.contact_map")
local groups = require("field.recruitment")
local experience = require("field.local_experience")
local survey=require('field.industry_survey')
local funnel=require('field.funnel')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local colonies=require('campaign.colonies')
local registry=require('field.nest_registry')
local trail=require('field.trail')
local brood=require('campaign.brood')
local budget=require('campaign.wave_budget')
local kinds=require('campaign.mission_kinds')
local intel = {}
local fresh_ticks, report_ticks, lead_ticks = 1800, bases.report_ticks, 3600
-- Trip guards are technical bounds, never a reason to turn home. The base
-- book keeps its dated defense sightings as base knowledge; no Phase 1 code
-- reads them yet.
local trip_cards, trip_defenses, book_cards, book_defenses, leads_per_base = 24, 64, 12, 128, 2
-- A wave's notes keep the trip bounds when two waves merge.
intel.trip_cards,intel.trip_defenses=trip_cards,trip_defenses
-- Dated notebook lists keep their newest records within these limits.
local dated={{'defenses',book_defenses},{'visits',12},{'radars',8},{'alarms',4},{'overdue_scouts',4},
  {'weak_points',8},{'lost_routes',8}}
local kept={}
for _,list in ipairs(dated) do kept[list[1]]=list[2] end
local directions = {{x=1,y=0},{x=0,y=1},{x=-1,y=0},{x=0,y=-1}}
local weapons=require('compat.weapons')
local industry=weapons.facility_roles
local purpose=require('field.target_purpose')
local arrival=require('field.arrival')

local function point(p) return {x=p.x,y=p.y} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function chunk(p) return {x=math.floor(p.x/32),y=math.floor(p.y/32)} end
local function key(p) return math.floor(p.x/32)..","..math.floor(p.y/32) end
local function learning(rules)
  if rules and rules.experience~=nil then return rules.experience end
  local switch=settings and settings.global and settings.global["fed-experience"]
  return not switch or switch.value
end

-- What scouts deliver belongs to the nest's base (bases.book). Readings taken
-- at the nest's own position stay with the nest: its pollution, the cars it
-- sees and its alarm pace.
local function readings(s,n)
  if not contacts.is_nest(n) then return end
  local entry=s.nests[s.index[n.unit_number] or 0]
  if not entry or entry.nest~=n then return end
  entry.readings=entry.readings or {}
  return entry.readings
end

local function record(list,item,limit)
  for i,old in ipairs(list) do
    if old.id==item.id then
      if old.seen>=item.seen then return false end
      table.remove(list,i)
      break
    end
  end
  table.insert(list,1,item)
  if #list>limit then table.remove(list) end
  return true
end

-- One dated report per nest. A witness can bring home a confirmed hit after
-- the opening closes. A later planner must check the way in again.
local function opening_bearer(op,u)
  return u and u.valid and (u.health or 0)>0 and op.recruits[u.unit_number] and
    u.commandable and u.commandable.parent_group==op.group
end

function intel.report_opening(s,op,cause,target,tick)
  local r=op.battle and op.battle.corridor
  local nest=op.nest
  if op.phase~='interior_attack' or op.legacy_profile or not r or not learning() or not contacts.is_nest(nest) then return end
  local book=bases.book(s,nest)
  if not book then return end
  if contacts.at_nest(nest,target) and dist(nest.position,r.gap)<=36^2 and dist(nest.position,cause.position)<=36^2 then
    book.opening={seen=tick,x=target.position.x,y=target.position.y,facility=target.name,approach=r.formation}
    op.battle.opening_hit=nil
  else
    local last=op.battle.opening_hit
    if not last or not opening_bearer(op,last.witness) then
      op.battle.opening_hit={witness=cause,seen=tick,x=target.position.x,y=target.position.y,facility=target.name,approach=r.formation}
    elseif last.witness==cause then
      last.seen=tick
    end
  end
end

function intel.deliver_opening(s,op,tick)
  local last=op.battle and op.battle.opening_hit
  if not last or op.legacy_profile or not learning() or tick<last.seen or tick-last.seen>1200 then return end
  local u,nest=last.witness,op.nest
  if not (contacts.is_nest(nest) and opening_bearer(op,u) and groups.owned(op) and u.force==nest.force and
      u.surface==nest.surface and dist(nest.position,u.position)<=8^2) then return end
  local book=bases.book(s,nest)
  if book and (not book.opening or last.seen>=book.opening.seen) then
    book.opening={seen=last.seen,x=last.x,y=last.y,facility=last.facility,approach=last.approach}
  end
end

function intel.opening_history(book,position,tick)
  local row=book and book.opening
  if row and position and tick>=row.seen and tick-row.seen<=1200 and dist(position,row)<=16^2 then
    local route=row.approach=='split' and ' through a second opening' or row.approach=='reinforce' and ' through the shared opening' or ''
    return 'Paid group hit '..row.facility..route..' inside this wall at tick '..row.seen..'. Recheck the opening.'
  end
end

local function get(list,id)
  for _,item in ipairs(list) do if item.id==id then return item end end
end

local function live(n)
  return contacts.is_nest(n) and n.active and not n.surface.peaceful_mode and not n.surface.no_enemies_mode
end

local function generated(surface,p)
  return not surface.is_chunk_generated or surface.is_chunk_generated(chunk(p))
end

-- Order dated cards as seen from one point. The card a trip was sent for leads.
local function ranked(cards,from,wanted)
  local rows={}
  for _,card in ipairs(cards) do
    rows[#rows+1]={card=card,id=card.id,risk=card.risk,purpose_rank=card.purpose_rank or 0,
      distance=dist(from,card.position)}
  end
  table.sort(rows,function(a,b)
    if wanted and (a.id==wanted)~=(b.id==wanted) then return a.id==wanted end
    return contacts.rank_sighting(a,b)
  end)
  local result={}
  for i,row in ipairs(rows) do result[i]=row.card end
  return result
end

-- Dated cards in the order a trip keeps them, as seen from the point.
function intel.rank_cards(cards,from) return ranked(cards,from) end

-- Drop the lowest-ranked cards beyond the limit. The rest keep their order.
local function keep_best(cards,from,limit)
  while #cards>limit do
    local worst=ranked(cards,from)[#cards]
    for i,card in ipairs(cards) do
      if card==worst then table.remove(cards,i) break end
    end
  end
end

local function in_view(unit,e)
  return contacts.hostile(unit,e) and dist(unit.position,e.position)<=units.sight(unit)^2
end
local function away(outside_home,e) return not outside_home or dist(outside_home,e.position)>36^2 end

-- The turret scan from the scout's own position: every offensive turret in
-- view and more than 36 tiles from home becomes a dated defense sighting with
-- the reach a walking unit meets (none for vanilla artillery). A full scan
-- marks the sightings blind.
local function turret_scan(unit,tick,outside_home)
  local turrets=contacts.turrets(unit,units.sight(unit),trip_defenses)
  local defenses={blind=turrets.blind}
  for _,e in ipairs(turrets) do
    local p=in_view(unit,e) and away(outside_home,e) and weapons.of(e)
    if p and p.offensive then
      defenses[#defenses+1]={id=e.unit_number,name=e.name,type=e.type,position=point(e.position),
        reach=weapons.walker_reach(p,e.quality and e.quality.range_multiplier),seen=tick}
    end
  end
  return defenses,turrets
end

-- One scan from the scout's own position. Each card keeps the defenses seen
-- covering its objective in the same scan. Defenses are no cards: every seen
-- weapon becomes a dated defense sighting of the turret scan. Entities stay
-- out of the notes.
local function inspect(unit,tick,origin,wanted,observe_shift,outside_home)
  local sight=units.sight(unit)
  local seen=contacts.scout_contacts(unit,sight)
  local defenses,turrets=turret_scan(unit,tick,outside_home)
  -- Every card of the scan is judged against one cover list: the walls and
  -- gates in view and the turrets of the turret scan.
  local found,entities,productive={},{},false
  local cover={saturated=seen.saturated or #seen>=48}
  for _,e in ipairs(seen) do
    if contacts.is_objective(e) and in_view(unit,e) then
      if contacts.role(e.type)~='defense' then
        if away(outside_home,e) then
          if industry[e.type] and e.status==defines.entity_status.working then productive=true end
          found[#found+1]=e
        end
      elseif e.type=='wall' or e.type=='gate' then cover[#cover+1]=e end
    end
  end
  for _,e in ipairs(turrets) do
    if in_view(unit,e) then cover[#cover+1]=e end
  end
  local cards={}
  for _,e in ipairs(found) do
    local rank,evidence=purpose.observe(e,unit)
    local card={id=e.unit_number,kind=e.type,name=e.name,position=point(e.position),origin=origin,
      seen=tick,hops=0,trail={origin},productive=productive,health=e.health,max_health=e.max_health,
      force_index=e.force.index,purpose_rank=rank,purpose=evidence}
    card.front,card.risk,card.guns,card.approach_guns=contacts.front_key(unit,e,cover)
    -- A full scan has room for the complete eight-tile patch around this radar.
    card.isolated=e.type=="radar" and not seen.saturated and #seen<48 and not productive and dist(unit.position,e.position)<=(sight-8)^2
    cards[#cards+1]=card
    entities[card.id]=e
  end
  return ranked(cards,unit.position),entities,defenses,observe_shift and survey.shift_note(unit,seen,tick,wanted) or nil
end

-- Every turret the scout sees is a dated defense sighting of its trip.
local function file_defenses(notes,defenses)
  for _,sighting in ipairs(defenses) do record(notes.defenses,sighting,trip_defenses) end
end

-- A scout keeps every distinct sighting of its trip, the goal of the trip
-- first, then the best. The newer sighting of an entity replaces the older.
local function carry(notes,cards,defenses,home,wanted)
  local merged={}
  for _,card in ipairs(cards) do merged[#merged+1]=card end
  for _,card in ipairs(notes.cards) do
    if not get(cards,card.id) then merged[#merged+1]=card end
  end
  notes.cards={}
  for i,card in ipairs(ranked(merged,home,wanted)) do
    if i>trip_cards then break end
    notes.cards[i]=card
  end
  file_defenses(notes,defenses)
end

-- Content alone turns a scout home: one unguarded worthwhile objective. A
-- blind scan cannot show that an objective is unguarded, and a turret the
-- trip saw earlier still covers what lies in its reach.
local function enough(cards,defenses,turrets)
  if defenses.blind then return false end
  for _,card in ipairs(cards) do
    if card.guns==0 and card.purpose_rank>=3 and not (turrets and trail.in_reach(turrets,card.position)) then return true end
  end
  return false
end

-- The cards of a scan the notebook lacks, holds stale, or holds changed.
local function news(book,cards,tick)
  local list={}
  for _,card in ipairs(cards) do
    local previous=get(book.cards,card.id)
    if not previous or tick-previous.seen>fresh_ticks or previous.front~=card.front or
        previous.purpose~=card.purpose or previous.health~=card.health then list[#list+1]=card end
  end
  return list
end

local function mark_radar(book,card)
  if not card.productive and not card.isolated then return end
  local sector=key(card.position)
  local old=get(book.radars,sector)
  if old and old.seen>=card.seen then return end
  local previous=old and card.seen-old.seen<=report_ticks and old.count or 0
  record(book.radars,{id=sector,seen=card.seen,count=card.productive and 0 or previous+1},kept.radars)
end

-- The notebook keeps the best current cards as ranked from its base's anchor. Cards
-- too old to report are dropped first, so a fresh card always finds room.
local function file_card(book,card,from,tick)
  for i=#book.cards,1,-1 do
    if tick-book.cards[i].seen>report_ticks then table.remove(book.cards,i) end
  end
  if not record(book.cards,card,math.huge) then return false end
  keep_best(book.cards,from,book_cards)
  return get(book.cards,card.id)==card
end

-- Delivery at the base opens a card's lead window. The same sighting
-- delivered again keeps its first delivery.
local function accept(book,card,learn,from,tick)
  local old=get(book.cards,card.id)
  if not (old and old.seen>=card.seen) then card.delivered=tick end
  local stored=file_card(book,card,from,tick)
  if stored and learn then mark_radar(book,card) end
  return stored
end

-- A hit on a wall or turret is no card. Defenses only describe cover. A hit
-- is delivered when it is filed at the base.
local function field_hit(book,anchor,n,id,name,kind,position,health,seen,delivered,tick)
  if contacts.role(kind)=='defense' then return end
  file_card(book,{id=id,name=name,kind=kind,impact=true,position=point(position),health=health,
    seen=seen,delivered=delivered,origin=n.unit_number,hops=0,trail={n.unit_number}},anchor,tick)
end

function intel.impact(s,n,target,tick)
  -- A hit on a wall or turret is no card.
  if contacts.role(target.type)=='defense' then return end
  local book,base=bases.book(s,n)
  if not book then return end
  field_hit(book,base.anchor,n,target.unit_number,target.name,target.type,target.position,target.health,tick,tick,tick)
  registry.witness(s,n.unit_number,tick)
end

local function migrate_hits(entry,book,anchor,n,tick)
  local old=entry.contacts
  if not old then return end
  entry.contacts=nil
  for i=#old,1,-1 do
    local c=old[i]
    if c.seen<=tick and tick-c.seen<=report_ticks then
      -- In 0.2 the only trustworthy saved observations are id, health, x, y
      -- and tick. Even reading c.entity.valid would disclose a later change.
      -- A 0.2 hit was filed at the nest when it was seen.
      field_hit(book,anchor,n,c.id,"reported structure","unknown",{x=c.x,y=c.y},c.health,c.seen,c.seen,tick)
    end
  end
end

-- Frontier waypoints are read from terrain only. The nest cannot see buildings
-- or cliffs there, and a blocked walk is retried later. A generated tile is
-- ground when it shares no collision layer with the smallest recruit.
local walker='small-biter'
local nearby={}
for y=-4,4 do
  for x=-4,4 do if x*x+y*y<=16 then nearby[#nearby+1]={x=x,y=y} end end
end
table.sort(nearby,function(a,b)
  local da,db=a.x*a.x+a.y*a.y,b.x*b.x+b.y*b.y
  if da~=db then return da<db end
  return a.y<b.y or a.y==b.y and a.x<b.x
end)

local function ground(surface,x,y,layers)
  if not generated(surface,{x=x,y=y}) then return false end
  local tile=surface.get_tile(x,y)
  for layer in pairs(layers) do
    if tile.collides_with(layer) then return false end
  end
  return true
end

-- The frontier point itself, or the centre of the nearest ground tile within
-- four tiles, searched nearest first in a fixed order.
local function walkable(surface,p)
  local layers=prototypes.entity[walker].collision_mask.layers
  local x,y=math.floor(p.x),math.floor(p.y)
  for i,o in ipairs(nearby) do
    if ground(surface,x+o.x,y+o.y,layers) then
      if i==1 then return p end
      return {x=x+o.x+.5,y=y+o.y+.5}
    end
  end
end

local function frontier(n,book,own,tick,diagonal)
  local plume
  if diagonal and own.rising and own.pollution then
    for _,visit in ipairs(book.visits) do
      if visit.position and visit.pollution and visit.pollution>own.pollution+1
          and visit.seen<=tick and tick-visit.seen<=1800 and (not plume or visit.pollution>plume.pollution) then
        plume=visit
      end
    end
  end
  local chosen,oldest,alignment
  for k=0,(diagonal and 7 or 3) do
    local offset=diagonal and math.floor(k/2) or k
    local direction=directions[(n.unit_number+offset)%4+1]
    local dx,dy=direction.x*48,direction.y*48
    if diagonal and k%2==1 then
      local next_dir=directions[(n.unit_number+offset+1)%4+1]
      dx,dy=(direction.x+next_dir.x)*34,(direction.y+next_dir.y)*34
    end
    local dest=walkable(n.surface,{x=n.position.x+dx,y=n.position.y+dy})
    if dest then
      local visited=get(book.visits,key(dest))
      local missed=book.overdue_scouts and get(book.overdue_scouts,key(dest))
      local last=visited and visited.seen or -1
      local toward=plume and (dx*(plume.position.x-n.position.x)+dy*(plume.position.y-n.position.y)) or 0
      if (not missed or tick-missed.seen>=3600) and (not visited or tick-last>=900)
        and (not oldest or last<oldest or last==oldest and toward>alignment) then
        chosen,oldest,alignment=dest,last,toward
      end
    end
  end
  return chosen
end

-- A reconnaissance trip whose carrier died, or whose deadline passed with the
-- carrier away from home, leaves its base a lost route: the heading and
-- sector the trip was sent toward and the tick. A trail was sent along its
-- first leg; any other trip along the bearing from its origin to its
-- waypoint. The base learns nothing of where or how the carrier was lost. A
-- lost scout or trail carrier also marks the cell it went to as overdue. A
-- lost escort's route is marked escorted: it never calls for another escort,
-- and neither does a later loss within 45 degrees of an escorted route.
function intel.record_loss(s,op,tick)
  local unit,v=op.scout,op.spec
  local alive=unit.valid and op.group.valid and unit.commandable and unit.commandable.parent_group==op.group
  funnel.count(alive and "recon_timeout" or "recon_lost",1,v.kind)
  local base=bases.get(s,op.base)
  local book=base and base.book
  if not book then return end
  local sent=op.field_notes and op.field_notes.trail and op.field_notes.trail.sent
  local goal=sent and sent.position or v.position
  local heading=sent and sent.heading or math.deg(math.atan2(goal.y-op.origin.y,goal.x-op.origin.x))%360
  book.lost_routes=book.lost_routes or {}
  local escorted=v.kind=='escort' or trail.escorted_near(book.lost_routes,heading,tick)
  table.insert(book.lost_routes,1,{heading=heading,sector=contacts.sector(goal),seen=tick,escorted=escorted or nil})
  if #book.lost_routes>kept.lost_routes then table.remove(book.lost_routes) end
  funnel.count("lost_routes",1,v.kind)
  if not alive and (v.kind=='scout' or v.kind=='trail') then
    book.overdue_scouts=book.overdue_scouts or {}
    record(book.overdue_scouts,{id=key(goal),seen=tick},kept.overdue_scouts)
  end
end

-- The pursuit names the goal apart from the nest that leaves for it.
local function spec(n,kind,position,suffix,label,limit)
  return {source="intel",nest=n,kind=kind,position=point(position),id=kind..":"..n.unit_number..":"..suffix,
    pursuit=kind..":"..suffix,label=label,limit=limit or 1}
end

-- A delivered card supports a lead for a window after its delivery. Cards
-- from older saves carry no delivery: their sighting counts as their delivery.
local function lead_until(card)
  local window=(card.delivered or card.seen)+lead_ticks
  -- An assault gathering for the card (R77) holds its window open while the
  -- card is current.
  if card.assault_until then window=math.max(window,math.min(card.assault_until,card.seen+report_ticks)) end
  return window
end

-- A scouted card, or a hit that names its target, can be confirmed against
-- a dated report on arrival. A 0.2 hit knows only a position.
local function reportable(card)
  return card.front or (card.impact and card.kind~="unknown")
end

-- A lead is sized by the planner from the normal raid capacity.
local function contact_mission(n,card,tick)
  local until_tick=lead_until(card)
  local recent=tick<=until_tick
  local kind=recent and "lead" or "search"
  local v=spec(n,kind,card.position,card.id..":"..card.seen,
    (recent and "Advance to last reported " or "Search old position of ")..card.name)
  v.contact_id,v.seen,v.fresh_until=card.id,card.seen,until_tick
  v.pursuit="card:"..card.id
  v.front=card.front or "unknown"
  v.purpose_rank,v.purpose=card.purpose_rank,card.purpose
  if card.purpose then v.label=v.label.." ("..card.purpose..")" end
  if recent and reportable(card) and dist(n.position,card.position)>36^2 then
    v.report={position=point(card.position),unit_number=card.id,name=card.name,type=card.kind,
      health=card.health,max_health=card.max_health,force_index=card.force_index,seen=card.seen,fresh_until=until_tick,
      purpose_rank=card.purpose_rank,purpose=card.purpose}
  end
  if card.front then v.label=v.label.." [last observed "..contacts.brief(card.front).."]" end
  return v
end

-- Re-read only the nest's notebook when a queued research choice returns.
-- A fresher report, a missing card or a new defensive footprint invalidates it.
function intel.current_report(s,v,tick)
  if not (s and v and v.report and live(v.nest)) then return end
  local book=bases.book(s,v.nest)
  local card=book and get(book.cards,v.contact_id)
  if not card or tick<card.seen or tick>lead_until(card)
      or card.seen~=v.seen or (card.front or "unknown")~=v.front then return end
  local current=contact_mission(v.nest,card,tick).report
  local old=v.report
  if current and current.unit_number==old.unit_number and current.name==old.name and current.type==old.type
      and current.force_index==old.force_index and current.health==old.health and current.max_health==old.max_health
      and dist(current.position,old.position)==0 then return current end
end

-- The fire a lead knows it walks into: the base's current defense sightings
-- whose reach covers its straight march from the origin through its via
-- point to the goal, and never fewer guns than the card's own sighting saw
-- at the goal.
function intel.lead_exposure(s,v,tick)
  local book=bases.book(s,v.nest)
  if not book then return 0 end
  local seen={}
  for _,sighting in ipairs(book.defenses) do
    if tick-sighting.seen<=report_ticks then seen[#seen+1]=sighting end
  end
  local path={v.nest.position,v.position}
  if v.final_position then path[#path+1]=v.final_position end
  local card=get(book.cards,v.contact_id)
  return math.max(trail.exposure(seen,path),card and card.guns or 0)
end

local function visited(report,id)
  for _,nest in ipairs(report.trail) do if nest==id then return true end end
  return false
end

local function pursued(s,base,pursuit)
  for _,trip in pairs(s.missions or {}) do
    if trip.base==base.id and trip.spec.pursuit==pursuit then return true end
  end
  return false
end

local function member(base,id)
  for _,other in ipairs(base.members) do if other==id then return true end end
  return false
end

-- Relays carry reports only between bases: one relay per report and receiving
-- base, between the closest pair of living members, under the same identity
-- whichever member proposes it.
local function relay(s,base,book,tick,learn,memo)
  local reports={}
  if learn then
    for _,a in ipairs(book.alarms) do if member(base,a.origin) and tick-a.seen<1800 then reports[#reports+1]=a end end
  end
  for _,card in ipairs(book.cards) do if tick-card.seen<=report_ticks and card.hops<2 then reports[#reports+1]=card end end
  if #reports==0 then return end
  local links=memo and memo.links[base.id]
  if not links then
    links=bases.links(s,base,144)
    if memo then memo.links[base.id]=links end
  end
  for _,report in ipairs(reports) do
    for _,link in ipairs(links) do
      local to=link.to
      local pursuit="relay:"..link.base.id..":"..report.id..":"..report.seen
      if live(to) and not visited(report,to.unit_number) and not pursued(s,base,pursuit) then
        local destination=bases.book(s,to)
        local copy=get(report.alarm and destination.alarms or destination.cards,report.id)
        if not copy or copy.seen<report.seen then
          local v=spec(link.from,"relay",to.position,to.unit_number..":"..report.id..":"..report.seen,
            report.alarm and "Deliver a dated alarm to the neighboring nest" or "Carry a dated field report to the neighboring nest")
          v.receiver,v.payload,v.pursuit=to,report,pursuit
          return v
        end
      end
    end
  end
end

local function has_spare(n,rules)
  return groups.capacity(n,1,(rules.reserve and 3 or 2)+colonies.garrison(n))>0
end

-- One draft asks for the same proposals many times: once per origin and again
-- for every eligibility check. A draft memo, made for one draft and one rules
-- table, keeps each nest's proposals, its spare check and each base's links
-- for that draft. Nothing a proposal reads changes within one draft.
function intel.draft_memo() return {proposals={},spare={},links={}} end

local function spare_in(spare,n,rules)
  local id=n.unit_number
  if spare[id]==nil then spare[id]=has_spare(n,rules) end
  return spare[id]
end

-- A mission drawn from the base's knowledge leaves from the member nearest
-- its goal that has a recruit to spare, or from the nearest living member when
-- none has one, where the planner can offer breeding instead.
local function origin_for(s,base,position,rules,spare)
  local order={}
  for _,e in ipairs(bases.members(s,base)) do
    if live(e.nest) then order[#order+1]={nest=e.nest,d=dist(e.nest.position,position)} end
  end
  table.sort(order,function(a,b) return a.d<b.d or (a.d==b.d and a.nest.unit_number<b.nest.unit_number) end)
  for _,row in ipairs(order) do
    if spare_in(spare,row.nest,rules) then return row.nest end
  end
  return order[1] and order[1].nest
end

-- A trail leaves on Medium and above from a nest in the scent list that has
-- a stocked scout. The trail is the nest's own, whatever its base knows. An
-- origin whose chosen trail did not launch offers none for one credit period.
local function scented(s,n,tick,rules)
  local director=storage and storage.fed_director
  if rules.difficulty=='easy' or not director or not brood.take_scout(n) then return false end
  for _,e in ipairs(budget.scent_origins(director,s,tick)) do
    if e.nest==n then return not (e.trail_held_until and tick<e.trail_held_until) end
  end
  return false
end

-- A chosen trail or escort that did not launch holds the trail offers of its
-- origin for one credit period, on the origin's registry entry.
function intel.trail_unlaunched(s,v,tick)
  if not (kinds.follows_trail(v.kind) and v.nest.valid) then return end
  local slot=s.index[v.nest.unit_number]
  local entry=slot and s.nests[slot]
  if entry and entry.nest==v.nest then entry.trail_held_until=tick+budget.income_period end
end

-- A card a trail scout saw through a weak point is approached through that
-- weak point while the notebook still holds it open.
local function gap_approach(book,card)
  local w=card.weak_point and trail.find_weak_point(book.weak_points or {},card.weak_point)
  if w then return {position=point(w.position),goal=point(card.position),seen=w.seen,weak_point=w.id} end
end

-- The mission a card supports from the origin. A lead whose goal a trail
-- scout saw through a weak point, or along a confirmed approach, marches via it.
local function card_mission(book,origin,card,tick,learn)
  local v=contact_mission(origin,card,tick)
  local approach=v.kind=="lead" and (gap_approach(book,card) or learn and experience.approved(book,card.id,tick))
  if approach and dist(approach.goal,card.position)<=1 then
    v.approach=approach
    v.final_position=v.position
    v.position=point(approach.position)
    v.label=(approach.weak_point and "Advance through the scouted gap to " or "Advance via the scout's confirmed approach to ")..card.name
    v.id=v.id..":via:"..approach.seen
  end
  return v
end

-- The card an assault of the base (R77) is gathering for, if any.
local function assault_card(base)
  local a=storage and storage.fed_assaults and storage.fed_assaults.bases[base.id]
  return a and a.card
end

-- The leads the base's current cards support, in card ranking order: a
-- card seen no longer than report_ticks ago that can be confirmed, not
-- already pursued, beyond the origin's own sight, while its lead window is
-- open. Each comes with its seen fire and its card.
local function approaches(s,n,tick,rules)
  local book,base=bases.book(s,n)
  if not book then return {} end
  local learn,spare,list=learning(rules),{},{}
  for _,card in ipairs(ranked(book.cards,base.anchor)) do
    if tick>=card.seen and tick-card.seen<=report_ticks and tick<=lead_until(card) and reportable(card)
        and not pursued(s,base,"card:"..card.id) then
      local origin=origin_for(s,base,card.position,rules,spare)
      if origin and dist(origin.position,card.position)>36^2 then
        local v=card_mission(book,origin,card,tick,learn)
        list[#list+1]={v=v,exposure=intel.lead_exposure(s,v,tick),card=card}
      end
    end
  end
  return list
end

-- The weakest known approach of the base (R77): among the leads its fresh
-- cards support (a dated report, an open lead window, beyond the origin's own
-- sight), the one with the least seen fire on its march and at its goal; ties
-- keep the card ranking. Danger notes and route failures do not filter it:
-- they may shape where an assault goes, never whether one comes. With
-- accept, only approaches it accepts (given the approach, its seen fire and
-- its card) count.
function intel.weakest_approach(s,n,tick,rules,accept)
  local best,least
  for _,row in ipairs(approaches(s,n,tick,rules)) do
    if (not least or row.exposure<least) and (not accept or accept(row.v,row.exposure,row.card)) then
      best,least=row.v,row.exposure
    end
  end
  return best,least
end

-- The approach an assault turns to in its sector (R90, R93): the freshest
-- current card the base holds there whose lead window is open (only such a
-- card yields a lead with a dated report) and that accept takes, if given;
-- ties keep the card ranking.
function intel.sector_approach(s,n,tick,rules,sector,accept)
  local best,exposure,seen
  for _,row in ipairs(approaches(s,n,tick,rules)) do
    if contacts.sector(row.card.position)==sector and (not seen or row.card.seen>seen)
        and (not accept or accept(row.v,row.exposure,row.card)) then
      best,exposure,seen=row.v,row.exposure,row.card.seen
    end
  end
  return best,exposure
end

-- Every member offers what its base knows from the same origin and under the
-- same identity, so a draft holds each base mission once. A goal the base
-- already pursues is not offered again. The card of the base's assault comes
-- first and is not held back by danger notes or route failures.
function intel.propose(s,n,tick,rules,memo)
  if not live(n) then return {} end
  local book,base=bases.book(s,n)
  if not book then return {} end
  local cached=memo and memo.proposals[n.unit_number]
  if cached then return cached end
  local own=readings(s,n)
  local result,spare={},memo and memo.spare or {}
  local learn=learning(rules)
  local function shared(kind,position,suffix,label)
    if pursued(s,base,kind..":"..suffix) then return end
    local origin=origin_for(s,base,position,rules,spare)
    return origin and spec(origin,kind,position,suffix,label)
  end
  if learn and rules.alternate_route then
    local site,phase=survey.shift_prediction(book,n.surface,tick)
    local v=site and shared('scout',site.position,'power-window:'..site.id,
      'Recheck '..site.name..' near '..phase..': two power outages on separate days with operation seen between.')
    if v then
      v.shift_goal=site.id
      result[#result+1]=v
    end
  end
  local subject=learn and rules.alternate_route and survey.pending(book,tick)
  local check=subject and shared('survey',subject.position,subject.id..':'..subject.struck,
    'Verify whether '..subject.name..' still works after the observed pole loss')
  if check then
    check.subject,check.contact_id,check.seen=subject,subject.id,subject.struck
    result[#result+1]=check
  end
  local route=learn and rules.alternate_route and experience.probe(book,tick)
  local probe=route and shared("probe",route.position,route.target..":"..route.side..":"..route.seen,
    "Test the observed "..route.side.." approach to "..route.name.." with one scout")
  if probe then
    probe.contact_id,probe.seen,probe.route_side=route.target,route.seen,route.side
    result[#result+1]=probe
  end
  local offered=0
  local assaulted=assault_card(base)
  local cards=ranked(book.cards,base.anchor)
  for i,card in ipairs(cards) do
    if card.id==assaulted then table.insert(cards,1,table.remove(cards,i)) break end
  end
  for _,card in ipairs(cards) do
    local age=tick-card.seen
    local recent=tick<=lead_until(card)
    local bias=learn and get(book.radars,key(card.position))
    local assault=card.id==assaulted
    local origin
    if age>=0 and age<=report_ticks and (recent or rules.alternate_route)
      and (assault or not learn or not recent or not experience.problem(book,card.id,tick))
      and not (card.kind=="radar" and bias and bias.count>=2 and tick-bias.seen<=report_ticks)
      and not pursued(s,base,"card:"..card.id) then
      origin=origin_for(s,base,card.position,rules,spare)
      -- A recent card the origin sees from its own position is its own
      -- objective raid, not a lead; a search for an old card stays.
      if origin and recent and dist(origin.position,card.position)<=36^2 then origin=nil end
    end
    if origin and (assault or not learn or not recent or experience.open_front(book,readings(s,origin),tick,rules)) then
      local v=card_mission(book,origin,card,tick,learn)
      result[#result+1]=v
      offered=offered+1
      if offered==leads_per_base then break end
    end
  end
  local runner=rules.reserve and relay(s,base,book,tick,learn,memo)
  if runner then result[#result+1]=runner end
  local prediction=learn and rules.alternate_route and survey.prediction(book,tick)
  local ore=prediction and shared('scout',prediction.position,'ore:'..prediction.pole,
    'Check for new drills at a previously seen ore-site pole; similar sites developed into outposts')
  if ore then
    ore.prediction=prediction.pole
    result[#result+1]=ore
  end
  local p=frontier(n,book,own,tick,learn and rules.alternate_route)
  if p then
    local cell=chunk(p)
    local v=spec(n,"scout",p,cell.x..":"..cell.y,own.rising and "Scout neighboring ground for the source of rising pollution" or "Send one scout to explore and return")
    result[#result+1]=v
  end
  -- After two recent losses within 45 degrees of each other, the next scout
  -- along that route goes with an escort, while the nest has a unit to spare
  -- and the bank pays at least one; otherwise a lone trail avoids the route.
  if scented(s,n,tick,rules) then
    local route=trail.lost_pair(book.lost_routes,tick)
    local v
    if route and (rules.recruit_limit or 0)>=1 and spare_in(spare,n,rules) then
      v=spec(n,'escort',n.position,'lost:'..route.seen,trail.escort_label)
      v.heading,v.pursuit=route.heading,'escort:'..n.unit_number
    else
      v=spec(n,'trail',n.position,'scent',trail.label)
      v.pursuit='trail:'..n.unit_number
    end
    result[#result+1]=v
  end
  if memo then memo.proposals[n.unit_number]=result end
  return result
end

function intel.eligible(s,v,tick,rules,memo)
  if not live(v.nest) then return false end
  for _,trip in pairs(s.missions or {}) do
    if trip.spec.id==v.id then return false end
  end
  local book=bases.book(s,v.nest)
  for _,candidate in ipairs(intel.propose(s,v.nest,tick,rules,memo)) do
    if v.id==candidate.id then return true end
    -- An offered origin stays valid while it can still send: the base still
    -- offers the same goal under the same terms, only from another member.
    local from=candidate.kind..":"..candidate.nest.unit_number..":"
    if v.pursuit and candidate.pursuit==v.pursuit and candidate.nest~=v.nest and candidate.id:sub(1,#from)==from
        and v.id==candidate.kind..":"..v.nest.unit_number..":"..candidate.id:sub(#from+1)
        and spare_in(memo and memo.spare or {},v.nest,rules)
        and (candidate.kind~="lead" or not learning(rules) or experience.open_front(book,readings(s,v.nest),tick,rules)) then
      return true
    end
  end
  return false
end

function intel.begin(s,op,tick)
  local book=bases.book(s,op.nest)
  local own=readings(s,op.nest)
  local p=op.nest.position
  if book and op.spec and op.spec.prediction then survey.depart(book,op.spec.prediction,tick) end
  if book and op.spec and op.spec.shift_goal then survey.depart_shift(book,op.spec.shift_goal,tick) end
  local baseline=op.nest.surface.get_pollution and op.nest.surface.get_pollution(p)
  op.field_notes={stage="out",visits={},cards={},defenses={},pollution=baseline,rising=own and own.rising}
  if not kinds.follows_trail(op.spec.kind) then
    -- Every other scouting party keeps the trail's caution (R79), whether a
    -- scout or an ordinary unit carries it: reach + margin from the base's
    -- current defense sightings and from every turret it sees, observing a
    -- goal inside it from outside.
    local scout=op.scout
    if book and kinds.is_recon(op.spec.kind) and scout and scout.valid then
      local fresh={}
      for _,d in ipairs(book.defenses) do if tick-d.seen<=report_ticks then fresh[#fresh+1]=d end end
      local caution=trail.caution(fresh,book.lost_routes,tick)
      op.field_notes.caution=caution
      local p=trail.stand_off(caution,scout.position,op.spec.position)
      if dist(p,op.spec.position)>0 then
        op.field_notes.standoff=p
        return {position=point(p)}
      end
    end
    return
  end
  local routes=book and book.lost_routes
  -- The pair an escort leaves for is escorted once; it is marked as it leaves.
  local first,second
  if op.spec.kind=='escort' then first,second=trail.lost_pair(routes,tick) end
  local start=trail.begin(op,routes,tick)
  if first and not start.outcome then first.escorted,second.escorted=true,true end
  return start
end

local function deliver_relay(s,op,tick,learn)
  local v=op.spec
  local to=v.receiver
  local source=v.payload
  if not source or not live(to) or tick-source.seen>(source.alarm and 1800 or report_ticks) then return false end
  local book,base=bases.book(s,to)
  if not book then return false end
  local copy={}
  for k,val in pairs(source) do copy[k]=val end
  copy.trail={}
  for _,id in ipairs(source.trail) do copy.trail[#copy.trail+1]=id end
  copy.trail[#copy.trail+1]=to.unit_number
  copy.hops=source.hops+1
  if copy.alarm and learn then
    copy.foreign=true
    record(book.alarms,copy,kept.alarms)
  elseif not copy.alarm and accept(book,copy,learn,base.anchor,tick) then registry.witness(s,to.unit_number,tick) end
  return true
end

-- A delivered card is witnessed by the member nest that received it.
local function delivered(s,member,kind,tick)
  funnel.count("cards_delivered",1,kind)
  registry.witness(s,member.unit_number,tick)
end

-- The best card goes in last and leads the notebook. Count the cards that
-- were stored and are still kept after the notebook dropped its worst.
-- The newest defense sighting goes in last and leads its list.
local function deliver_sightings(s,member,book,cards,defenses,from,tick,learn,kind)
  local filed={}
  for i=#cards,1,-1 do
    local card=cards[i]
    if tick-card.seen<=report_ticks and accept(book,card,learn,from,tick) then filed[#filed+1]=card end
  end
  for _,card in ipairs(filed) do
    if get(book.cards,card.id)==card then delivered(s,member,kind,tick) end
  end
  for i=#defenses,1,-1 do record(book.defenses,defenses[i],kept.defenses) end
end

-- A commanded wave's scan (spec 5.7.1): the scout's card and defense rules
-- from the observing member's own position, carried in the wave's notes as a
-- trip carries them, best cards ranked from home. Returns the scan's defense
-- sightings (with blind set when the scan was full).
function intel.wave_scan(notes,unit,tick,home)
  local cards,_,defenses=inspect(unit,tick,nil,nil,false,nil)
  carry(notes,cards,defenses,home)
  return defenses
end

-- Files a wave's cards and defense sightings at the member nest of its base,
-- by the same rules as a returning scout's, ranked from the base anchor.
function intel.file_sightings(s,nest,cards,defenses,tick)
  local book,base=bases.book(s,nest)
  deliver_sightings(s,nest,book,cards,defenses,base.anchor,tick,learning(),'wave')
end

local function deliver_home(s,book,anchor,notes,op,tick,learn)
  for _,visit in ipairs(notes.visits) do record(book.visits,visit,kept.visits) end
  if learn then
    experience.accept_changes(book,notes.changes)
    if not op.legacy_profile then survey.deliver_shift(book,notes.shift) end
    if not op.legacy_profile then survey.deliver_landmark(book,notes.landmark,notes.landmark_tick or tick,op.spec.prediction) end
  end
  if op.spec.kind=='survey' then
    local verdict=notes.verdict or 'unknown'
    local card=get(notes.cards,op.spec.contact_id)
    -- Everything else seen on the trip is delivered. The goal follows its own rule.
    local others={}
    for _,seen in ipairs(notes.cards) do if seen~=card then others[#others+1]=seen end end
    deliver_sightings(s,op.nest,book,others,notes.defenses,anchor,tick,learn,op.spec.kind)
    if learn and not op.legacy_profile and survey.returned(book,op.spec.subject,verdict,tick) and verdict=='interrupted'
       and card and tick-card.seen<=fresh_ticks then
      op.confirmed_supply_goal=card.id
      if accept(book,card,true,anchor,tick) then delivered(s,op.nest,op.spec.kind,tick) end
    end
    return {outcome='success',reason='Returned industry survey: '..verdict}
  end
  if notes.missing then
    for i,card in ipairs(book.cards) do
      if card.id==notes.missing and card.seen<=op.spec.seen then table.remove(book.cards,i) break end
    end
  end
  -- A trail ties the cards it saw beyond the line to the gaps it filed.
  trail.tie(notes)
  deliver_sightings(s,op.nest,book,notes.cards,notes.defenses,anchor,tick,learn,op.spec.kind)
  if notes.weak_points or notes.closed then
    book.weak_points=book.weak_points or {}
    -- The base keeps the gaps a scout found; uncovered objectives travel as cards.
    for i=#(notes.weak_points or {}),1,-1 do
      local row=notes.weak_points[i]
      if row.span>0 then trail.file_weak_point(book.weak_points,row,kept.weak_points) end
    end
    if notes.closed then trail.close_weak_point(book.weak_points,notes.closed) end
  end
  if learn and notes.invalidated and book.approved and book.approved.seen==notes.invalidated.seen
      and book.approved.target==notes.invalidated.target then book.approved=nil end
  if learn and notes.approach and tick-notes.approach.seen<=1800
      and (not book.approved or notes.approach.seen>=book.approved.seen) then
    book.approved=notes.approach
  end
  local reason=#notes.cards>0 and "Observed contacts delivered by returning scout" or "Searched ground and delivered field survey"
  local route=notes.trail
  if route then reason=string.format("Trail of %d legs ended (%s). %s",#route.legs,route.ended,reason) end
  return {outcome="success",reason=reason}
end

-- Readings a 0.11 notebook took at its own nest.
local sensed={'observed','pollution','rising','cars','inner','departures','last_departure','last_match','last_alarm'}
local function by_id(row) return row.id end

-- One nest's notebook joins its base's: the best cards and the newest
-- records within each list's limit.
local function merge_book(book,old,anchor)
  for i=#old.cards,1,-1 do record(book.cards,old.cards[i],math.huge) end
  keep_best(book.cards,anchor,book_cards)
  for _,list in ipairs(dated) do
    local name,limit=list[1],list[2]
    if book[name] or old[name] then book[name]=bases.merge(book[name],old[name],limit,'seen',by_id) end
  end
  for _,name in ipairs{'opening','approved'} do
    if old[name] and (not book[name] or old[name].seen>book[name].seen) then book[name]=old[name] end
  end
  experience.merge(book,old)
  survey.merge(book,old)
end

-- Field notes from 0.11 carried a single card and no defense sightings,
-- notebooks could hold walls and turrets as cards, and 0.2 nests kept a list
-- of hits. Each registered nest kept
-- its own notebook; bases form in unit-number order and take them over in
-- that order. Runs on every configuration change.
function intel.migrate(s)
  if not s then return end
  for _,group in ipairs{s.operations or {},s.missions or {}} do
    for _,op in pairs(group) do
      local notes=op.field_notes
      if notes and not notes.cards then notes.cards,notes.card={notes.card},nil end
      if notes and not notes.defenses then notes.defenses={} end
    end
  end
  bases.migrate(s)
  local entries={}
  for _,entry in ipairs(s.nests or {}) do
    if entry.notebook then entries[#entries+1]=entry end
  end
  table.sort(entries,function(a,b) return a.id<b.id end)
  for _,entry in ipairs(entries) do
    local old=entry.notebook
    entry.notebook=nil
    for i=#old.cards,1,-1 do
      if contacts.role(old.cards[i].kind)=='defense' then table.remove(old.cards,i) end
    end
    local own=entry.readings or {}
    for _,name in ipairs(sensed) do
      if own[name]==nil then own[name]=old[name] end
    end
    entry.readings=own
    local book,base=bases.book(s,entry.nest)
    if book then merge_book(book,old,base.anchor) end
  end
  -- A 0.2 hit list joins its base's notebook as dated field hits.
  for _,entry in ipairs(s.nests or {}) do
    if entry.contacts then
      local book,base=bases.book(s,entry.nest)
      if book then migrate_hits(entry,book,base.anchor,entry.nest,game.tick) else entry.contacts=nil end
    end
  end
end

-- A trail scout scans from where it stands at each leg end and every 60 ticks
-- on the way out. News of an unguarded worthwhile objective turns it back
-- along its trail; the trail decides its legs from what it has seen.
-- Between those scans, on the way out and back, it reads the turrets in view
-- every 15 ticks: at 0.30 tiles per tick a turret is seen at most 4.5 tiles
-- inside the 40-tile view, outside the reach of any turret up to 35 tiles.
-- Each turret read joins the trip's defense sightings. A full read on the way
-- out turns it home like a full scan.
local function follow_trail(s,op,unit,tick,arrived,rules)
  local notes=op.field_notes
  if notes.stage=='out' and (arrived or tick%60==0) then
    local cards,_,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position)
    if #cards>0 or #defenses>0 then
      carry(notes,cards,defenses,op.nest.position)
      notes.bearer=unit.unit_number
    end
    trail.sight(notes,defenses)
    trail.viewed(notes,unit)
    -- A full turret scan leaves the caution list incomplete: no leg, step or
    -- weak point can be judged from it.
    if defenses.blind then return trail.return_home(op,unit,'blind') end
    if enough(news(bases.book(s,op.nest),cards,tick),defenses,notes.trail.turrets) then return trail.return_home(op,unit,'objective') end
  elseif tick%15==0 then
    local defenses=turret_scan(unit,tick,op.nest.position)
    if #defenses>0 then
      file_defenses(notes,defenses)
      notes.bearer=unit.unit_number
    end
    trail.sight(notes,defenses)
    trail.viewed(notes,unit)
    -- On the way out a full read judges nothing either; on the way home the
    -- scout only chooses among its own trail points.
    if defenses.blind and notes.stage=='out' then return trail.return_home(op,unit,'blind') end
  end
  return trail.step(s,op,unit,tick,arrived,rules)
end

function intel.step(s,op,unit,tick,arrived,rules)
  local v,notes=op.spec,op.field_notes
  if not notes or not live(op.nest) or not unit or not unit.valid or not bases.book(s,op.nest) then
    return {outcome="failure",reason="Scout or reporting nest lost"}
  end
  if notes.bearer and notes.bearer~=unit.unit_number then return {outcome="failure",reason="Field report carrier lost"} end
  if kinds.follows_trail(v.kind) then
    if notes.stage~='home' then return follow_trail(s,op,unit,tick,arrived,rules) end
    local back=not arrived and trail.guard_home(op,unit)
    if back then return back end
  end
  -- A weak point is checked whenever the carrier sees it: a turret now
  -- covering it ends the lead and closes the weak point in the notebook.
  if v.approach and v.approach.weak_point and notes.stage=="out" and not notes.next_position then
    if (arrived or tick%60==0) and dist(unit.position,v.approach.position)<=units.sight(unit)^2 then
      local cards,_,defenses=inspect(unit,tick,op.nest.unit_number,v.contact_id)
      if defenses.blind or trail.covered(defenses,v.approach.position) then
        carry(notes,cards,defenses,op.nest.position,v.contact_id)
        notes.stage,notes.closed,notes.bearer="home",point(v.approach.position),unit.unit_number
        return {position=point(op.nest.position)}
      end
    end
  elseif v.approach and notes.stage=="out" and not notes.next_position then
    local expired=tick-v.approach.seen>1800
    local open,reason=experience.check_approach(unit,v.approach)
    if expired or open==false then
      notes.stage="home"
      notes.bearer=unit.unit_number
      if reason=="changed" then notes.invalidated=v.approach end
      return {position=point(op.nest.position)}
    end
  end
  -- Every lead confirms its card's target once its carrier sees it, wherever
  -- the fight took the group (R81, R87): a dated report is compared with the
  -- sighting; a lead without one (its card near the nest) needs its target
  -- seen at the card's position.
  local current=tick<=(v.fresh_until or (v.seen or tick)+fresh_ticks)
  if v.kind=="lead" and v.contact_id and notes.stage=="out" and (v.report or current) then
    local report=v.report
    local goal=report and report.position or v.final_position or v.position
    if not current then
      notes.stage="home"
      return {position=point(op.nest.position)}
    end
    if (not v.approach or notes.next_position) and (arrived or tick%30==0)
        and dist(unit.position,goal)<=math.min(36,unit.prototype.vision_distance or 30)^2 then
      local cards,entities,defenses=inspect(unit,tick,op.nest.unit_number,v.contact_id)
      local card=get(cards,v.contact_id)
      -- Water samples describe the observer's approach. The weapons and walls
      -- covering the goal can be compared from the two actual sightings.
      if card and dist(card.position,goal)<=1 and (not report or card.name==report.name and card.kind==report.type and
          (not report.force_index or card.force_index==report.force_index) and
          (v.front=="unknown" or contacts.same_destination(card.front,v.front))) then
        return {attack=entities[card.id],reason="Paid scout confirmed the reported objective on site"}
      end
      if arrived or dist(unit.position,goal)<=16^2 then
        carry(notes,cards,defenses,op.nest.position,v.contact_id)
        notes.stage,notes.missing,notes.bearer="home",v.contact_id,unit.unit_number
        return {position=point(op.nest.position)}
      end
      return
    end
  end
  -- A scout can see useful ground before the engine finishes its group walk.
  -- Keep a real witness and require the same return trip as a waypoint sighting.
  if not arrived and tick%60==0 and rules and rules.alternate_route and
      v.kind=="scout" and notes.stage=="out" and not v.shift_goal and not v.prediction then
    local cards,_,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position)
    if #cards>0 or #defenses>0 then
      carry(notes,cards,defenses,op.nest.position)
      notes.bearer=unit.unit_number
    end
    -- Only news can end the walk. A known, unchanged target was reported already.
    if enough(news(bases.book(s,op.nest),cards,tick),defenses) then
      notes.stage="home"
      return {position=point(op.nest.position)}
    end
  end
  -- A cautious party reads the turrets in view every 15 ticks on its way
  -- out, as a trail does; a turret that makes its walk unclear stops it at
  -- the farthest clear point toward its goal.
  local caution=notes.caution
  if caution and notes.stage=="out" and not arrived and tick%15==0 then
    local defenses=turret_scan(unit,tick,op.nest.position)
    if #defenses>0 then
      file_defenses(notes,defenses)
      notes.bearer=unit.unit_number
    end
    local goal=notes.next_position or v.position
    if trail.caution_sight(caution,defenses) and not trail.clear(caution,unit.position,notes.standoff or goal) then
      notes.standoff=trail.stand_off(caution,unit.position,goal)
      return {position=point(notes.standoff)}
    end
  end
  if not arrived then return end
  local here=unit.position
  -- The mission walks home to a free tile next to the spawner. An outbound
  -- waypoint it could not reach is observed from the stop where it stands.
  local home=notes.stage=="home"
  local expected=home and op.destination or notes.stop or notes.standoff or notes.next_position or v.position
  -- A party at its goal itself has arrived, whatever stand-off it walked to.
  if not (arrival.reached(op,expected,home or v.kind=="relay")
      or not home and notes.standoff and arrival.reached(op,notes.next_position or v.position,v.kind=="relay")) then return end
  local learn=learning(rules)
  if notes.stage=="home" then
    local book,base=bases.book(s,op.nest)
    return deliver_home(s,book,base.anchor,notes,op,tick,learn)
  end
  if v.kind=="relay" then
    -- A relay stopped short of its receiver delivers nothing from afar.
    if notes.standoff and not arrival.reached(op,v.position,true) then
      return {outcome="failure",reason="Relay route failed"}
    end
    if deliver_relay(s,op,tick,learn) then return {outcome="success",reason="Dated report delivered to neighboring nest"} end
    return {outcome="failure",reason="Receiver or dated report expired"}
  end
  local goal=v.contact_id or v.shift_goal
  local cards,entities,defenses,shift=inspect(unit,tick,op.nest.unit_number,goal,
    learn and v.kind=='scout' and not op.legacy_profile)
  local card=v.contact_id and get(cards,v.contact_id)
  if shift then notes.shift=shift end
  notes.bearer=unit.unit_number
  if learn and v.kind=="probe" and card then
    notes.approach=experience.witness_approach(unit,card,v.route_side)
  end
  if learn then
    notes.changes=experience.resight(bases.book(s,op.nest),unit,tick)
    if v.kind=='scout' then notes.landmark,notes.landmark_tick=survey.landmark(unit),tick end
  end
  if v.kind=='survey' then
    notes.verdict=survey.verdict(v.subject,entities[v.contact_id])
    carry(notes,cards,defenses,op.nest.position,goal)
    notes.stage='home'
    return {position=point(op.nest.position)}
  end
  if not op.large_lead and card and v.kind=="lead" and tick<=(v.fresh_until or v.seen+fresh_ticks) then
    return {attack=entities[card.id],reason="Reported objective reacquired by the group on site"}
  end
  if v.final_position and not notes.next_position then
    notes.next_position=point(v.final_position)
    return {position=notes.next_position}
  end
  -- Only a goal in the observer's view can be found missing.
  if v.kind~="probe" and v.contact_id and not card and dist(here,v.position)<=units.sight(unit)^2 then
    notes.missing=v.contact_id
  end
  carry(notes,cards,defenses,op.nest.position,goal)
  local pollution=unit.surface.get_pollution and unit.surface.get_pollution(here)
  notes.visits[#notes.visits+1]={id=key(here),position=point(here),seen=tick,pollution=pollution}
  if v.kind=="scout" and notes.rising and #notes.cards==0 and #notes.visits==1 and pollution and notes.pollution
    and pollution>notes.pollution+1 then
    local dx,dy=v.position.x-op.origin.x,v.position.y-op.origin.y
    local length=math.sqrt(dx*dx+dy*dy)
    local next_pos={x=v.position.x+32*dx/length,y=v.position.y+32*dy/length}
    if generated(unit.surface,next_pos) then
      notes.next_position,notes.standoff=next_pos,nil
      if caution then
        local p=trail.stand_off(caution,here,next_pos)
        if dist(p,next_pos)>0 then notes.standoff=p end
      end
      return {position=point(notes.standoff or next_pos)}
    end
  end
  notes.stage="home"
  return {position=point(op.nest.position)}
end

function intel.observe(s,n,tick,rules)
  if not live(n) then return end
  local book=bases.book(s,n)
  local own=readings(s,n)
  if not book or (own.observed and tick-own.observed<60) then return end
  own.observed=tick
  if learning(rules) then experience.observe(book,own,n,tick) end
  local pollution=n.surface.get_pollution and n.surface.get_pollution(n.position)
  if pollution then
    local old=own.pollution or pollution
    own.rising=pollution>old+0.5 or (own.rising and pollution>=old)
    own.pollution=pollution
  end
end

function intel.alarm(s,n,tick,rules)
  if not live(n) or not learning(rules) then return end
  local book=bases.book(s,n)
  local own=readings(s,n)
  if book and (not own.last_alarm or tick-own.last_alarm>=300) then
    record(book.alarms,{id="alarm-"..n.unit_number.."-"..tick,origin=n.unit_number,seen=tick,
      alarm=true,hops=0,trail={n.unit_number}},kept.alarms)
    own.last_alarm=tick
    registry.witness(s,n.unit_number,tick)
  end
end

function intel.observe_industry(op,tick)
  if op.model and op.kind=='objective' and learning() then
    op.industry_before=survey.before(op.nest,op.objective,tick)
  end
end

function intel.sample_combat(op,unit,tick)
  if learning() then experience.sample(op,unit,tick) end
end

function intel.tactical_approach(op,unit,tick,rules)
  local s=storage and storage.fed_combat
  if not s or not op.model or not unit or not unit.valid or not learning(rules) or not op.destination then return end
  local book=bases.book(s,op.nest)
  local a=book and experience.approved(book,op.objective_id,tick)
  if not a or dist(a.goal,op.destination)>1 or op.learned_reached==a.seen then return end
  if dist(unit.position,a.position)<=3.5^2 then op.learned_reached=a.seen;return end
  if experience.check_approach(unit,a) then return a end
end

function intel.outcome(s,op,tick,outcome)
  local book=bases.book(s,op.nest)
  if book and learning() then
    experience.outcome(book,op,tick,outcome)
    if op.lethal_hit and not op.legacy_profile then survey.strike(book,op.industry_before,tick) end
  end
end

function intel.raid_allowed(s,n,target,tick,rules)
  if not target or not target.valid then return true end
  return intel.report_allowed(s,n,target,tick,rules)
end

function intel.report_allowed(s,n,target,tick,rules)
  local book=bases.book(s,n)
  if not book or not learning(rules) then return true end
  if target.type=="radar" then
    local bias=get(book.radars,key(target.position))
    if bias and bias.count>=2 and tick-bias.seen<=report_ticks then return false end
  end
  if not rules and settings and settings.global and settings.global["fed-difficulty"] then
    rules={difficulty=settings.global["fed-difficulty"].value}
  end
  return not experience.problem(book,target.unit_number,tick) and experience.open_front(book,readings(s,n),tick,rules)
end

return intel
