-- LuaCustomTable is not directly serializable by helpers.table_to_json.
return function()
  local versions = {}
  for name, version in pairs(script.active_mods) do versions[name] = version end
  return versions
end
