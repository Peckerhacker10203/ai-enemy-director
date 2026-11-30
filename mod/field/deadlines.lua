-- Director parties walk under deadlines derived from their planned path: the
-- straight-line length at the party's group pace with 40% slack and a
-- 600-tick margin, never more than 18,000 ticks in all.
local deadlines={}

local MARGIN=600
local CAP=18000
deadlines.cap=CAP

-- The engine walks a unit group at about half its slowest member's speed:
-- members run in bursts and wait for the group to close up. Measured on both
-- engines (2.0.77, 2.1.25) with a 0.30 tiles/tick fed-scout-biter alone in its
-- group: the scout-loop perimeter-gap trail made 0.143-0.154 per leg on open
-- grass and 0.16 on the walk home (280 tiles in 1,757 ticks); the megabase
-- trails averaged 0.145 over every 30-tick sample while the group moved
-- (about 200 samples per engine), and 0.11-0.12 over whole trips with leg-end
-- stops and detours, which the slack covers. Every estimate of how long a
-- party walks uses this pace, never the raw unit speed.
local GROUP_PACE=0.5

function deadlines.at(length,pace,tick)
  return tick+math.min(math.ceil(length/pace*1.4)+MARGIN,CAP)
end

-- The group pace of a party whose slowest member has the given speed.
function deadlines.group_pace(speed)
  return speed*GROUP_PACE
end

-- The group pace of a party of the given units.
function deadlines.pace(units)
  local speed=math.huge
  for _,unit in ipairs(units) do speed=math.min(speed,unit.prototype.speed) end
  return deadlines.group_pace(speed)
end

-- How long a muster at the point lasts (R82): 1,200 ticks, or as long as
-- the farthest of the units needs to walk to it at their group pace.
local MUSTER=1200
function deadlines.muster(units,point)
  local far=0
  for _,u in ipairs(units) do
    far=math.max(far,math.sqrt((u.position.x-point.x)^2+(u.position.y-point.y)^2))
  end
  return deadlines.muster_walk(far,#units>0 and deadlines.pace(units))
end

-- A muster whose farthest unit stands far tiles out and walks at the pace.
function deadlines.muster_walk(far,pace)
  return math.max(MUSTER,pace and math.ceil(far/pace) or 0)
end

-- A recall's return window: from where its group stands to its home tile at
-- the group's pace.
function deadlines.recall(group,home,tick)
  return deadlines.at(deadlines.length{group.position,home},deadlines.pace(group.members),tick)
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
