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
  surface.create_entity{name="biter-spawner",position=origin,force="enemy",raise_built=true}
  storage.radar = assert(surface.create_entity{name="radar",position={154,16},force="player"})
  for i=1,12 do
    surface.create_entity{name="small-biter",position={126 + i%4,22 + math.floor(i/4)},force="enemy"}
  end
  storage.hits = 0
end

script.on_event(defines.events.on_entity_damaged, function(event)
  if storage.radar and event.entity == storage.radar then storage.hits = storage.hits + 1 end
end)

script.on_event(defines.events.on_tick, function(event)
  if not game.get_player(1) then return end
  if not storage.radar then setup() end
  assert(storage.radar.valid, "radar was lost before the pressure test could observe the attack")
  storage.radar.health = storage.radar.max_health
  if event.tick % 15 ~= 0 then return end
  local status = remote.call("factorio-enemy-director", "status")
  if storage.hits >= 3 and status.operation_count >= 1 and status.pacing == "rest" then
    log("ENEMY-DIRECTOR-PASS pacing")
    script.finish_test(true)
  end
  assert(event.tick < 2900, "owned attackers repeatedly damaged the radar without triggering recovery")
end)
