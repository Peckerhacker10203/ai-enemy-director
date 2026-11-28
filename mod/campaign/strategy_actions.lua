local contacts=require('field.contact_map')
local brood=require('campaign.brood')
local actions={}

-- Keep the source of a research proposal so a delayed answer cannot purchase
-- a clutch for a different front or from a dead colony.
function actions.brood_candidates(list,tick,rules)
  if not rules.experience then return {} end
  for _,v in ipairs(list) do
    if v.kind=='objective' and v.target and v.target.valid and contacts.at_nest(v.nest,v.target) then
      local sector=contacts.sector(v.target.position)
      local front=v.front or contacts.front_key(v.nest,v.target)
      local candidates={}
      for _,item in ipairs(brood.options(v.nest,sector,front,tick,rules,v.target)) do
        candidates[#candidates+1]={id=item.id,label=item.label,source='brood',kind='brood',nest=v.nest,
          target=v.target,front=front,sector=sector}
      end
      if #candidates>0 then return candidates end
    end
  end
  return {}
end

function actions.current(v,tick,rules)
  if not rules or not contacts.is_nest(v.nest) or not v.nest.active or not v.target.valid
    or not contacts.at_nest(v.nest,v.target) or contacts.sector(v.target.position)~=v.sector
    or contacts.front_key(v.nest,v.target)~=v.front then return false end
  for _,item in ipairs(brood.options(v.nest,v.sector,v.front,tick,rules,v.target)) do
    if item.id==v.id then return true end
  end
  return false
end

function actions.purchase(v,tick,rules)
  if not actions.current(v,tick,rules) then return false end
  return brood.choose(v.id,v.nest,v.sector,v.front,tick,rules,v.target)
end

return actions
