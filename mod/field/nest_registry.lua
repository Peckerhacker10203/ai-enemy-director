-- The nest registry: s.nests is a dense array of at most 512 entries and
-- s.index maps a nest's unit number to its slot. remember is the only path
-- that writes either. A full registry evicts its least recently witnessed
-- entry: the one whose last delivery or observation (registry.witness) lies
-- furthest back, where an entry never witnessed counts as older than every
-- witnessed one and such entries go in the order they were registered. Two
-- queues keep that order: s.queues.fresh holds the entries never witnessed,
-- by registration, and s.queues.seen the witnessed ones, by witness tick; an
-- entry links to its neighbors by unit number (e.older, e.newer). The new nest
-- takes the evicted slot in place, so the array stays dense, its length never
-- shrinks and every cursor over it stays valid.
local contacts=require('field.contact_map')
local bases=require('field.bases')
local budget=require('campaign.wave_budget')
local registry={limit=512}
local LIMIT=registry.limit
local REFUSAL_TICKS=60

local function entry_of(s,id) return s.nests[s.index[id] or 0] end

local function unlink(s,e)
  local q=s.queues[e.queue]
  if e.older then entry_of(s,e.older).newer=e.newer else q.oldest=e.newer end
  if e.newer then entry_of(s,e.newer).older=e.older else q.newest=e.older end
  e.older,e.newer,e.queue=nil,nil,nil
end

local function append(s,name,e)
  local q=s.queues[name]
  e.queue,e.older,e.newer=name,q.newest,nil
  if q.newest then entry_of(s,q.newest).newer=e.id else q.oldest=e.id end
  q.newest=e.id
end

-- The queues; a registry from before witness dates lines its entries up as
-- never witnessed, in slot order.
local function queues(s)
  if not s.queues then
    s.queues={fresh={},seen={}}
    for _,e in ipairs(s.nests) do append(s,'fresh',e) end
  end
  return s.queues
end

-- The nest delivered or observed something at the tick.
function registry.witness(s,unit_number,tick)
  local e=entry_of(s,unit_number)
  if not e then return end
  queues(s)
  unlink(s,e)
  e.witnessed=tick
  append(s,'seen',e)
end

-- Bases that an active mission, operation, colony job or commanded wave
-- belongs to.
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
  local waves=storage.fed_waves
  for _,wave in pairs(waves and waves.records or {}) do
    if wave.base then busy[wave.base]=true end
  end
  return busy
end

local function recent_card(book,tick)
  for _,card in ipairs(book.cards) do
    if card.seen<=tick and tick-card.seen<=bases.report_ticks then return true end
  end
  return false
end

-- The entry to free, or nil when every entry is protected. The walk starts
-- at the least recently witnessed entry. An entry whose nest is gone is freed
-- on sight. A living entry is protected while it stands in the scent list
-- (the trail origins), or while its base has an active job, a commanded wave
-- or a card younger than report_ticks.
local function victim(s,tick)
  local busy,fresh,scented=busy_bases(s),{},{}
  local director=storage.fed_director
  for _,e in ipairs(director and budget.scent_origins(director,s,tick) or {}) do scented[e.id]=true end
  local function protected(base)
    if busy[base.id] then return true end
    if fresh[base.id]==nil then fresh[base.id]=recent_card(base.book,tick) end
    return fresh[base.id]
  end
  local q=queues(s)
  for _,name in ipairs{'fresh','seen'} do
    local id=q[name].oldest
    while id do
      local e=entry_of(s,id)
      if not contacts.is_nest(e.nest) then return e end
      local base=bases.get(s,e.base)
      if not (scented[e.id] or (base and protected(base))) then return e end
      id=e.newer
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
  queues(s)
  local slot=#s.nests+1
  if slot>LIMIT then
    if s.refused_until and tick<s.refused_until then return end
    local old=victim(s,tick)
    if not old then
      s.refused_until=tick+REFUSAL_TICKS
      return
    end
    slot=s.index[old.id]
    unlink(s,old)
    bases.remove(s,old.id)
    s.index[old.id]=nil
  end
  local entry={id=id,nest=nest,targets={}}
  s.nests[slot],s.index[id]=entry,slot
  append(s,'fresh',entry)
  bases.assign(s,entry)
  return entry
end

-- Second-chance eviction kept a use flag and a hand; its entries line up as
-- never witnessed.
function registry.migrate(s)
  if not s then return end
  s.replace=nil
  for _,e in ipairs(s.nests or {}) do e.used=nil end
  queues(s)
end

return registry
