local funnel={}

-- Support counts of the scouting, defense and wave funnel. They never steer
-- a decision. Every launched party ends in one outcome: reconnaissance
-- returned, lost, timed out or failed; a defense ended. A chosen
-- reconnaissance option that never launches is unlaunched. Every attack is a
-- commanded wave: waves adopted, dispatched, merged and released, and the
-- Director clutches bought, and those that left their nests as a group of their
-- own (called to a wave, or alone). Every trail ends once, for one reason
-- (trail.finish); lure_continue counts trails that a possible decoy would have
-- ended.
local KEYS={"recon_launched","recon_returned","recon_lost","recon_timeout","recon_failed","recon_unlaunched","cards_delivered",
  "waves_adopted","waves_dispatched","waves_merged","waves_released","clutches_bought","clutch_waves",
  "raids_launched","raids_ended","paid_objective_hits",
  "command_failures","command_reissues","lost_routes","escorts_offered","escorts_launched",
  "scouts_hatched_auto","scouts_hatched_model","bookings_refused","look_extensions",
  "trail_end_budget","trail_end_no_gain","trail_end_blocked","trail_end_perimeter_done","trail_end_unguarded_target","trail_end_hit",
  "trail_end_water","trail_end_lure_continue","trail_end_lost","trail_end_timeout"}
-- Defenses and their paid hits count by their kind. A front the ledger
-- refuses to book after its launch counts by its class. A commanded wave's
-- failed and re-issued orders count as wave.
local KINDS={"scout","trail","escort","relay","search","probe","defend","front","wave"}
local allowed,known={},{}
for _,key in ipairs(KEYS) do allowed[key]=true end
for _,kind in ipairs(KINDS) do known[kind]=true end

-- A mission kind, when given, also adds the amount to that kind's sub-count.
function funnel.count(key,amount,kind)
  if not allowed[key] then error("unknown funnel count "..tostring(key),2) end
  if kind~=nil and not known[kind] then error("unknown funnel kind "..tostring(kind),2) end
  amount=amount or 1
  local counts=storage.fed_funnel or {}
  storage.fed_funnel=counts
  counts[key]=(counts[key] or 0)+amount
  if kind then
    local by_kind=counts.by_kind or {}
    counts.by_kind=by_kind
    local row=by_kind[key] or {}
    by_kind[key]=row
    row[kind]=(row[kind] or 0)+amount
  end
end

-- 0.20 saves: the counts of the retired leads, joint operations and assaults
-- leave the funnel with their keys and kinds.
function funnel.migrate()
  local counts=storage.fed_funnel
  if not counts then return end
  for key in pairs(counts) do
    if key~="by_kind" and not allowed[key] then counts[key]=nil end
  end
  for key,row in pairs(counts.by_kind or {}) do
    if not allowed[key] then counts.by_kind[key]=nil
    else
      for kind in pairs(row) do
        if not known[kind] then row[kind]=nil end
      end
    end
  end
end

function funnel.status()
  local counts=storage.fed_funnel or {}
  local stored=counts.by_kind or {}
  local result,by_kind={},{}
  for _,key in ipairs(KEYS) do
    result[key]=counts[key] or 0
    local row=stored[key]
    if row then
      for _,kind in ipairs(KINDS) do
        local value=row[kind]
        if value and value~=0 then
          by_kind[key]=by_kind[key] or {}
          by_kind[key][kind]=value
        end
      end
    end
  end
  result.by_kind=by_kind
  return result
end

return funnel
