-- The role table (design 5.3.1, 5.3.2, 5.3.5, 5.4.1 and the 5.5.4 prices).
-- roles.lua loads with nothing but the standard library, so the data stage
-- and the runtime can both read it.
local library={}
for _,key in ipairs{"assert","error","ipairs","next","pairs","select","tonumber","tostring","type","math","string","table"} do
  library[key]=_G[key]
end
setmetatable(library,{__index=function(_,key) error("roles.lua reads the global "..tostring(key),2) end,
  __newindex=function(_,key) error("roles.lua writes the global "..tostring(key),2) end})
local sealed=assert(loadfile("mod/campaign/roles.lua","t",library))()
local roles=require("campaign.roles")

local function same(actual,expected,what)
  assert(actual==expected,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function near(actual,expected,what)
  assert(type(actual)=="number" and math.abs(actual-expected)<1e-9,what..": got "..tostring(actual)..", want "..tostring(expected))
end
local function maybe(actual,expected,what)
  if expected==nil then same(actual,nil,what) else near(actual,expected,what) end
end
local function joined(types) return table.concat(types,",") end

same(joined(roles.ROLES),"scout,tank,runner,swarm,artillery,spitter,mirror,ceramic,biter","role ids")
same(joined(roles.UNLOCK),"0,0.2,0.5,0.9,0.95","tier unlocks")
same(roles.FACTOR.swarm,0.5,"swarm slots")
same(roles.FACTOR.tank,1.5,"tank slots")
local factors=0
for _ in pairs(roles.FACTOR) do factors=factors+1 end
same(factors,2,"slot factors")
-- The sealed copy builds the same table as the required one.
local function equal(a,b,what)
  if type(a)~="table" or type(b)~="table" then same(a,b,what) return end
  for key,value in pairs(a) do equal(value,b[key],what.."."..tostring(key)) end
  for key in pairs(b) do assert(a[key]~=nil,what.."."..tostring(key).." only in the required copy") end
end
for _,role in ipairs(roles.ROLES) do
  same(sealed.chassis(role),roles.chassis(role),"sealed "..role.." chassis")
  for tier=1,6 do
    local what="sealed "..role.." tier "..tier
    for _,read in ipairs{"name","row","price","anchor","strong","weak"} do
      equal(sealed[read](role,tier),roles[read](role,tier),what.." "..read)
    end
  end
end

local function row(hp,speed,damage,cooldown,range,min_range,cost,resist)
  return {hp=hp,speed=speed,damage=damage,cooldown=cooldown,range=range,min_range=min_range,cost=cost,resist=resist}
end
-- The stat table (design 5.3.2) with tier 5: health, speed, damage (bite, or the
-- spitter's damage_modifier), cooldown, range, min_attack_distance, pollution
-- cost, resistances as {flat, percent}; a negative percent is a weakness.
-- Specialists move and reach like the vanilla biter of their tier; a scout
-- keeps its anchor's harmless bite and never joins an attack, so it has no cost.
local TABLE={
  tank={
    row(45,.17,4,35,.75,nil,8,{physical={1,15},explosion={0,10},impact={0,20},laser={0,-10},electric={0,-15}}),
    row(240,.19,8,35,1,nil,40,{physical={4,25},explosion={2,20},impact={0,30},laser={0,-10},electric={0,-15}}),
    row(1200,.19,16,40,1.5,nil,160,{physical={8,35},explosion={6,30},impact={0,40},laser={0,-15},electric={0,-15}}),
    row(7500,.24,45,50,1.5,nil,800,{physical={12,45},explosion={10,40},impact={0,50},laser={0,-15},electric={0,-15}}),
    row(11250,.24,56.25,50,1.5,nil,1200,{physical={12,55},explosion={10,50},impact={0,60},laser={0,-15},electric={0,-15}})},
  runner={
    row(10,.27,6,30,.5,nil,4,{electric={0,-20}}),
    row(45,.31,13,30,1,nil,20,{physical={2,5},electric={0,-20}}),
    row(220,.33,26,30,1.5,nil,80,{physical={4,10},explosion={0,10},electric={0,-20}}),
    row(1800,.36,80,42,1.5,nil,400,{physical={8,10},explosion={6,15},electric={0,-20}}),
    row(2700,.36,100,42,1.5,nil,600,{physical={8,20},explosion={6,25},electric={0,-20}})},
  swarm={
    row(8,.21,4,35,.5,nil,1.5,{fire={0,-25},explosion={0,-20}}),
    row(38,.25,9,35,.8,nil,6,{physical={2,5},fire={0,-25},explosion={0,-20}}),
    row(180,.25,18,35,1.2,nil,24,{physical={4,8},fire={0,-25},explosion={0,-20}}),
    row(1400,.31,55,45,1.2,nil,120,{physical={6,10},fire={0,-25},explosion={0,-20}}),
    row(2100,.31,68.75,45,1.2,nil,180,{physical={6,20},fire={0,-25},explosion={0,-20}})},
  artillery={
    row(6,.14,18,150,16,12,6,{explosion={0,-20}}),
    row(30,.125,36,150,18,14,18,{explosion={0,-20}}),
    row(120,.11,54,150,20,16,45,{explosion={0,-20}}),
    row(900,.11,90,150,22,18,300,{explosion={0,-20}}),
    row(1350,.11,112.5,150,22,18,450,{explosion={0,-20}})},
  spitter={
    row(10,.185,12,100,13,10,4,{}),
    row(50,.165,24,100,14,10,12,{explosion={0,10}}),
    row(200,.15,36,100,15,10,30,{explosion={0,15}}),
    row(1500,.15,60,100,16,10,200,{explosion={0,30}}),
    row(2250,.15,75,100,16,10,300,{explosion={0,40}})},
  mirror={
    row(14,.2,7,35,.5,nil,5,{laser={0,20},electric={0,20},physical={0,-10}}),
    row(68,.24,15,35,1,nil,24,{laser={2,35},electric={2,35},physical={0,-10}}),
    row(340,.23,30,35,1.5,nil,96,{laser={4,50},electric={4,50},physical={0,-10}}),
    row(2700,.3,90,50,1.5,nil,480,{laser={6,65},electric={6,65},physical={0,-10}}),
    row(4050,.3,112.5,50,1.5,nil,720,{laser={6,70},electric={6,70},physical={0,-10}})},
  ceramic={
    row(14,.2,7,35,.5,nil,5,{fire={0,25},explosion={0,-15}}),
    row(68,.24,15,35,1,nil,24,{fire={0,40},physical={4,10},explosion={0,-15}}),
    row(340,.23,30,35,1.5,nil,96,{fire={0,55},physical={8,10},explosion={0,-15}}),
    row(2700,.3,90,50,1.5,nil,480,{fire={0,65},physical={12,10},explosion={0,-15}}),
    row(4050,.3,112.5,50,1.5,nil,720,{fire={0,70},physical={12,20},explosion={0,-15}})},
  scout={
    row(15,.3,0,35,.5,nil,nil,{}),
    row(60,.3,0,35,1,nil,nil,{physical={2,10}}),
    row(240,.3,0,35,1.5,nil,nil,{physical={4,15},explosion={0,10}}),
    row(900,.3,0,50,1.5,nil,nil,{physical={8,20},explosion={4,20}}),
    row(1350,.3,0,50,1.5,nil,nil,{physical={8,30},explosion={4,30}})},
  biter={
    row(15,.2,7,35,.5,nil,4,{}),
    row(75,.24,15,35,1,nil,20,{physical={4,10},explosion={0,10}}),
    row(375,.23,30,35,1.5,nil,80,{physical={8,10},explosion={0,10}}),
    row(3000,.3,90,50,1.5,nil,400,{physical={12,10},explosion={12,10}})},
}
-- Visual scale: the anchor's 0.5 / 0.7 / 1.0 / 1.2, swarm x0.8. Tier 5 is
-- 1.1 times tier 4, at most 1.3 (preflight F11: the behemoth's 1.32 breaks R6).
local SCALE={.5,.7,1,1.2,1.3}
local SWARM_SCALE={.4,.56,.8,.96,1.056}

for _,role in ipairs(roles.ROLES) do
  for tier=1,6 do
    local want,got,what=TABLE[role][tier],roles.row(role,tier),role.." tier "..tier
    if not want then
      same(got,nil,what)
    else
      for _,field in ipairs{"hp","speed","damage","cooldown","range"} do near(got[field],want[field],what.." "..field) end
      maybe(got.min_range,want.min_range,what.." min_range")
      maybe(got.cost,want.cost,what.." cost")
      near(got.vision,role=="scout" and 40 or 30,what.." vision")
      near(got.scale,(role=="swarm" and SWARM_SCALE or SCALE)[tier],what.." scale")
      local count=0
      for kind,entry in pairs(got.resist) do
        local written=want.resist[kind]
        assert(written,what.." resists "..kind.." beyond the stat table")
        same(entry.flat,written[1],what.." "..kind.." flat")
        same(entry.percent,written[2],what.." "..kind.." percent")
        count=count+1
      end
      for _ in pairs(want.resist) do count=count-1 end
      same(count,0,what.." resistance count")
    end
  end
end
same(roles.row("nest",1),nil,"unknown role")

-- R2 (preflight F11 for the scale): tier 5 is tier 4 with 150 % health,
-- 125 % damage, 150 % cost, +10 points on each resisted type (at most 70),
-- weaknesses and flat decreases unchanged, scale x1.1 (at most 1.3) and
-- speed, cooldown, range, min_attack_distance and vision unchanged.
for _,role in ipairs(roles.ROLES) do
  local four,five,what=roles.row(role,4),roles.row(role,5),role.." tier 5"
  if role=="biter" then
    same(five,nil,"the vanilla biter has no tier 5")
  else
    near(five.hp,four.hp*1.5,what.." hp")
    near(five.damage,four.damage*1.25,what.." damage")
    maybe(five.cost,four.cost and four.cost*1.5,what.." cost")
    near(five.scale,math.min(1.3,four.scale*1.1),what.." scale")
    for _,field in ipairs{"speed","cooldown","range","min_range","vision"} do same(five[field],four[field],what.." "..field) end
    local count=0
    for kind,entry in pairs(four.resist) do
      local top=five.resist[kind]
      assert(top,what.." lost its "..kind.." entry")
      same(top.flat,entry.flat,what.." "..kind.." flat")
      local resisted=entry.flat>0 or entry.percent>0
      same(top.percent,resisted and math.min(70,entry.percent+10) or entry.percent,what.." "..kind.." percent")
      count=count+1
    end
    for _ in pairs(five.resist) do count=count-1 end
    same(count,0,what.." resistance count")
  end
end

-- R3 to R8 on every row. The turret damage types in the order of the
-- counter matrix: gun, laser, flamethrower, explosives, Tesla.
local TURRET={"physical","laser","fire","explosion","electric"}
local KNOWN={physical=true,laser=true,fire=true,explosion=true,electric=true,impact=true}
local MELEE={scout=true,tank=true,runner=true,swarm=true,mirror=true,ceramic=true,biter=true}
-- R4's weakness: the vanilla biter and the normal spitter are the vanilla
-- reference roles, and the scout has no attack and never joins a wave
-- (preflight F12).
local NO_WEAKNESS={spitter=true,biter=true,scout=true}
for _,role in ipairs(roles.ROLES) do
  for tier=1,5 do
    local got,what=roles.row(role,tier),role.." tier "..tier
    if got then
      for kind,entry in pairs(got.resist) do
        assert(KNOWN[kind],what.." unknown damage type "..kind)
        assert(entry.percent<=70,what.." "..kind.." resists above 70 % (R3)")
        assert(entry.flat>=0 and entry.flat<=12,what.." "..kind.." flat decrease outside 0-12 (R3)")
        if kind=="fire" then same(entry.flat,0,what.." fire flat (R3)") end
        if entry.percent<0 then same(entry.flat,0,what.." "..kind.." weakness flat") end
      end
      local resisted,high,named={},{},{}
      for _,kind in ipairs(TURRET) do
        local entry=got.resist[kind]
        if entry and (entry.flat>0 or entry.percent>0) then resisted[#resisted+1]=kind end
        if entry and entry.percent>=30 then high[#high+1]=kind end
        if entry and entry.percent<0 then named[#named+1]=kind end
      end
      local strong,weak=roles.strong(role,tier),roles.weak(role,tier)
      same(joined(strong),joined(high),what.." strong")
      same(joined(weak),joined(named),what.." weak")
      assert(#resisted<=2,what.." resists more than two turret damage types (R4)")
      assert(NO_WEAKNESS[role] or #weak>=1,what.." has no named weakness (R4)")
      assert(got.range<24,what.." outranges the laser turret (R5)")
      if MELEE[role] then assert(got.range>=0.5 and got.range<=1.5,what.." melee range (R5)") end
      assert(got.speed<=0.36,what.." speed (R6)")
      assert(got.scale<=1.3,what.." scale (R6)")
      assert(got.vision<50,what.." vision (R8)")
    end
  end
end
-- R5: artillery 16 / 18 / 20 / 22 and 22 at tier 5, normal spitters 13-16.
for tier,range in ipairs{16,18,20,22,22} do same(roles.row("artillery",tier).range,range,"artillery range "..tier) end
for tier,range in ipairs{12,14,16,18,18} do same(roles.row("artillery",tier).min_range,range,"artillery min_range "..tier) end
for tier,range in ipairs{13,14,15,16,16} do same(roles.row("spitter",tier).range,range,"spitter range "..tier) end

-- The role lines of design 5.3.2 at every tier. "Strong to" names only the
-- types resisted by 30 % or more (ruling T12-c2): a tank from tier 3, the
-- specialists from tier 2, the tier-5 scout and the behemoth spitters.
local LINES={
  tank={strong={"","","physical,explosion","physical,explosion","physical,explosion"},weak="laser,electric"},
  runner={strong={"","","","",""},weak="electric"},
  swarm={strong={"","","","",""},weak="fire,explosion"},
  artillery={strong={"","","","",""},weak="explosion"},
  mirror={strong={"","laser,electric","laser,electric","laser,electric","laser,electric"},weak="physical"},
  ceramic={strong={"","fire","fire","fire","fire"},weak="explosion"},
  scout={strong={"","","","","physical,explosion"},weak=""},
  spitter={strong={"","","","explosion","explosion"},weak=""},
  biter={strong={"","","",""},weak=""},
}
for role,line in pairs(LINES) do
  for tier=1,#line.strong do
    same(joined(roles.weak(role,tier)),line.weak,role.." tier "..tier.." weak line")
    same(joined(roles.strong(role,tier)),line.strong[tier],role.." tier "..tier.." strong line")
  end
end
same(roles.strong("biter",5),nil,"no vanilla biter tier 5")
same(roles.weak("tank",6),nil,"no tier 6")

-- The counter matrix (design 5.3.5) at every tier: a weapon's worst role
-- resists its damage type more than any other role does (no other role has
-- more flat decrease or a higher percent; the vanilla biter, which no matrix
-- row names, stays out), and each of its best roles has no more flat
-- decrease and a lower percent than every worst role, so the weapon hurts
-- them more at every hit size. Every turret damage type is best against some
-- role (R4).
local MATRIX={
  {kind="physical",best={"mirror","runner","scout","artillery"},worst={"tank"}},
  {kind="laser",best={"tank","swarm","ceramic","spitter"},worst={"mirror"}},
  {kind="fire",best={"swarm","mirror","runner"},worst={"ceramic"}},
  {kind="explosion",best={"swarm","artillery","ceramic"},worst={"tank"}},
  {kind="electric",best={"runner","tank"},worst={"mirror"}},
}
local function resistance(role,tier,kind)
  local entry=roles.row(role,tier).resist[kind]
  if not entry then return 0,0 end
  return entry.flat,entry.percent
end
local kinds={}
for _,weapon in ipairs(MATRIX) do kinds[#kinds+1]=weapon.kind end
same(joined(kinds),joined(TURRET),"the matrix names the five turret damage types")
for _,weapon in ipairs(MATRIX) do
  assert(#weapon.best>0,weapon.kind.." is best against no role")
  for tier=1,5 do
    for _,worst in ipairs(weapon.worst) do
      local flat,percent=resistance(worst,tier,weapon.kind)
      assert(flat>0 or percent>0,worst.." tier "..tier.." does not resist "..weapon.kind)
      for _,role in ipairs(roles.ROLES) do
        if role~="biter" then
          local f,p=resistance(role,tier,weapon.kind)
          assert(f<=flat and p<=percent,role.." tier "..tier.." resists "..weapon.kind.." more than "..worst)
        end
      end
      for _,best in ipairs(weapon.best) do
        local f,p=resistance(best,tier,weapon.kind)
        assert(f<=flat and p<percent,weapon.kind.." is not best against "..best.." tier "..tier)
      end
    end
  end
end

-- Prices (design 5.5.4): tier price 1 / 2 / 3 / 5 / 6 times swarm 0.5,
-- runner and normal spitter 1, artillery and specialists 1.5, tank 2, rounded
-- up, at least 1. The vanilla biter counts like the normal spitter; a scout
-- costs one recon credit at every tier, as in 0.20 (design 5.3.4).
same(roles.price("tank",3),6,"tank tier 3 price")
same(roles.price("swarm",1),1,"swarm tier 1 price")
same(roles.price("artillery",5),9,"artillery tier 5 price")
local PRICES={
  scout={1,1,1,1,1},tank={2,4,6,10,12},runner={1,2,3,5,6},swarm={1,1,2,3,3},artillery={2,3,5,8,9},
  spitter={1,2,3,5,6},mirror={2,3,5,8,9},ceramic={2,3,5,8,9},biter={1,2,3,5}}
for _,role in ipairs(roles.ROLES) do
  for tier=1,5 do same(roles.price(role,tier),PRICES[role][tier],role.." tier "..tier.." price") end
end

-- The palette (design 5.4.1). Tiers 1-4 set tint1; tier 5 is near-black with
-- the role's accent as tint2. The vanilla biter and the normal spitter's
-- tiers 1-4 keep their vanilla tints. A retuned tint changes here and in
-- roles.lua together.
local PALETTE={
  scout={"#e3f0f4","#ccdadd","#b6c3c7","#a1adb1","#1d2527",accent="#ccdadd"},
  tank={"#5c6a76","#4a5661","#3b464f","#2d363d","#1f2429",accent="#4a5661"},
  runner={"#c79135","#ad7e2d","#936b26","#7a581f","#27231e",accent="#ad7e2d"},
  swarm={"#d96b56","#b65946","#954738","#76362a","#292220",accent="#b65946"},
  artillery={"#f9ec41","#dbd03f","#bdb342","#a19842","#25241e",accent="#dbd03f"},
  spitter={[5]="#25241e",accent="#cc7300"},
  ceramic={"#f85587","#d74071","#8c1843","#6d0f32","#292223",accent="#d74071"},
  mirror={"#009694","#007d7c","#006564","#004d4d","#1d2525",accent="#007d7c"},
  biter={},
}
for _,role in ipairs(roles.ROLES) do
  for tier=1,5 do
    local got=roles.row(role,tier)
    if got then
      same(got.tint1,PALETTE[role][tier],role.." tier "..tier.." tint1")
      -- Tiers 1-4 take the role's tier-5 near-black as tint2 (ruling T12-c4).
      local second=PALETTE[role][tier] and (tier==5 and PALETTE[role].accent or PALETTE[role][5])
      same(got.tint2,second,role.." tier "..tier.." tint2")
    end
  end
end

-- Names, owners and anchors: 35 role tiers, fed-spitter-5 and the eight
-- vanilla units (preflight F14).
same(roles.name("tank",3),"fed-tank-biter-3","tank name")
same(roles.name("artillery",2),"fed-artillery-spitter-2","artillery name")
same(roles.name("mirror",4),"fed-mirror-biter-4","laser-resistant name")
same(roles.name("ceramic",5),"fed-ceramic-biter-5","fire-resistant name")
same(roles.name("scout",1),"fed-scout-biter-1","scout name")
same(roles.name("spitter",5),"fed-spitter-5","normal spitter tier 5 name")
same(roles.name("spitter",1),"small-spitter","normal spitter tier 1 name")
same(roles.name("biter",4),"behemoth-biter","vanilla biter tier 4 name")
same(roles.name("biter",5),nil,"no vanilla biter tier 5 name")
local SIZES={"small","medium","big","behemoth"}
local names,seen=0,{}
for _,role in ipairs(roles.ROLES) do
  local chassis=MELEE[role] and "biter" or "spitter"
  for tier=1,5 do
    local name,what=roles.name(role,tier),role.." tier "..tier
    if roles.row(role,tier) then
      assert(name and not seen[name],what.." name "..tostring(name))
      seen[name]=true
      names=names+1
      local owner,level=roles.of(name)
      same(owner,role,name.." role")
      same(level,tier,name.." tier")
      same(roles.anchor(role,tier),SIZES[math.min(tier,4)].."-"..chassis,what.." anchor")
    else
      same(name,nil,what.." name")
      same(roles.anchor(role,tier),nil,what.." anchor")
    end
  end
end
same(names,44,"role-tier units")
same(roles.anchor("artillery",5),"behemoth-spitter","artillery tier 5 anchor")
same(roles.anchor("spitter",5),"behemoth-spitter","normal spitter tier 5 anchor")
same(roles.anchor("swarm",2),"medium-biter","swarm tier 2 anchor")
same(roles.anchor("scout",5),"behemoth-biter","scout tier 5 anchor")
same(roles.chassis("artillery"),"spitter","artillery chassis")
same(roles.chassis("mirror"),"biter","laser-resistant chassis")
for _,name in ipairs{"fed-scout-biter","fed-runner-biter","fed-armored-biter","fed-siege-spitter",
  "fed-siege-ii-spitter","fed-reserve-spitter","fed-biter-5","small-worm-turret"} do
  same(roles.of(name),nil,name.." owner")
end

-- Nest shares (design 5.3.4): each tier's shares sum to the vanilla total.
local function shares(spawner,tier,want)
  local got,total,what=roles.SHARES[spawner][tier],0,spawner.." tier "..tier
  for role,share in pairs(got) do
    assert(want[role],what.." shares "..role)
    near(share,want[role],what.." "..role.." share")
    total=total+share
  end
  for role in pairs(want) do assert(got[role],what.." misses "..role) end
  near(total,1,what.." total share")
end
for tier=1,2 do shares("biter-spawner",tier,{biter=.45,swarm=.30,runner=.15,tank=.10}) end
for tier=3,4 do shares("biter-spawner",tier,{biter=.35,swarm=.25,runner=.15,tank=.12,mirror=.08,ceramic=.05}) end
shares("spitter-spawner",1,{spitter=.80,artillery=.20})
for tier=2,4 do shares("spitter-spawner",tier,{spitter=1}) end
local spawners=0
for spawner,tiers in pairs(roles.SHARES) do
  same(#tiers,4,spawner.." share tiers")
  spawners=spawners+1
end
same(spawners,2,"spawners with shares")
return true
