local approaches={}

local function traverses(route,opening)
  local a=route.start
  if not a or not route.path then return false end
  local axis,side=opening.axis,opening.side
  for _,b in ipairs(route.path) do
    local da,db=a[axis]-opening.plane,b[axis]-opening.plane
    if (da<=0 and db>0) or (da>=0 and db<0) then
      local at=a[side]+(b[side]-a[side])*da/(da-db)
      if at>opening.low and at<opening.high then return true end
    end
    a=b
  end
  return false
end

function approaches.kind(lead,route)
  if lead.key==route.key then return 'reinforce' end
  if lead.axis==route.axis and lead.sign==route.sign then
    -- Two successive wall layers on one approach are not two entrances.
    if lead.low<route.high and route.low<lead.high then return end
  end
  if (lead.gap.x-route.gap.x)^2+(lead.gap.y-route.gap.y)^2>=4^2 and
    not traverses(lead,route) and not traverses(route,lead) then return 'split' end
end

function approaches.menu(op,lead,main,alternative)
  local choices={}
  for _,r in ipairs{main,alternative} do
    local action=approaches.kind(lead.battle.corridor,r)
    local label=action=='split' and 'Attack through a second opening' or 'Concentrate through the lead opening'
    choices[#choices+1]={id=action,label=string.format('%s at %.0f,%.0f (%d tiles, %d observed turret ranges)',
      label,r.gap.x,r.gap.y,math.ceil(r.length),r.risk)}
  end
  choices[#choices+1]={id='keep',label='Keep the existing mission'}
  return string.format("Two paid groups (%d and %d animals) see the same %s. The lead has committed. Choose the second group's approach from its checked routes.",
    lead.cost,op.cost,main.goal.name),choices
end

return approaches
