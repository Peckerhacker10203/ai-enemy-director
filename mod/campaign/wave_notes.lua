-- Wave notes (spec 5.7.1, 5.2.7): a commanded wave carries what its own
-- members saw and suffered, and its base learns it only when the wave comes
-- back within the base's call radius of a living member nest. A wave that
-- never comes back files nothing but its loss record.
--
-- Record shapes (shared interface):
--   wave.notes = {
--     cards={card},               -- the scout's card shape (intelligence); a
--                                 -- wave card names no origin nest
--     defenses={sighting},        -- {id, name, type, position, reach, quality=name, seen, destroyed=tick|nil}
--     sightings_changed=true|nil, -- defenses changed since the last delivery
--     gone={[turret id]=tick}|nil, -- turrets of the book alone whose spot a member
--                                 -- saw empty: mined or replaced
--     missing={[card id]=tick}|nil, -- cards of the book whose spot a member saw
--                                 -- without the building
--     breaches={{position, tick, type, near}}, -- near as in the book, below
--     closed={[place]=tick}|nil,  -- breaches of the book whose hole a member saw
--                                 -- closed again (intelligence.note_closed)
--     deaths={[sector]={[damage_type]=slots}},  -- the base has not been told of:
--                                 -- the sector the wave was sent to, else where
--                                 -- they died
--     repair={[class]={rate, tick}},            -- Task 20 writes it
--     fire={[class]={damage, ticks, tick}}|nil, -- what seen turrets dealt the
--                                 -- wave, over the ticks they fired (notes.hit)
--     water={[sector]={seen=tick}}|nil, -- as in the book, below
--     unreachable={[sector]={seen=tick}}|nil, -- as in the book, below
--     firing={[turret id]={from, last, till}}|nil, -- the turrets firing on it now
--     spot={id, position, found, company, single=tick, told}|nil, -- what it found
--                                 -- where its target's card sent it (judge)
--     lures={{position, seen}}|nil,  -- lures of earlier spots and merged waves,
--                                 -- until the base is told of them
--     scanned=tick}               -- the last scan (one scan per tick)
--   book.defenses[i].destroyed = tick  -- a survivor saw the turret gone;
--                                      -- a later sighting replaces the record
--   book.defenses[i].unconfirmed = tick -- a unit saw its spot empty; a later
--                                      -- sighting replaces the record
--   book.breaches = {{position, tick, type, near}}, newest first, at most 16
--     of walls and gates and 16 of turrets, from waves and reconnaissance
--     parties (intelligence.file_breaches); near={[turret id]=true} stood at
--     the spot when it opened
--   book.repair = {[class]={rate, tick}}  -- health per second regained by
--                                         -- attacked defenses; Task 19 reads
--                                         -- it, 0 when absent
--   book.fire = {[class]={rate, tick}}    -- damage per second, before the
--                                         -- victims' resistances, that one
--                                         -- turret of the class deals while it
--                                         -- fires; target_order reads it
--   book.water = {[sector]={seen=tick}}   -- keyed by the target sector whose
--                                         -- approach witnesses saw cross water
--                                         -- (bases.note_water), the 32 newest;
--                                         -- composition reads it
--   book.unreachable = {[sector]={seen=tick}} -- target sectors a wave could not
--                                         -- walk to, or where it attacked without
--                                         -- headway (bases.note_unreachable), the 32
--                                         -- newest; wave_targets reads it
--   book.vanished = {{id, seen=tick}}     -- cards whose spot a unit saw without
--                                         -- the building (intelligence.forget_cards),
--                                         -- the 32 newest
--   book.lures = {{position, seen}}       -- spots where a wave found only the
--                                         -- single building it was sent to
--                                         -- (bases.note_lure), the 16 newest
--   book.deaths                           -- death_memory.lua
--   book.traps, book.lost_ways            -- traps.lua
-- Books are reached through bases.book (bases.get for a base id).
local intel=require('field.intelligence')
local deaths=require('campaign.death_memory')
local roster=require('campaign.wave_roster')
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local ordered=require('field.ordered')
local weapons=require('compat.weapons')
local trail=require('field.trail')
local traps=require('field.traps')
local notes={call_radius={easy=96,medium=128,hard=160,nightmare=192}}
local CARDS,DEFENSES=intel.trip_cards,intel.trip_defenses
-- A turret fires on while it hits again within its cooldown and a second. Its
-- class has a rate from 300 ticks of fire on, all its turrets together. The
-- notes follow at most 64 turrets at once.
local FIRE_PAUSE,FIRE_TICKS,FIRING=60,300,64

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

