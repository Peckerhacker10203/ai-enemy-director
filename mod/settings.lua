data:extend{
  {
    type = 'bool-setting', name = 'fed-map-enabled', setting_type = 'runtime-global',
    default_value = true, order = 'a-a'
  },
  {
    type = 'string-setting', name = 'fed-map-recruitment', setting_type = 'runtime-global',
    default_value = 'free-units', allowed_values = {'free-units', 'none'}, order = 'a-b'
  },
  {
    type = 'string-setting', name = 'fed-map-surface', setting_type = 'runtime-global',
    default_value = 'nauvis', allowed_values = {'nauvis'}, order = 'a-c'
  },
  {
    type = 'bool-setting', name = 'fed-map-admin-profiles', setting_type = 'runtime-global',
    default_value = false, order = 'a-d'
  },
  {
    type = 'string-setting', name = 'fed-difficulty', setting_type = 'runtime-global',
    default_value = 'medium', allowed_values = {'easy', 'medium', 'hard', 'nightmare'}, order = 'b-a'
  },
  {
    type = 'string-setting', name = 'fed-native-hatching', setting_type = 'startup',
    default_value = 'map-default', allowed_values = {'map-default', 'easy', 'medium', 'hard', 'nightmare'}, order = 'b-a-a'
  },
  {
    type = 'string-setting', name = 'fed-native-roles', setting_type = 'startup',
    default_value = 'default', allowed_values = {'default', 'reduced', 'off'}, order = 'b-a-c'
  },
  {
    type = 'bool-setting', name = 'fed-native-map-pacing', setting_type = 'runtime-global',
    default_value = false, order = 'b-a-b'
  },
  {
    type = 'bool-setting', name = 'fed-dynamic-pauses', setting_type = 'runtime-global',
    default_value = true, order = 'b-b'
  },
  {
    type = 'bool-setting', name = 'fed-feints', setting_type = 'runtime-global',
    default_value = true, order = 'b-c'
  },
  {
    type = 'bool-setting', name = 'fed-experience', setting_type = 'runtime-global',
    default_value = true, order = 'b-d'
  },
  {
    type = 'string-setting', name = 'fed-brain-profile', setting_type = 'runtime-global',
    default_value = 'off', order = 'b-f'
  },
  {
    type = 'bool-setting', name = 'fed-brain-images', setting_type = 'runtime-global',
    default_value = false, order = 'b-g'
  },
  {
    type='int-setting', name='fed-host-port', setting_type='runtime-global',
    default_value=61344,minimum_value=1,maximum_value=65535,order='z-a'
  },
  {
    type='int-setting', name='fed-game-port', setting_type='runtime-global',
    default_value=61345,minimum_value=1,maximum_value=65535,order='z-b'
  },
  {
    type = 'bool-setting', name = 'fed-reference-mode', setting_type = 'runtime-global',
    default_value = false, order = 'b-e'
  }
}

local wave_settings={}
for i,option in ipairs(require('campaign.wave_settings')) do
  wave_settings[#wave_settings+1]={
    type='int-setting',name=option.name,setting_type='runtime-global',order='c-'..i,
    default_value=option.default,minimum_value=option.min,maximum_value=option.max
  }
end
data:extend(wave_settings)
require('campaign.brood_settings')
