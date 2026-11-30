local funnel={}

-- Support counts of the scouting and raid funnel. They never steer a decision.
-- Every launched party ends in one outcome: reconnaissance returned, lost,
-- timed out or failed; a lead (counted as mustered) confirmed or failed; an
-- operation ended. A chosen lead or reconnaissance option that never
-- launches is unlaunched.
local KEYS={"recon_launched","recon_returned","recon_lost","recon_timeout","recon_failed","recon_unlaunched","cards_delivered",
  "leads_offered","leads_chosen","leads_unlaunched","leads_mustered","leads_departed","leads_confirmed","leads_failed",
  "raids_launched","raids_ended","paid_objective_hits",
  "command_failures","command_reissues","lost_routes","escorts_offered","escorts_launched",
  "scouts_hatched_auto","scouts_hatched_model","bookings_refused","look_extensions",
  "assaults_started","assaults_ready","assaults_launched","assaults_ended","assaults_cancelled"}
-- Operations count by their kind; their paid hits by the kind that found the
-- goal: an adopted lead or search keeps its own, a joint leg counts as joint.
-- A front the ledger refuses to book after its launch counts by its class.
-- A commanded wave's failed and re-issued orders count as wave.
local KINDS={"scout","trail","escort","relay","search","probe","survey","lead","objective","defend","joint","front","wave"}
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
