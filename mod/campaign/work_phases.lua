-- The four work phases (spec 5.9.1). The game update runs every 15 ticks;
-- the work due every 60 ticks is spread over its four slots by
-- (tick / 15) % 4, so no slot carries all of it. The phase depends only on
-- the tick: a loaded save and a joining peer go on in the same phase.
--
--   0  the bank, the brood and the Director clutches; the native map pacing settings
--   1  the front watch and the nest observation
--   2  the wave decisions due; the missions' wide scans and the planner's
--      draft; reference play's defense
--   3  the breach queue and the follow steps of the attack chains
--
-- What must answer within 15 ticks runs in every slot and is a small bounded
-- visit there: the map switch, the fire reaction, the wave poll (with the
-- focus watch), the waves a breach call has still to reach, the operations,
-- missions and colony jobs, the quiet nests and the operation model's replies.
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
--   follow_steps    follow steps of the chains, in phase 3 and, while the front
--                   attacks its focused turret, in every slot's poll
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

-- At most limit of the ids (ascending), and the cursor for the next call.
-- More ids than that are taken in turns, the next ones above the cursor,
-- which is the last id taken: an id that stays has its turn within
-- ceil(n / limit) calls, whichever others come and go.
function work.share(ids,limit,cursor)
  if #ids<=limit then return ids,cursor end
  local first=1
  for i,id in ipairs(ids) do
    if id>cursor then first=i break end
  end
  local share={}
  for i=1,limit do share[i]=ids[(first+i-2)%#ids+1] end
  return share,share[limit]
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
