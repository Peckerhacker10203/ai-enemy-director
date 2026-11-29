local funnel={}

-- Support counts of the scouting and raid funnel. They never steer a decision.
local KEYS={"recon_launched","recon_returned","recon_lost","recon_timeout","cards_delivered",
  "leads_offered","leads_chosen","leads_mustered","leads_departed","leads_confirmed","paid_objective_hits",
  "command_failures","command_reissues","lost_routes","escorts_offered","escorts_launched",
  "scouts_hatched_auto","scouts_hatched_model"}
local allowed={}
for _,key in ipairs(KEYS) do allowed[key]=true end

function funnel.count(key,amount)
  if not allowed[key] then error("unknown funnel count "..tostring(key),2) end
  local counts=storage.fed_funnel or {}
  storage.fed_funnel=counts
  counts[key]=(counts[key] or 0)+(amount or 1)
end

function funnel.status()
  local counts=storage.fed_funnel or {}
  local result={}
  for _,key in ipairs(KEYS) do result[key]=counts[key] or 0 end
  return result
end

return funnel
