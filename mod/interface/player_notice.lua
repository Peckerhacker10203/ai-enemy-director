local notice = {}
local frame_name = 'enemy_director_notice'
local version = 1

local function caption(key)
  return {'enemy-director.notice-' .. key}
end

function notice.show(player, requested)
  if game.simulation or not player or not player.valid then return end
  local read = storage.fed_player_notice_versions
  if not requested and read and read[player.index] == version then return end

  local screen = player.gui.screen
  local frame = screen[frame_name]
  if frame and frame.tags.notice_version ~= version then
    frame.destroy()
    frame = nil
  end
  if not frame then
    frame = screen.add{type='frame', name=frame_name, direction='vertical',
      caption=caption('title'), tags={notice_version=version}}
    local paragraphs = frame.add{type='scroll-pane', name='paragraphs',
      horizontal_scroll_policy='never', vertical_scroll_policy='auto'}
    paragraphs.style.maximal_height = 260
    for _, key in ipairs{'save', 'host', 'rights'} do
      local label = paragraphs.add{type='label', name=key, caption=caption(key)}
      label.style.single_line = false
      label.style.maximal_width = 380
    end
    local actions = frame.add{type='flow', name='actions', direction='horizontal'}
    actions.add{type='button', name='later', caption=caption('later')}
    actions.add{type='button', name='read', caption=caption('read')}
    frame.force_auto_center()
  end
  -- An automatic notice may arrive while another mod or the introduction owns player.opened.
  if requested then player.opened = frame end
end

function notice.click(player, element)
  local frame = player.gui.screen[frame_name]
  if not frame or element.parent ~= frame.actions then return false end
  if element == frame.actions.read then
    storage.fed_player_notice_versions = storage.fed_player_notice_versions or {}
    storage.fed_player_notice_versions[player.index] = version
  elseif element ~= frame.actions.later then
    return false
  end
  frame.destroy()
  return true
end

function notice.forget(index)
  if storage.fed_player_notice_versions then storage.fed_player_notice_versions[index] = nil end
end

return notice
