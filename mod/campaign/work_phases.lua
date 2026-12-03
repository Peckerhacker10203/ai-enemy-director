-- The four work phases (spec 5.9.1). The game update runs every 15 ticks;
-- the work due every 60 ticks is spread over its four slots by
-- (tick / 15) % 4, so no slot carries all of it. The phase depends only on
-- the tick: a loaded save and a joining peer go on in the same phase.
--
--   0  the brood and the Director clutches; the native map pacing settings
--   1  the front watch and the nest observation
--   2  the wave decisions due; reference play's defense
--   3  the breach queue and the follow steps of the attack chains
--
-- What must answer within 15 ticks runs in every slot and is a small bounded
-- visit there: the map switch, the fire reaction, the wave poll (with the
-- focus watch), the operations, missions and colony jobs, the quiet nests and
-- the operation model's replies. The missions' wide scans and the planner's
-- draft keep their own 60-tick gates, in phase 0.
--
-- Work is bounded and shed by count, never by measured time: a time differs
-- between peers, and a decision on it would break the lockstep. The declared
-- counts, totals since the store began, go into status() and the support
-- report:
--
--   nests_observed  looks at nests (a front nest the cursor meets counts again)
--   waves_polled    waves the poll visited
--   breach_entries  breach entries processed, each one look over the
--                   commanded waves, of which there are at most 256
--   follow_steps    chains given their follow step
--
-- The profiler (spec 5.10.4) writes the script time of each slot to the log
-- while it is on. Its flag is in storage, so every peer, a joining one too,
-- measures the same slots; the times go to the log alone and nothing reads
-- them.
--
-- storage.fed_work = {counts={[key]=n}, profiling=true or nil}
local work={}

local KEYS={'nests_observed','waves_polled','breach_entries','follow_steps'}
local DECLARED={}
for _,key in ipairs(KEYS) do DECLARED[key]=true end

local function state()
  local s=storage.fed_work
  if not s then
    s={counts={}}
    storage.fed_work=s
  end
  return s
end

function work.phase(tick) return math.floor(tick/15)%4 end

-- At most limit entries of the list. A longer list is taken in turns: each
-- cycle of four phases takes the entries after those of the cycle before, so
-- every entry's turn comes within ceil(n / limit) cycles.
function work.share(list,limit,tick)
  if #list<=limit then return list end
  local first=math.floor(tick/60)*limit
  local share={}
  for i=1,limit do share[i]=list[(first+i-1)%#list+1] end
  return share
end

function work.count(key,n)
  assert(DECLARED[key],key)
  local counts=state().counts
  counts[key]=(counts[key] or 0)+n
end

function work.status()
  local counts=storage.fed_work and storage.fed_work.counts or {}
  local status={}
  for _,key in ipairs(KEYS) do status[key]=counts[key] or 0 end
  return status
end

function work.profile(enabled)
  state().profiling=enabled and true or nil
end

-- Runs the slot of the event, with its script time in the log while the
-- profiler is on.
function work.run(slot,event)
  if not (storage.fed_work and storage.fed_work.profiling) then return slot(event) end
  local profiler=helpers.create_profiler()
  slot(event)
  profiler.stop()
  log{'','[enemy-director] work phase ',work.phase(event.tick),' tick ',event.tick,' ',profiler}
end

return work
