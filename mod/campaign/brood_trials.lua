-- A front retains only recent, witnessed trials (spec 5.5.3, 5.5.5). Each
-- base learns from its own waves which composition preset destroyed a target
-- at a front and which failed there in a row.
--
-- storage.fed_brood_trials = {fronts={[key]=entry}, order={key}}: key = base
-- id.."\n"..sector, the wave's target sector (contacts.sector), the front;
-- order runs from the least to the most recently recorded front. At most 64
-- fronts in all and 16 per base: a new front drops the least recently
-- recorded one, of its own base when that base holds 16.
--   entry.base    = the base id.
--   entry.rows    = {{preset, outcome, tick}}: the newest 16 outcomes, oldest
--                   first; outcome "success" or "failure". Rows younger than
--                   36,000 ticks are evidence.
--   entry.streaks = {[preset]=n}: the preset's consecutive failed waves at
--                   the front since the last success there; any success at
--                   the front ends every run.
-- The outcomes and runs are the composition rule and are kept whether or not
-- past experience is enabled. Field effects (note, effects) are kept apart in
-- storage.fed_brood_observations, per sector and observed defense layout,
-- and only with past experience enabled.
local trials={}
local MAX_FRONTS,BASE_FRONTS,MAX_REPORTS,LIFETIME=64,16,16,36000
local OUTCOMES={success=true,failure=true}

function trials.learning()
  local setting=settings and settings.global and settings.global["fed-experience"]
  return not setting or setting.value==true
end

local function key(sector,front)
  if type(sector)=="string" and #sector>0 and #sector<=80 and
      type(front)=="string" and #front>0 and #front<=512 then return sector.."\n"..front end
end

local function integer(n)
  return type(n)=="number" and n>=0 and n<math.huge and n%1==0
end

local effect_names={line=true,area=true,repair=true,mixed_finish=true,clustered_losses=true}
function trials.note(sector,front,kind,tick)
  local k=key(sector,front)
  if not k or front=="unknown" or front:find("+",1,true) or not effect_names[kind] or
      not integer(tick) or not trials.learning() then return end
  local memory=storage.fed_brood_observations
  if not memory then memory={fronts={},order={}};storage.fed_brood_observations=memory end
  local row=memory.fronts[k]
  if not row then
    if #memory.order>=MAX_FRONTS then memory.fronts[table.remove(memory.order,1)]=nil end
    row={};memory.fronts[k]=row;memory.order[#memory.order+1]=k
  end
  row[kind]=tick
end

function trials.effects(sector,front,tick)
  local k=key(sector,front)
  local memory=storage and storage.fed_brood_observations
  local row=k and memory and memory.fronts[k]
  local result={}
  if row and trials.learning() then
    for kind,seen in pairs(row) do
      if seen<=tick and tick-seen<=LIFETIME then result[kind]=true end
    end
  end
  return result
end

local function front_key(base,sector)
  if integer(base) and type(sector)=="string" and #sector>0 and #sector<=80 then return base.."\n"..sector end
end

-- Drops the least recently recorded front, of the base when one is given.
local function evict(memory,base)
  for i,k in ipairs(memory.order) do
    if not base or memory.fronts[k].base==base then
      table.remove(memory.order,i)
      memory.fronts[k]=nil
      return
    end
  end
end

-- The front's entry, made the most recently recorded one; a new front first
-- makes room within its base and within the store.
local function use(memory,base,k)
  local entry=memory.fronts[k]
  if entry then
    for i,other in ipairs(memory.order) do
      if other==k then table.remove(memory.order,i) break end
    end
  else
    local own=0
    for _,other in ipairs(memory.order) do
      if memory.fronts[other].base==base then own=own+1 end
    end
    if own>=BASE_FRONTS then evict(memory,base) end
    if #memory.order>=MAX_FRONTS then evict(memory) end
    entry={base=base,rows={},streaks={}}
    memory.fronts[k]=entry
  end
  memory.order[#memory.order+1]=k
  return entry
end

-- A wave of the base went at the sector with the preset: "success" when it
-- destroyed a target, else "failure". Returns whether it was kept.
function trials.record(base,sector,preset,outcome,tick)
  local k=front_key(base,sector)
  if not k or type(preset)~="string" or #preset==0 or not OUTCOMES[outcome] or not integer(tick) then return false end
  local memory=storage.fed_brood_trials
  if not memory then memory={fronts={},order={}};storage.fed_brood_trials=memory end
  local entry=use(memory,base,k)
  if #entry.rows>=MAX_REPORTS then table.remove(entry.rows,1) end
  entry.rows[#entry.rows+1]={preset=preset,outcome=outcome,tick=tick}
  if outcome=="success" then entry.streaks={}
  else entry.streaks[preset]=(entry.streaks[preset] or 0)+1 end
  return true
end

-- Adds the entry's recent outcomes to the tally by preset.
local function tally(entry,tick,into)
  for _,row in ipairs(entry.rows) do
    if tick>=row.tick and tick-row.tick<=LIFETIME then
      into.samples=into.samples+1
      local counts=row.outcome=="success" and into.successes or into.failures
      counts[row.preset]=(counts[row.preset] or 0)+1
    end
  end
end

-- The base's evidence at the sector: its recent outcomes by preset and each
-- preset's run of failures.
function trials.evidence(base,sector,tick)
  local e={samples=0,successes={},failures={},streaks={}}
  local k=front_key(base,sector)
  local memory=storage and storage.fed_brood_trials
  local entry=k and memory and memory.fronts[k]
  if entry then
    tally(entry,tick,e)
    for preset,n in pairs(entry.streaks) do e.streaks[preset]=n end
  end
  return e
end

-- The recent outcomes of every front by preset, and how many fronts hold any.
function trials.summary(tick)
  local total={fronts=0,samples=0,successes={},failures={}}
  local memory=storage and storage.fed_brood_trials
  for _,k in ipairs(memory and memory.order or {}) do
    local before=total.samples
    tally(memory.fronts[k],tick,total)
    if total.samples>before then total.fronts=total.fronts+1 end
  end
  return total
end

return trials
