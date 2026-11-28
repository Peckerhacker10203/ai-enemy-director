-- Model only the element ownership and named-child operations used by the Lua fixtures.
local function gui(parent, spec, index)
  local element = {name=spec.name or '', type=spec.type, parent=parent, style={}, children={}, valid=true,
    caption=spec.caption, items=spec.items, enabled=true, visible=true,
    player_index=parent and parent.player_index or index or 1, tags=spec.tags or {}}
  element.add = function(child) return gui(element, child) end
  element.clear = function()
    for _, child in ipairs(element.children) do
      if child.name ~= '' then element[child.name] = nil end
      child.valid = false
    end
    element.children = {}
  end
  element.destroy = function()
    element.valid = false
    if parent and element.name ~= '' then parent[element.name] = nil end
  end
  element.force_auto_center = function() end
  if parent then
    parent.children[#parent.children+1] = element
    if element.name ~= '' then parent[element.name] = element end
  end
  return element
end

return gui
