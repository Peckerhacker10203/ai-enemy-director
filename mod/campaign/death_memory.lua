-- Death memory (spec 5.2.7): each base keeps, per 32-tile sector
-- (contacts.sector), a decaying count of its units' deaths and of the damage
-- types that killed them, with a half-life of 18,000 ticks. At most 64
-- sectors per base: a new sector drops the one recorded longest ago (ties to
-- the lower sector key). The base learns deaths only from delivered wave
-- notes and from loss records, never from the deaths themselves.
--
-- book.deaths = {[sector]={count=number, by_type={[damage_type]=number}, tick=integer}}
-- holds each sector's values as of its tick; reads decay them to the asked tick.
local bases=require('field.bases')
local ordered=require('field.ordered')
local deaths={half_life=18000,limit=64}

local HALF,LIMIT=deaths.half_life,deaths.limit

local function factor(row,tick) return 0.5^((tick-row.tick)/HALF) end

local function memory(s,base_id)
  local base=bases.get(s,base_id)
  if not base then return end
  base.book.deaths=base.book.deaths or {}
  return base.book.deaths
end

local function oldest(rows)
  local key,row
  for _,k in ipairs(ordered.keys(rows)) do
    if not row or rows[k].tick<row.tick then key,row=k,rows[k] end
  end
  return key
end

-- Adds amount deaths in the sector at the tick; damage_type may be nil when
-- the base does not know how they died (a loss record).
function deaths.record(s,base_id,sector,damage_type,amount,tick)
  local rows=memory(s,base_id)
  if not rows then return end
  local row=rows[sector]
  if row then
    local f=factor(row,tick)
    row.count=row.count*f
    for _,kind in ipairs(ordered.keys(row.by_type)) do row.by_type[kind]=row.by_type[kind]*f end
    row.tick=tick
  else
    if table_size(rows)>=LIMIT then rows[oldest(rows)]=nil end
    row={count=0,by_type={},tick=tick}
    rows[sector]=row
  end
  row.count=row.count+amount
  if damage_type then row.by_type[damage_type]=(row.by_type[damage_type] or 0)+amount end
end

function deaths.count(s,base_id,sector,tick)
  local base=bases.get(s,base_id)
  local row=base and base.book.deaths and base.book.deaths[sector]
  return row and row.count*factor(row,tick) or 0
end

function deaths.by_type(s,base_id,sector,tick)
  local base=bases.get(s,base_id)
  local row=base and base.book.deaths and base.book.deaths[sector]
  local result={}
  if row then
    local f=factor(row,tick)
    for kind,n in pairs(row.by_type) do result[kind]=n*f end
  end
  return result
end

-- The base's remembered sectors, by sector key.
function deaths.sectors(s,base_id,tick)
  local base=bases.get(s,base_id)
  return ordered.keys(base and base.book.deaths)
end

return deaths
