-- A minimal data stage with the vanilla Nauvis units, their corpses and the
-- two spawners as base/prototypes/entity/enemies.lua and enemy-constants.lua
-- build them on each engine. Both engines share every stat; they differ in
-- the AI settings and steering:
--   2.0.77: every unit shares one ai_settings table (biter-ai-settings.lua)
--           without size_in_group, which the engine reads as 1; no steering.
--   2.1.25: each unit has its own ai_settings with size_in_group 1/1/2/3 and
--           a steering table.
-- Call it with "2.0" or "2.1"; it sets the globals data, settings, mods and
-- table.deepcopy, and returns data.
local SIZES={"small","medium","big","behemoth"}
local BITERS={
  {hp=15,speed=0.2,damage=7,cooldown=35,range=0.5,cost=4,scale=0.5,heal=0.01,
    selection={{-0.4,-0.7},{0.4,0.4}},
    tint1={0.60,0.58,0.51,1},tint2={0.62,0.55,0.2,0.7},resist={}},
  {hp=75,speed=0.24,damage=15,cooldown=35,range=1,cost=20,scale=0.7,heal=0.01,
    selection={{-0.7,-1.5},{0.7,0.3}},sticker={{-0.3,-0.5},{0.3,0.1}},
    tint1={0.49,0.46,0.51,1},tint2={0.6,0.36,0.36,0.7},
    resist={{type="physical",decrease=4,percent=10},{type="explosion",percent=10}}},
  {hp=375,speed=0.23,damage=30,cooldown=35,range=1.5,cost=80,scale=1,heal=0.02,
    selection={{-0.7,-1.5},{0.7,0.3}},sticker={{-0.6,-0.8},{0.6,0}},
    tint1={0.37,0.40,0.72,1},tint2={0.15,0.55,0.5,0.7},
    resist={{type="physical",decrease=8,percent=10},{type="explosion",percent=10}}},
  {hp=3000,speed=0.3,damage=90,cooldown=50,range=1.5,cost=400,scale=1.2,heal=0.1,
    selection={{-0.7,-1.5},{0.7,0.3}},sticker={{-0.6,-0.8},{0.6,0}},
    tint1={0.2,0.25,0.2,1},tint2={0.45,0.82,0.1,0.7},
    resist={{type="physical",decrease=12,percent=10},{type="explosion",decrease=12,percent=10}}}}
local SPITTERS={
  {hp=10,speed=0.185,damage=12,range=13,cost=4,scale=0.5,heal=0.01,
    selection={{-0.4,-0.4},{0.4,0.4}},sticker={{-0.3,-0.5},{0.3,0.1}},
    tint1={0.8,0.45,0,1},tint2={0.55,0.6,0.4,0.8},resist={}},
  {hp=50,speed=0.165,damage=24,range=14,cost=12,scale=0.7,heal=0.01,
    selection={{-0.5,-0.7},{0.5,0.7}},sticker={{-0.3,-0.5},{0.3,0.1}},
    tint1={0.7,0.2,0.3,1},tint2={0.6,0.5,0.5,0.8},resist={{type="explosion",percent=10}}},
  {hp=200,speed=0.15,damage=36,range=15,cost=30,scale=1,heal=0.01,
    selection={{-0.7,-1.0},{0.7,1.0}},sticker={{-0.3,-0.5},{0.3,0.1}},
    tint1={0.1,0.4,0.6,1},tint2={0.45,0.45,0.45,0.8},resist={{type="explosion",percent=15}}},
  {hp=1500,speed=0.15,damage=60,range=16,cost=200,scale=1.2,heal=0.1,
    selection={{-0.7,-1.0},{0.7,1.0}},sticker={{-0.3,-0.5},{0.3,0.1}},
    tint1={0.3,0.2,0.06,1},tint2={0.45,0.7,0.12,0.75},resist={{type="explosion",percent=30}}}}
local STEERING={{1.5,3},{2,3.5},{2.5,4},{3,4.5}}
local SLOTS={1,1,2,3}

