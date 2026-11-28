local native = {}
local factors = {easy=1.25, medium=1, hard=0.80, nightmare=0.60}

-- Data stage. Only these Wube prototypes opt into a different birth interval.
function native.hatching(spawners, preset)
  local factor = factors[preset]
  if not factor or factor == 1 then return end
  for _, name in ipairs{'biter-spawner', 'spitter-spawner'} do
    local spawner = spawners[name]
    if spawner then
      local old = spawner.spawning_cooldown
      spawner.spawning_cooldown = {old[1] * factor, old[2] * factor}
    end
  end
end

local cost = 'enemy_attack_pollution_consumption_modifier'
local low, high = 'min_expansion_cooldown', 'max_expansion_cooldown'
local fields = {pollution={cost}, enemy_expansion={low, high}}

local function scaled(key, base, factor)
  if key == cost then
    local value = base * factor
    if value == math.huge then return base end
    return math.max(math.min(base, 0.1), value)
  end
  if base == 0 then return 0 end
  return math.max(1, math.min(4294967295, math.floor(base * factor + 0.5)))
end

-- Sections returned by game.map_settings are live proxies. Only write the
-- fields we own, and keep the expansion range ordered between writes.
local function sync_section(state, name, factor)
  local owned = state[name]
  if owned == false or (not factor and not owned) then return end
  local values = game.map_settings[name]
  if not values.enabled then factor = nil end
  if not factor and not owned then return end

  local keys = fields[name]
  local conflict = false
  if owned then
    for _, key in ipairs(keys) do
      if values[key] ~= owned.applied[key] then conflict = true end
    end
  else
    owned = {base={}, applied={}}
    for _, key in ipairs(keys) do
      owned.base[key] = values[key]
      owned.applied[key] = values[key]
    end
  end

  local targets = {}
  for _, key in ipairs(keys) do
    targets[key] = values[key]
    if values[key] == owned.applied[key] then
      targets[key] = owned.base[key]
      if factor and not conflict then targets[key] = scaled(key, targets[key], factor) end
    end
  end
  if name ~= 'enemy_expansion' or targets[low] <= targets[high] then
    if name == 'enemy_expansion' and targets[low] > values[high] then values[high] = targets[high] end
    for _,key in ipairs(keys) do
      if values[key] ~= targets[key] then values[key] = targets[key] end
    end
  end
  if conflict then
    -- Yield this subsystem until the current opt-in session ends.
    state[name] = false
  elseif factor then
    for _, key in ipairs(keys) do owned.applied[key] = values[key] end
    state[name] = owned
  else
    state[name] = nil
  end
end

function native.sync(options)
  local factor
  if options.native_map_pacing and options.enabled and options.recruitment == 'free-units' and not game.simulation then
    local surface = game.surfaces.nauvis
    if surface and not surface.peaceful_mode and not surface.no_enemies_mode then
      factor = factors[options.difficulty]
      if factor == 1 then factor = nil end
    end
  end
  local state = storage.fed_native_map_pacing
  if not factor and not state then return end
  state = state or {}
  sync_section(state, 'pollution', factor)
  sync_section(state, 'enemy_expansion', factor)
  -- A neutral difficulty or temporarily inactive map releases ordinary ownership.
  -- Preserve any yielded sections until the player explicitly ends the opt-in.
  storage.fed_native_map_pacing = options.native_map_pacing and next(state) and state or nil
end

return native
