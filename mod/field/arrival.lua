-- One arrival rule for every party: a scout, a mission group, an operation
-- and a recall. A party names its group, its scout and, once its current walk
-- completed successfully, walk_completed.
local arrival={}

local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- A successful native group walk can park its centre eight tiles from a
-- spawner and leave its rear fighters thirteen tiles from the centre; away
-- from nests the engine finishes a radius-2 walk with the centre about 7.6
-- tiles out and a lone scout two tiles behind it, and a re-walk does not move
-- a group the engine considers arrived. A point is reached within 4 tiles (7
-- next to a spawner), or within 14 after a successful walk that parked the
-- group centre within 10 tiles. A party fighting its way in (attack_area,
-- R81) names its command_radius: the engine finishes that walk anywhere in
-- the area (2.0.77, a 14-unit lead at a gap with radius 16: centre 10.4 and
-- carrier 14.1 tiles out, R89), so both limits grow to that radius.
function arrival.radius(party,point,near_nest)
  return arrival.walked(party,point) and math.max(14,party.command_radius or 0) or near_nest and 7 or 4
end

-- The party's last walk completed successfully and parked its group centre
-- within 10 tiles of the point, or within its fighting area.
function arrival.walked(party,point)
  local g=party.group
  return party.walk_completed and g.valid and not g.command and g.state==defines.group_state.finished
    and distance(g.position,point)<=math.max(10,party.command_radius or 0)^2 or false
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

-- When the walk to a home tile keeps failing, the next home tile is the
-- nearest free tile within 12 tiles of the spawner that lies farther out than
-- the failed one; equally far tiles follow north first, then west first.
function arrival.next_home_point(nest,unit,after)
  local c=nest.position
  local floor=distance(after,c)
  local function later(p,d) return d>floor or (d==floor and (p.y>after.y or (p.y==after.y and p.x>after.x))) end
  local tiles={}
  for dx=-12,12 do
    for dy=-12,12 do
      local p={x=c.x+dx,y=c.y+dy}
      local d=distance(p,c)
      if d<=12^2 and later(p,d) then tiles[#tiles+1]={point=p,d=d} end
    end
  end
  table.sort(tiles,function(a,b)
    return a.d<b.d or (a.d==b.d and (a.point.y<b.point.y or (a.point.y==b.point.y and a.point.x<b.point.x)))
  end)
  for _,tile in ipairs(tiles) do
    if not nest.surface.entity_prototype_collides(unit.name,tile.point,false) then return tile.point end
  end
end

-- A party keeps one home tile, chosen for its scout the first time it is
-- needed, so the order, the walk's completion and every arrival check agree.
function arrival.home(party)
  party.home_tile=party.home_tile or arrival.home_point(party.nest,party.scout)
  return party.home_tile
end

return arrival
