local mod_gui = require('mod-gui')
local world = require('campaign.map_rules')
local diagnostics = require('interface.support_report')
local bridge = require('inference.map_session')
local watch = require('interface.front_watch')
local budget = require('campaign.wave_budget')
local brood = require('campaign.brood')
local player_notice = require('interface.player_notice')

local ui = {}
local open_name = 'enemy_director_open'
local panel_name = 'enemy_director_panel'
local close_name = 'enemy_director_close'
local export_name = 'enemy_director_export_support'

local map_fields = {
  { key = 'fed-map-enabled', field = 'enabled' },
  { key = 'fed-map-recruitment', field = 'recruitment', values = {'free-units', 'none'} },
  { key = 'fed-map-surface', field = 'surface_scope', values = {'nauvis'} },
  { key = 'fed-map-admin-profiles', field='admin_profiles' }
}

local live_fields = {
  { key = 'fed-difficulty', field = 'difficulty', values = {'easy', 'medium', 'hard', 'nightmare'} },
  { key = 'fed-native-map-pacing', field = 'native_map_pacing' },
  { key = 'fed-dynamic-pauses', field = 'dynamic_pauses' },
  { key = 'fed-experience', field = 'experience' },
  { key = 'fed-brain-profile', field = 'brain', profiles = true },
  { key = 'fed-brain-images', field = 'images' },
  { key = 'fed-reference-mode', field = 'reference' }
}

local function localized(key)
  return {'enemy-director.' .. key}
end

local function description(key)
  return {'mod-setting-description.' .. key}
end

local function selected_index(values, value)
  for index, option in ipairs(values) do
    if option == value then return index end
  end
  return 0
end

local function fields_table(panel, name, title, fields)
  local section = panel.add{type = 'frame', name = name, direction = 'vertical', style = 'inside_shallow_frame'}
  section.style.horizontally_stretchable = true
  section.add{type = 'label', caption = localized(title), style = 'heading_2_label'}
  local contents = section.add{type = 'table', name = 'fields', column_count = 2}
  contents.style.horizontal_spacing = 14
  for _, field in ipairs(fields) do
    contents.add{type = 'label', caption = {'mod-setting-name.' .. field.key}, tooltip = description(field.key)}
    if field.profiles then
      contents.add{type = 'drop-down', name = field.key, items = {localized('brain-off')}}
    elseif field.values then
      local options = {}
      for index, option in ipairs(field.values) do
        options[index] = {'string-mod-setting.' .. field.key .. '-' .. option}
      end
      contents.add{type = 'drop-down', name = field.key, items = options}
    else
      contents.add{type = 'checkbox', name = field.key, state = false}
    end
  end
end

