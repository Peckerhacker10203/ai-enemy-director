-- Every role unit comes from this one table: stats, resistances, tints,
-- names, prices and nest shares. The data stage builds the prototypes from it
-- and the runtime reads it, so it touches no game state. Callers read the
-- rows it returns and never change them.
local roles={}

-- `spitter` is the normal spitter (vanilla tiers 1-4 and fed-spitter-5);
-- `biter` is the vanilla biter, tiers 1-4, which only nests hatch.
roles.ROLES={"scout","tank","runner","swarm","artillery","spitter","mirror","ceramic","biter"}
-- Evolution at which each tier unlocks (R1, R2).
roles.UNLOCK={0,0.2,0.5,0.9,0.95}
-- A unit's size_in_group is its anchor's times this factor.
roles.FACTOR={swarm=0.5,tank=1.5}
-- Each spawner tier's vanilla spawn points, split between the vanilla units
-- of the tier (`biter`, `spitter`) and the roles. On the spitter
-- spawner tier 1 splits the small-spitter entry; its small-biter entry stays.
roles.SHARES={
  ["biter-spawner"]={
    {biter=0.45,swarm=0.30,runner=0.15,tank=0.10},
    {biter=0.45,swarm=0.30,runner=0.15,tank=0.10},
    {biter=0.35,swarm=0.25,runner=0.15,tank=0.12,mirror=0.08,ceramic=0.05},
    {biter=0.35,swarm=0.25,runner=0.15,tank=0.12,mirror=0.08,ceramic=0.05}},
  ["spitter-spawner"]={{spitter=0.80,artillery=0.20},{spitter=1},{spitter=1},{spitter=1}}
}

local SIZES={"small","medium","big","behemoth"}
local CHASSIS={scout="biter",tank="biter",runner="biter",swarm="biter",artillery="spitter",
  spitter="spitter",mirror="biter",ceramic="biter",biter="biter"}
-- Visual scale relative to the anchor.
local SCALE={swarm=0.8}
-- The turret damage types in the order the counter matrix and the
-- Strong/Weak lines name them: gun, laser, flamethrower, explosives, Tesla.
local TURRET_DAMAGE={"physical","laser","fire","explosion","electric"}

local function r(flat,percent) return {flat=flat,percent=percent} end
-- The percent from which a resistance is a strength the descriptions and
-- fed-roles name; a smaller one shows only in the Factoriopedia.
local STRONG=30

local function resists(entry) return entry.flat>0 or entry.percent>0 end
local function strength(entry) return entry.percent>=STRONG end
local function weakness(entry) return entry.percent<0 end

-- The vanilla Nauvis units as base/prototypes/entity/enemies.lua and
-- enemy-constants.lua define them. They anchor tiers 1-4 (R1) and are the
-- rows of the vanilla biter and of the normal spitter's tiers 1-4. A
-- spitter's damage is its damage_modifier.
local VANILLA={
  biter={
    {hp=15,speed=0.2,damage=7,cooldown=35,range=0.5,vision=30,cost=4,scale=0.5,resist={}},
    {hp=75,speed=0.24,damage=15,cooldown=35,range=1,vision=30,cost=20,scale=0.7,
      resist={physical=r(4,10),explosion=r(0,10)}},
    {hp=375,speed=0.23,damage=30,cooldown=35,range=1.5,vision=30,cost=80,scale=1,
      resist={physical=r(8,10),explosion=r(0,10)}},
    {hp=3000,speed=0.3,damage=90,cooldown=50,range=1.5,vision=30,cost=400,scale=1.2,
      resist={physical=r(12,10),explosion=r(12,10)}}},
  spitter={
    {hp=10,speed=0.185,damage=12,cooldown=100,range=13,min_range=10,vision=30,cost=4,scale=0.5,resist={}},
    {hp=50,speed=0.165,damage=24,cooldown=100,range=14,min_range=10,vision=30,cost=12,scale=0.7,
      resist={explosion=r(0,10)}},
    {hp=200,speed=0.15,damage=36,cooldown=100,range=15,min_range=10,vision=30,cost=30,scale=1,
      resist={explosion=r(0,15)}},
    {hp=1500,speed=0.15,damage=60,cooldown=100,range=16,min_range=10,vision=30,cost=200,scale=1.2,
      resist={explosion=r(0,30)}}}
}