function notes.of(wave)
  wave.notes=wave.notes or {cards={},defenses={},breaches={},deaths={},repair={}}
  return wave.notes
end

-- The sector the wave was sent to by its last order (ruling T37-3): the breach
-- it was called to, also on its way back from there, the target it stages for
-- while it holds, whatever its plan strikes, else its target. Nil while it
-- marches a trail.
local function sent_to(wave)
  local target=wave.phase=='holding' and wave.aim or wave.target
  return wave.breach_sector or target and target.sector
end

-- A tracked member died: its slots count for the sector the wave was sent to,
-- whose guns reach into the ones beside it, else where it died, under the damage
-- type that killed it, the unit the death memory and the loss record use.
function notes.death(wave,unit,damage_type,slots)
  local sector=sent_to(wave) or contacts.sector(unit.position)
  local own=notes.of(wave)
  local row=own.deaths[sector] or {}
  own.deaths[sector]=row
  local kind=damage_type and damage_type.name or 'unknown'
  row[kind]=(row[kind] or 0)+slots
end

local function follow(own,id,tick,till)
  local count=0
  for known,bout in pairs(own.firing) do
    if bout.till<tick then own.firing[known]=nil else count=count+1 end
  end
  if count<FIRING then own.firing[id]={from=tick,last=tick,till=till} end
end

-- A turret of a player hit a tracked member that sees it (on_entity_damaged):
-- the observed fire rate of its class (spec 5.2.14, point 4) is the damage over
-- the ticks between its hits. The first volley only starts the clock.
function notes.hit(event)
  local unit,turret=event.entity,event.cause
  local wave=turret and turret.valid and roster.of(unit)
  if not (wave and contacts.player_defense(turret)
      and distance(unit.position,turret.position)<=units.sight(unit)^2) then return end
  local own,profile,tick=notes.of(wave),weapons.of(turret),event.tick
  local id,till=turret.unit_number,tick+FIRE_PAUSE+(profile.cooldown or 0)
  own.firing=own.firing or {}
  local bout=own.firing[id]
  if not bout or bout.till<tick then return follow(own,id,tick,till) end
  if tick==bout.from then return end
  own.fire=own.fire or {}
  local row=own.fire[profile.class] or {damage=0,ticks=0}
  own.fire[profile.class]=row
  row.damage,row.ticks,row.tick=row.damage+event.original_damage_amount,row.ticks+tick-bout.last,tick
  bout.last,bout.till=tick,till
end

-- The tracked member nearest the group position (ties to the lower unit
-- number): it scans for the wave and probes its trail.
function notes.observer(wave)
  local g=wave.group
  local p=g.position
  local best,nearest
  for _,unit in ipairs(g.members) do
    if unit.valid and wave.members[unit.unit_number] then
      local d=distance(unit.position,p)
      if not best or d<nearest or (d==nearest and unit.unit_number<best.unit_number) then best,nearest=unit,d end
    end
  end
  return best
end

-- Confirm on sight (R87): a vanished building leaves the wave's own cards at
-- once. One the base still holds a card of is missing, until the base is
-- told. What the scan just showed stands; for the rest the spot itself is
-- looked at, because a crowded scan does not show every building.
local function confirm(own,book,unit,tick)
  local shown,missing={},{}
  for _,card in ipairs(own.cards) do shown[card.id]=card.seen==tick end
  for i=#own.cards,1,-1 do
    local card=own.cards[i]
    if not shown[card.id] and contacts.vanished(unit,card) then table.remove(own.cards,i) end
  end
  for _,card in ipairs(book and book.cards or {}) do
    local known=own.missing and own.missing[card.id]
    missing[card.id]=known or not shown[card.id] and contacts.vanished(unit,card) and tick or nil
  end
  own.missing=next(missing) and missing
end

-- The wave's spot is a lure that is not in its list yet.
local function lure(own)
  local spot=own.spot
  return spot and spot.single and not spot.company and not spot.told and spot or nil
end

-- It goes into the wave's list, which outlives the spot, as a book keeps it.
local function keep_lure(own)
  local spot=lure(own)
  if not spot then return end
  bases.note_lure(own,spot.position,spot.single)
  spot.told=true
end

