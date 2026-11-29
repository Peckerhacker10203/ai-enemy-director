data:extend{{type="custom-input",name="fed-expand-target-families",key_sequence="",consuming="none"}}

-- Powered arithmetic combinator with a script-owned output. The native
-- circuit connectors and electric network handle signal transmission.
local prototype='arithmetic-combinator'
local name='fed-motion-sensor'
local sensor=table.deepcopy(data.raw[prototype][prototype])
local item=table.deepcopy(data.raw.item[prototype])
local count=table.deepcopy(data.raw['virtual-signal']['signal-I'])
sensor.name=name
sensor.minable={mining_time=0.2,result=name}
sensor.fast_replaceable_group=nil
sensor.allow_copy_paste=false
sensor.next_upgrade=nil
sensor.placeable_by={item=name,count=1}
item.name=name
item.place_result=name
item.order=(item.order or '')..'-motion'
count.name='signal-fed-motion'
count.order=(count.order or '')..'-motion'
local tint={r=0.65,g=1,b=0.48,a=1}
for _,p in ipairs{sensor,item,count} do
  if p.icon then
    p.icons={{icon=p.icon,icon_size=p.icon_size or 64,tint=tint}}
    p.icon=nil
  end
end
data:extend{sensor,item,count,{
  type='recipe',name=name,enabled=false,energy_required=1,
  ingredients={{type='item',name=prototype,amount=1},{type='item',name='radar',amount=1}},
  results={{type='item',name=name,amount=1}}
}}
table.insert(data.raw.technology['circuit-network'].effects,{type='unlock-recipe',recipe=name})

-- Only the director's paid hatcheries create these units. Native spawning
-- weights and units already on the map continue to use the original prototypes.
local function brood_unit(base,name,colour)
  local variant=table.deepcopy(data.raw.unit[base])
  variant.name=name
  variant.localised_name={"entity-name."..name}
  variant.localised_description={"entity-description."..name}
  variant.factoriopedia_simulation=nil
  if variant.icons then
    for _,layer in ipairs(variant.icons) do layer.tint=colour end
  elseif variant.icon then
    variant.icons={{icon=variant.icon,icon_size=variant.icon_size or 64,tint=colour}}
    variant.icon=nil
  end
  local function tint_mask(animation)
    if not animation then return end
    for _,layer in ipairs(animation.layers or {}) do
      if layer.tint and not layer.draw_as_shadow then layer.tint=colour end
    end
  end
  tint_mask(variant.run_animation)
  tint_mask(variant.attack_parameters.animation)
  return variant
end
local reserve=brood_unit("medium-spitter","fed-reserve-spitter",{r=0.52,g=0.80,b=0.28})
local siege=brood_unit("big-spitter","fed-siege-spitter",{r=0.96,g=0.48,b=1})
siege.attack_parameters.range=20
siege.movement_speed=siege.movement_speed*0.72
local runner=brood_unit("big-biter","fed-runner-biter",{r=0.95,g=0.72,b=0.20})
runner.movement_speed=runner.movement_speed*1.30
runner.max_health=math.floor(runner.max_health*0.80)
local armored=brood_unit("big-biter","fed-armored-biter",{r=0.32,g=0.75,b=0.95})
armored.max_health=math.floor(armored.max_health*1.45)
armored.movement_speed=armored.movement_speed*0.80
local scout=brood_unit("small-biter","fed-scout-biter",{r=0.85,g=0.85,b=0.85})
scout.movement_speed=0.30
scout.vision_distance=40
scout.max_health=15
-- The bite has no action, so a scout never deals damage.
scout.attack_parameters.ammo_type={target_type="entity"}
-- A Nauvis spawner sends a unit to a native attack once it has absorbed this
-- much pollution for it. No spawner absorbs that amount, so no native attack takes a scout.
scout.absorptions_to_join_attack={pollution=1e9}
-- From birth no native attack group may take a scout, not even as an idle unit.
scout.ai_settings=scout.ai_settings or {}
scout.ai_settings.join_attacks=false
data:extend{reserve,siege,runner,armored,scout}
if mods and (mods.RampantArsenalFork or mods["combat-mechanics-overhaul"] or mods.bobwarfare or mods.bobvehicleequipment) then
  local extended=brood_unit("big-spitter","fed-siege-ii-spitter",{r=0.76,g=0.34,b=1})
  extended.attack_parameters.range=siege.attack_parameters.range+2
  extended.movement_speed=siege.movement_speed
  data:extend{extended}
end
