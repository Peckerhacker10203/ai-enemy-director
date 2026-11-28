local function setup()
  local s = game.surfaces.nauvis
  s.request_to_generate_chunks({240,0}, 3)
  s.force_generate_chunk_requests()
  for _, entity in pairs(s.find_entities_filtered{area={{190,-40},{290,40}}}) do
    if entity.type ~= "character" then entity.destroy() end
  end
  local land = {}
  for x=190,290 do
    for y=-40,40 do land[#land+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(land)
  s.peaceful_mode = false
  assert(s.create_entity{name="biter-spawner",position={240,0},force="enemy",raise_built=true})
  for i=1,14 do
    assert(s.create_entity{name="small-biter",position={238+i%4,-2+math.floor(i/4)},force="enemy"})
  end
  storage.start = game.tick
end

script.on_event(defines.events.on_entity_damaged, function(event)
  if storage.radar == event.entity and event.cause and event.cause.valid and event.cause.commandable then
    local group = event.cause.commandable.parent_group
    if group and storage.id == group.unique_id then storage.hit=true end
  end
end)

script.on_event(defines.events.on_tick, function(event)
  if not game.get_player(1) then return end
  if not storage.start then setup() end
  local elapsed = event.tick-storage.start
  local s = game.surfaces.nauvis
  if elapsed == 600 then
    for y=-5,5 do
      assert(s.create_entity{name="stone-wall",position={255,y},force="neutral"})
    end
    storage.radar = assert(s.create_entity{name="radar",position={270,0},force="player"})
  end
  if elapsed < 600 or elapsed%3 ~= 0 then return end
  local state = remote.call("factorio-enemy-director","status")
  local op = state.combat.operations[1]
  if op then
    if not storage.group then
      for _, u in ipairs(s.find_entities_filtered{position={240,0},radius=40,type="unit"}) do
        local g = u.commandable.parent_group
        if g and g.unique_id == op.id then storage.group=g break end
      end
      assert(storage.group, "booked corridor operation has no world group")
      storage.id=op.id
    end
    local cmd=storage.group.command
    if op.phase == "detour" then
      assert(state.difficulty == "medium", "easy group received an alternate-route order")
      -- A completed Factorio command may clear between two director updates.
      if cmd then
        assert(cmd.type == defines.command.go_to_location, "unexpected engine detour order "..serpent.line(cmd))
        assert(math.abs(cmd.destination.y) > 5.5, "waypoint lies inside the wall")
        storage.point=cmd.destination
      end
    elseif op.phase == "objective" then
      assert(cmd and cmd.type == defines.command.attack and cmd.target == storage.radar, "wrong base order")
      storage.base_order=true
    end
    if storage.point then
      for _,u in ipairs(storage.group.members) do
        local dx,dy=u.position.x-storage.point.x,u.position.y-storage.point.y
        if dx*dx+dy*dy <= 4^2 then storage.reached=true end
      end
    end
  end
  if storage.hit then
    assert(storage.base_order, "damage without a radar order")
    if state.difficulty == "medium" then assert(storage.reached, "group never took the observed side route") end
    log("ENEMY-DIRECTOR-PASS corridor")
    script.finish_test(true)
  end
  assert(elapsed < 3600, "group failed to damage the radar beyond the wall")
end)
