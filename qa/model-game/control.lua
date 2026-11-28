-- Private headless fixture using the staged production field modules.
local config = require("qa-config")
local observations = require("field.contact_map")
local groups = require("field.recruitment")
local orders = require("field.squad_orders")

local function send(kind, fields)
  fields = fields or {}
  fields.kind, fields.session, fields.tick = kind, config.session, game.tick
  helpers.send_udp(config.port, helpers.table_to_json(fields), 0)
end

local function setup()
  local s = game.surfaces.nauvis
  s.request_to_generate_chunks({0,0}, 2)
  s.force_generate_chunk_requests()
  for _,entity in pairs(s.find_entities_filtered{area={{-40,-40},{40,40}}}) do
    if entity.type ~= "character" then entity.destroy() end
  end
  local tiles = {}
  for x=-40,40 do
    for y=-40,40 do tiles[#tiles+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(tiles)
  storage.start = game.tick
  storage.phase = "warmup"
  storage.nest = assert(s.create_entity{name="biter-spawner",position={0,0},force="enemy"})
  local group = s.create_unit_group{position={4,0},force="enemy"}
  storage.members = {}
  for i=1,6 do
    local unit = assert(s.create_entity{name="small-biter",position={4+i%2,i-3},force="enemy"})
    group.add_member(unit)
    storage.members[unit.unit_number] = true
  end
  group.set_command{type=defines.command.wander,radius=2,distraction=defines.distraction.none}
  group.start_moving()
  storage.op = {group=group,id=group.unique_id,generation=0}
end

script.on_event(defines.events.script_raised_built, function(event)
  if storage.phase ~= "building" or event.entity.type ~= "radar" then return end
  local op, nest = storage.op, storage.nest
  local candidates = observations.structures(nest, game.tick)
  assert(#candidates == 2 and groups.owned(op), "expected two observed radars and our own group")
  local snapshot = {}
  storage.targets = {}
  for i, possible in ipairs(candidates) do
    local entity = possible.entity
    local dx, dy = entity.position.x-op.group.position.x, entity.position.y-op.group.position.y
    snapshot[i] = {id=entity.unit_number, x=entity.position.x, y=entity.position.y,
      health=entity.health, distance=math.sqrt(dx*dx+dy*dy)}
    storage.targets[entity.unit_number] = entity
  end
  storage.request = tostring(op.id).."/"..tostring(game.tick).."/1"
  storage.observation = {request=storage.request, group=op.id, targets=snapshot,
    event="script_raised_built", event_entity=event.entity.unit_number, observed_tick=game.tick,
    warmup_ticks=game.tick-storage.start}
  storage.phase = "decision"
  send("observation", storage.observation)
end)

local function attack(target)
  local op = storage.op
  return orders.apply_order(op,op.generation+1,
    {{phase="objective", entity=target, id="objective/"..target.unit_number}},
    "objective/"..target.unit_number, game.tick)
end

script.on_event(defines.events.on_udp_packet_received, function(event)
  if event.player_index ~= 0 or event.source_port ~= config.port or #event.payload > 512 then return end
  local message = helpers.json_to_table(event.payload)
  if type(message) ~= "table" or message.session ~= config.session then return end
  if message.kind == "ready" and storage.phase == "warmup" then
    local s = storage.nest.surface
    storage.phase = "building"
    assert(s.create_entity{name="radar",position={27,-8},force="player"})
    assert(s.create_entity{name="radar",position={30,11},force="player",raise_built=true})
    return
  end
  if message.kind ~= "choice" or storage.phase ~= "decision" then return end
  if message.request ~= storage.request or message.group ~= storage.op.id or message.generation ~= 1
    or game.tick-storage.observation.observed_tick > 3600 then return end
  local target = storage.targets[message.target]
  if not target then
    send("rejected",{request=storage.request,reason="unknown-target",generation=storage.op.generation})
    return
  end
  if not observations.at_nest(storage.nest,target) or not groups.owned(storage.op)
    or (message.tactic ~= "direct" and message.tactic ~= "waypoint") then return end
  local op = storage.op
  if message.tactic == "direct" then
    assert(attack(target), "direct order rejected")
  else
    -- Both radars are on clear ground east of this intermediate point.
    op.waypoint={x=14,y=0}
    assert(orders.apply_order(op,1,{{id="waypoint",phase="detour",entity=target,point=op.waypoint}},
      "waypoint",game.tick), "waypoint order rejected")
  end
  storage.selected, storage.tactic, storage.selected_tick = target,message.tactic,game.tick
  storage.phase = message.tactic
  if message.tactic == "direct" then storage.attack_tick = game.tick end
  storage.accepted = {request=storage.request,group=op.id,target=target.unit_number,
    tactic=message.tactic,selected_tick=game.tick}
  send("accepted",storage.accepted)
end)

script.on_event(defines.events.on_entity_damaged, function(event)
  if not storage.attack_tick or storage.phase=="done" or event.entity~=storage.selected then return end
  local unit = event.cause
  local parent = unit and unit.valid and unit.commandable and unit.commandable.parent_group
  if not parent or parent ~= storage.op.group or not storage.members[unit.unit_number] then return end
  if event.final_damage_amount <= 0 then return end
  local command = parent.command
  assert(command and command.type == defines.command.attack and command.target == event.entity)
  storage.proof = {request=storage.request, group=parent.unique_id, target=event.entity.unit_number,
    entity=event.entity.name, cause=unit.unit_number, damage=event.final_damage_amount,
    health_after=event.final_health, tactic=storage.tactic, selected_tick=storage.selected_tick,
    attack_tick=storage.attack_tick, hit_tick=event.tick, generation=storage.op.generation}
  storage.phase = "done"
  log("MODEL-GAME-HIT "..helpers.table_to_json(storage.proof))
  send("hit",storage.proof)
end)

script.on_event(defines.events.on_tick, function(event)
  if not storage.phase then setup() end
  helpers.recv_udp(0)
  if storage.phase == "waypoint" then
    local op=storage.op
    local p=op.group.position
    if (p.x-op.waypoint.x)^2+(p.y-op.waypoint.y)^2 < 16 then
      assert(attack(storage.selected), "attack after waypoint rejected")
      storage.attack_tick,storage.phase=game.tick,"direct"
    end
  end
  if event.tick % 30 ~= 0 then return end
  if storage.accepted then send("accepted",storage.accepted) end
  if storage.phase=="warmup" then
    send("hello",{start=storage.start, group=storage.op.id})
  elseif storage.phase=="decision" then
    send("observation",storage.observation)
  elseif storage.phase=="done" then
    send("hit",storage.proof)
  end
end)
