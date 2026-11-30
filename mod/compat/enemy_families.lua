local units=require("campaign.brood_units")
local families={}

function families.is_nest(name)
  return name=="biter-spawner" or name=="spitter-spawner"
end

-- Each fighting role unit descends from the vanilla unit of its chassis and
-- tier; tier 5 from the behemoth. Scouts never fight and are left out.
local sizes={"small","medium","big","behemoth"}

-- Stable order for the manual turret action: the variants of a vanilla unit by name.
function families.targets()
  local present={}
  for _,name in ipairs(units.names()) do
    local row=units.row(name)
    if row.role~="scout" then
      local parent=sizes[math.min(row.tier,4)].."-"..row.chassis
      present[parent]=present[parent] or {}
      table.insert(present[parent],name)
    end
  end
  return present
end

return families