-- Factorio's table.deepcopy keeps tables that the source shares shared in
-- the copy.
local function deepcopy(source)
  local copies={}
  local function copy(t)
    if type(t)~="table" then return t end
    if copies[t] then return copies[t] end
    local result={}
    copies[t]=result
    for key,value in pairs(t) do result[copy(key)]=copy(value) end
    return setmetatable(result,getmetatable(t))
  end
  return copy(source)
end

-- A sprite as util.sprite_load leaves it: the scale is half the unit scale and
-- the sprite's own shift is multiplied by the unit scale.
local function sprite(path,scale,extra)
  local layer={filename=path..".png",width=100,height=80,scale=scale*0.5,shift={0.25*scale,-0.5*scale}}
  for key,value in pairs(extra or {}) do layer[key]=value end
  return layer
end
local function animation(path,scale,tint1,tint2)
  return {layers={
    sprite(path,scale),
    sprite(path.."-mask1",scale,{flags={"mask"},tint=tint1}),
    sprite(path.."-mask2",scale,{flags={"mask"},tint=tint2,tint_as_overlay=true}),
    sprite(path.."-shadow",scale,{draw_as_shadow=true})}}
end
local function reflection(chassis,scale)
  return {pictures={filename="__base__/graphics/entity/"..chassis.."/"..chassis.."-reflection.png",
    width=20,height=28,shift={5/32,15/32},scale=5*scale,variation_count=1},rotate=true}
end
-- spitter-animations.lua: spitter_shoot_shiftings(scale, scale * 20).
local function shiftings(scale)
  local offset=scale*20
  return {{0,{0,(-135*scale*0.5-offset)/32}},{0.25,{(86*scale*0.5+offset)/32,-73*scale*0.5/32}}}
end
local function resistances(list) return deepcopy(list) end

local function unit(engine,chassis,tier,stats,shared)
  local name=SIZES[tier].."-"..chassis
  local root="__base__/graphics/entity/"..chassis.."/"..chassis
  local u={type="unit",name=name,icon="__base__/graphics/icons/"..name..".png",
    flags={"placeable-player","placeable-enemy","placeable-off-grid","not-repairable","breaths-air"},
    max_health=stats.hp,order="b-"..(chassis=="biter" and "a" or "b").."-"..string.char(96+tier),subgroup="enemies",
    factoriopedia_simulation={init="game.simulation.camera_zoom = 1.8"},resistances=resistances(stats.resist),
    healing_per_tick=stats.heal,collision_box={{-0.2,-0.2},{0.2,0.2}},selection_box=deepcopy(stats.selection),
    sticker_box=deepcopy(stats.sticker),vision_distance=30,
    movement_speed=stats.speed,distance_per_frame=0.125,absorptions_to_join_attack={pollution=stats.cost},
    distraction_cooldown=300,min_pursue_time=600,max_pursue_distance=50,corpse=name.."-corpse",
    dying_explosion=name.."-die",run_animation=animation(root.."-run",stats.scale,stats.tint1,stats.tint2),
    water_reflection=reflection(chassis,stats.scale)}
  if chassis=="biter" then
    u.attack_parameters={type="projectile",range=stats.range,cooldown=stats.cooldown,cooldown_deviation=0.15,
      ammo_category="melee",range_mode="bounding-box-to-bounding-box",
      ammo_type={target_type="entity",action={type="direct",action_delivery={type="instant",
        target_effects={type="damage",damage={amount=stats.damage,type="physical"}}}}},
      animation=animation(root.."-attack",stats.scale,stats.tint1,stats.tint2)}
  else
    u.attack_parameters={type="stream",ammo_category="biological",cooldown=100,cooldown_deviation=0.15,
      range=stats.range,range_mode="bounding-box-to-bounding-box",min_attack_distance=10,
      damage_modifier=stats.damage,warmup=30,projectile_creation_parameters=shiftings(stats.scale),
      use_shooter_direction=true,lead_target_for_projectile_speed=0.35,
      ammo_type={action={type="direct",action_delivery={type="stream",stream="acid-stream-spitter-"..SIZES[tier]}}},
      animation=animation(root.."-attack",stats.scale,stats.tint1,stats.tint2)}
  end
  if engine=="2.0" then
    u.ai_settings=shared
  else
    u.ai_settings={destroy_when_commands_fail=true,allow_try_return_to_spawner=true,size_in_group=SLOTS[tier]}
    u.steering={move={radius=STEERING[tier][1]},stay={radius=STEERING[tier][2]}}
  end
  return u
