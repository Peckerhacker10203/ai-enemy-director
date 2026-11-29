-- The nest registry: s.nests is a dense array of at most 512 entries and
-- s.index maps a nest's unit number to its slot. remember is the only path
-- that writes either. A full registry evicts with second-chance (clock)
-- eviction: the planner, the census, the observation cursor and mission
-- launches touch the entries they use, and the hand s.replace clears a
-- touched entry once before it may take that slot. A new entry starts
-- untouched, so a nest nothing has used yet goes before one in use. The new
-- nest takes the evicted slot in place, so the array stays dense, its length
-- never shrinks and every cursor over it stays valid.
local contacts=require('field.contact_map')
local bases=require('field.bases')
local intelligence=require('field.intelligence')
local registry={limit=512}
local LIMIT=registry.limit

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
    if card.seen<=tick and tick-card.seen<=intelligence.report_ticks then return true end
  end
  return false
end

-- The slot to free, or nil when every entry is protected. An entry whose nest
-- is gone is freed on sight. A living entry is protected while its base has an
-- active job or a card younger than report_ticks. The hand visits at most two
-- laps: the first clears every second chance, the second finds an unused entry.
local function victim(s,tick)
  local busy,fresh=busy_bases(s),{}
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
    if not (base and protected(base)) then
      if not e.used then return slot end
      e.used=false
    end
  end
end

-- The nest's entry, registering it when it is unknown. Returns nil when the
-- registry is full and nothing in it may be evicted.
function registry.remember(s,nest,tick)
  local id=nest.unit_number
  if s.index[id] then return s.nests[s.index[id]] end
  local slot=#s.nests+1
  if slot>LIMIT then
    slot=victim(s,tick)
    if not slot then return end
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
