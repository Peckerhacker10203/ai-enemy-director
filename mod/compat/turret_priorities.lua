local families=require("compat.enemy_families")
local priorities={}
local supported={["ammo-turret"]=true,["electric-turret"]=true,["fluid-turret"]=true}

function priorities.apply(turret)
  if not (turret and turret.valid and supported[turret.type]) then return "select" end
  local circuit=turret.get_control_behavior()
  if circuit and circuit.set_priority_list then return "circuit" end
  local existing=turret.priority_targets
  if #existing==0 then return "empty" end
  local present,additions={},{}
  for _,p in ipairs(existing) do present[p.name]=true end
  local descendants=families.targets()
  for _,p in ipairs(existing) do
    for _,name in ipairs(descendants[p.name] or {}) do
      if not present[name] then
        present[name]=true
        additions[#additions+1]=name
      end
    end
  end
  -- Keep every explicit slot. Appended targets inherit the order of the
  -- families in the original list; exact variant-only requests stay exact.
  for i,name in ipairs(additions) do turret.set_priority_target(#existing+i,name) end
  return #additions>0 and "added" or "unchanged",#additions
end

function priorities.request(event)
  local player=game.get_player(event.player_index)
  if not player then return end
  local turret=player.selected
  local reason,n="select",0
  if turret and turret.valid and turret.force==player.force and player.can_reach_entity(turret) then
    local permissions=player.permission_group or game.permissions.get_group(0)
    if permissions and not permissions.allows_action(defines.input_action.select_entity_filter_slot) then
      reason="denied"
    else
      reason,n=priorities.apply(turret)
    end
  end
  player.print({"fed-target-family."..reason,n or 0})
end

return priorities