local function update_fields(section, fields, snapshot, can_edit, reason)
  for _, field in ipairs(fields) do
    local element = section.fields[field.key]
    local host_only=game.is_multiplayer() and ((field.profiles and not snapshot.admin_profiles) or field.field=='images')
    element.enabled = can_edit and not host_only
    element.tooltip = host_only and localized('host-only') or (can_edit and description(field.key) or reason)
    local value = snapshot[field.field]
    if field.profiles then
      local names,labels,seen={'off'},{localized('brain-off')},{off=true}
      local function add(name)
        if not seen[name] then
          names[#names+1],labels[#labels+1],seen[name]=name,name,true
        end
      end
      add(value)
      for _,name in ipairs(storage.fed_link.profiles) do add(name) end
      element.items=labels
      element.tags={profiles=names}
      element.selected_index=selected_index(names,value)
    elseif field.values then
      element.selected_index = selected_index(field.values, value)
    else
      element.state = value
    end
  end
end

-- "Recon: 2 out, 5 home, 1 lost · scouts 3 of minimum 4 · trails ended: budget 4, blocked 2, water 3"
local function recon_caption(director, snapshot, stock)
  local funnel = director.funnel or {}
  return {'fed-campaign.recon', director.active_recon or 0, funnel.recon_returned or 0, funnel.recon_lost or 0,
    stock.scouts, budget.rules(snapshot).scout_minimum,
    funnel.trail_end_budget or 0, funnel.trail_end_blocked or 0, funnel.trail_end_water or 0}
end

-- The release reasons are open-ended keys, so the line sums them.
local function waves_caption(director)
  local waves = director.waves or {}
  local released = 0
  for _, count in pairs(waves.released or {}) do released = released + count end
  return {'fed-campaign.waves', waves.commanded or 0, waves.holding or 0, waves.engaged or 0, waves.breaches or 0, released}
end

local function update_panel(player, panel, snapshot, status)
  update_fields(panel.map_rules, map_fields, snapshot, false, localized('locked'))
  update_fields(panel.live_rules, live_fields, snapshot, player.admin, localized('admin-required'))

  if not snapshot.enabled then
    status = 'disabled'
  elseif status == nil or status == 'waiting' or status == 'reference' then
    status = snapshot.reference and 'reference' or 'waiting'
  end
  panel.host_status.caption = localized('status-' .. status)
  panel.host_help.caption=game.is_multiplayer() and localized('multiplayer-help') or
    {'enemy-director.host-help',storage.fed_link.game_port}
  panel.host_help.visible = status == 'waiting' or status == 'reference' or status=='degraded' or status=='port-conflict'
  local detail=panel.host_detail
  local link=storage.fed_link
  detail.visible=snapshot.enabled and not snapshot.reference and link.roles~=nil
  if detail.visible then
    local brain=link.brainStatus or link.roles.brain
    if link.brainDetail then brain=brain.." ("..link.brainDetail..")" end
    detail.caption={link.model_mode=='compact' and 'enemy-director.roles-compact' or 'enemy-director.roles',localized('role-'..link.roles.tactic),
      localized('role-'..link.roles.operation),brain,
      table_size(link.pending),link.last_reply or '–'}
  end
  panel.host_test.visible=snapshot.enabled and not snapshot.reference
  panel.host_test.enabled=player.admin
  local campaign=panel.fed_campaign_status
  local recon=panel.fed_recon_status
  local waves=panel.fed_waves_status
  campaign.visible=player.admin and snapshot.enabled
  recon.visible=campaign.visible
  waves.visible=campaign.visible
  local account=storage.fed_director
  if campaign.visible and account then
    local stock=brood.status(nil,nil,game.tick,true)
    campaign.caption={'fed-campaign.status',account.credits,budget.cap(account,budget.rules(snapshot)),
      budget.active_units(account),stock.queued}
    local director=remote.call('factorio-enemy-director','status')
    recon.caption=recon_caption(director,snapshot,stock)
    waves.caption=waves_caption(director)
  end
  local echoes=panel.fed_echoes
  if not echoes then
    echoes=panel.add{type='flow',direction='vertical',name='fed_echoes'}
  end
  local contacts=watch.echoes(player.force,game.tick)
  local pages=math.max(1,math.ceil(#contacts/3))
  local page=math.max(1,math.min(pages,echoes.tags.page or 1))
  local first,last=(page-1)*3+1,math.min(page*3,#contacts)
  local frame={tostring(page),tostring(#contacts)}
  for i=first,last do
    local e=contacts[i]
    frame[#frame+1]=table.concat({e.id,e.x,e.y,math.floor((game.tick-e.tick)/60),e.direction or '',e.owner or 0,e.action or ''},'/')
  end
  local fingerprint=table.concat(frame,'|')
  if echoes.tags.signature~=fingerprint then
    echoes.clear()
    echoes.tags={signature=fingerprint,page=page}
    if pages>1 then
      local nav=echoes.add{type='flow',direction='horizontal'}
      nav.add{type='button',caption='<',enabled=page>1,tags={fed_page=page-1}}
      nav.add{type='label',caption={'enemy-director.echo-page',page,pages}}
      nav.add{type='button',caption='>',enabled=page<pages,tags={fed_page=page+1}}
    end
    for i=first,last do
      local e=contacts[i]
      local row=echoes.add{type='flow',direction='horizontal'}
      row.add{type='label',caption={'enemy-director.echo',e.x,e.y,e.direction or '–',math.floor((game.tick-e.tick)/60)}}
      if e.owner then
        local owner=game.get_player(e.owner)
        row.add{type='label',caption={'enemy-director.echo-'..e.action,owner and owner.name or '?'}}
      end
      for _,action in ipairs(e.owner and {'release'} or {'take','ammo'}) do
        if not e.owner or e.owner==player.index then
          row.add{type='button',caption={'enemy-director.mark-'..action},tags={fed_echo=e.id,fed_action=action}}
        end
      end
    end
  end

  if not panel[export_name] then
    panel.add{
      type = 'button', name = export_name, caption = localized('support-export'),
      tooltip = localized('support-export-help')
    }
  end
  if not panel.titlebar.enemy_director_read_notice then
    panel.titlebar.add{type='button', index=2, name='enemy_director_read_notice', caption=localized('notice-link')}
  end
end

local function current_panel(panel)
  return panel.host_detail and panel.live_rules and panel.live_rules.fields['fed-native-map-pacing'] and panel.fed_waves_status
end

function ui.sync(player, status)
  if not player or not player.valid then return end
  local buttons = mod_gui.get_button_flow(player)
  if not buttons[open_name] then
    buttons.add{
      type = 'button', name = open_name, caption = localized('title'),
      tooltip = localized('open'), style = mod_gui.button_style
    }
  end

  local panel = player.gui.screen[panel_name]
  local snapshot = world.get()
  if panel and snapshot then
    if not current_panel(panel) then ui.open(player,status)
    else update_panel(player, panel, snapshot, status) end
  end
end

function ui.open(player, status)
  local snapshot = world.get()
  if not snapshot then return end

  local screen = player.gui.screen
  local panel = screen[panel_name]
  if panel and not current_panel(panel) then panel.destroy() panel=nil end
  if not panel then
    panel = screen.add{type = 'frame', name = panel_name, direction = 'vertical'}
    local titlebar = panel.add{type = 'flow', name = 'titlebar', direction = 'horizontal'}
    titlebar.drag_target = panel
    titlebar.add{type = 'label', caption = localized('title'), style = 'frame_title', ignored_by_interaction = true}
    local drag_space = titlebar.add{type = 'empty-widget', style = 'draggable_space_header', ignored_by_interaction = true}
    drag_space.style.horizontally_stretchable = true
    drag_space.style.height = 24
    titlebar.add{
      type = 'sprite-button', name = close_name, sprite = 'utility/close',
      hovered_sprite = 'utility/close_black', clicked_sprite = 'utility/close_black',
      style = 'frame_action_button', tooltip = localized('close')
    }

    panel.add{type = 'label', name = 'host_status', style = 'heading_2_label'}
    panel.add{type='label',name='host_detail'}
    panel.add{type='button',name='host_test',caption=localized('host-test'),tooltip=localized('host-test-help')}
    local help = panel.add{type = 'label', name = 'host_help', caption = localized('host-help')}
    help.style.single_line = false
    help.style.maximal_width = 440
    fields_table(panel, 'map_rules', 'map-rules', map_fields)
    fields_table(panel, 'live_rules', 'live-rules', live_fields)
    panel.add{type='label',name='fed_campaign_status'}
    panel.add{type='label',name='fed_recon_status'}
    panel.add{type='label',name='fed_waves_status'}
    panel.force_auto_center()
  end

  update_panel(player, panel, snapshot, status)
  player.opened = panel
end

function ui.click(event, status)
  local player = game.get_player(event.player_index)
  local element = event.element
  if not player or not element or not element.valid or element.player_index ~= player.index then return end
  if player_notice.click(player, element) then return end

  local panel = player.gui.screen[panel_name]
  if panel and element.parent and element.parent.parent==panel.fed_echoes and element.tags.fed_page then
    panel.fed_echoes.tags={page=element.tags.fed_page}
    update_panel(player,panel,world.get(),status)
  elseif panel and element.parent and element.parent.parent==panel.fed_echoes and element.tags.fed_echo then
    watch.claim(player.force,element.tags.fed_echo,player.index,element.tags.fed_action,game.tick)
    update_panel(player,panel,world.get(),status)
  elseif element == mod_gui.get_button_flow(player)[open_name] then
    if panel then
      panel.destroy()
    else
      ui.open(player, status)
    end
  elseif panel and element == panel.titlebar[close_name] then
    panel.destroy()
  elseif panel and element == panel[export_name] then
    diagnostics.export(player)
  elseif panel and element == panel.titlebar.enemy_director_read_notice then
    panel.destroy()
    player_notice.show(player, true)
  elseif panel and element==panel.host_test and player.admin then
    local options=world.get()
    if options.enabled and not options.reference and not game.simulation then bridge.probe(options) end
  end
end

function ui.changed(event, status)
  local player = game.get_player(event.player_index)
  local element = event.element
  if not player or not element or not element.valid or element.player_index ~= player.index then return end

  local panel = player.gui.screen[panel_name]
  if not panel or element.parent ~= panel.live_rules.fields then return end

  for _, field in ipairs(live_fields) do
    if element.name == field.key then
      if player.admin and not (game.is_multiplayer() and field.field=='images') then
        local value
        if field.profiles then
          value=element.tags.profiles[element.selected_index]
          if not world.can_select_profile(player) or (game.is_multiplayer() and not world.advertised_profile(value)) then
            value=nil
          end
        elseif field.values then
          value = field.values[element.selected_index]
        else
          value = element.state
        end
        if value ~= nil and value ~= settings.global[field.key].value then
          settings.global[field.key] = {value = value}
        end
      end
      update_panel(player, panel, world.get(), status)
      return
    end
  end
end

function ui.closed(event)
  local element = event.element
  if not element or not element.valid then return end
  local player = game.get_player(event.player_index)
  if player and (element == player.gui.screen[panel_name] or element == player.gui.screen.enemy_director_notice) then
    element.destroy()
  end
end

return ui
