-- Unit recognition is shared with native recruitment, including during a
-- wave-budget census. It has no dependency on the production or funding code.
local units={}
units.nodes={
  scout={name="fed-scout-biter",role="recon",evolution=0,batch=2,price=1,delay=600},
  ranged={name="fed-reserve-spitter",role="ranged",evolution=0.30,batch=4,price=1,delay=900},
  runner={name="fed-runner-biter",role="melee",evolution=0.55,batch=3,price=2,delay=1200,research=4,study=1800},
  armored={name="fed-armored-biter",role="melee",evolution=0.60,batch=3,price=2,delay=1500,research=6,study=2400},
  siege={name="fed-siege-spitter",role="ranged",evolution=0.80,batch=2,price=3,delay=1800,research=8,study=3600},
  ["siege-ii"]={name="fed-siege-ii-spitter",role="ranged",evolution=0.80,batch=2,price=3,delay=1800,research=8,study=3600}
}
units.fortifications={
  {name="small-worm-turret",evolution=0},
  {name="medium-worm-turret",evolution=.3},
  {name="big-worm-turret",evolution=.5},
  {name="behemoth-worm-turret",evolution=.9}
}
local roles,prices,branches={},{},{}
for _,size in ipairs{"small","medium","big","behemoth"} do
  roles[size.."-biter"]="melee"
  roles[size.."-spitter"]="ranged"
end
for branch,n in pairs(units.nodes) do
  roles[n.name],prices[n.name],branches[n.name]=n.role,n.price,branch
end
function units.role(name) return roles[name] end
function units.branch(name) return branches[name] end
function units.is_siege(name)
  local branch=units.branch(name)
  return branch=="siege" or branch=="siege-ii"
end
function units.siege_limit(total) return math.floor(total/8) end
function units.is_scout(name) return branches[name]=="scout" end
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
function units.birth_cost(unit)
  local price=prices[unit.name]
  return price and units.origin(unit) and price or 0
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
