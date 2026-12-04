-- Reference play defends a nest against an attacker, with its free units alone. In peace
-- and under a cease-fire nothing gathers. A unit of a foreign group, a unit with an order
-- of its own and a patrol another script set stay where they are. A group another script
-- sends elsewhere is left to it.
local ROUND,WARM,ANSWER=900,400,1200
local rounds={"peace","cease-fire","alarm"}

local function operations()
  if remote.interfaces["factorio-enemy-director"] then
    local combat=remote.call("factorio-enemy-director","status").combat
    if combat then return combat.operations end
  end
  return {}
end

local function setup()
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({240,0},5)
  s.force_generate_chunk_requests()
  for _,e in pairs(s.find_entities_filtered{area={{190,-48},{300,48}}}) do
    if e.type~="character" then e.destroy() end
  end
  local ground={}
  for x=190,300 do
    for y=-48,48 do ground[#ground+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(ground)
  storage.start=game.tick
end

-- Every round has a new nest, which hatches its guards anew: they answer an attack on
-- their own and are spent after it.
local function arrange(stage)
  local s=game.surfaces.nauvis
  for _,e in pairs(s.find_entities_filtered{area={{190,-48},{300,48}},force={"enemy","player"}}) do
    if e.type~="character" then e.destroy() end
  end
  s.peaceful_mode=stage=="peace"
  game.forces.enemy.set_cease_fire("player",stage=="cease-fire")
  storage.nest=assert(s.create_entity{name="biter-spawner",position={240,0},force="enemy",raise_built=true})
  for i=1,12 do
    assert(s.create_entity{name="small-biter",position={238+i%4,4+math.floor(i/4)},force="enemy"})
  end
end

local function biter(p)
  return assert(storage.nest.surface.create_entity{name="small-biter",position=p,force="enemy"})
end

-- Units that are none of the nest's free ones.
local function occupied()
  local wander={type=defines.command.wander,radius=10,distraction=defines.distraction.none}
  local foreign=storage.nest.surface.create_unit_group{position={231,2},force="enemy"}
  storage.foreign_member=biter{231,2}
  foreign.add_member(storage.foreign_member)
  foreign.set_command{type=defines.command.wander,radius=3,distraction=defines.distraction.none}
  foreign.start_moving()
  storage.foreign=foreign
  storage.assigned=biter{234,3}
  storage.assigned.ai_settings.allow_try_return_to_spawner=false
  storage.assigned.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
  storage.patrol=biter{234,0}
  storage.patrol.ai_settings.allow_try_return_to_spawner=false
  storage.patrol.commandable.release_from_spawner()
  storage.patrol.commandable.set_command(wander)
  -- A guard of the nest with a patrol that reads like the engine's own idle walk.
  local units=storage.nest.units
  table.sort(units,function(a,b) return a.unit_number<b.unit_number end)
  for _,guard in ipairs(units) do
    local ai=guard.commandable
    if ai and not ai.parent_group and guard~=storage.assigned and guard~=storage.patrol and
      guard.ai_settings.allow_try_return_to_spawner then
      assert(guard.teleport({238,7}))
      ai.set_command{type=defines.command.wander,radius=10,distraction=defines.distraction.by_enemy}
      assert(ai.spawner==storage.nest,"scripted patrol lost its nest affiliation")
      storage.scripted_guard=guard
      return
    end
  end
  error("fixture needs an actual nest-affiliated guard")
end

-- The attacker is a gun turret without ammunition, 26 tiles from the nest.
local function attack()
  storage.attacker=assert(storage.nest.surface.create_entity{name="gun-turret",position={266,0},force="player"})
  local before=storage.nest.health
  storage.nest.damage(5,game.forces.player,"physical",storage.attacker)
  assert(storage.nest.health<before,"the nest took no damage")
end

script.on_event(defines.events.on_entity_damaged,function(event)
  if event.entity==storage.attacker and storage.id then
    local cause=event.cause
    local parent=cause and cause.valid and cause.commandable and cause.commandable.parent_group
    if parent and parent.unique_id==storage.id then storage.hit=true end
  end
end)

script.on_event(defines.events.on_tick,function(event)
  if not game.get_player(1) then return end
  if not storage.start then setup() end
  local elapsed=event.tick-storage.start
  local round=math.min(math.floor(elapsed/ROUND)+1,#rounds)
  local stage,since=rounds[round],elapsed-(round-1)*ROUND
  if since==0 then
    assert(#operations()==0,"a group gathered in "..(rounds[round-1] or "advance"))
    arrange(stage)
  elseif since==WARM then
    if stage=="alarm" then occupied() end
    attack()
  end
  if stage~="alarm" or since<WARM or elapsed%5~=0 then return end
  local op=operations()[1]
  if not storage.id and op then
    assert(op.phase=="defend" and op.target_id==storage.attacker.unit_number,"the nest answered another than its attacker")
    for _,unit in pairs(storage.nest.surface.find_entities_filtered{position=storage.nest.position,radius=45,type="unit"}) do
      local group=unit.commandable.parent_group
      if group and group.unique_id==op.id then storage.own=group break end
    end
    assert(storage.own,"the defense has no real members")
    storage.id=op.id
    assert(storage.foreign_member.commandable.parent_group==storage.foreign,"foreign group member stolen")
    assert(storage.foreign.command.type==defines.command.wander,"foreign group's order replaced")
    assert(storage.assigned.commandable.parent_group==nil,"assigned solo unit stolen")
    assert(storage.patrol.commandable.parent_group==nil,"explicit detached patrol stolen")
    assert(storage.scripted_guard.commandable.parent_group==nil,"explicit patrol of affiliated guard stolen")
  elseif storage.hit and not storage.takeover then
    storage.takeover=assert(storage.nest.surface.create_entity{name="steel-chest",position={218,-15},force="player"})
    storage.own.set_command{type=defines.command.attack,target=storage.takeover,distraction=defines.distraction.none}
    if storage.attacker.valid then storage.attacker.destroy() end
  elseif storage.takeover and not op then
    assert(storage.own.valid and storage.own.command.target==storage.takeover,
      "a group retasked by another script was destroyed or ordered again")
    log("ENEMY-DIRECTOR-PASS nest-recruits")
    script.finish_test(true)
  end
  assert(since<WARM+ANSWER,"no defense, or its group was not let go: "..serpent.line{defense=storage.id,hit=storage.hit})
end)