-- The decoy lure (spec 5.7.6): a wave on its way from staging to its target's
-- card judges the spot. It is a lure when the wave saw a building there, stood
-- within half its sight of it, and saw no other objective and no turret within
-- 24 tiles of it on the whole way. An objective on the spot itself is that
-- building: a decoy may have been built again. A target the wave goes on to says
-- nothing: it may have razed the others itself. A crowded scan proves nothing.
local function judge(wave,own,unit,cards,defenses,tick)
  local target=wave.phase=='dispatched' and wave.target
  local card=target and target.kind~='further' and target.card
  if not card then return end
  if not own.spot or own.spot.id~=card.id then
    keep_lure(own)
    own.spot={id=card.id,position={x=card.position.x,y=card.position.y}}
  end
  local spot=own.spot
  for _,e in ipairs(cards) do
    if contacts.on_spot(e.position,spot.position) then spot.found=true
    elseif contacts.together(e.position,spot.position) then spot.company=true end
  end
  for _,d in ipairs(defenses) do spot.company=spot.company or contacts.together(d.position,spot.position) end
  if spot.found and not defenses.crowded
      and distance(unit.position,spot.position)<=(units.sight(unit)/2)^2 then spot.single=tick end
end

-- A turret of the book that should stand in the unit's sight and that the scan
-- does not show is gone (ruling T37-4), with the tick of the first look, until it
-- is seen again. The wave's own sightings carry their mark themselves.
local function note_gone(own,book,unit,defenses,known,tick)
  local gone=own.gone or {}
  for _,d in ipairs(book and book.defenses or {}) do
    if defenses.standing[d.id] then gone[d.id]=nil
    elseif not (known[d.id] or gone[d.id]) and bases.standing(d) and distance(d.position,unit.position)<=units.sight(unit)^2 then
      gone[d.id]=tick
    end
  end
  own.gone=next(gone) and gone
end

