local function setup()
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({320,64},6)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{196,-38},{281,38}}}) do
    if e.type ~= "character" then e.destroy() end
  end
  local tiles={}
  for x=196,281 do
    for y=-38,38 do tiles[#tiles+1]={name="grass-1",position={x,y}} end
  end
  s.set_tiles(tiles)
  s.peaceful_mode=true
  for i=1,96 do
    local position = i == 41 and {240,0} or {330+(i%12)*8,48+math.floor(i/12)*8}
    local nest = assert(s.create_entity{name="biter-spawner",position=position,force="enemy",raise_built=true})
    if i ~= 41 then nest.disabled_by_script=true end
  end
  for i=1,14 do
    assert(s.create_entity{name="small-biter",position={238+i%4,3+math.floor(i/4)},force="enemy"})
  end
  storage.radar=assert(s.create_entity{name="radar",position={271,0},force="player"})
  storage.start=game.tick
end

script.on_event(defines.events.on_entity_damaged,function(e)
  if e.entity == storage.radar and e.cause and e.cause.valid and e.cause.commandable then
    local group=e.cause.commandable.parent_group
    if group and group.unique_id == storage.group then storage.hit=true end
  end
end)

script.on_event(defines.events.on_tick,function(event)
  if not game.get_player(1) then return end
  if not storage.start then setup() end
  local elapsed=event.tick-storage.start
  -- Advances the offer cursor across idle nests while peaceful observation
  -- stays stopped. The only exposed front falls between the two cursors.
  if elapsed == 1142 then game.surfaces.nauvis.peaceful_mode=false end
  if elapsed < 1142 or elapsed%5~=0 then return end
  local status=remote.call("factorio-enemy-director","status")
  for _,op in ipairs(status.combat.operations) do
    if op.base_target_id == storage.radar.unit_number then storage.group=op.id end
  end
  if storage.hit then
    log("ENEMY-DIRECTOR-PASS observation-budget")
    script.finish_test(true)
  end
  assert(elapsed < 2200,"96 registered nests starved the visible radar front")
end)
