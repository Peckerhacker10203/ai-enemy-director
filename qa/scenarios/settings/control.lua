local status_interface = 'factorio-enemy-director'
local checkpoint_phase = require('enemy-director-qa-phase')
local production_tick = script.get_event_handler(defines.events.on_tick)
local save_requested_at

local function status()
  local interface = remote.interfaces[status_interface]
  assert(interface and interface.status, 'map rules snapshot and live settings are unavailable')
  return remote.call(status_interface, 'status')
end

local function gui_child(parent, name)
  if parent[name] then return parent[name] end
  for _, child in pairs(parent.children) do
    local found = gui_child(child, name)
    if found then return found end
  end
end

local function gui_event(event_name, player, element)
  local event_id = defines.events[event_name]
  local handler = assert(script.get_event_handler(event_id), 'missing GUI handler for ' .. event_name)
  assert(element and element.valid, 'missing GUI element for ' .. event_name)
  handler{ name = event_id, tick = game.tick, player_index = player.index, element = element }
end

local function check_locked_defaults(snapshot)
  assert(snapshot.enabled, 'new map did not inherit the enabled template')
  assert(snapshot.recruitment == 'free-units', 'first recruitment template was not retained')
  assert(snapshot.surface_scope == 'nauvis', 'map surface scope did not remain Nauvis')
end

local function change_settings_from_gui(player)
  local button = gui_child(player.gui.top, 'enemy_director_open')
  gui_event('on_gui_click', player, button)
  local panel = assert(player.gui.screen.enemy_director_panel, 'toolbar did not open the settings panel')
  assert(panel.host_status.caption[1] == 'enemy-director.status-waiting' and panel.host_help.visible,
    'offline panel lacks the waiting status or Windows setup help')
  for _, name in ipairs{'fed-map-enabled', 'fed-map-recruitment', 'fed-map-surface'} do
    local field = assert(gui_child(panel, name), 'missing locked field ' .. name)
    assert(not field.enabled and field.tooltip, 'map field is editable or lacks a lock explanation')
  end

  local difficulty = assert(gui_child(panel, 'fed-difficulty'), 'missing live difficulty control')
  local saved_admin = player.admin
  player.admin = true
  gui_event('on_player_promoted', player, difficulty)
  assert(difficulty.enabled, 'an admin cannot use the live controls')
  difficulty.selected_index = 3
  gui_event('on_gui_selection_state_changed', player, difficulty)
  assert(settings.global['fed-difficulty'].value == 'hard', 'the GUI did not write the global difficulty')
  assert(status().difficulty == 'hard', 'the playing world did not take the new difficulty')

  local pacing = assert(gui_child(panel, 'fed-native-map-pacing'), 'missing live native pacing control')
  local cost = game.map_settings.pollution.enemy_attack_pollution_consumption_modifier
  assert(pacing.enabled and not pacing.state)
  pacing.state = true
  gui_event('on_gui_checked_state_changed', player, pacing)
  assert(status().native_map_pacing and math.abs(game.map_settings.pollution.enemy_attack_pollution_consumption_modifier-cost*0.8)<1e-6,
    'admin checkbox did not update the live native attack cost')
  -- Simulate the existing panel of a player who saved before the control existed.
  pacing.destroy()
  gui_event('on_player_promoted', player, difficulty)
  panel = assert(player.gui.screen.enemy_director_panel)
  pacing = assert(gui_child(panel, 'fed-native-map-pacing'))
  difficulty = assert(gui_child(panel, 'fed-difficulty'))
  assert(pacing.state and pacing.enabled, 'upgraded panel lost the active setting')

  local reference = assert(gui_child(panel, 'fed-reference-mode'), 'missing reference-mode control')
  assert(not reference.state and not status().reference, 'reference mode is enabled by default')
  reference.state = true
  gui_event('on_gui_checked_state_changed', player, reference)
  assert(status().reference, 'the live reference-mode toggle did not take effect')
  assert(panel.host_status.caption[1] == 'enemy-director.status-reference', 'panel did not show the running reference mode')
  reference.state = false
  gui_event('on_gui_checked_state_changed', player, reference)
  assert(not status().reference, 'turning the reference mode off had no effect')

  player.admin = false
  gui_event('on_player_demoted', player, difficulty)
  assert(not difficulty.enabled and difficulty.tooltip, 'non-admin live controls are not read-only')
  pacing.state = false
  gui_event('on_gui_checked_state_changed', player, pacing)
  assert(not pacing.enabled and pacing.state and status().native_map_pacing, 'non-admin disabled native pacing')
  difficulty.selected_index = 4
  gui_event('on_gui_selection_state_changed', player, difficulty)
  assert(status().difficulty == 'hard', 'a non-admin changed shared difficulty')
  assert(difficulty.selected_index == 3, 'rejected GUI write did not restore the actual difficulty')
  player.admin = saved_admin
  gui_event(saved_admin and 'on_player_promoted' or 'on_player_demoted', player, difficulty)
  settings.global['fed-native-map-pacing'] = {value=false}
  assert(game.map_settings.pollution.enemy_attack_pollution_consumption_modifier==cost, 'native attack cost was not restored')

  local pollution = game.map_settings.pollution
  local surface = game.surfaces.nauvis
  settings.global['fed-native-map-pacing'] = {value=true}
  pollution.enemy_attack_pollution_consumption_modifier = 7
  settings.global['fed-difficulty'] = {value='nightmare'}
  surface.peaceful_mode = true
  settings.global['fed-difficulty'] = {value='medium'}
  surface.peaceful_mode = false
  settings.global['fed-difficulty'] = {value='hard'}
  assert(pollution.enemy_attack_pollution_consumption_modifier == 7, 'resuming overwrote the external map edit')
  settings.global['fed-native-map-pacing'] = {value=false}
  settings.global['fed-native-map-pacing'] = {value=true}
  assert(math.abs(pollution.enemy_attack_pollution_consumption_modifier - 5.6) < 1e-6, 'new opt-in did not acquire the edited baseline')
  settings.global['fed-native-map-pacing'] = {value=false}
  assert(pollution.enemy_attack_pollution_consumption_modifier == 7)
  pollution.enemy_attack_pollution_consumption_modifier = cost

  gui_event('on_gui_click', player, gui_child(panel, 'enemy_director_close'))
  assert(not player.gui.screen.enemy_director_panel, 'panel close button left a window open')
