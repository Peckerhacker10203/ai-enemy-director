local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local brood=require('campaign.brood')
local actions={}

-- Keep the source of a manoeuvre proposal so a delayed answer cannot start
-- research or a switch for a different front or from a dead colony.
function actions.brood_candidates(list,tick,rules)
  if not rules.experience then return {} end
  for _,v in ipairs(list) do
    local target,lead
    if v.kind=='objective' and v.target and v.target.valid and contacts.at_nest(v.nest,v.target) then
      target=v.target
    elseif v.kind=='lead' and v.report then
      target=intel.current_report(storage.fed_combat,v,tick)
      lead=v
    end
    if target then
      local sector=contacts.sector(target.position)
      local front=v.front or contacts.front_key(v.nest,v.target)
      local candidates={}
      for _,item in ipairs(brood.options(v.nest,sector,front,tick,rules,target)) do
        candidates[#candidates+1]={id=item.id,label=item.label,source='brood',kind='brood',nest=v.nest,
          target=v.target,lead=lead,front=front,sector=sector}
      end
      if #candidates>0 then return candidates end
    end
  end
  return {}
end

function actions.current(v,tick,rules)
  if not rules or not contacts.is_nest(v.nest) or not v.nest.active then return false end
  local target=v.target
  if v.lead then
    if v.lead.nest~=v.nest or v.lead.front~=v.front then return false end
    target=intel.current_report(storage.fed_combat,v.lead,tick)
  elseif not target or not target.valid or not contacts.at_nest(v.nest,target)
      or contacts.front_key(v.nest,target)~=v.front then return false end
  if not target or contacts.sector(target.position)~=v.sector then return false end
  for _,item in ipairs(brood.options(v.nest,v.sector,v.front,tick,rules,target)) do
    if item.id==v.id then return true,target end
  end
  return false
end

function actions.purchase(v,tick,rules)
  local eligible,target=actions.current(v,tick,rules)
  if not eligible then return false end
  return brood.choose(v.id,v.nest,v.sector,v.front,tick,rules,target)
end

return actions
