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
--     breaches={{position, tick, type}},
--     deaths={[sector]={[damage_type]=slots}},  -- sector from contacts.sector
--     repair={[class]={rate, tick}},            -- Task 20 writes it
--     scanned=tick}               -- the last scan (one scan per tick)
--   book.defenses[i].destroyed = tick  -- a survivor saw the turret gone;
--                                      -- a later sighting replaces the record
--   book.breaches = {{position, tick, type}}, newest first, at most 16
--   book.repair = {[class]={rate, tick}}  -- health per second regained by
--                                         -- attacked defenses; Task 19 reads
--                                         -- it, 0 when absent
--   book.water = {[sector]={seen=tick}}   -- water seen across an approach;
--                                         -- Task 28 fills it
--   book.deaths                           -- death_memory.lua
-- Books are reached through bases.book (bases.get for a base id).
local intel=require('field.intelligence')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local ordered=require('field.ordered')
local notes={call_radius={easy=96,medium=128,hard=160,nightmare=192},breach_limit=16}
local CARDS,DEFENSES=intel.trip_cards,intel.trip_defenses

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

function notes.of(wave)
  wave.notes=wave.notes or {cards={},defenses={},breaches={},deaths={},repair={}}
  return wave.notes
end

-- A tracked member died: its slots count in its sector under the damage type
-- that killed it, the unit the death memory and the loss record use.
function notes.death(wave,unit,damage_type,slots)
  local sector=contacts.sector(unit.position)
  local own=notes.of(wave)
  local row=own.deaths[sector] or {}
  own.deaths[sector]=row
  local kind=damage_type and damage_type.name or 'unknown'
  row[kind]=(row[kind] or 0)+slots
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

-- One scan per poll visit from the observing member, within its own sight.
-- A turret the notes hold inside that sight which a full scan no longer shows
-- is marked destroyed. Returns the defense sightings new to the notes.
function notes.observe(s,wave,tick)
  local unit=notes.observer(wave)
  if not unit then return {} end
  local own=notes.of(wave)
  own.scanned=tick
  local known={}
  for _,d in ipairs(own.defenses) do known[d.id]=true end
  local base=bases.get(s,wave.base)
  local defenses=intel.wave_scan(own,unit,tick,base and base.anchor or wave.group.position)
  local seen,fresh={},{}
  for _,d in ipairs(defenses) do
    seen[d.id]=true
    if not known[d.id] then fresh[#fresh+1]=d end
  end
  if #defenses>0 then own.sightings_changed=true end
  if not defenses.blind then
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

-- A survivor saw the turret gone: the book's sighting of it, unless a newer
-- one replaced it, is marked destroyed at that tick.
local function file_destroyed(book,d)
  for _,entry in ipairs(book.defenses) do
    if entry.id==d.id then
      if entry.seen<=d.destroyed then entry.destroyed=d.destroyed end
      return
    end
  end
end

-- Something the base has not been told yet.
local function pending(own)
  return own.sightings_changed or #own.cards>0 or next(own.deaths)~=nil or #own.breaches>0 or next(own.repair)~=nil
end

-- Delivers the notes at the receiving nest and keeps the wave's own defense
-- sightings for its next scans. Returns true when the wave delivered; notes
-- with nothing new deliver nothing, and the nest witnesses nothing.
function notes.deliver(s,wave,tick)
  local own=notes.of(wave)
  if not pending(own) then return false end
  local nest=receiver(s,wave)
  if not nest then return false end
  local book=bases.book(s,nest)
  -- The book gets copies: the wave keeps scanning its own sightings.
  local filed={}
  for i,d in ipairs(own.defenses) do filed[i]=copy(d) end
  intel.file_sightings(s,nest,own.cards,filed,tick)
  for _,d in ipairs(own.defenses) do
    if d.destroyed then file_destroyed(book,d) end
  end
  book.breaches=book.breaches or {}
  for i=#own.breaches,1,-1 do
    table.insert(book.breaches,1,own.breaches[i])
    if #book.breaches>notes.breach_limit then table.remove(book.breaches) end
  end
  local base_id=bases.of(s,nest).id
  for _,sector in ipairs(ordered.keys(own.deaths)) do
    local row=own.deaths[sector]
    for _,kind in ipairs(ordered.keys(row)) do deaths.record(s,base_id,sector,kind,row[kind],tick) end
  end
  book.repair=book.repair or {}
  for _,class in ipairs(ordered.keys(own.repair)) do
    local rep,old=own.repair[class],book.repair[class]
    if not old or old.tick<=rep.tick then book.repair[class]={rate=rep.rate,tick=rep.tick} end
  end
  registry.witness(s,nest.unit_number,tick)
  own.cards,own.breaches,own.deaths,own.repair,own.sightings_changed={},{},{},{},nil
  return true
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
-- copy per id, then the best-ranked from the base anchor within the trip
-- bound, as a trip keeps them. Defense sightings: the newer copy per id
-- within the trip bound, and a destroyed mark from either wave stands unless
-- the kept sighting saw the turret standing after it. Deaths are summed,
-- breaches added, the newer repair rate per class kept.
function notes.absorb(s,into,from)
  local a,b=notes.of(into),notes.of(from)
  local function id(row) return row.id end
  local base=bases.get(s,into.base)
  local cards=intel.rank_cards(bases.merge(a.cards,b.cards,math.huge,'seen',id),base and base.anchor or into.group.position)
  a.cards={}
  for i=1,math.min(CARDS,#cards) do a.cards[i]=cards[i] end
  local marks=destroyed_marks{a.defenses,b.defenses}
  a.defenses=bases.merge(a.defenses,b.defenses,DEFENSES,'seen',id)
  for _,d in ipairs(a.defenses) do
    local mark=marks[d.id]
    if mark and d.seen<=mark then d.destroyed=mark end
  end
  a.sightings_changed=a.sightings_changed or b.sightings_changed
  for _,sector in ipairs(ordered.keys(b.deaths)) do
    local row=a.deaths[sector] or {}
    a.deaths[sector]=row
    for _,kind in ipairs(ordered.keys(b.deaths[sector])) do row[kind]=(row[kind] or 0)+b.deaths[sector][kind] end
  end
  for _,breach in ipairs(b.breaches) do a.breaches[#a.breaches+1]=breach end
  for _,class in ipairs(ordered.keys(b.repair)) do
    local rep,old=b.repair[class],a.repair[class]
    if not old or old.tick<rep.tick then a.repair[class]=rep end
  end
end

-- A wave that never came back: its dispatch slots count as deaths in the
-- sector it was sent to. Nothing else reaches the base.
function notes.file_loss(s,wave,tick)
  local sector=wave.target and wave.target.sector
  if wave.dispatch_slots and sector then deaths.record(s,wave.base,sector,nil,wave.dispatch_slots,tick) end
end

return notes
