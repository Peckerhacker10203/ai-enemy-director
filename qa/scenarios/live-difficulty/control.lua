local function arrange()
  local s = game.surfaces.nauvis
  local x = 256
  s.request_to_generate_chunks({x,0}, 2)
  s.force_generate_chunk_requests()
  for _,e in pairs(s.find_entities_filtered{area={{x-40,-40},{x+40,40}}}) do
    if e.type ~= "character" then e.destroy() end
  end
  local ground = {}
  for i=-40,40 do
    for j=-40,40 do ground[#ground+1] = {name="grass-1",position={x+i,j}} end
  end
  s.set_tiles(ground)
  s.peaceful_mode = false
  s.create_entity{name="biter-spawner",position={x,0},force="enemy",raise_built=true}
  storage.qa_radars = {}
  for _,p in ipairs{{x+28,0},{x-28,0},{x,28}} do
    storage.qa_radars[#storage.qa_radars+1] = assert(s.create_entity{name="radar",position=p,force="player"})
  end
  for i=1,23 do
    s.create_entity{name="small-biter",position={x-4 + i%8,-11 + math.floor(i/8)},force="enemy"}
  end
end

script.on_event(defines.events.on_tick, function(event)
  if not game.get_player(1) then return end
  if not storage.qa_radars then arrange() end
  for _,radar in ipairs(storage.qa_radars) do
    assert(radar.valid, "lost a control objective early")
    radar.health = radar.max_health
  end
  if event.tick % 15 ~= 0 then return end
  local function status() return remote.call("factorio-enemy-director", "status") end
  local now = status()
  if not storage.qa_after and now.active_fronts >= 2 then
    local before_generation = now.generation
    for _,tier in ipairs{"easy","hard","easy"} do settings.global["fed-difficulty"] = {value=tier} end
    local after = status()
    assert(after.difficulty == "easy" and after.generation == before_generation + 3)
    assert(now.operation_count == after.operation_count and now.credits == after.credits)
    assert(after.active_fronts == now.active_fronts, "difficulty change destroyed an existing force")
    storage.qa_after = {tick=event.tick, operations=now.operation_count, spent=now.units_committed}
  elseif storage.qa_after and event.tick - storage.qa_after.tick >= 360 then
    assert(now.active_fronts >= 1, "existing attacks did not continue")
    assert(now.units_committed == storage.qa_after.spent and now.operation_count == storage.qa_after.operations,
           "difficulty switch created an additional wave or silently spent more units")
    log("ENEMY-DIRECTOR-PASS live-difficulty")
    script.finish_test(true)
  end
  assert(event.tick < 3000, "did not observe two concurrent active fronts and the settings change")
end)
