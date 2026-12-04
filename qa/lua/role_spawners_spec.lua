-- Role units in normal nests (design 5.3.4): each vanilla tier entry of the
-- Nauvis spawners shares its spawn points with the roles of its tier, so
-- every spawner keeps its vanilla total weight at every evolution.
local roles=require("campaign.roles")
local role_spawners=require("campaign.role_spawners")
local fixture=dofile("qa/lua/data_fixture.lua")

local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function near(actual,expected,what)
  assert(type(actual)=="number" and math.abs(actual-expected)<1e-9,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function equal(a,b,what)
  if type(a)~="table" or type(b)~="table" then same(a,b,what) return end
  for key,value in pairs(a) do equal(value,b[key],what.."."..tostring(key)) end
  for key in pairs(b) do assert(a[key]~=nil,what.."."..tostring(key).." missing") end
end

-- A spawn definition and its points may use named or numbered keys.
local function unit_of(entry) return entry.unit or entry[1] end
local function points(entry)
  local list={}
  for index,point in ipairs(entry.spawn_points or entry[2]) do
    list[index]={point.evolution_factor or point[1],point.spawn_weight or point[2]}
  end
  return list
end
-- The engine's weight: linear between points, the first and last weight
-- outside them (UnitSpawnDefinition::spawn_points).
local function weight(list,evolution)
  local before,after
  for _,point in ipairs(list) do
    if point[1]<=evolution then before=point elseif not after then after=point end
  end
  if not before then return after[2] end
  if not after then return before[2] end
  return before[2]+(after[2]-before[2])*(evolution-before[1])/(after[1]-before[1])
end
local function find(spawner,name)
  for _,entry in ipairs(spawner.result_units) do
    if unit_of(entry)==name then return points(entry) end
  end
end
local function at(spawner,name,evolution)
  local list=find(spawner,name)
  return list and weight(list,evolution) or 0
end
local function total(spawner,evolution)
  local sum=0
  for _,entry in ipairs(spawner.result_units) do sum=sum+weight(points(entry),evolution) end
  return sum
end
-- The evolutions the brief names, then every hundredth.
local EVOLUTIONS={0,0.2,0.5,0.6,0.7,0.9,0.95,1.0}
for step=0,100 do EVOLUTIONS[#EVOLUTIONS+1]=step/100 end

local VANILLA=fixture("2.1").raw["unit-spawner"]
local SPAWNERS={["biter-spawner"]="biter",["spitter-spawner"]="spitter"}

for _,setting in ipairs{"default","reduced","off"} do
  for _,hatching in ipairs{"map-default","easy","medium","hard","nightmare"} do
    local case=setting.."/"..hatching
    local raw=table.deepcopy(VANILLA)
    role_spawners.apply(raw,setting,hatching)
    local nightmare=setting~="off" and hatching=="nightmare"
    for name in pairs(SPAWNERS) do
      local before,after,what=VANILLA[name],raw[name],case.." "..name
      for _,evolution in ipairs(EVOLUTIONS) do
        near(total(after,evolution),total(before,evolution),what.." total weight at "..evolution)
      end
      for _,entry in ipairs(after.result_units) do
        local unit=unit_of(entry)
        local role,tier=roles.of(unit)
        assert(role,what.." hatches "..unit..", which is no role unit")
        for _,point in ipairs(points(entry)) do assert(point[2]>=0,what.." "..unit.." has a negative weight") end
        assert(role~="scout",what.." hatches a scout")
        if role=="artillery" then
          same(tier,1,what.." artillery tier")
          same(name,"spitter-spawner",what.." spawner of artillery")
        end
        if role=="mirror" or role=="ceramic" then assert(tier>=3,what.." hatches a specialist below tier 3") end
        if tier==5 then
          assert(nightmare,what.." hatches tier 5 without Nightmare hatching")
          assert(role~="artillery",what.." hatches artillery tier 5")
        end
      end
    end
    local added={}
    for name in pairs(SPAWNERS) do added[name]=#raw[name].result_units-#VANILLA[name].result_units end
    if setting=="off" then
      equal(raw,VANILLA,case.." spawners stay vanilla")
    else
      same(added["biter-spawner"],nightmare and 21 or 16,case.." new biter-spawner entries")
      same(added["spitter-spawner"],nightmare and 2 or 1,case.." new spitter-spawner entries")
      -- Each role's curve is its tier's vanilla curve times its share; the
      -- vanilla unit keeps its own share plus, when reduced, half of each
      -- role share. With Nightmare hatching each tier-4 role that has a tier 5
      -- hands half of its weight at 1.0 to tier 5 from 0.95 on.
      local part=setting=="reduced" and 0.5 or 1
      for name,vanilla in pairs(SPAWNERS) do
        for tier=1,4 do
          local shares,base=roles.SHARES[name][tier],find(VANILLA[name],roles.name(vanilla,tier))
          local kept=shares[vanilla]
          for role,share in pairs(shares) do
            if role~=vanilla then kept=kept+share*(1-part) end
          end
          for role,share in pairs(shares) do
            local own=role==vanilla and kept or share*part
            local unit,what=roles.name(role,tier),case.." "..name.." "..roles.name(role,tier)
            local top=nightmare and tier==4 and roles.name(role,5)
            for _,evolution in ipairs(EVOLUTIONS) do
              local weight_here=at(raw[name],unit,evolution)+(top and at(raw[name],top,evolution) or 0)
              near(weight_here,weight(base,evolution)*own,what.." weight at "..evolution)
            end
            if top then
              -- The brief's split: tier 5 {{0.95,0},{1.0,P/2}}, tier 4
              -- {{0.9,0},{0.95,P(0.95)},{1.0,P/2}} for the role's tier-4 points P.
              local peak,start=weight(base,1)*own,weight(base,0.95)*own
              local five,four=find(raw[name],top),find(raw[name],unit)
              same(#five,2,what.." tier-5 points")
              near(five[1][1],0.95,what.." tier 5 starts") near(five[1][2],0,what.." tier 5 start weight")
              near(five[2][1],1,what.." tier 5 peak") near(five[2][2],peak/2,what.." tier 5 holds half")
              same(#four,3,what.." tier-4 points")
              near(four[1][1],0.9,what.." tier 4 starts") near(four[1][2],0,what.." tier 4 start weight")
              near(four[2][1],0.95,what.." tier 4 hand-over") near(four[2][2],start,what.." tier 4 at 0.95")
              near(four[3][1],1,what.." tier 4 end") near(four[3][2],peak/2,what.." tier 4 keeps half")
            end
          end
        end
      end
    end
  end
end

-- Written-out weights (design 5.3.4) on the vanilla curves.
local raw=table.deepcopy(VANILLA)
role_spawners.apply(raw,"default","nightmare")
local biters,spitters=raw["biter-spawner"],raw["spitter-spawner"]
near(at(biters,"small-biter",0),0.3*0.45,"small biters keep 45 %")
near(at(biters,"fed-swarm-biter-1",0),0.3*0.30,"swarm tier 1 at evolution 0")
near(at(biters,"fed-runner-biter-2",0.6),0.3*0.15,"runner tier 2 at its peak")
near(at(biters,"fed-mirror-biter-3",1),0.4*0.08,"laser-resistant tier 3 at evolution 1")
near(at(biters,"fed-ceramic-biter-4",0.95),0.15*0.05,"fire-resistant tier 4 at 0.95")
near(at(biters,"fed-tank-biter-4",1),0.3*0.12/2,"tank tier 4 keeps half at 1.0")
near(at(biters,"fed-tank-biter-5",1),0.3*0.12/2,"tank tier 5 holds half at 1.0")
near(at(biters,"fed-tank-biter-5",0.95),0,"tank tier 5 starts at 0.95")
near(at(biters,"behemoth-biter",1),0.3*0.35,"vanilla behemoth biters keep their share")
same(find(biters,"fed-scout-biter-1"),nil,"no scout in nests")
near(at(spitters,"small-spitter",0.5),0.3*0.80,"small spitters keep 80 %")
near(at(spitters,"fed-artillery-spitter-1",0.5),0.3*0.20,"artillery tier 1 takes 20 %")
near(at(spitters,"small-biter",0),0.3,"the spitter nest's small biters stay")
near(at(spitters,"medium-spitter",0.7),0.3,"medium spitters stay")
near(at(spitters,"behemoth-spitter",1),0.15,"behemoth spitters keep half at 1.0")
near(at(spitters,"fed-spitter-5",1),0.15,"fed-spitter-5 holds half at 1.0")
for tier=2,5 do same(find(spitters,roles.name("artillery",tier)),nil,"no artillery tier "..tier.." in nests") end
raw=table.deepcopy(VANILLA)
role_spawners.apply(raw,"reduced","map-default")
near(at(raw["biter-spawner"],"small-biter",0),0.3*(0.45+0.55/2),"reduced: small biters keep half the role shares")
near(at(raw["biter-spawner"],"fed-swarm-biter-1",0),0.3*0.15,"reduced: swarm tier 1 at half share")
near(at(raw["spitter-spawner"],"fed-artillery-spitter-1",0.5),0.3*0.10,"reduced: artillery tier 1 at half share")
near(at(raw["spitter-spawner"],"small-spitter",0.5),0.3*0.90,"reduced: small spitters keep 90 %")

-- Named keys, a missing spawner and a missing tier entry.
local named={}
for name,spawner in pairs(VANILLA) do
  local units={}
  for index,entry in ipairs(spawner.result_units) do
    local list={}
    for at_index,point in ipairs(points(entry)) do list[at_index]={evolution_factor=point[1],spawn_weight=point[2]} end
    units[index]={unit=unit_of(entry),spawn_points=list}
  end
  named[name]={type="unit-spawner",name=name,result_units=units}
end
local plain=table.deepcopy(VANILLA)
role_spawners.apply(named,"default","nightmare")
role_spawners.apply(plain,"default","nightmare")
for name in pairs(SPAWNERS) do
  same(#named[name].result_units,#plain[name].result_units,"named keys: "..name.." entries")
  for index,entry in ipairs(plain[name].result_units) do
    local other=named[name].result_units[index]
    same(unit_of(other),unit_of(entry),"named keys: "..name.." entry "..index)
    for _,evolution in ipairs(EVOLUTIONS) do
      near(weight(points(other),evolution),weight(points(entry),evolution),"named keys: "..unit_of(entry).." at "..evolution)
    end
  end
end
local lone={["biter-spawner"]=table.deepcopy(VANILLA["biter-spawner"])}
table.remove(lone["biter-spawner"].result_units,2)
local lone_before=table.deepcopy(lone)
role_spawners.apply(lone,"default","nightmare")
same(lone["spitter-spawner"],nil,"no spitter spawner appears")
same(find(lone["biter-spawner"],"fed-swarm-biter-2"),nil,"no tier-2 roles without the medium-biter entry")
for _,evolution in ipairs(EVOLUTIONS) do
  near(total(lone["biter-spawner"],evolution),total(lone_before["biter-spawner"],evolution),"lone spawner total at "..evolution)
end

-- Tier-4 curves another mod may give the behemoth biter. Tier 5 never takes
-- more than tier 4 holds, so every weight stays non-negative; each role's
-- tier 4 and tier 5 add up to its share of the curve, tier 5 starts at 0.95
-- and holds half of the tier-4 weight at 1.0, and the total stays the
-- spawner's own, also past 1.0. Spot weights are the tank's (share 0.12).
local SHAPES={
  {name="late rise",curve={{0.9,0},{0.99,0},{1,0.3}},spots={{0.99,"fed-tank-biter-5",0}}},
  {name="flat tail before 0.95",curve={{0.9,0},{0.93,0.3}},
    spots={{0.94,"fed-tank-biter-4",0.036},{1,"fed-tank-biter-4",0.018}}},
  {name="start after 0.95",curve={{0.97,0},{1,0.3}},spots={{0.97,"fed-tank-biter-5",0},{0.96,"fed-tank-biter-4",0}}},
  {name="dip across the ramp",curve={{0.9,0},{0.96,0.3},{0.98,0.02},{1,0.3}},
    spots={{0.98,"fed-tank-biter-4",0},{0.98,"fed-tank-biter-5",0.0024},{0.96,"fed-tank-biter-5",0.0036}}},
  {name="zero at 1.0",curve={{0.9,0},{0.95,0.3},{1,0}},spots={{0.97,"fed-tank-biter-5",0},{0.95,"fed-tank-biter-4",0.036}}},
  {name="point beyond 1.0",curve={{0.9,0},{1,0.3},{1.2,0.6}},
    spots={{1.2,"fed-tank-biter-5",0.018},{1.2,"fed-tank-biter-4",0.054}}},
}
local PAST={1.1,1.2,1.3}
local TIER4={tank=0.12,runner=0.15,swarm=0.25,mirror=0.08,ceramic=0.05}
for _,shape in ipairs(SHAPES) do
  local custom=table.deepcopy(VANILLA)
  custom["biter-spawner"].result_units[4]={"behemoth-biter",shape.curve}
  local before=table.deepcopy(custom)
  role_spawners.apply(custom,"default","nightmare")
  local spawner,what=custom["biter-spawner"],shape.name
  for _,entry in ipairs(spawner.result_units) do
    for _,point in ipairs(points(entry)) do assert(point[2]>=0,what..": "..unit_of(entry).." has a negative weight") end
  end
  for _,list in ipairs{EVOLUTIONS,PAST} do
    for _,evolution in ipairs(list) do
      near(total(spawner,evolution),total(before["biter-spawner"],evolution),what..": total at "..evolution)
      near(at(spawner,"behemoth-biter",evolution),weight(shape.curve,evolution)*0.35,what..": behemoth biters at "..evolution)
      for role,share in pairs(TIER4) do
        local four,five=roles.name(role,4),roles.name(role,5)
        near(at(spawner,four,evolution)+at(spawner,five,evolution),weight(shape.curve,evolution)*share,
          what..": "..role.." tiers 4 and 5 at "..evolution)
        if evolution<=0.95 then near(at(spawner,five,evolution),0,what..": "..five.." before 0.95") end
      end
    end
  end
  for role,share in pairs(TIER4) do
    near(at(spawner,roles.name(role,5),1),weight(shape.curve,1)*share/2,what..": "..role.." tier 5 holds half at 1.0")
  end
  for _,spot in ipairs(shape.spots) do
    near(at(spawner,spot[2],spot[1]),spot[3],what..": "..spot[2].." at "..spot[1])
  end
end
print("PASS role weights in normal nests")

-- The startup setting and its locale.
do
  local found={}
  data={extend=function(_,list) for _,prototype in ipairs(list) do found[prototype.name]=prototype end end}
  dofile("mod/settings.lua")
  data=nil
  local setting=assert(found["fed-native-roles"],"no fed-native-roles setting")
  same(setting.type,"string-setting","fed-native-roles type")
  same(setting.setting_type,"startup","fed-native-roles stage")
  same(setting.default_value,"off","fed-native-roles default")
  same(table.concat(setting.allowed_values,","),"default,reduced,off","fed-native-roles values")
  local locale,section={},nil
  for line in io.lines("mod/locale/en/waves.cfg") do
    local header=line:match("^%[(.+)%]$")
    if header then section=header locale[section]=locale[section] or {}
    elseif line:find("=") then
      local key,value=line:match("^([^=]+)=(.*)$")
      locale[section][key]=value
    end
  end
  assert(locale["mod-setting-name"]["fed-native-roles"],"no setting name")
  assert(locale["mod-setting-description"]["fed-native-roles"],"no setting description")
  for _,value in ipairs(setting.allowed_values) do
    assert(locale["string-mod-setting"]["fed-native-roles-"..value],"no label for "..value)
  end
  -- A fresh game has vanilla nests (ruling WS-4), and the texts say so.
  assert(locale["mod-setting-description"]["fed-native-roles"]:find("^Off, the initial value, leaves"),
    "the description does not open with the vanilla nests")
  assert(locale["string-mod-setting"]["fed-native-roles-default"]~="Default","a value that is not the default is labelled so")
  assert(locale["mod-setting-description"]["fed-native-hatching"]:find("Nightmare%-tier role units from evolution 0.95 if role units in native nests are on",1),
    "the hatching description names the Nightmare-tier nest units and their condition")
end
print("PASS fed-native-roles setting")

-- The data stage: every unit a spawner names is built, on both engines and
-- for every setting.
for _,engine in ipairs{"2.0","2.1"} do
  for _,setting in ipairs{"default","reduced","off"} do
    for _,hatching in ipairs{"map-default","nightmare"} do
      local data_raw=fixture(engine).raw
      settings.startup["fed-native-roles"]={value=setting}
      settings.startup["fed-native-hatching"]={value=hatching}
      dofile("mod/data.lua")
      dofile("mod/data-final-fixes.lua")
      local units=0
      for name in pairs(SPAWNERS) do
        for _,entry in ipairs(data_raw["unit-spawner"][name].result_units) do
          assert(data_raw.unit[unit_of(entry)],engine.." "..setting.."/"..hatching.." "..name.." names a missing "..unit_of(entry))
          units=units+1
        end
      end
      same(units,setting=="off" and 9 or (hatching=="nightmare" and 32 or 26),engine.." "..setting.."/"..hatching.." spawner entries")
      data,settings,mods,table.deepcopy=nil,nil,nil,nil
    end
  end
end
print("PASS nests name built units")
return true
