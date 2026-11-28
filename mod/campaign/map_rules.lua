local world = {}
local wave_settings=require('campaign.wave_settings')
local economy_settings={}
for _,setting in ipairs(wave_settings) do economy_settings[setting.name]=true end
world.economy_setting=economy_settings
local economy

local function read_economy()
  if economy then return economy end
  economy={}
  for _,setting in ipairs(wave_settings) do
    local value=settings.global[setting.name]
    economy[setting.key]=value and value.value or setting.default
  end
  return economy
end
local host_settings={
  ['fed-brain-profile']=true,['fed-brain-images']=true,['fed-host-port']=true,['fed-game-port']=true
}

function world.init()
  economy=nil
  if not storage.enemy_director then
    storage.enemy_director = {
      enabled = settings.global['fed-map-enabled'].value,
      recruitment = settings.global['fed-map-recruitment'].value,
      surface_scope = settings.global['fed-map-surface'].value,
      admin_profiles = settings.global['fed-map-admin-profiles'].value,
      initialized_tick = game.tick
    }
  end
  if not storage.fed_host_options then
    storage.fed_host_options={}
    for name in pairs(host_settings) do storage.fed_host_options[name]=settings.global[name].value end
  end
  return world.get()
end

function world.advertised_profile(name)
  if name=='off' then return true end
  local link=storage.fed_link
  if not link or not link.roles then return false end
  for _,allowed in ipairs(link.profiles) do if allowed==name then return true end end
  return false
end

function world.can_select_profile(player)
  return player and player.admin and (not game.is_multiplayer() or storage.enemy_director.admin_profiles==true)
end

function world.accept_change(name,player_index)
  if economy_settings[name] then economy=nil end
  if not host_settings[name] then return true end
  local current=settings.global[name].value
  local previous=storage.fed_host_options[name]
  if current==previous then return false end
  if player_index and game.is_multiplayer() and not (name=='fed-brain-profile' and
    world.can_select_profile(game.get_player(player_index)) and world.advertised_profile(current)) then
    settings.global[name]={value=previous}
    return false
  end
  storage.fed_host_options[name]=current
  return true
end

function world.get()
  local map = storage.enemy_director
  if not map then return nil end

  local profile=storage.fed_host_options['fed-brain-profile']
  if type(profile)~='string' or #profile>64 or not profile:match('^[%w_.:%-]+$') then profile='off' end
  return {
    enabled = map.enabled,
    recruitment = map.recruitment,
    surface_scope = map.surface_scope,
    admin_profiles = map.admin_profiles==true,
    initialized_tick = map.initialized_tick,
    difficulty = settings.global['fed-difficulty'].value,
    native_map_pacing = settings.global['fed-native-map-pacing'] and settings.global['fed-native-map-pacing'].value or false,
    economy = read_economy(),
    siege_trial = settings.global['fed-siege-trial'] and settings.global['fed-siege-trial'].value or false,
    dynamic_pauses = settings.global['fed-dynamic-pauses'].value,
    feints = settings.global['fed-feints'].value,
    experience = settings.global['fed-experience'].value,
    brain = profile,
    images = storage.fed_host_options['fed-brain-images'],
    reference = settings.global['fed-reference-mode'].value
  }
end

return world
