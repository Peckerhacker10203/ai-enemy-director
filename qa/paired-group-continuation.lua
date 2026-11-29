-- Passive follow-up from each measured end save. The header supplies the two group IDs,
-- the cutoff, original paid and native IDs, and the maximum observation window.
do
  local tracked,groups,member_group,members={},{},{},{}
  local report={start_tick=nil,cutoff=group_cutoff,traces={},hit_groups={},paid=group_paid,native_at_matrix_start=group_initial,
    created_during_followup={},accepted={},max_ticks=group_limit,complete=false}
  local state_name={};for name,value in pairs(defines.group_state) do state_name[value]=name end
  local command_name={};for name,value in pairs(defines.command) do command_name[value]=name end
  local function hook(id,fn)
    local old=script.get_event_handler(id)
    if old and id~=defines.events.on_tick then
      local filter=script.get_event_filter(id);assert(not filter or #filter==0)
    end
    script.on_event(id,function(e) if old then old(e) end;fn(e) end)
  end
  local function loc(e) return {x=e.position.x,y=e.position.y} end
  local function write() helpers.write_file('paired-group-continuation.json',helpers.table_to_json(report),false) end
  hook(defines.events.on_unit_group_created,function(e)
    if e.group.valid and not report.complete then report.created_during_followup[tostring(e.group.unique_id)]=e.tick end
  end)
  local function source(e)
    if report.complete or not report.start_tick or not e.entity.valid or e.entity.surface.name~='nauvis' or
        e.entity.force.name~='player' or not e.entity.prototype.is_building or not e.force or e.force.name~='enemy' then return end
    local cause=e.cause;local ai=cause and cause.valid and cause.type=='unit' and cause.commandable
    local group=ai and ai.parent_group
    local id=group and tostring(group.unique_id) or ai and 'ungrouped unit' or 'other or unknown cause'
    local row=report.hit_groups[id] or {hits=0,hp=0,kills=0,hits_by_prototype={},hp_by_prototype={},kills_by_prototype={}}
    report.hit_groups[id]=row
    return row,id,e.entity.name
  end
  hook(defines.events.on_entity_damaged,function(e)
    if e.final_damage_amount<=0 then return end
    local r,id,name=source(e);if not r then return end
    r.hits=r.hits+1;r.hp=r.hp+e.final_damage_amount
    r.hits_by_prototype[name]=(r.hits_by_prototype[name] or 0)+1
    r.hp_by_prototype[name]=(r.hp_by_prototype[name] or 0)+e.final_damage_amount
    r.first_hit=r.first_hit or e.tick;r.last_hit=e.tick
    if tracked[id] then tracked[id].last_activity=e.tick;tracked[id].quiet_since=nil end
    local former=e.cause and e.cause.valid and member_group[e.cause.unit_number]
    if former and former~=id then
      local t=tracked[former];t.former_member_hits=(t.former_member_hits or 0)+1
      t.former_member_hp=(t.former_member_hp or 0)+e.final_damage_amount;t.last_member_hit=e.tick;t.post_group_quiet=nil
    end
  end)
  hook(defines.events.on_entity_died,function(e)
    local r,id,name=source(e);if not r then return end
    r.kills=r.kills+1;r.kills_by_prototype[name]=(r.kills_by_prototype[name] or 0)+1
  end)
  local function update_director()
    if not (remote.interfaces['factorio-enemy-director'] or {}).status then return end
    local status=remote.call('factorio-enemy-director','status')
    report.director={status=status.status,roles=status.host and status.host.roles,reference=status.reference,operations=status.operation_count}
    for _,e in ipairs(status.recent_decisions or {}) do
      if e.event=='departure' and e.group then report.paid[tostring(e.group)]=true end
      if e.event=='choice' and e.order and e.tick>=report.start_tick then report.accepted[tostring(e.order)]=e.role end
    end
  end
  local function inspect_group(id,r,tick)
    local g=groups[id]
    if not g or not g.valid then
      if not r.first then r.end_reason='absent at resumed start';r.end_tick=r.end_tick or tick;return true end
      r.group_dissolved_tick=r.group_dissolved_tick or tick
      local survivors,engaged=0,0
      for _,u in pairs(members[id]) do
        if u.valid then
          survivors=survivors+1
          local ai=u.commandable;local parent=ai and ai.parent_group;local cmd=ai and (ai.distraction_command or ai.command)
          if (parent and (parent.state==defines.group_state.attacking_distraction or parent.state==defines.group_state.attacking_target)) or
             (cmd and (cmd.type==defines.command.attack or cmd.type==defines.command.attack_area)) then engaged=engaged+1 end
        end
      end
      r.surviving_former_members,r.engaged_former_members=survivors,engaged
      if survivors==0 then r.end_reason='group dissolved and all observed members gone';r.end_tick=tick;return true end
      if engaged>0 then r.post_group_quiet=nil else r.post_group_quiet=r.post_group_quiet or tick end
      if r.post_group_quiet and tick-r.post_group_quiet>=1800 then r.end_reason='group dissolved and observed surviving members quiet for 1800 ticks';r.end_tick=tick;return true end
      return false
    end
    for _,u in ipairs(g.members) do if u.valid then member_group[u.unit_number]=id;members[id][u.unit_number]=u end end
    local sample={tick=tick,position=loc(g),state=state_name[g.state],members=#g.members,command=g.command and command_name[g.command.type]}
    r.first=r.first or sample
    if not r.last or sample.state~=r.last.state or (tick-report.start_tick)%600==0 then r.samples[#r.samples+1]=sample end
    r.last=sample
    local resting=g.state==defines.group_state.finished or g.state==defines.group_state.gathering or g.state==defines.group_state.wander_in_group
    if not resting then r.quiet_since=nil end
    if resting then r.quiet_since=r.quiet_since or tick end
    if r.quiet_since and tick-r.quiet_since>=1800 and tick-(r.last_activity or report.start_tick)>=1800 then
      r.end_reason='1800 ticks continuously resting without a building hit';r.end_tick=tick;return true
    end
    r.end_reason,r.end_tick=nil,nil;return false
  end
  hook(defines.events.on_tick,function(e)
    if report.complete then return end
    if not report.start_tick then
      report.start_tick=e.tick;report.gap_to_first_observed_tick=e.tick-group_cutoff
      report.mods=script.active_mods;report.speed=game.speed
      for _,id in ipairs(group_ids) do tracked[id]={samples={}};members[id]={};report.traces[id]=tracked[id] end
      for _,u in ipairs(game.surfaces.nauvis.find_entities_filtered{force='enemy',type='unit'}) do
        local g=u.commandable and u.commandable.parent_group
        if g and tracked[tostring(g.unique_id)] then groups[tostring(g.unique_id)]=g end
      end
    end
    local elapsed=e.tick-report.start_tick
    if elapsed%30~=0 and elapsed~=group_limit then return end
    report.elapsed_ticks=elapsed;report.tick=e.tick
    local all_finished=true
    for id,r in pairs(tracked) do if not inspect_group(id,r,e.tick) then all_finished=false end end
    if elapsed%60==0 or all_finished or elapsed>=group_limit then update_director() end
    if all_finished or elapsed>=group_limit then
      report.complete=true;report.censored=not all_finished
      if report.censored then for _,r in pairs(tracked) do if not r.end_reason then r.end_reason='right-censored at cap' end end end
    end
    if report.complete or elapsed%600==0 then write() end
  end)
end
