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
local deaths=require('campaign.death_memory')
local kinds=require('campaign.mission_kinds')
local ordered=require('field.ordered')
local intel = {}
local fresh_ticks, report_ticks, search_ticks, memory_ticks = 1800, bases.report_ticks, 3600, bases.memory_ticks
-- Trip guards are technical bounds, never a reason to turn home. book_cards
-- bounds the book's current cards and its older ones alike.
local trip_cards, trip_defenses, book_cards, book_defenses, searches_per_base = 24, 64, 12, 128, 2
-- A book and a trip hold their 16 newest breaches of walls and gates and their
-- 16 newest of turrets. A wall breach stands for its line 24 tiles around; a
-- turret within 3 tiles stands at its spot.
local kept_breaches,breach_gap,breach_spot=16,24,3
-- A book remembers the 32 cards it heard gone last.
local kept_vanished=32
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
local traps=require('field.traps')
local work=require('campaign.work_phases')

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

local function get(list,id)
  for _,item in ipairs(list) do if item.id==id then return item end end
end
local function by_id(row) return row.id end

local function live(n)
  return contacts.is_nest(n) and n.active and not n.surface.peaceful_mode and not n.surface.no_enemies_mode
end

local function generated(surface,p)
  return not surface.is_chunk_generated or surface.is_chunk_generated(chunk(p))
end

-- Order dated cards as seen from one point. The card a trip was sent for leads;
-- those in the set of lured cards come last.
local function ranked(cards,from,wanted,lured)
  local rows={}
  for _,card in ipairs(cards) do
    rows[#rows+1]={card=card,id=card.id,risk=card.risk,purpose_rank=card.purpose_rank or 0,
      distance=dist(from,card.position),lure=lured and lured[card.id]}
  end
  table.sort(rows,function(a,b)
    if wanted and (a.id==wanted)~=(b.id==wanted) then return a.id==wanted end
    return contacts.rank_sighting(a,b)
  end)
  local result={}
  for i,row in ipairs(rows) do result[i]=row.card end
  return result
end

-- Dated cards in the order a trip keeps them, as seen from the point, with the
-- lures its base knows.
function intel.rank_cards(cards,from,lures) return ranked(cards,from,nil,contacts.lured(cards,lures)) end