-- Tiers 1-4 of the stat table; a negative percent is a named weakness.
-- A field a row leaves out is its anchor's: the specialists move and reach
-- like vanilla biters, and a scout keeps its anchor's harmless bite. A scout
-- never joins an attack, so it has no pollution cost.
local TIERS={
  scout={
    {hp=15,speed=0.3,damage=0,vision=40,resist={}},
    {hp=60,speed=0.3,damage=0,vision=40,resist={physical=r(2,10)}},
    {hp=240,speed=0.3,damage=0,vision=40,resist={physical=r(4,15),explosion=r(0,10)}},
    {hp=900,speed=0.3,damage=0,vision=40,resist={physical=r(8,20),explosion=r(4,20)}}},
  tank={
    {hp=45,speed=0.17,damage=4,cooldown=35,range=0.75,cost=8,
      resist={physical=r(1,15),explosion=r(0,10),impact=r(0,20),laser=r(0,-10),electric=r(0,-15)}},
    {hp=240,speed=0.19,damage=8,cooldown=35,range=1,cost=40,
      resist={physical=r(4,25),explosion=r(2,20),impact=r(0,30),laser=r(0,-10),electric=r(0,-15)}},
    {hp=1200,speed=0.19,damage=16,cooldown=40,range=1.5,cost=160,
      resist={physical=r(8,35),explosion=r(6,30),impact=r(0,40),laser=r(0,-15),electric=r(0,-15)}},
    {hp=7500,speed=0.24,damage=45,cooldown=50,range=1.5,cost=800,
      resist={physical=r(12,45),explosion=r(10,40),impact=r(0,50),laser=r(0,-15),electric=r(0,-15)}}},
  runner={
    {hp=10,speed=0.27,damage=6,cooldown=30,range=0.5,cost=4,resist={electric=r(0,-20)}},
    {hp=45,speed=0.31,damage=13,cooldown=30,range=1,cost=20,resist={physical=r(2,5),electric=r(0,-20)}},
    {hp=220,speed=0.33,damage=26,cooldown=30,range=1.5,cost=80,
      resist={physical=r(4,10),explosion=r(0,10),electric=r(0,-20)}},
    {hp=1800,speed=0.36,damage=80,cooldown=42,range=1.5,cost=400,
      resist={physical=r(8,10),explosion=r(6,15),electric=r(0,-20)}}},
  swarm={
    {hp=8,speed=0.21,damage=4,cooldown=35,range=0.5,cost=1.5,resist={fire=r(0,-25),explosion=r(0,-20)}},
    {hp=38,speed=0.25,damage=9,cooldown=35,range=0.8,cost=6,
      resist={physical=r(2,5),fire=r(0,-25),explosion=r(0,-20)}},
    {hp=180,speed=0.25,damage=18,cooldown=35,range=1.2,cost=24,
      resist={physical=r(4,8),fire=r(0,-25),explosion=r(0,-20)}},
    {hp=1400,speed=0.31,damage=55,cooldown=45,range=1.2,cost=120,
      resist={physical=r(6,10),fire=r(0,-25),explosion=r(0,-20)}}},
  -- 1.5 times the vanilla spitter's damage at a 1.5 times longer cooldown.
  artillery={
    {hp=6,speed=0.14,damage=18,cooldown=150,range=16,min_range=12,cost=6,resist={explosion=r(0,-20)}},
    {hp=30,speed=0.125,damage=36,cooldown=150,range=18,min_range=14,cost=18,resist={explosion=r(0,-20)}},
    {hp=120,speed=0.11,damage=54,cooldown=150,range=20,min_range=16,cost=45,resist={explosion=r(0,-20)}},
    {hp=900,speed=0.11,damage=90,cooldown=150,range=22,min_range=18,cost=300,resist={explosion=r(0,-20)}}},
  spitter=VANILLA.spitter,
  -- Laser-resistant: physical replaces the vanilla entry as the weakness and
  -- the vanilla explosion resistance goes.
  mirror={
    {hp=14,damage=7,cooldown=35,cost=5,resist={laser=r(0,20),electric=r(0,20),physical=r(0,-10)}},
    {hp=68,damage=15,cooldown=35,cost=24,resist={laser=r(2,35),electric=r(2,35),physical=r(0,-10)}},
    {hp=340,damage=30,cooldown=35,cost=96,resist={laser=r(4,50),electric=r(4,50),physical=r(0,-10)}},
    {hp=2700,damage=90,cooldown=50,cost=480,resist={laser=r(6,65),electric=r(6,65),physical=r(0,-10)}}},
  -- Fire-resistant: keeps the vanilla physical resistance of its tier, and
  -- explosion replaces the vanilla entry as the weakness.
  ceramic={
    {hp=14,damage=7,cooldown=35,cost=5,resist={fire=r(0,25),explosion=r(0,-15)}},
    {hp=68,damage=15,cooldown=35,cost=24,resist={fire=r(0,40),physical=r(4,10),explosion=r(0,-15)}},
    {hp=340,damage=30,cooldown=35,cost=96,resist={fire=r(0,55),physical=r(8,10),explosion=r(0,-15)}},
    {hp=2700,damage=90,cooldown=50,cost=480,resist={fire=r(0,65),physical=r(12,10),explosion=r(0,-15)}}},
  biter=VANILLA.biter
}