end

local function finish()
  log('ENEMY-DIRECTOR-PASS settings')
  script.finish_test(true)
end

script.on_event(defines.events.on_tick, function(event)
  if production_tick then production_tick(event) end
  local phase = script.test_arg or checkpoint_phase
  if not phase then return end

  if save_requested_at then
    if not checkpoint_phase and game.tick >= save_requested_at + 10 then finish() end
    return
  end

  local player = game.get_player(1)
  if not player and not checkpoint_phase then return end
  local snapshot = status()

  if phase == 'fresh' then
    check_locked_defaults(snapshot)
    assert(snapshot.difficulty == 'medium', 'fresh map difficulty is not medium')
    assert(snapshot.status == 'waiting', 'an active offline map did not report a waiting host')
    assert(game.forces.enemy.get_friend(game.forces.player) == false, 'base-game enemies were made friendly')
    if not checkpoint_phase then change_settings_from_gui(player) end
  elseif phase == 'legacy' then
    check_locked_defaults(snapshot)
    assert(snapshot.difficulty == 'medium', 'first installation on a legacy save skipped the native settings')
  elseif phase == 'reload' or phase == 'legacy-reload' then
    check_locked_defaults(snapshot)
    assert(settings.global['fed-map-enabled'].value == false, 'reload did not retain the changed activation template')
    assert(settings.global['fed-map-recruitment'].value == 'none', 'reload did not retain the changed recruitment template')
    assert(snapshot.difficulty == 'easy', 'reload lost the live difficulty setting')
    assert(snapshot.initialized_tick == storage.qa_settings_initialized_tick,
      'loaded map replaced its original rules snapshot')
    finish()
    return
  elseif phase == 'disabled' then
    assert(snapshot.enabled == false, 'new map ignored the disabled activation template')
    assert(snapshot.status == 'disabled', 'disabled map reported an active host state')
    settings.global['fed-reference-mode'] = {value = true}
    assert(status().status == 'disabled', 'reference mode activated a locked disabled map')
    assert(snapshot.active_fronts == 0, 'disabled map has active operations')
    finish()
    return
  else
    error('unknown settings phase ' .. phase)
  end

  settings.global['fed-map-enabled'] = {value = false}
  settings.global['fed-map-recruitment'] = {value = 'none'}
  local previous_generation = status().generation
  settings.global['fed-difficulty'] = {value = 'easy'}
  check_locked_defaults(status())
  assert(status().difficulty == 'easy', 'a native live difficulty change did not take effect')
  assert(status().generation == previous_generation + 1, 'native difficulty change did not renew the rules once')
  storage.qa_settings_initialized_tick = snapshot.initialized_tick
  save_requested_at = game.tick
  if checkpoint_phase then game.server_save('qa-' .. phase) end
end)
