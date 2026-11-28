local config = require('qa-economy-config')
local cost = 'enemy_attack_pollution_consumption_modifier'
local presets = {'easy','medium','hard','nightmare'}
local function map_values()
  local p = game.map_settings.pollution
  local e = game.map_settings.enemy_expansion
  return {attack_cost=p[cost], min_expansion=e.min_expansion_cooldown, max_expansion=e.max_expansion_cooldown}
end

-- Exercise temporary inactivity only after all native birth samples are collected.
local function check_external_edit()
  local surface=game.surfaces.nauvis
  local pollution=game.map_settings.pollution
  settings.global['fed-difficulty']={value='hard'}
  settings.global['fed-native-map-pacing']={value=true}
  pollution[cost]=7
  settings.global['fed-difficulty']={value='nightmare'}
  surface.peaceful_mode=true
  settings.global['fed-difficulty']={value='medium'}
  surface.peaceful_mode=false
  settings.global['fed-difficulty']={value='hard'}
  local resumed=map_values()
  assert(resumed.attack_cost==7 and resumed.min_expansion==storage.live.hard.min_expansion)
  settings.global['fed-native-map-pacing']={value=false}
  settings.global['fed-native-map-pacing']={value=true}
  local reacquired=map_values()
  assert(math.abs(reacquired.attack_cost-5.6)<1e-6)
  settings.global['fed-native-map-pacing']={value=false}
  assert(pollution[cost]==7)
  pollution[cost]=storage.baseline.attack_cost
  return {resumed=resumed,reacquired=reacquired}
end

local function populate()
  local surface = game.surfaces.nauvis
  surface.request_to_generate_chunks({0,0}, 3)
  surface.force_generate_chunk_requests()
  for _, e in pairs(surface.find_entities_filtered{area={{-70,-40},{70,40}}}) do
    if e.valid and e.type ~= 'character' then e.destroy() end
  end
  local tiles = {}
  for x=-65,65 do for y=-24,24 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  surface.set_tiles(tiles)
  game.map_settings.enemy_evolution.enabled = false
  game.forces.enemy.set_evolution_factor(config.evolution, surface)
  storage.births = {}
  storage.birth_species = {}
  storage.retire = {}
  storage.cooldowns = {}
  storage.nests = {}
  for i, name in ipairs{'biter-spawner','spitter-spawner'} do
    local nest = assert(surface.create_entity{name=name,position={i*70-105,0},force='enemy'})
    storage.nests[nest.unit_number]=nest
    storage.births[name]={}
    storage.birth_species[name]={}
    storage.cooldowns[name]=nest.prototype.spawn_cooldown
  end
  -- Keep both nests active without adding enemies, pollution or evolution.
  game.forces.player.chart(surface,{{-80,-50},{80,50}})
  storage.baseline=map_values()
  storage.live={}
end

local production_spawn = script.get_event_handler(defines.events.on_entity_spawned)
script.on_event(defines.events.on_entity_spawned,function(event)
  production_spawn(event)
  local spawner = event.spawner
  if spawner and storage.nests and storage.nests[spawner.unit_number] then
    local births = storage.births[spawner.name]
    births[#births+1]=game.tick
    storage.birth_species[spawner.name][#births]=event.entity.name
    storage.retire[#storage.retire+1]=event.entity
  end
end)

local production_tick = script.get_event_handler(defines.events.on_tick)
script.on_event(defines.events.on_tick,function(event)
  production_tick(event)
  if not storage.probe_start then
    populate()
    storage.probe_start=event.tick
  end
  -- Remove each hatchling on the following update. Both nests always have
  -- an empty slot at their next natural spawn opportunity.
  for i=#storage.retire,1,-1 do
    local unit=storage.retire[i]
    if unit.valid then unit.destroy() end
    storage.retire[i]=nil
  end
  local t=event.tick-storage.probe_start+1
  if t==1 then
    settings.global['fed-native-map-pacing']={value=true}
  elseif t>=2 and t<=5 then
    settings.global['fed-difficulty']={value=presets[t-1]}
    storage.live[presets[t-1]]=map_values()
  elseif t==6 then
    settings.global['fed-native-map-pacing']={value=false}
    storage.restored=map_values()
  elseif t==config.ticks then
    for _,nest in pairs(storage.nests) do assert(nest.valid and nest.active) end
    log('NATIVE-ECONOMY '..helpers.table_to_json{
      startup=settings.startup['fed-native-hatching'].value, baseline=storage.baseline,live=storage.live,
      restored=storage.restored,cooldowns=storage.cooldowns,birth_ticks=storage.births,birth_species=storage.birth_species,
      external_edit=check_external_edit(),
      evolution=game.forces.enemy.get_evolution_factor(game.surfaces.nauvis),mods=script.active_mods})
  end
end)
