-- Additional passive measurements on the prepared Standard outpost.
-- The only simulation setting changed here is the requested replay speed.
do
  local function near(a,b)
    return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
  end
  local function add(row,key)
    row[key]=(row[key] or 0)+1
  end
  local function label(enum,value)
    for name,code in pairs(enum) do if code==value then return name end end
    return tostring(value)
  end
  local function hook(id,func)
    local before=script.get_event_handler(id)
    if before and id~=defines.events.on_tick then
      local filters=script.get_event_filter(id)
      assert(not filters or #filters==0,"Cannot chain a filtered level handler")
    end
    script.on_event(id,function(e)
      if before then before(e) end
      func(e)
    end)
  end
  local function group_event(e,kind)
    local d=storage.paired_extended
    local g=e.group
    if not d or d.complete then return end
    -- A native group the engine dissolves as it finishes gathering arrives
    -- already invalid: it does not attack. Its finish is recorded all the same.
    if kind=="finished_gathering" and not (g and g.valid) then
      d.group_events[#d.group_events+1]={tick=e.tick,event=kind,valid=false}
      return
    end
    if not (g and g.valid and g.surface.name=="nauvis" and g.force.name=="enemy") then return end
    local dist=near(g.position,d.position)
    if dist>128 then return end
    d.group_events[#d.group_events+1]={tick=e.tick,event=kind,valid=true,id=g.unique_id,members=#g.members,
      distance_to_gun=dist,script_driven=g.is_script_driven,state=label(defines.group_state,g.state)}
  end
  hook(defines.events.on_unit_group_created,function(e) group_event(e,"created") end)
  hook(defines.events.on_unit_group_finished_gathering,function(e) group_event(e,"finished_gathering") end)
  hook(defines.events.on_entity_damaged,function(e)
    local d=storage.paired_extended
    if not d or d.complete or not e.force or e.final_damage_amount<=0 or not e.entity.valid or
        e.entity.surface.name~="nauvis" or near(e.entity.position,d.position)>128 then return end
    local key
    if e.entity.force.name=="enemy" and e.entity.type=="unit" and e.force.name=="player" then key="first_defensive_hit"
    elseif e.entity.force.name=="player" and e.entity.prototype.is_building and e.force.name=="enemy" then key="first_enemy_hit" end
    if key and not d[key] then
      d[key]={tick=e.tick,source=e.cause and e.cause.valid and e.cause.name or "unknown",target=e.entity.name,
        damage=e.final_damage_amount,elapsed=e.tick-d.start_tick}
    end
  end)
  local function scan(d,e)
    local s=game.surfaces.nauvis
    local prep=storage.paired_preparation
    local nest=s.find_entity(prep.nest_name,prep.nest_position)
    local gun=s.find_entity("gun-turret",prep.position)
    local r={tick=e.tick,elapsed=e.tick-d.start_tick,speed=game.speed,
      pollution_at_nest=s.get_pollution(prep.nest_position),total_pollution=s.get_total_pollution(),
      evolution=game.forces.enemy.get_evolution_factor(s),local_animals=0,local_species={},
      home_members=0,home_ungrouped=0,home_ungrouped_join_attacks=0,local_groups={},home_commands={},
      turret_magazines=gun and gun.get_item_count("firearm-magazine") or 0,turret_alive=gun~=nil,
      origin_alive=nest~=nil,seen_industry={}}
    for _,placed in ipairs(prep.placed) do
      local entity=s.find_entity(placed.name,placed.position)
      if entity then
        local record={name=entity.name,unit=entity.unit_number,health=entity.health,status=label(defines.entity_status,entity.status)}
        if entity.type=="furnace" then record.products_finished=entity.products_finished end
        r.seen_industry[#r.seen_industry+1]=record
      end
    end
    if nest then
      r.stored_nest_pollution=nest.absorbed_pollution
      r.home_members=#nest.units
      for _,u in ipairs(nest.units) do
        if u.valid and u.commandable then
          local ai=u.commandable
          if not ai.parent_group then
            r.home_ungrouped=r.home_ungrouped+1
            if u.ai_settings.join_attacks then r.home_ungrouped_join_attacks=r.home_ungrouped_join_attacks+1 end
          end
          add(r.home_commands,ai.command and label(defines.command,ai.command.type) or "none")
        end
      end
    end
    local groups={}
    for _,u in ipairs(s.find_entities_filtered{force="enemy",type="unit",position=prep.position,radius=128}) do
      r.local_animals=r.local_animals+1
      add(r.local_species,u.name)
      local g=u.commandable and u.commandable.parent_group
      if g and g.valid and not groups[g.unique_id] then
        groups[g.unique_id]=true
        local cmd=g.command
        r.local_groups[#r.local_groups+1]={id=g.unique_id,members=#g.members,script_driven=g.is_script_driven,
          state=label(defines.group_state,g.state),command=cmd and label(defines.command,cmd.type) or "none",
          distance_to_gun=near(g.position,prep.position)}
      end
      local dist=near(u.position,prep.position)
      if not r.nearest_enemy_to_gun or dist<r.nearest_enemy_to_gun then r.nearest_enemy_to_gun=dist end
    end
    if (remote.interfaces["factorio-enemy-director"] or {}).status then
      local state=remote.call("factorio-enemy-director","status")
      r.director={status=state.status,credits=state.credits,roles=state.host and state.host.roles,
        operations=state.operation_count,committed=state.units_committed,active_fronts=state.active_fronts,
        paid_hits=state.combat and state.combat.paid_objective_hits,decisions=state.decision_counts,funnel=state.funnel,
        assaults=state.assaults}
      for _,entry in ipairs(state.recent_decisions or {}) do
        local key=table.concat({entry.tick,entry.event,tostring(entry.order),tostring(entry.group),tostring(entry.chosen)},"/")
        if not d.seen_trace[key] then
          d.seen_trace[key]=true
          d.trace[#d.trace+1]=entry
        end
      end
      for _,review in ipairs(state.raid_reviews or {}) do
        if review.start_tick then d.raid_reviews[tostring(review.start_tick)]=review end
      end
    end
    d.samples[#d.samples+1]=r
  end
  hook(defines.events.on_tick,function(e)
    local base=storage.paired_campaign
    if not base then return end
    local d=storage.paired_extended
    if not d then
      local prep=assert(storage.paired_preparation,"Expected an existing Standard outpost")
      d={start_tick=base.start_tick,end_tick=base.end_tick,position=prep.position,samples={},trace={},seen_trace={},
        group_events={},raid_reviews={},requested_speed=paired_requested_speed,
        min_group_gathering_time=game.map_settings.unit_group.min_group_gathering_time,
        max_group_gathering_time=game.map_settings.unit_group.max_group_gathering_time,
        max_wait_time_for_late_members=game.map_settings.unit_group.max_wait_time_for_late_members,
        pollution_attack_cost_modifier=game.map_settings.pollution.enemy_attack_pollution_consumption_modifier}
      storage.paired_extended=d
      game.speed=paired_requested_speed or 1
    end
    if d.complete or (e.tick~=d.end_tick and (e.tick-d.start_tick)%600~=0) then return end
    scan(d,e)
    d.complete=e.tick==d.end_tick
    if d.complete then
      local last=d.samples[#d.samples]
      d.seen_trace=nil;d.end_funnel,d.end_assaults=last.director and last.director.funnel,last.director and last.director.assaults
    end
    helpers.write_file("paired-standard.json",helpers.table_to_json(d),false,0)
  end)
end
