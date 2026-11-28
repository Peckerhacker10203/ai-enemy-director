local mod_gui = require('mod-gui')
local production_tick = script.get_event_handler(defines.events.on_tick)
local click_event = defines.events.on_gui_click
local click = assert(script.get_event_handler(click_event))

script.on_event(defines.events.on_tick, function(event)
  if production_tick then production_tick(event) end
  if not script.test_arg then return end

  local player = game.get_player(1)
  if not player then return end
  player.admin = false
  local opener = mod_gui.get_button_flow(player).enemy_director_open
  click{ name = click_event, tick = event.tick, player_index = player.index, element = opener }
  local panel = assert(player.gui.screen.enemy_director_panel, 'toolbar did not open the settings panel')
  local mode = script.test_arg == 'unrequested' and 'waiting' or script.test_arg
  assert(panel.host_status.caption[1] == 'enemy-director.status-' .. mode,
    'settings panel does not show the scenario map mode')
  local export = assert(panel.enemy_director_export_support, 'support export button is missing')
  assert(export.enabled, 'players without admin rights cannot export their own report')
  assert(panel.fed_campaign_status and not panel.fed_campaign_status.visible,
    'private campaign diagnostics visible to an ordinary player or missing')
  player.admin=true
  click{name=click_event,tick=event.tick,player_index=player.index,element=opener}
  click{name=click_event,tick=event.tick,player_index=player.index,element=opener}
  panel=assert(player.gui.screen.enemy_director_panel)
  export=assert(panel.enemy_director_export_support)
  if mode~='disabled' then
    assert(panel.fed_campaign_status.visible and panel.fed_campaign_status.caption[1]=='fed-campaign.status')
  end
  player.admin=false

  if script.test_arg == 'unrequested' then
    click{ name = click_event, tick = event.tick, player_index = player.index + 1, element = export }
  else
    click{ name = click_event, tick = event.tick, player_index = player.index, element = export }
    settings.global['fed-difficulty'] = {value = 'hard'}
    click{ name = click_event, tick = event.tick, player_index = player.index, element = export }
  end

  log('ENEMY-DIRECTOR-PASS diagnostics')
  script.finish_test(true)
end)
