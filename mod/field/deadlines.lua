-- Director parties walk under deadlines derived from their planned path: the
-- straight-line length at the slowest member's speed with 40% slack and a
-- 600-tick margin, never more than 18,000 ticks in all.
local deadlines={}

local MARGIN=600
local CAP=18000
deadlines.cap=CAP

function deadlines.at(length,speed,tick)
  return tick+math.min(math.ceil(length/speed*1.4)+MARGIN,CAP)
end

function deadlines.slowest(units)
  local speed=math.huge
  for _,unit in ipairs(units) do speed=math.min(speed,unit.prototype.speed) end
  return speed
end

-- A recall's return window: from where its group stands to its home tile at
-- the slowest member's speed.
function deadlines.recall(group,home,tick)
  return deadlines.at(deadlines.length{group.position,home},deadlines.slowest(group.members),tick)
end

-- The length of a walk through the given points in order.
function deadlines.length(points)
  local length=0
  for i=2,#points do
    local a,b=points[i-1],points[i]
    length=length+math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
  end
  return length
end

return deadlines