-- One scan per poll visit from the observing member, within its own sight.
-- A turret the notes hold inside that sight which a full scan no longer shows
-- is marked destroyed, one only the book holds is gone. Returns the defense
-- sightings new to the notes.
function notes.observe(s,wave,tick)
  local unit=notes.observer(wave)
  if not unit then return {} end
  local own=notes.of(wave)
  own.scanned=tick
  local known={}
  for _,d in ipairs(own.defenses) do known[d.id]=true end
  local base=bases.get(s,wave.base)
  -- From staging on, the wave walks the approach to its target sector.
  local goal=wave.phase=='dispatched' and wave.target and wave.target.sector
  local defenses,cards=intel.wave_scan(own,unit,tick,base and base.anchor or wave.group.position,goal,
    base and bases.lures(base.book,tick) or {})
  confirm(own,base and base.book,unit,tick)
  intel.note_closed(own,base and base.book,unit,tick)
  judge(wave,own,unit,cards,defenses,tick)
  local seen,fresh={},{}
  for _,d in ipairs(defenses) do
    seen[d.id]=true
    if not known[d.id] then fresh[#fresh+1]=d end
  end
  if #defenses>0 then own.sightings_changed=true end
  if not defenses.blind then
    note_gone(own,base and base.book,unit,defenses,known,tick)
    local sight=units.sight(unit)
    for _,d in ipairs(own.defenses) do
      if not seen[d.id] and not d.destroyed and distance(d.position,unit.position)<=sight^2 then
        d.destroyed=tick
        own.sightings_changed=true
      end
    end
  end
  return fresh
end

-- The living member nest of the wave's base nearest the group, within the
-- base's call radius. A member standing at a home tile is always inside it.
local function receiver(s,wave)
  local base=bases.get(s,wave.base)
  if not base then return end
  local radius=notes.call_radius[settings.global['fed-difficulty'].value]
  local p=wave.group.position
  local best,nearest
  for _,e in ipairs(bases.members(s,base)) do
    local n=e.nest
    if contacts.is_nest(n) and n.active then
      local d=distance(n.position,p)
      if d<=radius^2 and (not best or d<nearest) then best,nearest=n,d end
    end
  end
  return best
end

local function copy(t)
  local c={}
  for k,v in pairs(t) do c[k]=v end
  return c
end

-- The classes the wave saw fire long enough for a rate, in order.
local function fired(own)
  local classes={}
  for _,class in ipairs(ordered.keys(own.fire)) do
    if own.fire[class].ticks>=FIRE_TICKS then classes[#classes+1]=class end
  end
  return classes
end

-- The newer rate of a class replaces the older.
local function file_rate(rates,class,rate,tick)
  local old=rates[class]
  if not old or old.tick<=tick then rates[class]={rate=rate,tick=tick} end
end

-- Something the base has not been told yet. Water its book knows is no news.
local function pending(own,book)
  for sector in pairs(own.water or {}) do
    if not (book.water and book.water[sector]) then return true end
  end
  return own.sightings_changed or own.gone or own.missing or own.closed or own.unreachable or own.lures or lure(own)
    or #own.cards>0 or next(own.deaths)~=nil or #own.breaches>0 or next(own.repair)~=nil or #fired(own)>0
end

-- The sectors one holder could not reach join another's.
local function join_unreachable(into,from)
  for _,sector in ipairs(ordered.keys(from)) do bases.note_unreachable(into,sector,from[sector].seen) end
end

-- What a wave that came in through a hole makes of it (ruling T37-12): 'won' as soon as
-- it destroyed a building behind it, also while it fights on, and once it is on its way
-- back or at its end 'open' when it did, or 'trap' when it did not and lost half its
-- dispatch slots, with the slots lost. nil while it has nothing new to say.
local function verdict(wave,ending)
  local way=wave.inside
  if not way or way.told then return end
  if way.beside and not way.razed then return end
  local out=not ending and (wave.phase=='dispatched' or wave.phase=='breach')
  if way.razed then return not out and 'open' or not way.known and 'won' or nil end
  local sent=wave.dispatch_slots or way.slots
  if not out and 2*wave.slots<=sent then return 'trap',sent-wave.slots end
end

-- Delivers the notes at the receiving nest and keeps the wave's own defense
-- sightings for its next scans. Returns true when the wave delivered; notes
-- with nothing new deliver nothing, and the nest witnesses nothing. ending is true for
-- a wave that is dissolved now.
function notes.deliver(s,wave,tick,ending)
  local own=notes.of(wave)
  local base=bases.get(s,wave.base)
  local judged,lost=verdict(wave,ending)
  if not (base and (judged or pending(own,base.book))) then return false end
  local nest=receiver(s,wave)
  if not nest then return false end
  local book=base.book
  -- The book gets copies: the wave keeps scanning its own sightings.
  local filed={}
  for i,d in ipairs(own.defenses) do filed[i]=copy(d) end
  intel.file_sightings(s,nest,own.cards,filed,tick)
  for _,d in ipairs(own.defenses) do
    if d.destroyed then intel.mark_gone(book,d.id,'destroyed',d.destroyed) end
  end
  for _,id in ipairs(ordered.keys(own.gone)) do intel.mark_gone(book,id,'unconfirmed',own.gone[id]) end
  intel.forget_cards(book,own.missing)
  intel.file_breaches(book,own.breaches)
  intel.close_breaches(book,own)
  if judged then
    local way=wave.inside
    if judged=='trap' then traps.file(book,way.position,lost,way.tick)
    elseif not way.beside then (judged=='open' and traps.clear or traps.won)(book,way.position) end
    way.known,way.told=way.razed,judged~='won' or nil
  end
  trail.open_traps(book)
  intel.file_water(book,own.water)
  join_unreachable(book,own.unreachable)
  for _,sector in ipairs(ordered.keys(own.deaths)) do
    local row=own.deaths[sector]
    for _,kind in ipairs(ordered.keys(row)) do deaths.record(s,base.id,sector,kind,row[kind],tick) end
  end
  book.repair=book.repair or {}
  for _,class in ipairs(ordered.keys(own.repair)) do
    file_rate(book.repair,class,own.repair[class].rate,own.repair[class].tick)
  end
  book.fire=book.fire or {}
  for _,class in ipairs(fired(own)) do
    local row=own.fire[class]
    file_rate(book.fire,class,row.damage*60/row.ticks,row.tick)
    own.fire[class]=nil
  end
  keep_lure(own)
  for _,row in ipairs(own.lures or {}) do bases.note_lure(book,row.position,row.seen) end
  registry.witness(s,nest.unit_number,tick)
  own.cards,own.breaches,own.deaths,own.repair={},{},{},{}
  own.sightings_changed,own.gone,own.missing,own.closed,own.water,own.unreachable,own.lures=nil,nil,nil,nil,nil,nil,nil
  return true
end

-- The spots either wave saw empty, without those where the merged sightings saw
-- the turret stand since.
local function join_gone(a,b)
  local gone=a.gone or {}
  for _,id in ipairs(ordered.keys(b.gone)) do gone[id]=math.max(gone[id] or 0,b.gone[id]) end
  for _,d in ipairs(a.defenses) do
    if gone[d.id] and d.seen>gone[d.id] then gone[d.id]=nil end
  end
  a.gone=next(gone) and gone
end

-- The latest destroyed mark per turret id in the lists.
local function destroyed_marks(lists)
  local marks={}
  for _,list in ipairs(lists) do
    for _,d in ipairs(list) do
      if d.destroyed and (not marks[d.id] or d.destroyed>marks[d.id]) then marks[d.id]=d.destroyed end
    end
  end
  return marks
end

-- A merged wave's notes go to the wave that took its units. Cards: the newer
-- copy per id, without those either wave saw missing since, then the
-- best-ranked from the base anchor within the trip bound, as a trip keeps
-- them. Defense sightings: the newer copy per id within the trip bound, and a
-- destroyed mark from either wave stands unless the kept sighting saw the
-- turret standing after it, and so does the spot one of them saw empty. Deaths
-- and fire are summed, breaches joined within the book's bounds without those either
-- saw closed since, the newer
-- water note per sector and repair rate per class kept, and the sectors neither
-- could walk to. The lures its base was not told of go along.
function notes.absorb(s,into,from)
  local a,b=notes.of(into),notes.of(from)
  local function id(row) return row.id end
  local base=bases.get(s,into.base)
  local cards=intel.rank_cards(bases.merge(a.cards,b.cards,math.huge,'seen',id),base and base.anchor or into.group.position,
    base and bases.lures(base.book,math.max(a.scanned or 0,b.scanned or 0)) or {})
  for _,id in ipairs(ordered.keys(b.missing)) do
    a.missing=a.missing or {}
    a.missing[id]=math.max(a.missing[id] or 0,b.missing[id])
  end
  intel.drop_cards(cards,a.missing)
  a.cards={}
  for i=1,math.min(CARDS,#cards) do a.cards[i]=cards[i] end
  local marks=destroyed_marks{a.defenses,b.defenses}
  a.defenses=bases.merge(a.defenses,b.defenses,DEFENSES,'seen',id)
  for _,d in ipairs(a.defenses) do
    local mark=marks[d.id]
    if mark and d.seen<=mark then d.destroyed=mark end
  end
  join_gone(a,b)
  a.sightings_changed=a.sightings_changed or b.sightings_changed
  for _,sector in ipairs(ordered.keys(b.deaths)) do
    local row=a.deaths[sector] or {}
    a.deaths[sector]=row
    for _,kind in ipairs(ordered.keys(b.deaths[sector])) do row[kind]=(row[kind] or 0)+b.deaths[sector][kind] end
  end
  a.breaches=intel.merge_breaches(a.breaches,b.breaches)
  for _,place in ipairs(ordered.keys(b.closed)) do
    a.closed=a.closed or {}
    a.closed[place]=math.max(a.closed[place] or 0,b.closed[place])
  end
  intel.close_breaches(a,a)
  for _,class in ipairs(ordered.keys(b.repair)) do
    local rep,old=b.repair[class],a.repair[class]
    if not old or old.tick<rep.tick then a.repair[class]=rep end
  end
  keep_lure(b)
  for _,row in ipairs(b.lures or {}) do bases.note_lure(a,row.position,row.seen) end
  intel.file_water(a,b.water)
  join_unreachable(a,b.unreachable)
  for _,class in ipairs(ordered.keys(b.fire)) do
    a.fire=a.fire or {}
    local row,more=a.fire[class],b.fire[class]
    a.fire[class]=row and {damage=row.damage+more.damage,ticks=row.ticks+more.ticks,tick=math.max(row.tick,more.tick)} or more
  end
end

-- A wave that never came back, sent out or not, or that was dissolved on its way:
-- the slots the base has not been told are dead count as deaths in the sector it was
-- sent to, and the base knows which way it sent it (ruling T37-12). Nothing else reaches
-- the base, not even how they died.
function notes.file_loss(s,wave,tick)
  local base,way=bases.get(s,wave.base),wave.way
  if base and way and not (wave.inside and (wave.inside.known or wave.inside.told)) then
    traps.lose(base.book,way.position,wave.half_of or wave.id,way.slots,tick)
  end
  local sector,slots=sent_to(wave),0
  local rows=notes.of(wave).deaths
  for _,place in ipairs(ordered.keys(rows)) do
    for _,kind in ipairs(ordered.keys(rows[place])) do slots=slots+rows[place][kind] end
  end
  if sector and slots>0 then deaths.record(s,wave.base,sector,nil,slots,tick) end
end

return notes
