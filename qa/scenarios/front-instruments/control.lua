-- Connect a real combinator, radar and charged substation network. The group
-- passed to the observation routine is controlled, the chart and wires are not.
local watch=require("interface.front_watch")
local panel=require("interface.director_panel")
local id=defines.wire_connector_id
local signal={type="virtual",name="signal-fed-motion"}

local function setup(tick,player)
  local map=game.surfaces.nauvis
  map.request_to_generate_chunks({336,96},3)
  map.force_generate_chunk_requests()
  for _,e in ipairs(map.find_entities_filtered{area={{305,71},{370,130}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=305,370 do for y=71,130 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  map.set_tiles(tiles)
  local function build(name,x,y)
    local e=assert(map.create_entity{name=name,position={x,y},force=player.force,raise_built=true})
    e.destructible=false
    return e
  end
  local sensor=build("fed-motion-sensor",332,96)
  local pole=build("substation",335,93)
  local radar=build("radar",339,97)
  local out=sensor.get_wire_connector(id.combinator_output_red,true)
  assert(out.connect_to(pole.get_wire_connector(id.circuit_red,true)),"circuit wiring failed")
  local group=assert(map.create_unit_group{position={327,99},force="enemy"})
  local units={}
  for i=1,3 do
    units[i]=assert(map.create_entity{name="small-biter",position={328,96+i},force="enemy"})
    group.add_member(units[i])
  end
  group.set_command{type=defines.command.stop,distraction=defines.distraction.none}
  assert(#group.members==3 and sensor.operable==false)
  storage.qa_instruments={started=tick,sensor=sensor,pole=pole,radar=radar,group=group,
    number=group.unique_id,units=units,stage="unpowered"}
end

local function find_action(e,group,action)
  for _,child in ipairs(e.children) do
    if child.tags.fed_echo==group and child.tags.fed_action==action then return child end
    local found=find_action(child,group,action)
    if found then return found end
  end
end

local function wire(q)
  local network=q.pole.get_circuit_network(id.circuit_red)
  return network and network.get_signal(signal) or 0
end

script.on_nth_tick(1,function(event)
  local tick,player=event.tick,game.get_player(1)
  if not player or tick<300 then return end
  if not storage.qa_instruments then setup(tick,player) end
  local q=storage.qa_instruments
  if tick-q.started>=3400 then error("front instruments timed out in "..q.stage) end
  if q.stage=="unpowered" then
    if tick-q.started<125 then return end
    watch.tick(tick,{q.group},true)
    assert(wire(q)==0 and #watch.echoes(player.force,tick)==0,"unpowered instruments produced a contact")
    q.battery=assert(q.sensor.surface.create_entity{name="accumulator",position={335,96},force=player.force})
    q.battery.energy=q.battery.electric_buffer_size
    q.stage="listening"
  elseif q.stage=="listening" then
    if tick%60~=3 then return end
    watch.tick(tick,{q.group},true)
    local echoes=watch.echoes(player.force,tick)
    if tick-q.started<450 then
      log("INSTRUMENT-READING "..helpers.table_to_json{wire=wire(q),programmed=q.sensor.get_or_create_control_behavior().parameters.first_constant,
        sensor_power=q.sensor.energy,sensor_awake=q.sensor.active,disabled=q.sensor.disabled_by_script,radar_power=q.radar.energy,
        radar_awake=q.radar.active,radar_status=q.radar.status,echo=#echoes,group=q.group.valid,
        visible=player.force.is_chunk_visible(q.radar.surface,{10,3})})
    end
    if #echoes==0 or wire(q)~=3 then return end
    assert(#echoes==1 and echoes[1].id==q.number and q.radar.status==defines.entity_status.working)
    assert(#watch.echoes(game.forces.neutral,tick)==0)
    panel.open(player,"waiting")
    local e=assert(find_action(player.gui.screen.enemy_director_panel,q.number,"ammo"))
    local click=script.get_event_handler(defines.events.on_gui_click)
    click{player_index=player.index,element=e,tick=tick,name=defines.events.on_gui_click}
    local claim=watch.echoes(player.force,tick)[1]
    assert(claim.owner==player.index and claim.action=="ammo","real panel failed to assign the ammunition marker")
    local release=assert(find_action(player.gui.screen.enemy_director_panel,q.number,"release"))
    click{player_index=player.index,element=release,tick=tick,name=defines.events.on_gui_click}
    assert(not watch.echoes(player.force,tick)[1].owner)
    q.peak=wire(q)
    q.last_echo=tick
    for _,u in ipairs(q.units) do u.destroy() end
    q.stage="decay"
  elseif q.stage=="decay" then
    local level=wire(q)
    if level>0 and level<q.peak then q.intermediate=true end
    if tick-q.last_echo<240 then return end
    assert(q.intermediate and level==0,"signal did not decay through the physical circuit")
    if tick-q.last_echo<=1800 then
      assert(#watch.echoes(player.force,tick)==1,"radar contact disappeared before expiry")
    else
      assert(#watch.echoes(player.force,tick)==0,"stale contact stayed visible")
      log("FRONT-INSTRUMENTS "..helpers.table_to_json{wire_peak=q.peak,wire_final=level,echo_ticks=tick-q.last_echo})
      log("ENEMY-DIRECTOR-PASS front-instruments")
      script.finish_test(true)
    end
  end
end)
