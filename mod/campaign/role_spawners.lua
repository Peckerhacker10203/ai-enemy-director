-- Data stage only. Normal nests hatch role units where fed-native-roles turns
-- them on (design 5.3.4, ruling WS-4): each vanilla tier entry of the two
-- Nauvis spawners shares its spawn points with the roles of its tier. The
-- engine scales a spawner's weights to a total of 1, so keeping each spawner's
-- vanilla total at every evolution leaves every other entry its vanilla chance.
local roles=require("campaign.roles")
local role_spawners={}

-- The spawners whose tier entries the role table splits, and the vanilla
-- role of their units.
local SPAWNERS={{name="biter-spawner",vanilla="biter"},{name="spitter-spawner",vanilla="spitter"}}
-- Between these evolutions tier 5 takes over from tier 4: at PEAK it holds
-- half of the tier-4 weight, and tier 4 keeps the rest.
local START,PEAK=0.95,1.0

-- A spawn definition and its points may use named or numbered keys.
local function unit_of(entry) return entry.unit or entry[1] end
local function points(entry)
  local list={}
  for index,point in ipairs(entry.spawn_points or entry[2]) do
    list[index]={point.evolution_factor or point[1],point.spawn_weight or point[2]}
  end
  return list
end

-- The engine's weight at an evolution: linear between points, the first and
-- last weight outside them.
local function weight(list,evolution)
  local before,after
  for _,point in ipairs(list) do
    if point[1]<=evolution then before=point elseif not after then after=point end
  end
  if not before then return after[2] end
  if not after then return before[2] end
  return before[2]+(after[2]-before[2])*(evolution-before[1])/(after[1]-before[1])
end

local function times(list,share)
  local result={}
  for index,point in ipairs(list) do result[index]={point[1],point[2]*share} end
  return result
end

-- Splits a tier-4 curve into tier 4 and tier 5 at every point of the curve
-- and at START and PEAK. Tier 5 grows linearly from nothing at START to half
-- of the tier-4 weight at PEAK, but never takes more than tier 4 holds at a
-- point, so both stay non-negative and their sum is the tier-4 curve.
local function nightmare(list)
  local top=weight(list,PEAK)/2
  local marks={START,PEAK}
  for _,point in ipairs(list) do marks[#marks+1]=point[1] end
  table.sort(marks)
  local four,five,last={},{},nil
  for _,evolution in ipairs(marks) do
    if evolution~=last then
      last=evolution
      local here=weight(list,evolution)
      local moved=math.min(here,top*(math.max(0,math.min(evolution,PEAK)-START))/(PEAK-START))
      four[#four+1]={evolution,here-moved}
      if evolution>=START then five[#five+1]={evolution,moved} end
    end
  end
  return four,five
end

-- One spawner: each vanilla tier entry keeps its own share of its points
-- and every role of the tier gets its share of the same curve, in role
-- order after it. `reduced` gives half of each role share back to the
-- vanilla unit. With tier 5, each tier-4 entry of a role that has a tier 5
-- hands its late weight to that tier.
local function hatch(spawner,vanilla,shares,reduced,tier5)
  local result={}
  local function add(role,tier,list)
    local top=tier==4 and tier5 and roles.name(role,5)
    if top then
      local four,five=nightmare(list)
      result[#result+1]={roles.name(role,4),four}
      result[#result+1]={top,five}
    else
      result[#result+1]={roles.name(role,tier),list}
    end
  end
  for _,entry in ipairs(spawner.result_units) do
    local role,tier=roles.of(unit_of(entry))
    local tier_shares=role==vanilla and shares[tier]
    if tier_shares then
      local list,kept,parts=points(entry),tier_shares[vanilla],{}
      for _,other in ipairs(roles.ROLES) do
        local share=other~=vanilla and tier_shares[other]
        if share then
          if reduced then
            share=share/2
            kept=kept+share
          end
          parts[#parts+1]={role=other,share=share}
        end
      end
      add(vanilla,tier,times(list,kept))
      for _,part in ipairs(parts) do add(part.role,tier,times(list,part.share)) end
    else
      result[#result+1]=entry
    end
  end
  spawner.result_units=result
end

-- spawners: data.raw["unit-spawner"]; roles_setting: fed-native-roles
-- (default, reduced, off); hatching_setting: fed-native-hatching. Tier-5
-- entries exist only with Nightmare hatching; `off` leaves the nests vanilla.
function role_spawners.apply(spawners,roles_setting,hatching_setting)
  if roles_setting=="off" then return end
  for _,spawner in ipairs(SPAWNERS) do
    local prototype=spawners[spawner.name]
    if prototype then
      hatch(prototype,spawner.vanilla,roles.SHARES[spawner.name],roles_setting=="reduced",hatching_setting=="nightmare")
    end
  end
end
return role_spawners
