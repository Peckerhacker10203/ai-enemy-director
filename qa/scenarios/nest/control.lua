local function operations()
  if remote.interfaces["factorio-enemy-director"] then
    local snapshot = remote.call("factorio-enemy-director", "status")
    if snapshot.combat then return snapshot.combat.operations end
  end
  return {}
end

local function setup()
  local s = game.surfaces.nauvis
  local x = 240
  s.request_to_generate_chunks({x,0}, 3)
  s.force_generate_chunk_requests()
  for _, e in pairs(s.find_entities_filtered{area={{x-40,-40},{x+50,40}}}) do
    if e.type ~= "character" then e.destroy() end
  end
  local ground = {}
  for dx=-40,50 do
    for y=-40,40 do ground[#ground+1]={name="grass-1",position={x+dx,y}} end
  end
  s.set_tiles(ground)
  s.peaceful_mode = false
  storage.nest = assert(s.create_entity{name="biter-spawner",position={x,0},force="enemy",raise_built=true})
  for i=1,12 do
    assert(s.create_entity{name="small-biter",position={x-6,6-i},force="enemy"})
  end
  storage.start = game.tick
end

script.on_event(defines.events.on_entity_damaged, function(event)
  if event.entity == storage.nest and event.cause == storage.attacker then storage.alarm_seen = true end
  if event.entity == storage.attacker and event.cause and event.cause.valid then
    local commandable = event.cause.commandable
    local group = commandable and commandable.parent_group
    if group and storage.id == group.unique_id then storage.hit = true end
  end
end)

script.on_event(defines.events.on_tick, function(event)
  if not game.get_player(1) then return end
  if not storage.start then setup() end
  local elapsed = event.tick - storage.start
  if elapsed == 420 then
    assert(#operations() == 0, "unprovoked reserve attack")
    storage.attacker = assert(storage.nest.surface.create_entity{name="car",position={266,0},force="player"})
    storage.nest.damage(5, game.forces.player, "physical", storage.attacker)
    assert(storage.alarm_seen, "fixture failed to create a real nest damage event")
  end
  if elapsed % 5 ~= 0 then return end
  local op = operations()[1]
  if op and not storage.id then
    assert(op.phase == "defend" and op.target_id == storage.attacker.unit_number, "wrong alarm response")
    storage.id = op.id
    for _,unit in pairs(storage.nest.surface.find_entities_filtered{position=storage.nest.position,radius=35,type="unit"}) do
      local group = unit.commandable.parent_group
      if group and group.unique_id == op.id then storage.group = group break end
    end
    assert(storage.group, "reserve has no real group")
  end
  if storage.hit and not storage.disbanded then
    if storage.group.valid then storage.group.destroy() end
    storage.disbanded = true
  elseif storage.disbanded and not op then
    log("ENEMY-DIRECTOR-PASS nest")
    script.finish_test(true)
  end
  assert(elapsed < 2400, "nest reserve did not damage the actual aggressor or release its dissolved group")
end)
