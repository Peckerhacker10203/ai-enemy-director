local adoption = require("campaign.wave_adoption")
local bases = require("field.bases")
local waves = require("campaign.waves")

-- Two bases far apart, each with a nest and three radars it knows, so that a
-- wave of each has somewhere to go and the two do not merge.
local CENTERS = {256, 656}

local function arrange(x)
  local s = game.surfaces.nauvis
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
  local nest = assert(s.create_entity{name="biter-spawner",position={x,0},force="enemy",raise_built=true})
  local base = assert(bases.of(storage.fed_combat, nest), "the nest has no base")
  base.book.cards = {}
  for _,p in ipairs{{x+28,0},{x-28,0},{x,28}} do
    local radar = assert(s.create_entity{name="radar",position=p,force="player"})
    storage.qa_radars[#storage.qa_radars+1] = radar
    base.book.cards[#base.book.cards+1] = {id=radar.unit_number,name=radar.name,kind=radar.type,
      position={x=p[1],y=p[2]},origin=nest.unit_number,seen=game.tick,hops=0,trail={nest.unit_number},
      health=radar.health,max_health=radar.max_health,force_index=radar.force.index,
      purpose_rank=1,purpose="surveillance"}
  end
end

-- A group of the nest's units that the product adopts: it takes the engine's
-- own groups alone, so this one passes for such a group.
local function gather(x, tick)
  local s = game.surfaces.nauvis
  local group = s.create_unit_group{position={x,-11},force="enemy"}
  for i=1,12 do
    group.add_member(assert(s.create_entity{name="small-biter",position={x-4 + i%8,-11 + math.floor(i/8)},force="enemy"}))
  end
  local eligible = adoption.eligible
  adoption.eligible = function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible = eligible
  assert(waves.state().records[group.unique_id], "the product did not adopt the group")
end

local native_tick = script.get_event_handler(defines.events.on_tick)

script.on_event(defines.events.on_tick, function(event)
  native_tick(event)
  if not game.get_player(1) then return end
  if not storage.qa_radars then
    storage.qa_radars = {}
    for _,x in ipairs(CENTERS) do arrange(x) end
  end
  for _,radar in ipairs(storage.qa_radars) do
    assert(radar.valid, "lost a control objective early")
    radar.health = radar.max_health
  end
  if not storage.qa_gathered and event.tick >= 600 then
    for _,x in ipairs(CENTERS) do gather(x, event.tick) end
    storage.qa_gathered = event.tick
  end
  if event.tick % 15 ~= 0 then return end
  local function status() return remote.call("factorio-enemy-director", "status") end
  local now = status()
  if not storage.qa_after and now.waves.commanded >= 2 then
    local before_generation = now.generation
    for _,tier in ipairs{"easy","hard","easy"} do settings.global["fed-difficulty"] = {value=tier} end
    local after = status()
    assert(after.difficulty == "easy" and after.generation == before_generation + 3)
    assert(now.operation_count == after.operation_count and now.credits == after.credits)
    assert(after.waves.commanded == now.waves.commanded, "difficulty change dissolved a commanded wave")
    storage.qa_after = {tick=event.tick, operations=now.operation_count, spent=now.units_committed}
  elseif storage.qa_after and event.tick - storage.qa_after.tick >= 360 then
    assert(now.waves.commanded >= 1, "existing attacks did not continue "..serpent.line(now.waves))
    assert(now.units_committed == storage.qa_after.spent and now.operation_count == storage.qa_after.operations,
           "difficulty switch created an additional wave or silently spent more units")
    log("ENEMY-DIRECTOR-PASS live-difficulty")
    script.finish_test(true)
  end
  assert(event.tick < 3000, "did not observe two commanded waves and the settings change")
end)
