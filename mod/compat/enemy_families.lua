local families={}

function families.is_nest(name)
  return name=="biter-spawner" or name=="spitter-spawner"
end

-- Stable order for the manual turret action. Only list installed Director brood.
local brood={
  ["big-biter"]={"fed-armored-biter","fed-runner-biter"},
  ["big-spitter"]={"fed-siege-ii-spitter","fed-siege-spitter"},
  ["medium-spitter"]={"fed-reserve-spitter"}
}

function families.targets()
  local present={}
  for parent,variants in pairs(brood) do
    local list={}
    for _,name in ipairs(variants) do
      if prototypes.entity[name] then list[#list+1]=name end
    end
    present[parent]=list
  end
  return present
end

return families
