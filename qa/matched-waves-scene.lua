-- Controlled combat in the real engine. The chart uses two repeats per mix.
-- A second series uses the shipped learner to pick each wave on a fresh front.
local trials = require("__factorio-enemy-director__.campaign.brood_trials")
local layout = require("trial-layout")
local sector = "nauvis/0,0"
local duration = 145
local fronts = {"water", "dry"}
local modes = {"controlled", "adaptive"}
local fixed_ranged = {4, 6, 2, 4, 6, 2}
local adaptive_rounds = 9
-- Open ground lets eight attackers surround the radar. The water arena exposes
-- a single bank. Every composition starts on the same eight spots at its front.
local dry_formation = {{-1,0},{7,0},{3,-4},{3,4},{0,-3},{6,3},{0,3},{6,-3}}

local function clear_arena(map)
  for _, entity in ipairs(map.find_entities_filtered{area={{-27,-27},{27,27}}}) do
    if entity.valid and entity.type ~= "character" then entity.destroy() end
  end
end

local function ground(map, front)
  local tiles = {}
  for x=-28,28 do
    for y=-28,28 do
      local water = front == "water" and x >= -layout.channel and x <= 0
      tiles[#tiles+1] = {position={x,y}, name=water and "water" or "grass-1"}
    end
  end
  map.set_tiles(tiles)
end

local function setup_wave(state, map, tick)
  clear_arena(map)
  local front, mode = fronts[state.site], modes[state.series]
  if state.round == 1 then ground(map, front) end
  local target = assert(map.create_entity{name="radar",position={3,0},force="player"})
  if layout.gun then
    local gun=assert(map.create_entity{name="gun-turret",position=layout.gun,force="player"})
    gun.insert{name="firearm-magazine",count=12}
  end
  if layout.wall_y then
    for y=layout.wall_y,layout.wall_y+2 do map.create_entity{name="stone-wall",position={1,y},force="player"} end
  end
  local key = front .. "/" .. mode
  local decision = trials.evidence(sector, key, tick, target)
  local ranged = mode == "controlled" and fixed_ranged[state.round] or math.floor(8*decision.ranged+0.5)
  local wave = {target=target, id=target.unit_number, health=target.max_health, started=tick,
    key=key, requested=decision.ranged, ranged=ranged, melee=8-ranged, members={}}
  for i=1,8 do
    local slot = layout.counterbalance and state.round>3 and 9-i or i
    local is_ranged = slot <= ranged
    local unit = assert(map.create_entity{name=is_ranged and "small-spitter" or "small-biter",
      position=front == "dry" and dry_formation[i] or {-6,i-4.5},force="enemy"})
    unit.commandable.set_command{type=defines.command.attack,target=target,distraction=defines.distraction.none}
    wave.members[#wave.members+1] = {unit=unit, ranged=is_ranged}
  end
  state.wave=wave
end

local function measure(state, tick)
  local w = state.wave
  local report = {sector=sector, front=w.key, objective="radar", target_id=w.id,
    max_health=w.health, damage=w.health-(w.target.valid and w.target.health or 0),
    destroyed=not w.target.valid, started=w.started, ranged=w.ranged, melee=w.melee,
    dead_melee=0, dead_ranged=0, cost=8, observed=true}
  for _, m in ipairs(w.members) do
    if not m.unit.valid then
      if m.ranged then report.dead_ranged=report.dead_ranged+1 else report.dead_melee=report.dead_melee+1 end
    end
  end
  local recorded,utility=trials.record(report,tick)
  assert(recorded and utility)
  local next_choice=trials.evidence(sector,w.key,tick)
  local mode, front = modes[state.series], fronts[state.site]
  local run=state.results[front][mode]
  run[#run+1]={wave=state.round,biters=w.melee,spitters=w.ranged,damage=report.damage,max_health=w.health,
    lost=report.dead_melee+report.dead_ranged,spent=report.cost,requested=w.requested,
    utility=utility,elapsed=tick-w.started,destroyed=report.destroyed,
    next_ranged=next_choice.ranged,preferred_ranged=next_choice.preferred_ranged}
  state.wave=nil
  state.round=state.round+1
  if state.round <= (mode == "controlled" and #fixed_ranged or adaptive_rounds) then return end
  state.round=1
  state.site=state.site+1
  if state.site>#fronts then state.site=1;state.series=state.series+1 end
  if state.series>#modes then
    state.done=true
    log("MATCHED-WAVES "..helpers.table_to_json{fronts=state.results, ticks=duration,
      units=8, unseen_front=trials.evidence(sector,"unseen",tick).ranged})
  end
end

script.on_event(defines.events.on_tick,function(event)
  local map=game.surfaces.nauvis
  if not storage.arena then
    map.request_to_generate_chunks({0,0},2)
    map.force_generate_chunk_requests()
    game.map_settings.enemy_expansion.enabled=false
    storage.arena={series=1, site=1, round=1,
      results={water={controlled={},adaptive={}}, dry={controlled={},adaptive={}}}}
  end
  local state=storage.arena
  if state.done then return end
  if not state.wave then setup_wave(state,map,event.tick)
  elseif event.tick-state.wave.started>=duration then measure(state,event.tick) end
end)
