-- The entity of a turret the Director's units saw (spec 5.2.14), or of another
-- building a wave attacks itself (spec 5.2.6). Turrets carry no get-by-unit-number
-- flag, so game.get_entity_by_unit_number never finds one; neither moves, so it is
-- looked up by name where it was seen. The search names no quality
-- (surface.find_entity with a name finds the normal quality only) and reads nothing
-- but that one place. Another unit number there is another building, built in place
-- of the seen one: a scan files it as new.
local seen_turret={}

-- The turret with the unit number at the place ({name, position, surface},
-- surface by name), or nil when it no longer stands. A step or focus of an
-- older save without its place, and a name no loaded mod defines, find none.
function seen_turret.find(id,place)
  local surface=place.surface and game.surfaces[place.surface]
  if not (surface and place.position and prototypes.entity[place.name]) then return end
  for _,e in ipairs(surface.find_entities_filtered{name=place.name,position=place.position}) do
    if e.valid and e.unit_number==id then return e end
  end
end

return seen_turret
