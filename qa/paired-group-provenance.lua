-- Private near-zero-time provenance check. Record only groups with real members.
do
  local initial,created=nil,{}
  local old_group_handler=script.get_event_handler(defines.events.on_unit_group_created)
  script.on_event(defines.events.on_unit_group_created,function(e)
    if old_group_handler then old_group_handler(e) end
    if e.group.valid then created[tostring(e.group.unique_id)]=e.tick end
  end)
  local old_tick=script.get_event_handler(defines.events.on_tick)
  script.on_event(defines.events.on_tick,function(e)
    if old_tick then old_tick(e) end
    if not initial then
      initial={tick=e.tick,census={{tick=e.tick}},groups={},created_during_observation=created}
      local by_state,by_cmd={},{}
      for name,number in pairs(defines.group_state) do by_state[number]=name end
      for name,number in pairs(defines.command) do by_cmd[number]=name end
      local surface=game.surfaces.nauvis
      for _,u in ipairs(surface.find_entities_filtered{force='enemy',type='unit'}) do
        local group=u.commandable and u.commandable.parent_group
        if group and group.valid then
          local id=tostring(group.unique_id)
          local record=initial.groups[id]
          if not record then
            local p=group.position
            record={position={x=p.x,y=p.y},state=by_state[group.state],moving_state=group.moving_state,
              script_driven=group.is_script_driven,member_count=0,command=group.command and by_cmd[group.command.type]}
            initial.groups[id]=record
          end
          record.member_count=record.member_count+1
        end
      end
    elseif e.tick==initial.tick+1 then
      log('PAIRED-MEGABASE-SNAPSHOT '..helpers.table_to_json(initial))
    end
  end)
end