-- Mask tints: hue = role, lightness falls from tier 1 to 4 (tint1); tier 5 is a
-- near-black tint1 with the role's accent as tint2. Tiers 1-4 take the role's
-- near-black as tint2, so every tier pairs the role's two palette colors and
-- the overlay darkens the edge the way vanilla's tint2 does. The vanilla biter
-- and the normal spitter's tiers 1-4 keep their vanilla tints.
local TINTS={
  scout={"#e3f0f4","#ccdadd","#b6c3c7","#a1adb1","#1d2527",accent="#ccdadd"},
  tank={"#5c6a76","#4a5661","#3b464f","#2d363d","#1f2429",accent="#4a5661"},
  runner={"#c79135","#ad7e2d","#936b26","#7a581f","#27231e",accent="#ad7e2d"},
  swarm={"#d96b56","#b65946","#954738","#76362a","#292220",accent="#b65946"},
  artillery={"#f9ec41","#dbd03f","#bdb342","#a19842","#25241e",accent="#dbd03f"},
  spitter={[5]="#25241e",accent="#cc7300"},
  ceramic={"#f85587","#d74071","#8c1843","#6d0f32","#292223",accent="#d74071"},
  mirror={"#009694","#007d7c","#006564","#004d4d","#1d2525",accent="#007d7c"},
  biter={}
}

-- Clutch price per unit: the tier price times the role factor, rounded up,
-- at least 1. The vanilla biter counts like the normal spitter. A scout is
-- paid in recon credits, one per scout at every tier, as in 0.20.
local TIER_PRICE={1,2,3,5,6}
local PRICE_FACTOR={swarm=0.5,runner=1,spitter=1,biter=1,artillery=1.5,mirror=1.5,ceramic=1.5,tank=2}
local SCOUT_PRICE=1

local function complete(role,tier,row)
  local anchor=VANILLA[CHASSIS[role]][tier]
  return {hp=row.hp,speed=row.speed or anchor.speed,damage=row.damage,cooldown=row.cooldown or anchor.cooldown,
    range=row.range or anchor.range,min_range=row.min_range or anchor.min_range,vision=row.vision or anchor.vision,
    resist=row.resist,cost=row.cost,scale=anchor.scale*(SCALE[role] or 1)}
end

-- R2: tier 5 is tier 4 with 150 % health, 125 % damage and 150 % pollution
-- cost; each resisted damage type gains 10 percentage points, at most 70
-- (R3); weaknesses and flat decreases stay. The scale grows by 1.1 but stays
-- within R6's 1.3, which 1.2 x 1.1 = 1.32 would otherwise exceed.
local function nightmare(four)
  local resist={}
  for kind,entry in pairs(four.resist) do
    resist[kind]=r(entry.flat,resists(entry) and math.min(70,entry.percent+10) or entry.percent)
  end
  return {hp=four.hp*1.5,speed=four.speed,damage=four.damage*1.25,cooldown=four.cooldown,range=four.range,
    min_range=four.min_range,vision=four.vision,resist=resist,cost=four.cost and four.cost*1.5,
    scale=math.min(1.3,four.scale*1.1)}
end

local function unit_name(role,tier)
  if role=="spitter" and tier==5 then return "fed-spitter-5" end
  if role=="biter" or role=="spitter" then return SIZES[tier].."-"..role end
  return "fed-"..role.."-"..CHASSIS[role].."-"..tier
end

local rows,names,owners={},{},{}
for _,role in ipairs(roles.ROLES) do
  local tiers,tints={},TINTS[role]
  for tier,row in ipairs(TIERS[role]) do tiers[tier]=complete(role,tier,row) end
  if role~="biter" then tiers[5]=nightmare(tiers[4]) end
  names[role]={}
  for tier,row in ipairs(tiers) do
    row.tint1=tints[tier]
    row.tint2=row.tint1 and (tier==5 and tints.accent or tints[5])
    local name=unit_name(role,tier)
    names[role][tier]=name
    owners[name]={role=role,tier=tier}
  end
  rows[role]=tiers
end

local function find(role,tier)
  local tiers=rows[role]
  return tiers and tiers[tier]
end

-- {hp, speed, damage, cooldown, range, min_range, vision,
-- resist={[type]={flat,percent}}, cost, scale, tint1, tint2}, or nil when the
-- role has no such tier.
function roles.row(role,tier) return find(role,tier) end
function roles.name(role,tier) return find(role,tier) and names[role][tier] end
function roles.of(name)
  local owner=owners[name]
  if owner then return owner.role,owner.tier end
end
function roles.chassis(role) return CHASSIS[role] end
function roles.anchor(role,tier)
  return find(role,tier) and SIZES[math.min(tier,4)].."-"..CHASSIS[role]
end
function roles.price(role,tier)
  if not find(role,tier) then return nil end
  if role=="scout" then return SCOUT_PRICE end
  return math.max(1,math.ceil(TIER_PRICE[tier]*PRICE_FACTOR[role]))
end

local function counters(role,tier,listed)
  local row=find(role,tier)
  if not row then return nil end
  local types={}
  for _,kind in ipairs(TURRET_DAMAGE) do
    local entry=row.resist[kind]
    if entry and listed(entry) then types[#types+1]=kind end
  end
  return types
end
-- The turret damage types the unit resists by STRONG percent or more: the
-- strengths a player should plan for. R4 counts every resisted type.
function roles.strong(role,tier) return counters(role,tier,strength) end
-- The unit's named weaknesses: turret damage types with a negative percent.
function roles.weak(role,tier) return counters(role,tier,weakness) end
return roles
