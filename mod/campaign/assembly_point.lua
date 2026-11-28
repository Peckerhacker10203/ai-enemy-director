local contacts=require('field.contact_map')
local weapons=require('compat.weapons')
local assembly={}
local guns={'turret','ammo-turret','electric-turret','fluid-turret'}
local alternatives={{-14,0},{0,24},{0,-24}}

-- Estimate exposure at the middle and edges of the waiting formation. Use
-- nominal ranges from the nest's own sight, including facing and quality.
local function exposure(seen,point,radius)
  local score=0
  for _,gun in ipairs(seen) do
    local dx,dy=gun.position.x-point.x,gun.position.y-point.y
    local d=math.max(1,math.sqrt(dx*dx+dy*dy))
    local x,y=dx/d*radius,dy/d*radius
    if weapons.covers(gun,point) or weapons.covers(gun,{x=point.x+x,y=point.y+y})
      or weapons.covers(gun,{x=point.x-y,y=point.y+x}) or weapons.covers(gun,{x=point.x+y,y=point.y-x}) then
      score=score+1
    end
  end
  return score
end

function assembly.choose(nest,goal,animals,difficulty)
  local home,target=nest.position,goal.position
  local dx,dy=target.x-home.x,target.y-home.y
  local span=math.max(1,math.sqrt(dx*dx+dy*dy))
  dx,dy=dx/span,dy/span
  local function offset(forward,side)
    return {x=home.x+dx*forward-dy*side,y=home.y+dy*forward+dx*side}
  end
  local surface=nest.surface
  local point=offset(8,0)
  if surface.entity_prototype_collides(animals[1].name,point,false) then point=animals[1].position end
  if difficulty~='hard' and difficulty~='nightmare' then return point end

  local seen={}
  for _,gun in ipairs(surface.find_entities_filtered{position=home,radius=36,type=guns,limit=32}) do
    if contacts.at_nest(nest,gun) then seen[#seen+1]=gun end
  end
  local radius=math.max(7,math.min(16,math.ceil(math.sqrt(#animals)*1.5)))
  local best=exposure(seen,point,radius)
  if best==0 then return point end
  local bodies={}
  for _,unit in ipairs(animals) do bodies[unit.name]=true end
  local function clear_approach(forward,side)
    local length=math.sqrt(forward*forward+side*side)
    -- Start outside the nest's own box. Check the short line at one-tile
    -- intervals so a clear midpoint cannot hide an intervening water channel.
    for step=4,length do
      local p=offset(forward*step/length,side*step/length)
      for name in pairs(bodies) do
        if surface.entity_prototype_collides(name,p,false) then return false end
      end
    end
    return true
  end
  for _,a in ipairs(alternatives) do
    if best==0 then break end
    local p=offset(a[1],a[2])
    local risk=exposure(seen,p,radius)
    if risk<best and clear_approach(a[1],a[2]) then
      point,best=p,risk
    end
  end
  return point
end

return assembly