-- Drop the lowest-ranked cards beyond the limit. The rest keep their order.
local function keep_best(cards,from,limit,lured)
  while #cards>limit do
    local worst=ranked(cards,from,nil,lured)[#cards]
    for i,card in ipairs(cards) do
      if card==worst then table.remove(cards,i) break end
    end
  end
end

local function in_view(unit,e)
  return contacts.hostile(unit,e) and dist(unit.position,e.position)<=units.sight(unit)^2
end
local function away(outside_home,e) return not outside_home or dist(outside_home,e.position)>trail.near_home^2 end

-- The turret scan from the scout's own position: every offensive turret in
-- view becomes a dated defense sighting with the reach a walking unit meets
-- (none for vanilla artillery) and the name of its quality, which its health
-- depends on. Given a home, the scan leaves out the turrets within 36 tiles of
-- it. A full scan marks the sightings blind. Standing names every turret the
-- scan found, also those near home.
local function turret_scan(unit,tick,outside_home)
  local turrets=contacts.turrets(unit,units.sight(unit),trip_defenses)
  local defenses={blind=turrets.blind,standing={}}
  for _,e in ipairs(turrets) do
    defenses.standing[e.unit_number]=true
    local p=in_view(unit,e) and away(outside_home,e) and weapons.of(e)
    if p and p.offensive then
      defenses[#defenses+1]={id=e.unit_number,name=e.name,type=e.type,position=point(e.position),
        reach=weapons.walker_reach(p,e.quality and e.quality.range_multiplier),quality=e.quality and e.quality.name,seen=tick}
    end
  end
  return defenses,turrets
end

-- One scan from the scout's own position. Each card keeps the defenses seen
-- covering its objective in the same scan. Defenses are no cards: every seen
-- weapon becomes a dated defense sighting of the turret scan. Entities stay
-- out of the notes. A scan too full to show every building is crowded. A
-- building within 36 tiles of home is no card.
local function inspect(unit,tick,origin,wanted,observe_shift,outside_home)
  local sight=units.sight(unit)
  local seen=contacts.scout_contacts(unit,sight)
  local defenses,turrets=turret_scan(unit,tick)
  -- Every card of the scan is judged against one cover list: the walls and
  -- gates in view and the turrets of the turret scan.
  local found,productive={},false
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
    card.front,card.risk,card.guns=contacts.front_key(unit,e,cover)
    -- A full scan has room for the complete eight-tile patch around this radar.
    card.isolated=e.type=="radar" and not seen.saturated and #seen<48 and not productive and dist(unit.position,e.position)<=(sight-8)^2
    cards[#cards+1]=card
  end
  defenses.crowded=cover.saturated
  return ranked(cards,unit.position),defenses,observe_shift and survey.shift_note(unit,seen,tick,wanted) or nil
end

-- Every turret the scout sees is a dated defense sighting of its trip.
local function file_defenses(notes,defenses)
  for _,sighting in ipairs(defenses) do record(notes.defenses,sighting,trip_defenses) end
end

-- A turret the trip found gone: destroyed when a member saw it die,
-- unconfirmed when its spot was empty. The base learns it on delivery.
local function note_gone(notes,id,mark,tick)
  notes.gone=notes.gone or {}
  table.insert(notes.gone,1,{id=id,mark=mark,tick=tick})
  if #notes.gone>trip_defenses then table.remove(notes.gone) end
end

-- Turrets the base told the trip of that the scan shows missing leave it.
local function drop_missing(notes,t,unit,defenses,tick)
  for _,id in ipairs(trail.drop_missing(t,unit,defenses)) do note_gone(notes,id,'unconfirmed',tick) end
end

-- The book's sighting of a turret seen gone is marked with the tick, unless a
-- newer sighting replaced it. The marks are destroyed and unconfirmed: either
-- keeps it out of the caution of later trips (spec 5.7.2).
function intel.mark_gone(book,id,mark,tick)
  local entry=get(book.defenses,id)
  if entry and entry.seen<=tick then entry[mark]=tick end
end

local function line(b) return b.type=='wall' or b.type=='gate' end

-- A list of breaches, newest first, within its two bounds: walls and gates
-- never push out a turret, nor turrets a wall.
local function bound_breaches(list)
  local result,walls,turrets={},0,0
  for _,b in ipairs(list) do
    if line(b) then walls=walls+1 else turrets=turrets+1 end
    if (line(b) and walls or turrets)<=kept_breaches then result[#result+1]=b end
  end
  return result
end

local function place(b) return string.format('%.17g,%.17g',b.position.x,b.position.y) end

-- Two lists of breaches as one: the newest first, each place once, with the last
-- time it was open, however many units saw it.
function intel.merge_breaches(into,from) return bound_breaches(bases.merge(into,from,math.huge,'tick',place)) end

-- The holes a unit of the party sees closed (ruling T37-13) leave its notes, and
-- those its base knows are notes.closed={[place]=tick}, until the base is told.
function intel.note_closed(notes,book,unit,tick)
  local own,closed=notes.breaches or {},{}
  for i=#own,1,-1 do
    if own[i].tick<tick and contacts.closed(unit,own[i].position) then table.remove(own,i) end
  end
  for _,b in ipairs(book and book.breaches or {}) do
    local known=intel.closed(notes,b)
    closed[place(b)]=known or b.tick<tick and contacts.closed(unit,b.position) and tick or nil
  end
  notes.closed=next(closed) and closed
end

-- The tick the party saw the breach closed, or nil.
function intel.closed(notes,b)
  local tick=notes.closed and notes.closed[place(b)]
  return tick and b.tick<tick and tick or nil
end

-- The holes a party saw closed leave the holder's breaches.
function intel.close_breaches(holder,notes)
  for i=#(holder.breaches or {}),1,-1 do
    if intel.closed(notes,holder.breaches[i]) then table.remove(holder.breaches,i) end
  end
end

-- Breaches reported at the base, by a wave or a scout.
function intel.file_breaches(book,list) book.breaches=intel.merge_breaches(book.breaches,list) end

-- A player defense died in the sight of a party's member (spec 5.2.6). A
-- turret leaves the trip; the loss is a breach in the trip's notes, except of
-- a wall or gate within 24 tiles of one they hold. The breach names the
-- turrets the member saw standing at its spot: they do not stand for one
-- rebuilt there.
function intel.defense_died(op,unit,e,tick)
  local notes,p=op.field_notes,point(e.position)
  notes.breaches=notes.breaches or {}
  if line(e) then
    for _,b in ipairs(notes.breaches) do
      if dist(b.position,p)<=breach_gap^2 then return end
    end
  else
    note_gone(notes,e.unit_number,'destroyed',tick)
    local t=notes.trail or notes.caution
    if t then trail.forget(t,e.unit_number) end
  end
  local near={}
  for _,x in ipairs(unit.surface.find_entities_filtered{position=p,radius=breach_spot,type=weapons.turrets}) do
    if x~=e and x.valid and dist(x.position,unit.position)<=units.sight(unit)^2 then near[x.unit_number]=true end
  end
  table.insert(notes.breaches,1,{position=p,tick=tick,type=e.type,near=near})
  notes.breaches=bound_breaches(notes.breaches)
  notes.bearer=op.scout.unit_number
end

-- The newer sighting of a turret replaces the older, but a mark set after it
-- was made stands.
local function file_defense(book,sighting)
  local old=get(book.defenses,sighting.id)
  if not record(book.defenses,sighting,kept.defenses) or not old then return end
  for _,mark in ipairs{'destroyed','unconfirmed'} do
    if old[mark] then intel.mark_gone(book,sighting.id,mark,math.max(old[mark],sighting[mark] or 0)) end
  end
end

-- The unit sees water: one tile in its view is enough (spec 5.5.1).
local function sees_water(unit)
  return unit.surface.count_tiles_filtered{position=unit.position,radius=units.sight(unit),collision_mask='water_tile',limit=1}>0
end

-- Water in the view lies across the approach to the sector of every objective
-- of the scan, and to the party's goal sector when it has one. Only a scan
-- with such a sector counts tiles.
local function note_water(notes,unit,tick,cards,goal)
  if #cards==0 and not goal or not sees_water(unit) then return end
  for _,card in ipairs(cards) do bases.note_water(notes,contacts.sector(card.position),tick) end
  if goal then bases.note_water(notes,goal,tick) end
end

-- A scout keeps every distinct sighting of its trip, the goal of the trip
-- first, then the best under the lures its base knows. The newer sighting of an
-- entity replaces the older. Returns all of them, also those beyond the limit.
local function carry(notes,cards,defenses,home,wanted,lures)
  local merged={}
  for _,card in ipairs(cards) do merged[#merged+1]=card end
  for _,card in ipairs(notes.cards) do
    if not get(cards,card.id) then merged[#merged+1]=card end
  end
  notes.cards={}
  for i,card in ipairs(ranked(merged,home,wanted,contacts.lured(merged,lures))) do
    if i>trip_cards then break end
    notes.cards[i]=card
  end
  file_defenses(notes,defenses)
  return merged
end

-- Content alone turns a scout home: an unguarded worthwhile objective. A
-- blind scan cannot show that an objective is unguarded, and a turret the
-- trip saw earlier still covers what lies in its reach.
local function worthwhile(cards,defenses,turrets)
  local list={}
  for _,card in ipairs(defenses.blind and {} or cards) do
    if card.guns==0 and card.purpose_rank>=3 and not (turrets and trail.in_reach(turrets,card.position)) then list[#list+1]=card end
  end
  return list
end

-- In the first half of its legs a trail scout turns home only for one of them
-- that is no decoy (spec 5.7.6): of rank 4 or more, or one of three objectives
-- the trip saw within 24 tiles of it, itself included.
local function no_decoy(list,seen)
  for _,card in ipairs(list) do
    if card.purpose_rank>=4 then return true end
    local count=0
    for _,other in ipairs(seen) do
      if contacts.together(card.position,other.position) then count=count+1 end
    end
    if count>=3 then return true end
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

-- The notebook keeps the best 12 current cards as ranked from its base's
-- anchor, and beside them the best 12 older ones up to memory_ticks, which
-- still give a wave its direction (spec 5.2.3). An old card never takes a
-- current one's place, so a fresh card always finds room.
local function bound_cards(book,from,tick)
  local cards,current,older=book.cards,{},{}
  local lured=contacts.lured(cards,bases.lures(book,tick))
  for _,card in ipairs(cards) do
    local age=tick-card.seen
    if age<=report_ticks then current[#current+1]=card
    elseif age<=memory_ticks then older[#older+1]=card end
  end
  local kept={}
  for _,set in ipairs{current,older} do
    keep_best(set,from,book_cards,lured)
    for _,card in ipairs(set) do kept[card.id]=true end
  end
  for i=#cards,1,-1 do
    if not kept[cards[i].id] then table.remove(cards,i) end
  end
end

-- The cards whose building a unit saw missing from its spot, by card id and
-- tick, leave the list unless they were seen after it.
function intel.drop_cards(cards,missing)
  for i=#cards,1,-1 do
    local gone=missing and missing[cards[i].id]
    if gone and cards[i].seen<=gone then table.remove(cards,i) end
  end
end

-- They leave the book, which remembers the tick: a sighting made before it and
-- reported later does not bring the card back.
function intel.forget_cards(book,missing)
  intel.drop_cards(book.cards,missing)
  for _,id in ipairs(ordered.keys(missing)) do
    book.vanished=bases.merge(book.vanished,{{id=id,seen=missing[id]}},kept_vanished,'seen',by_id)
  end
end

local function file_card(book,card,from,tick)
  local gone=get(book.vanished or {},card.id)
  if gone and card.seen<=gone.seen then return false end
  if not record(book.cards,card,math.huge) then return false end
  bound_cards(book,from,tick)
  return get(book.cards,card.id)==card
end

-- Delivery at the base dates the card (searchable counts from it). The same
-- sighting delivered again keeps its first delivery.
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

-- A probe that came home or was lost ends the offer for the loss it left for,
-- whatever it saw.
local function probed(book,op)
  if op.spec.kind=='probe' then deaths.look(book,contacts.sector(op.spec.position),op.started) end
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
  local t=op.field_notes and op.field_notes.trail
  if t then trail.finish(op,alive and 'timeout' or 'lost') end
  local base=bases.get(s,op.base)
  local book=base and base.book
  if not book then return end
  local sent=t and t.sent
  local goal=sent and sent.position or v.position
  local heading=sent and sent.heading or math.deg(math.atan2(goal.y-op.origin.y,goal.x-op.origin.x))%360
  probed(book,op)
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

-- A trip to the position of a known card.
local function card_mission(n,kind,card,suffix,label)
  local v=spec(n,kind,card.position,suffix,label)
  v.contact_id,v.seen=card.id,card.seen
  v.front=card.front or "unknown"
  v.purpose_rank,v.purpose=card.purpose_rank,card.purpose
  return v
end

-- A delivered card is a wave target (spec 5.2.12, wave_targets): it is no
-- separate mission. Once its delivery is older than search_ticks, a scout
-- may search its position again. Cards from older saves carry no delivery:
-- their sighting counts as their delivery.
local function searchable(card,tick)
  return tick>(card.delivered or card.seen)+search_ticks
end

local function search_mission(n,card)
  local v=card_mission(n,"search",card,card.id..":"..card.seen,"Search old position of "..card.name)
  if card.purpose then v.label=v.label.." ("..card.purpose..")" end
  if card.front then v.label=v.label.." [last observed "..contacts.brief(card.front).."]" end
  return v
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

-- Whether a scout of the base is out to look at the card, on a search or a probe.
local function sought(s,base,card)
  for _,trip in pairs(s.missions or {}) do
    if trip.base==base.id and trip.spec.contact_id==card.id then return true end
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

-- The probe after a lost wave (spec 5.2.7): one scout looks at the sector of the
-- freshest loss that no scout has looked at since (death_memory), at its best
-- card, unless a search of that card is out. One probe of a base is out at a
-- time.
local function loss_probe(s,base,ranked,tick,rules,spare)
  if pursued(s,base,"probe") then return end
  local among={}
  for _,card in ipairs(ranked) do
    local sector=contacts.sector(card.position)
    if tick-card.seen<=memory_ticks and not among[sector] then among[sector]=card end
  end
  local sector,lost=deaths.open(base.book,among,tick)
  local card=among[sector]
  local origin=card and not sought(s,base,card) and origin_for(s,base,card.position,rules,spare)
  if not origin then return end
  local v=card_mission(origin,"probe",card,sector..":"..lost,"Look from outside the known reach at what stands where the last wave was lost")
  v.pursuit="probe"
  return v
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

-- Every member offers what its base knows from the same origin and under the
-- same identity, so a draft holds each base mission once. A goal the base
-- already pursues is not offered again.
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
  local offered=0
  if rules.alternate_route then
    local known=intel.rank_cards(book.cards,base.anchor,bases.lures(book,tick))
    result[#result+1]=loss_probe(s,base,known,tick,rules,spare)
    for _,card in ipairs(known) do
      local age=tick-card.seen
      local bias=learn and get(book.radars,key(card.position))
      if age>=0 and age<=report_ticks and searchable(card,tick)
        and not (card.kind=="radar" and bias and bias.count>=2 and tick-bias.seen<=report_ticks)
        and not sought(s,base,card) then
        local origin=origin_for(s,base,card.position,rules,spare)
        if origin then
          result[#result+1]=search_mission(origin,card)
          offered=offered+1
          if offered==searches_per_base then break end
        end
      end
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
  for _,candidate in ipairs(intel.propose(s,v.nest,tick,rules,memo)) do
    if v.id==candidate.id then return true end
    -- An offered origin stays valid while it can still send: the base still
    -- offers the same goal under the same terms, only from another member.
    local from=candidate.kind..":"..candidate.nest.unit_number..":"
    if v.pursuit and candidate.pursuit==v.pursuit and candidate.nest~=v.nest and candidate.id:sub(1,#from)==from
        and v.id==candidate.kind..":"..v.nest.unit_number..":"..candidate.id:sub(#from+1)
        and spare_in(memo and memo.spare or {},v.nest,rules) then
      return true
    end
  end
  return false
end

-- A party looks around as it leaves: turrets of the book whose spot lies in
-- its sight and that the scan does not show are unconfirmed at once, because
-- it still stands at its base (spec 5.7.2). A full scan shows no spot empty.
-- Returns the scan.
local function look_around(book,unit,tick)
  local defenses=turret_scan(unit,tick)
  for _,d in ipairs(defenses.blind and {} or book.defenses) do
    if not defenses.standing[d.id] and dist(unit.position,d.position)<=units.sight(unit)^2 then
      intel.mark_gone(book,d.id,'unconfirmed',tick)
    end
  end
  return defenses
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
    -- scout or an ordinary unit carries it: reach + margin from the turrets
    -- its base knows (spec 5.7.2) and from every turret it sees, observing a
    -- goal inside it from outside.
    local scout=op.scout
    if book and kinds.is_recon(op.spec.kind) and scout and scout.valid then
      local caution=trail.caution(book.defenses,book.lost_routes,tick,scout,op.spec.position,look_around(book,scout,tick).standing)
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
  local seen=book and look_around(book,op.scout,tick)
  local start=trail.begin(op,routes,tick,nil,book,seen)
  -- A scout that stays at home tells its base at once what it saw there; one that
  -- leaves carries it.
  if start.outcome and book then intel.file_sightings(s,op.nest,{},seen,tick) end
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
    if tick-card.seen<=memory_ticks and accept(book,card,learn,from,tick) then filed[#filed+1]=card end
  end
  for _,card in ipairs(filed) do
    if get(book.cards,card.id)==card then delivered(s,member,kind,tick) end
  end
  for i=#defenses,1,-1 do file_defense(book,defenses[i]) end
end

-- A party's water notes join the book's.
function intel.file_water(book,water)
  for _,sector in ipairs(ordered.keys(water)) do bases.note_water(book,sector,water[sector].seen) end
end

-- A trip's field report: its sightings, then the turrets it found gone, the
-- breaches and the water it saw. Turrets seen at a filed gap and still standing
-- close it.
local function deliver_field(s,op,book,cards,from,tick,learn)
  local notes=op.field_notes
  deliver_sightings(s,op.nest,book,cards,notes.defenses,from,tick,learn,op.spec.kind)
  for _,card in ipairs(cards) do deaths.look(book,contacts.sector(card.position),card.seen) end
  for _,row in ipairs(notes.gone or {}) do intel.mark_gone(book,row.id,row.mark,row.tick) end
  trail.close_gaps(book)
  if notes.breaches then intel.file_breaches(book,notes.breaches) end
  intel.close_breaches(book,notes)
  trail.open_traps(book)
  intel.file_water(book,notes.water)
end

-- A commanded wave's scan (spec 5.7.1): the scout's card and defense rules
-- from the observing member's own position, carried in the wave's notes as a
-- trip carries them, best cards ranked from home, and water for what it sees
-- and for the goal sector, if the wave is on its way to one. Returns the
-- scan's defense sightings, with blind set when its turret scan was full and
-- crowded when it cannot show every building, and its cards.
function intel.wave_scan(notes,unit,tick,home,goal,lures)
  local cards,defenses=inspect(unit,tick,nil,nil,false,nil)
  carry(notes,cards,defenses,home,nil,lures)
  note_water(notes,unit,tick,cards,goal)
  return defenses,cards
end

-- Files a wave's cards and defense sightings at the member nest of its base,
-- by the same rules as a returning scout's, ranked from the base anchor.
function intel.file_sightings(s,nest,cards,defenses,tick)
  local book,base=bases.book(s,nest)
  deliver_sightings(s,nest,book,cards,defenses,base.anchor,tick,learning(),'wave')
  trail.close_gaps(book)
end

local function deliver_home(s,book,anchor,notes,op,tick,learn)
  for _,visit in ipairs(notes.visits) do record(book.visits,visit,kept.visits) end
  if learn then
    if not op.legacy_profile then survey.deliver_shift(book,notes.shift) end
    if not op.legacy_profile then survey.deliver_landmark(book,notes.landmark,notes.landmark_tick or tick,op.spec.prediction) end
  end
  -- A trip of a 0.20 save knows no tick of it: there the card it was sent with.
  if notes.missing then intel.forget_cards(book,{[notes.missing]=notes.missing_seen or op.spec.seen}) end
  -- A trail ties the cards it saw beyond the line to the gaps it filed.
  trail.tie(notes)
  -- The base keeps the gaps a scout found, none at a trap: it looked open before.
  -- Uncovered objectives travel as cards. They go in first: a turret the trip saw later
  -- closes them.
  if notes.weak_points then
    book.weak_points=book.weak_points or {}
    for i=#notes.weak_points,1,-1 do
      local row=notes.weak_points[i]
      if row.span>0 and not traps.at(book,row.position) then trail.file_weak_point(book.weak_points,row,kept.weak_points) end
    end
  end
  deliver_field(s,op,book,notes.cards,anchor,tick,learn)
  probed(book,op)
  local reason=#notes.cards>0 and "Observed contacts delivered by returning scout" or "Searched ground and delivered field survey"
  local route=notes.trail
  -- The water that ended a trail lies across the approach to the sector ahead
  -- and to every card whose straight way from the base meets it.
  if route and route.water then
    local water=route.water
    bases.note_water(book,contacts.sector(water.position),water.seen)
    for _,card in ipairs(book.cards) do
      if trail.meets_water(route,anchor,card.position) then bases.note_water(book,contacts.sector(card.position),water.seen) end
    end
  end
  if route then reason=string.format("Trail of %d legs ended (%s). %s",#route.legs,route.ended,reason) end
  return {outcome="success",reason=reason}
end

-- Readings a 0.11 notebook took at its own nest.
local sensed={'observed','pollution','rising','cars','departures','last_departure','last_match','last_alarm'}
-- One nest's notebook joins its base's: the best cards and the newest
-- records within each list's limit. Its ore sites and route lessons stay behind:
-- the rules revision (compat/rules.lua) ends those of a save that old.
local function merge_book(book,old,anchor)
  for i=#old.cards,1,-1 do record(book.cards,old.cards[i],math.huge) end
  keep_best(book.cards,anchor,book_cards)
  for _,list in ipairs(dated) do
    local name,limit=list[1],list[2]
    if book[name] or old[name] then book[name]=bases.merge(book[name],old[name],limit,'seen',by_id) end
  end
  experience.merge(book,old)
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

-- A trail takes over what a turret scan shows: the turrets in view, those its
-- base told it of that are gone, the holes closed again, and the filed gap it is on
-- its way to.
local function watch(notes,book,unit,defenses,tick,home)
  local t=notes.trail
  trail.sight(notes,defenses,home)
  drop_missing(notes,t,unit,defenses,tick)
  intel.note_closed(notes,book,unit,tick)
  if not defenses.blind then trail.recheck(notes,unit,tick) end
  trail.viewed(notes,unit)
end

-- The turrets in view, filed and taken over by the trail. True when the scan was full.
local function read_turrets(notes,book,unit,tick,home)
  local defenses=turret_scan(unit,tick)
  if #defenses>0 then
    file_defenses(notes,defenses)
    notes.bearer=unit.unit_number
  end
  watch(notes,book,unit,defenses,tick,home)
  return defenses.blind
end

-- A trail scout scans from where it stands at each leg end and every 60 ticks
-- on the way out. News of an unguarded worthwhile objective turns it back
-- along its trail, once half its legs lie behind it or when the objective is no
-- decoy; else it files the card and goes on, and the trip counts as one that
-- did. The trail decides its legs from what it has seen.
-- Between those scans, on the way out and back, it reads the turrets in view
-- every 15 ticks: at 0.30 tiles per tick a turret is seen at most 4.5 tiles
-- inside the 40-tile view, outside the reach of any turret up to 35 tiles.
-- Each turret read joins the trip's defense sightings. A full read on the way
-- out turns it home like a full scan.
local function follow_trail(s,op,unit,tick,arrived,rules)
  local notes,book=op.field_notes,bases.book(s,op.nest)
  if notes.stage=='out' and (arrived or work.phase(tick)==2) then
    local t=notes.trail
    local cards,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position)
    local seen
    if #cards>0 or #defenses>0 then
      seen=carry(notes,cards,defenses,op.nest.position,nil,bases.lures(book,tick))
      note_water(notes,unit,tick,cards)
      notes.bearer=unit.unit_number
    end
    watch(notes,book,unit,defenses,tick,op.nest.position)
    -- A full turret scan leaves the caution list incomplete: no leg, step or
    -- weak point can be judged from it.
    if defenses.blind then return trail.return_home(s,op,unit,'blind') end
    local worth=worthwhile(news(book,cards,tick),defenses,t.turrets)
    if #worth>0 then
      if trail.halfway(t,arrived) or no_decoy(worth,seen) then return trail.return_home(s,op,unit,'objective') end
      if not t.passed_decoy then
        t.passed_decoy=true
        funnel.count('trail_end_lure_continue',1,op.spec.kind)
      end
    end
  elseif tick%15==0 then
    -- On the way out a full read judges nothing either; on the way home the
    -- scout only chooses among its own trail points.
    if read_turrets(notes,book,unit,tick,op.nest.position) and notes.stage=='out' then return trail.return_home(s,op,unit,'blind') end
  end
  return trail.step(s,op,unit,tick,arrived,rules)
end

function intel.step(s,op,unit,tick,arrived,rules)
  local v,notes=op.spec,op.field_notes
  local book,base=bases.book(s,op.nest)
  if not notes or not live(op.nest) or not unit or not unit.valid or not book then
    return {outcome="failure",reason="Scout or reporting nest lost"}
  end
  local lures=bases.lures(book,tick)
  if notes.bearer and notes.bearer~=unit.unit_number then return {outcome="failure",reason="Field report carrier lost"} end
  if kinds.follows_trail(v.kind) then
    if notes.stage~='home' then return follow_trail(s,op,unit,tick,arrived,rules) end
    -- The last walk may cross ground the scout has not seen.
    if not arrived then
      if tick%15==0 then read_turrets(notes,book,unit,tick,op.nest.position) end
      local back=trail.guard_home(s,op,unit)
      if back then return back end
    end
  end
  -- A scout can see useful ground before the engine finishes its group walk.
  -- Keep a real witness and require the same return trip as a waypoint sighting.
  if not arrived and work.phase(tick)==2 and rules and rules.alternate_route and
      v.kind=="scout" and notes.stage=="out" and not v.shift_goal and not v.prediction then
    local cards,defenses=inspect(unit,tick,op.nest.unit_number,nil,false,op.nest.position)
    if #cards>0 or #defenses>0 then
      carry(notes,cards,defenses,op.nest.position,nil,lures)
      note_water(notes,unit,tick,cards)
      notes.bearer=unit.unit_number
    end
    -- Only news can end the walk. A known, unchanged target was reported already.
    if #worthwhile(news(book,cards,tick),defenses)>0 then
      notes.stage="home"
      return {position=point(op.nest.position)}
    end
  end
  -- A cautious party reads the turrets in view every 15 ticks on its way
  -- out, as a trail does, and where it stands off from its goal; a turret
  -- that makes its walk unclear stops it at the farthest clear point toward
  -- its goal. One found gone that had stopped it lets it walk on (spec
  -- 5.7.2), unless it already sees its goal from its stand-off. Unlike a trail
  -- it goes around nothing, so a turret near home would stop it there for good:
  -- it does not judge its way by those.
  local caution=notes.caution
  if caution and notes.stage=="out" and (arrived and notes.standoff or not arrived and tick%15==0) then
    local defenses=turret_scan(unit,tick,op.nest.position)
    if #defenses>0 then
      file_defenses(notes,defenses)
      notes.bearer=unit.unit_number
    end
    local goal=notes.next_position or v.position
    local blocked=trail.caution_sight(caution,defenses) and not arrived
      and not trail.clear(caution,unit.position,notes.standoff or goal)
    drop_missing(notes,caution,unit,defenses,tick)
    intel.note_closed(notes,book,unit,tick)
    local reopened=caution.reopened and notes.standoff and not (arrived and dist(unit.position,goal)<=units.sight(unit)^2)
    caution.reopened=nil
    if blocked or reopened then
      local p=trail.stand_off(caution,unit.position,goal)
      notes.standoff=dist(p,goal)>0 and p or nil
      return {position=point(p)}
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
  if notes.stage=="home" then return deliver_home(s,book,base.anchor,notes,op,tick,learn) end
  if v.kind=="relay" then
    -- A relay stopped short of its receiver delivers nothing from afar.
    if notes.standoff and not arrival.reached(op,v.position,true) then
      return {outcome="failure",reason="Relay route failed"}
    end
    if deliver_relay(s,op,tick,learn) then return {outcome="success",reason="Dated report delivered to neighboring nest"} end
    return {outcome="failure",reason="Receiver or dated report expired"}
  end
  local goal=v.contact_id or v.shift_goal
  local cards,defenses,shift=inspect(unit,tick,op.nest.unit_number,goal,
    learn and v.kind=='scout' and not op.legacy_profile)
  local card=v.contact_id and get(cards,v.contact_id)
  if shift then notes.shift=shift end
  notes.bearer=unit.unit_number
  if learn and v.kind=='scout' then notes.landmark,notes.landmark_tick=survey.landmark(unit),tick end
  -- Only a goal in the observer's view can be found missing.
  if v.contact_id and not card and contacts.vanished(unit,{id=v.contact_id,position=v.position}) then
    notes.missing,notes.missing_seen=v.contact_id,tick
  end
  carry(notes,cards,defenses,op.nest.position,goal,lures)
  note_water(notes,unit,tick,cards)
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
  trail.expire_gaps(book,tick)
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

return intel