end

local function corpse(chassis,tier,stats)
  local name=SIZES[tier].."-"..chassis
  local root="__base__/graphics/entity/"..chassis.."/"..chassis
  return {type="corpse",name=name.."-corpse",icon="__base__/graphics/icons/"..name.."-corpse.png",
    selectable_in_game=false,selection_box={{-1,-1},{1,1}},subgroup="corpses",hidden_in_factoriopedia=true,
    order="c[corpse]-"..chassis.."-"..tier,flags={"placeable-neutral","placeable-off-grid","not-on-map"},
    animation=animation(root.."-die",stats.scale,stats.tint1,stats.tint2),
    decay_animation=animation(root.."-decay",stats.scale,stats.tint1,stats.tint2),
    dying_speed=(1/25)*(0.25+0.1/stats.scale),
    ground_patch={sheet=sprite("__base__/graphics/entity/biter/blood-puddle-var-main",stats.scale,
      {variation_count=4,tint={r=0.54,g=0.09,b=0.54,a=1}})}}
end

return function(engine)
  assert(engine=="2.0" or engine=="2.1","engine "..tostring(engine))
  table.deepcopy=deepcopy
  data={raw={unit={},corpse={},["unit-spawner"]={},
    ["arithmetic-combinator"]={["arithmetic-combinator"]={type="arithmetic-combinator",name="arithmetic-combinator"}},
    item={["arithmetic-combinator"]={type="item",name="arithmetic-combinator"}},
    ["virtual-signal"]={["signal-I"]={type="virtual-signal",name="signal-I"}},
    technology={["circuit-network"]={effects={}}}}}
  -- Both engines refuse a prototype whose localised string holds a number:
  -- "Value must be a string in property tree".
  local function localised(node,what)
    if type(node)=="string" then return end
    assert(type(node)=="table",what..": value must be a string, got "..type(node))
    for index,child in ipairs(node) do localised(child,what.."["..index.."]") end
  end
  function data:extend(list)
    for _,p in ipairs(list) do
      assert(p.type and p.name,"a prototype without type or name")
      for _,key in ipairs{"localised_name","localised_description","factoriopedia_description"} do
        if p[key]~=nil then localised(p[key],p.name.."."..key) end
      end
      self.raw[p.type]=self.raw[p.type] or {}
      assert(not self.raw[p.type][p.name],"duplicate prototype "..p.type.."/"..p.name)
      self.raw[p.type][p.name]=p
    end
  end
  local shared={destroy_when_commands_fail=true,allow_try_return_to_spawner=true}
  for chassis,list in pairs{biter=BITERS,spitter=SPITTERS} do
    for tier,stats in ipairs(list) do
      local u,c=unit(engine,chassis,tier,stats,shared),corpse(chassis,tier,stats)
      data.raw.unit[u.name],data.raw.corpse[c.name]=u,c
    end
  end
  data.raw["unit-spawner"]["biter-spawner"]={type="unit-spawner",name="biter-spawner",spawning_cooldown={360,150},
    result_units={{"small-biter",{{0,0.3},{0.6,0}}},{"medium-biter",{{0.2,0},{0.6,0.3},{0.7,0.1}}},
      {"big-biter",{{0.5,0},{1,0.4}}},{"behemoth-biter",{{0.9,0},{1,0.3}}}}}
  data.raw["unit-spawner"]["spitter-spawner"]={type="unit-spawner",name="spitter-spawner",spawning_cooldown={360,150},
    result_units={{"small-biter",{{0,0.3},{0.35,0}}},{"small-spitter",{{0.25,0},{0.5,0.3},{0.7,0}}},
      {"medium-spitter",{{0.4,0},{0.7,0.3},{0.9,0.1}}},{"big-spitter",{{0.5,0},{1,0.4}}},
      {"behemoth-spitter",{{0.9,0},{1,0.3}}}}}
  settings={startup={["fed-native-hatching"]={value="map-default"},["fed-native-roles"]={value="default"}}}
  mods={base=engine=="2.0" and "2.0.77" or "2.1.25"}
  return data
end
