-- Unit recognition is shared with native recruitment, including during a
-- wave-budget census. It has no dependency on the production or funding code.
local units={}
units.fortifications={
  {name="small-worm-turret",evolution=0},
  {name="medium-worm-turret",evolution=.3},
  {name="big-worm-turret",evolution=.5},
  {name="behemoth-worm-turret",evolution=.9}
}

-- The vanilla Nauvis units keep their game names and roles.
local vanilla={}
for _,size in ipairs{"small","medium","big","behemoth"} do
  vanilla[size.."-biter"]="melee"
  vanilla[size.."-spitter"]="ranged"
end

-- The Director's own units carry the fed- prefix. Pure, so the data stage shares it.
function units.own(name) return name:sub(1,4)=="fed-" end

-- The Director's role units come only from the fed-roles mod-data. It is read
-- once per prototype set: LuaModData.data copies the table on every read, and
-- prototypes never change while a map runs. The sorted list of their names,
-- the role-tiers a clutch may hatch and the unit of each role-tier are built
-- with it.
local source,catalog,names,fighting,tiers
local function rows()
  if source~=prototypes then
    source,catalog,names,fighting,tiers=prototypes,prototypes.mod_data["fed-roles"].data.units,{},{},{}
    for name,row in pairs(catalog) do
      if units.own(name) then names[#names+1]=name end
      if row.role and row.tier then
        tiers[row.role]=tiers[row.role] or {}
        tiers[row.role][row.tier]=name
        if row.role~="scout" and row.role~="biter" then
          fighting[#fighting+1]={name=name,key=row.role.."-"..row.tier,row=row}
        end
      end
    end
    table.sort(names)
    table.sort(fighting,function(a,b) return a.name<b.name end)
  end
  return catalog
end

-- {role, tier, chassis, slots, price, evolution, nightmare, range, strong, weak}
-- of a Director role unit, nil for any other unit or no name.
function units.row(name)
  return name and units.own(name) and rows()[name] or nil
end

-- The Director's role units by name, sorted. Every caller shares the list
-- and only reads it.
function units.names()
  rows()
  return names
end

-- The role-tiers that need a human counter before a Director clutch hatches
-- them, {name, key="<role>-<tier>", row} by unit name: the Director's own units
-- that fight, and the normal spitter's vanilla tiers. Every caller shares the
-- list and only reads it.
function units.fighting()
  rows()
  return fighting
end

-- The unit of the role's tier and its fed-roles row: a Director role unit,
-- or a vanilla unit the catalog lists (the normal spitter's tiers 1-4, the
-- vanilla biter). Nil when the catalog lists none.
function units.tier(role,tier)
  rows()
  local name=tiers[role] and tiers[role][tier]
  if name then return name,catalog[name] end
end

-- The clutch price of a unit the fed-roles catalog lists, in main-bank
-- credits (a scout's in recon credits); nil for any other unit.
function units.price(name)
  local row=rows()[name]
  return row and row.price
end

-- recon for scouts; otherwise the chassis decides: spitters fight at range, biters in melee.
function units.role(name)
  if vanilla[name] then return vanilla[name] end
  local row=units.row(name)
  if not row then return end
  if row.role=="scout" then return "recon" end
  return row.chassis=="spitter" and "ranged" or "melee"
end

-- "<role>-<tier>" for a Director role unit the fairness rule fields; nil for
-- scouts, which deal no damage, and for vanilla and unknown units.
function units.branch(name)
  local row=units.row(name)
  return row and row.role~="scout" and row.role.."-"..row.tier or nil
end

function units.is_scout(name)
  local row=units.row(name)
  return row~=nil and row.role=="scout"
end

-- The artillery spitter is the long-range role.
function units.is_siege(name)
  local row=units.row(name)
  return row~=nil and row.role=="artillery"
end
function units.siege_limit(total) return math.floor(total/8) end

-- The scout of the highest tier the evolution has unlocked. Tier 5 hatches
-- only on the Nightmare difficulty.
function units.scout_name(evolution,nightmare)
  local best,tier
  for _,name in ipairs(units.names()) do
    local row=rows()[name]
    if row.role=="scout" and evolution>=row.evolution and (nightmare or not row.nightmare)
        and (not tier or row.tier>tier) then
      best,tier=name,row.tier
    end
  end
  return best
end

-- A scout scans its full vision. Every other observer scans at most 36 tiles.
function units.sight(observer)
  local vision=(observer.prototype and observer.prototype.vision_distance) or 30
  return units.is_scout(observer.name) and vision or math.min(36,vision)
end
function units.origin(unit)
  local s=storage and storage.fed_brood
  local record=s and unit.unit_number and s.stock[unit.unit_number]
  return record and record.origin
end
local function standby_duration(unit)
  return 2147480000+unit.unit_number%8191
end
function units.wait_at_nest(unit)
  unit.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.by_enemy,
    ticks_to_wait=standby_duration(unit)}
end
function units.standby(unit,command)
  return command and units.origin(unit) and command.type==defines.command.stop
    and command.ticks_to_wait==standby_duration(unit) and command.distraction==defines.distraction.by_enemy
end
return units
