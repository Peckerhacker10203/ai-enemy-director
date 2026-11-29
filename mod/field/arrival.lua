-- One arrival rule for every party: a scout, a mission group, an operation
-- and a recall. A party names its group, its scout and, once its current walk
-- completed successfully, walk_completed.
local arrival={}

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- A successful native group walk can park its centre eight tiles from a
-- spawner and leave its rear fighters thirteen tiles from the centre. A point
-- next to a spawner is reached within 7 tiles, or within 14 after a successful
-- walk that parked the group centre within 10 tiles. A waypoint away from
-- nests is reached within 4 tiles, or within 8 after a successful walk.
function arrival.radius(party,point,near_nest)
  local g=party.group
  local walked=party.walk_completed and g.valid and not g.command and g.state==defines.group_state.finished
  if near_nest then return walked and distance(g.position,point)<=10^2 and 14 or 7 end
  return walked and 8 or 4
end

-- The scout carries the party's report; its own position decides arrival.
function arrival.reached(party,point,near_nest)
  local unit=party.scout
  return unit.valid and distance(unit.position,point)<=arrival.radius(party,point,near_nest)^2
end

-- A spawner's centre lies inside its collision box. Home is the nearest tile
-- next to it where the walking unit can stand, read at the nest's own position.
function arrival.home_point(nest,unit)
  return nest.surface.find_non_colliding_position(unit.name,nest.position,12,1) or nest.position
end

-- A party keeps one home tile, chosen for its scout the first time it is
-- needed, so the order, the walk's completion and every arrival check agree.
function arrival.home(party)
  party.home_tile=party.home_tile or arrival.home_point(party.nest,party.scout)
  return party.home_tile
end

return arrival
