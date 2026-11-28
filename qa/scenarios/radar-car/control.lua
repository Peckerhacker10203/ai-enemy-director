local function status()
  if remote.interfaces["factorio-enemy-director"] then
    return remote.call("factorio-enemy-director", "status").combat or {operations={}}
  end
  return {operations={}}
end

local function setup()
  local s = game.surfaces.nauvis
  local x = 240
  s.request_to_generate_chunks({x, 0}, 5)
  s.force_generate_chunk_requests()
  for _, e in pairs(s.find_entities_filtered{area={{x-50,-48},{x+124,48}}}) do
    if e.type ~= "character" then e.destroy() end
  end
  local ground = {}
  for dx=-50,124 do
    for y=-48,48 do ground[#ground+1]={name="grass-1", position={x+dx,y}} end
  end
  s.set_tiles(ground)
  s.peaceful_mode = true
  storage.nest = assert(s.create_entity{name="biter-spawner",position={x,0},force="enemy",raise_built=true})
  storage.far = assert(s.create_entity{name="radar",position={x+110,0},force="player"})
  local foreign = s.create_unit_group{position={x-9,2},force="enemy"}
  storage.foreign_member = s.create_entity{name="small-biter",position={x-9,2},force="enemy"}
  foreign.add_member(storage.foreign_member)
  foreign.set_command{type=defines.command.wander, radius=3, distraction=defines.distraction.none}
  foreign.start_moving()
  storage.foreign = foreign
  storage.assigned = s.create_entity{name="small-biter",position={x-6,3},force="enemy"}
  storage.assigned.ai_settings.allow_try_return_to_spawner = false
  storage.assigned.commandable.set_command{type=defines.command.stop, distraction=defines.distraction.none}
  storage.patrol = s.create_entity{name="small-biter",position={x-7,0},force="enemy"}
  storage.patrol.ai_settings.allow_try_return_to_spawner = false
  storage.patrol.commandable.set_command{type=defines.command.wander, radius=10, distraction=defines.distraction.none}
  for i=1,12 do
    assert(s.create_entity{name="small-biter",position={x+(i%4)-2,4+math.floor(i/4)},force="enemy"})
  end
  storage.start = game.tick
  storage.stage = "peaceful"
end

script.on_event(defines.events.on_entity_damaged, function(event)
  if storage.radar and event.entity == storage.radar and storage.id then
    local cause = event.cause
    local parent = cause and cause.valid and cause.commandable and cause.commandable.parent_group
    if parent and parent.unique_id == storage.id then storage.hit = true end
  end
end)

script.on_event(defines.events.on_tick, function(event)
  if not game.get_player(1) then return end
  if not storage.start then setup() end
  local elapsed = event.tick - storage.start
  local s = game.surfaces.nauvis
  if elapsed == 1 then
    storage.radar = assert(s.create_entity{name="radar",position={271,1},force="player"})
  elseif elapsed == 800 then
    assert(#status().operations == 0, "peaceful surface recruited a group")
    storage.radar.destroy()
    s.peaceful_mode = false
    storage.stage = "unobserved"
  elseif elapsed == 1200 then
    assert(#status().operations == 0, "a distant, unobserved radar attracted a group")
    storage.radar = assert(s.create_entity{name="radar",position={271,1},force="player"})
    game.forces.enemy.set_cease_fire("player", true)
  elseif elapsed == 1500 then
    assert(#status().operations == 0, "enemy cease-fire was ignored")
    local guards=storage.nest.units
    table.sort(guards,function(a,b) return a.unit_number < b.unit_number end)
    for _,guard in ipairs(guards) do
      local ai=guard.commandable
      if ai and not ai.parent_group and guard ~= storage.assigned and guard ~= storage.patrol and
        guard.ai_settings.allow_try_return_to_spawner then
        assert(guard.teleport({238,7}))
        ai.set_command{type=defines.command.wander,radius=10,distraction=defines.distraction.by_enemy}
        assert(ai.spawner == storage.nest, "scripted patrol lost its nest affiliation")
        storage.scripted_guard=guard
        break
      end
    end
    assert(storage.scripted_guard, "fixture needs an actual nest-affiliated guard")
    storage.patrol.teleport({234,2})
    storage.patrol.commandable.release_from_spawner()
    storage.patrol.commandable.set_command{
      type=defines.command.wander, radius=10, distraction=defines.distraction.none
    }
    storage.secondary = assert(s.create_entity{name="radar",position={267,-18},force="player"})
    game.forces.enemy.set_cease_fire("player", false)
    storage.stage = "objective"
  end
  if elapsed % 5 ~= 0 or elapsed < 1500 then return end
  local current = status()
  local op = current.operations[1]
  if op then
    assert(op.base_target_id == storage.radar_id or
      (storage.radar.valid and op.base_target_id == storage.radar.unit_number),
      "attack selected the distant radar")
  end
  if storage.stage == "objective" and op then
    assert(op.phase == "objective", "expected radar objective")
    assert(current.observed_structures >= 2, "mission omitted the second locally visible radar")
    storage.secondary.destroy()
    storage.id = op.id
    storage.radar_id = storage.radar.unit_number
    local own
    for _,unit in pairs(s.find_entities_filtered{position=storage.nest.position,radius=45,type="unit"}) do
      local group = unit.commandable.parent_group
      if group and group.unique_id == op.id then own = group break end
    end
    assert(own, "registered group has no real members")
    storage.own = own
    assert(storage.foreign_member.commandable.parent_group == storage.foreign, "foreign group member stolen")
    assert(storage.foreign.command.type == defines.command.wander, "foreign group's order replaced")
    assert(storage.assigned.commandable.parent_group == nil, "assigned solo unit stolen")
    assert(storage.patrol.commandable.parent_group == nil, "explicit detached patrol stolen")
    assert(storage.scripted_guard.commandable.parent_group == nil, "explicit patrol of affiliated guard stolen")
    local p = own.position
    storage.car = assert(s.create_entity{name="car",position={p.x+14,p.y+7},force="player"})
    storage.car.insert{name="coal",count=5}
    storage.car.set_driver(game.get_player(1))
    storage.car.orientation = 0.75
    storage.car.speed = 0.12
    storage.stage = "approach"
  elseif storage.stage == "approach" and op and op.phase == "intercept" then
    assert(op.target_id == storage.car.unit_number, "intercepting the wrong vehicle")
    storage.car.orientation = 0.25
    storage.car.speed = 0.6
    storage.intercept_generation = op.generation
    storage.stage = "leaving"
  elseif storage.stage == "leaving" and op and op.phase == "objective" then
    assert(op.id == storage.id and op.generation > storage.intercept_generation, "radar mission lost")
    storage.hit = false
    storage.stage = "damage"
  elseif storage.stage == "damage" and storage.hit then
    local takeover = assert(s.create_entity{name="steel-chest",position={218,-15},force="player"})
    if storage.radar.valid then storage.radar.destroy() end
    storage.takeover = takeover
    storage.own.set_command{type=defines.command.attack,target=takeover,distraction=defines.distraction.none}
    storage.stage = "destroyed"
  elseif storage.stage == "destroyed" and not op then
    assert(storage.own.valid and storage.own.command.target == storage.takeover,
      "a group retasked by another script was destroyed or ordered again")
    assert(storage.far.valid and storage.far.health == storage.far.max_health, "distant radar damaged")
    log("ENEMY-DIRECTOR-PASS radar-car")
    script.finish_test(true)
  end
  assert(elapsed < 7000, "radar-car failed in phase "..storage.stage)
end)
