-- Death memory (spec 5.2.7): each base keeps, per 32-tile sector
-- (contacts.sector), a decaying count of its units' deaths and of the damage
-- types that killed them, with a half-life of 18,000 ticks. At most 64
-- sectors per base: a new sector drops the one recorded longest ago (ties to
-- the lower sector key). The base learns deaths only from delivered wave
-- notes and from loss records, never from the deaths themselves.
--
-- book.deaths = {[sector]={count=number, by_type={[damage_type]=number}, tick=integer, looked=tick|nil}}
-- holds each sector's values as of its tick; reads decay them to the asked tick.
-- looked is when a scout last looked there (or a probe left for it and was
-- lost): a loss recorded later is open, and calls for a probe (intelligence).
local bases=require('field.bases')
local ordered=require('field.ordered')
-- A decayed rest below least counts as no recent loss.
local deaths={half_life=18000,limit=64,least=0.5}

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

-- A scout looked at the sector at the tick.
function deaths.look(book,sector,tick)
  local row=book.deaths and book.deaths[sector]
  if row then row.looked=math.max(row.looked or 0,tick) end
end

-- The sector of the latest loss no scout has looked at since, among the given
-- sectors (a set), and the loss's tick; ties go to the lower sector key.
function deaths.open(book,among,tick)
  local best
  for _,sector in ipairs(ordered.keys(book.deaths or {})) do
    local row=book.deaths[sector]
    if among[sector] and (not row.looked or row.looked<row.tick) and row.count*factor(row,tick)>=deaths.least
        and (not best or row.tick>book.deaths[best].tick) then best=sector end
  end
  return best,best and book.deaths[best].tick
end

return deaths
