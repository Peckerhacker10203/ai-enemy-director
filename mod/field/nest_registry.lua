-- The nest registry: s.nests is a dense array of at most 512 entries and
-- s.index maps a nest's unit number to its slot. remember is the only path
-- that writes either. A full registry evicts with second-chance (clock)
-- eviction. Only real use touches an entry: the planner drafting the nest
-- as an origin, a mission or operation launching from it, and a card
-- delivered to its base at this member. Cursors that visit every nest by
-- construction (census, observation) do not. The hand s.replace clears a
-- touched entry once before it may take that slot. A new entry starts
-- untouched, so a nest nothing has used yet goes before one in use. The new
-- nest takes the evicted slot in place, so the array stays dense, its length
-- never shrinks and every cursor over it stays valid.
local contacts=require('field.contact_map')
local bases=require('field.bases')
local budget=require('campaign.wave_budget')
local registry={limit=512}
local LIMIT=registry.limit
local REFUSAL_TICKS=60

function registry.touch(s,unit_number)
  local e=s.nests[s.index[unit_number] or 0]
  if e then e.used=true end
end

-- Bases that an active mission, operation or colony job departs from.
local function busy_bases(s)
  local busy={}
  local function hold(nest)
    local base=bases.of(s,nest)
    if base then busy[base.id]=true end
  end
  for _,op in pairs(s.missions or {}) do
    if op.base then busy[op.base]=true end
  end
  for _,op in pairs(s.operations or {}) do hold(op.nest) end
  local colonies=storage.fed_colonies
  for _,job in pairs(colonies and colonies.missions or {}) do hold(job.spec.nest) end
  return busy
end

local function recent_card(book,tick)
  for _,card in ipairs(book.cards) do
    if card.seen<=tick and tick-card.seen<=bases.report_ticks then return true end
  end
  return false
end

-- The slot to free, or nil when every entry is protected. An entry whose nest
-- is gone is freed on sight. A living entry is protected while it stands in
-- the scent list, the trail-scouting origins, or while its base has an active
-- job or a card younger than report_ticks. The hand visits at most two laps:
-- the first clears every second chance, the second finds an unused entry.
local function victim(s,tick)
  local busy,fresh,scented=busy_bases(s),{},{}
  local director=storage.fed_director
  for _,e in ipairs(director and budget.scent_origins(director,s,tick) or {}) do scented[e.id]=true end
  local function protected(base)
    if busy[base.id] then return true end
    if fresh[base.id]==nil then fresh[base.id]=recent_card(base.book,tick) end
    return fresh[base.id]
  end
  for _=1,2*LIMIT do
    local slot=s.replace
    s.replace=slot%LIMIT+1
    local e=s.nests[slot]
    if not contacts.is_nest(e.nest) then return slot end
    local base=bases.get(s,e.base)
    if not (scented[e.id] or (base and protected(base))) then
      if not e.used then return slot end
      e.used=false
    end
  end
end

-- The nest's entry, registering it when it is unknown. Returns nil when the
-- registry is full and nothing in it may be evicted. A refused sweep refuses
-- every insert for REFUSAL_TICKS without sweeping again, so births and hits
-- at unknown nests stay cheap while memory is full; a dead entry then waits
-- at most that long to be freed.
function registry.remember(s,nest,tick)
  local id=nest.unit_number
  if s.index[id] then return s.nests[s.index[id]] end
  local slot=#s.nests+1
  if slot>LIMIT then
    if s.refused_until and tick<s.refused_until then return end
    slot=victim(s,tick)
    if not slot then
      s.refused_until=tick+REFUSAL_TICKS
      return
    end
    local old=s.nests[slot].id
    bases.remove(s,old)
    s.index[old]=nil
  end
  local entry={id=id,nest=nest,targets={},used=false}
  s.nests[slot],s.index[id]=entry,slot
  bases.assign(s,entry)
  return entry
end

-- Entries from before second-chance eviction count as used.
function registry.migrate(s)
  for _,e in ipairs(s and s.nests or {}) do
    if e.used==nil then e.used=true end
  end
end

return registry
