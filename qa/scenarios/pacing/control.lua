local adoption = require("campaign.wave_adoption")
local bases = require("field.bases")
local waves = require("campaign.waves")

local function setup()
  local surface = game.surfaces.nauvis
  surface.peaceful_mode = false
  local origin = {x=128, y=16}
  surface.request_to_generate_chunks(origin, 2)
  surface.force_generate_chunk_requests()
  local ground = {}
  for x = 112, 168 do
    for y = 0, 30 do ground[#ground+1] = {name="grass-1", position={x=x,y=y}} end
  end
  for _, entity in pairs(surface.find_entities_filtered{area={{112,0},{169,31}}}) do
    if entity.type ~= "character" then entity.destroy() end
  end
  surface.set_tiles(ground)
  local nest = assert(surface.create_entity{name="biter-spawner",position=origin,force="enemy",raise_built=true})
  local radar = assert(surface.create_entity{name="radar",position={154,16},force="player"})
  storage.radar = radar
  local base = assert(bases.of(storage.fed_combat, nest), "the nest has no base")
  base.book.cards = {{id=radar.unit_number,name=radar.name,kind=radar.type,position={x=154,y=16},
    origin=nest.unit_number,seen=game.tick,hops=0,trail={nest.unit_number},health=radar.health,
    max_health=radar.max_health,force_index=radar.force.index,purpose_rank=1,purpose="surveillance"}}
  -- Sixteen hatchlings of the Director's own clutch, a hard wave of full size,
  -- gather as a group that the product adopts: it takes the engine's own
  -- groups alone, so this one passes for such a group.
  local group = surface.create_unit_group{position={128,22},force="enemy"}
  for i=1,16 do
    local unit = assert(surface.create_entity{name="small-biter",position={126 + i%4,22 + math.floor(i/4)},force="enemy"})
    storage.fed_brood.stock[unit.unit_number] = {unit=unit,origin=nest.unit_number,home=nest,base=base.id,clutch=true}
    group.add_member(unit)
  end
  local eligible = adoption.eligible
  adoption.eligible = function() return true end
  waves.on_gathered{group=group,tick=game.tick}
  adoption.eligible = eligible
  assert(waves.state().records[group.unique_id], "the product did not adopt the group")
  storage.hits = 0
end

-- The scene shares the product's handlers: they go on and the scene listens after them.
local native_damage = script.get_event_handler(defines.events.on_entity_damaged)
local damage_filters = script.get_event_filter(defines.events.on_entity_damaged)
local native_tick = script.get_event_handler(defines.events.on_tick)

script.on_event(defines.events.on_entity_damaged, function(event)
  native_damage(event)
  if storage.radar and event.entity == storage.radar then storage.hits = storage.hits + 1 end
end, damage_filters)

script.on_event(defines.events.on_tick, function(event)
  native_tick(event)
  if not game.get_player(1) then return end
  -- The brood keeps its stock from the first update of the product on.
  if not storage.radar and storage.fed_brood then setup() end
  if not storage.radar then return end
  assert(storage.radar.valid, "radar was lost before the pressure test could observe the attack")
  storage.radar.health = storage.radar.max_health
  if event.tick % 15 ~= 0 then return end
  local status = remote.call("factorio-enemy-director", "status")
  if storage.hits >= 3 and status.waves.commanded >= 1 and status.pacing == "rest" then
    log("ENEMY-DIRECTOR-PASS pacing")
    script.finish_test(true)
  end
  assert(event.tick < 2900, "the clutch of a wave repeatedly damaged the radar without triggering recovery "..
    serpent.line{hits=storage.hits,waves=status.waves,pacing=status.pacing})
end)
