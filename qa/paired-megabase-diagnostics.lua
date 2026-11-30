-- Passive QA on the private community save. Census data stays in the level
-- script and is never sent to the Director. No unit orders or map changes.
do
  local known_nests, observed_fronts = {}, {}
  local function count(t,k,n) t[k]=(t[k] or 0)+(n or 1) end
  local function pos(e) return {x=e.position.x,y=e.position.y} end
  local function dist2(a,b)
    return (a.position.x-b.position.x)^2+(a.position.y-b.position.y)^2
  end
  local function hostile_building(n,e)
    return e.valid and e.unit_number and e.prototype.is_building and e.destructible and (e.health or 0)>0
      and n.force~=e.force and not n.force.get_friend(e.force) and not n.force.get_cease_fire(e.force)
  end
  local function targets(n,radius)
    radius=radius or 36
    local a={}
    for _,e in ipairs(n.surface.find_entities_filtered{position=n.position,radius=radius,force="player"}) do
      if hostile_building(n,e) and dist2(n,e)<=radius^2 then a[#a+1]=e end
    end
    return a
  end
  -- A cheap positive test narrows the distance to the nearest building to a
  -- band of two tiles. Nil when none stands within 8,192 tiles.
  local function building_band(n)
    local function any(radius)
      local entities=n.surface.find_entities_filtered{position=n.position,radius=radius,force="player",limit=1}
      local e=entities[1]
      return e and ((hostile_building(n,e) and dist2(n,e)<=radius^2) or #targets(n,radius)>0)
    end
    local low,high=0,36
    while high<8192 and not any(high) do low=high;high=math.min(8192,2*high) end
    if not any(high) then return nil,high end
    while high-low>2 do
      local middle=(low+high)/2
      if any(middle) then high=middle else low=middle end
    end
    return high
  end
  -- Only option origins get an exact nearest-building query, materializing
  -- the small final distance band.
  local function nearest_building(n)
    local high,searched=building_band(n)
    if not high then return {searched_radius=searched} end
    local best,distance
    for _,e in ipairs(targets(n,high)) do
      local square=dist2(n,e)
      if not best or square<distance or (square==distance and e.unit_number<best.unit_number) then
        best,distance=e,square
      end
    end
    return {id=best.unit_number,name=best.name,position=pos(best),tiles=math.sqrt(distance)}
  end
  local function native_stock(n)
    local free,total,sights=0,0,{}
    for _,u in ipairs(n.surface.find_entities_filtered{position=n.position,radius=20,force="enemy",type="unit"}) do
      total=total+1
      local a=u.commandable
      if u.active and a and not a.parent_group and u.ai_settings.join_attacks and not a.distraction_command
          and (not a.spawner or a.spawner==n) then
        local cmd=a.command
        if cmd and cmd.type==defines.command.compound and #cmd.commands==1 then cmd=cmd.commands[1] end
        if not cmd or (a.spawner==n and u.ai_settings.allow_try_return_to_spawner and
            cmd.type==defines.command.wander and cmd.radius==10 and not cmd.ticks_to_wait) then
          free=free+1
          count(sights,math.min(36,u.prototype.vision_distance or 30))
        end
      end
    end
    return free,total,sights
  end
  local function origin_info(n,tick,seen)
    local kinds={}
    for _,e in ipairs(seen) do count(kinds,e.name) end
    local free,total=native_stock(n)
    return {id=n.unit_number,name=n.name,position=pos(n),tick=tick,visible_buildings=#seen,types=kinds,
      nearby_units=total,ordinary_idle_candidates=free,after_two_guards=math.max(0,free-2),
      chunk_pollution=n.surface.get_pollution(n.position)}
  end
  local function census(s,tick)
    local snapshot={tick=tick,active_nests=0,with_targets=0,with_local_surplus=0,targeted_entities=0,origins={}}
    local sight,max_sight={},0
    for _,size in ipairs{"small","medium","big","behemoth"} do
      for _,kind in ipairs{"biter","spitter"} do
        local name=size.."-"..kind
        sight[name]=math.min(36,prototypes.entity[name].vision_distance or 30)
        max_sight=math.max(max_sight,sight[name])
      end
    end
    local envelope=48+max_sight
    local geometry={scout_travel_tiles=48,scout_sight_by_prototype=sight,
      maximum_radius_tiles=envelope,any_building_in_envelope=0,eligible_sight_after_any_two_guards=0,
      pollution_by_distance={},closest_approaches={}}
    snapshot.geometry=geometry
    known_nests,observed_fronts={},{}
    local distinct={}
    for _,n in ipairs(s.find_entities_filtered{force="enemy",type="unit-spawner"}) do
      if n.active and (n.name=="biter-spawner" or n.name=="spitter-spawner") then
        known_nests[n.unit_number]=n
        snapshot.active_nests=snapshot.active_nests+1
        local broad=targets(n,envelope)
        local seen,nearest={},nil
        for _,e in ipairs(broad) do
          local squared=dist2(n,e)
          nearest=math.min(nearest or squared,squared)
          if squared<=36^2 then seen[#seen+1]=e end
        end
        local bucket=#seen>0 and "within_36" or nearest and "beyond_36_in_scout_envelope" or "outside_scout_envelope"
        local pollution=s.get_pollution(n.position)
        local p=geometry.pollution_by_distance[bucket] or {nests=0,sum=0,positive=0,max=0}
        geometry.pollution_by_distance[bucket]=p
        p.nests=p.nests+1;p.sum=p.sum+pollution;p.max=math.max(p.max,pollution)
        if pollution>0 then p.positive=p.positive+1 end
        if nearest then
          geometry.any_building_in_envelope=geometry.any_building_in_envelope+1
          local _,_,sights=native_stock(n)
          local in_reach=0
          for distance,animals in pairs(sights) do
            if nearest<=(48+distance)^2 then in_reach=in_reach+animals end
          end
          if in_reach>2 then geometry.eligible_sight_after_any_two_guards=geometry.eligible_sight_after_any_two_guards+1 end
          geometry.closest_approaches[#geometry.closest_approaches+1]={nest=n.unit_number,position=pos(n),
            closest_tiles=math.sqrt(nearest),ordinary_idle_units_with_enough_sight=in_reach,pollution=pollution}
        end
        if #seen>0 then
          observed_fronts[#observed_fronts+1]=n
          local row=origin_info(n,tick,seen)
          snapshot.with_targets=snapshot.with_targets+1
          if row.after_two_guards>0 then snapshot.with_local_surplus=snapshot.with_local_surplus+1 end
          snapshot.origins[#snapshot.origins+1]=row
          for _,e in ipairs(seen) do distinct[e.unit_number]=true end
        end
      end
    end
    for _ in pairs(distinct) do snapshot.targeted_entities=snapshot.targeted_entities+1 end
    return snapshot
  end
  -- Reconnaissance that walks out from its nest: frontier scouts, trails and
  -- escorted trails. Each trip keeps its farthest distance from home and its
  -- nearest approach to a player building; the outcome summary names how it
  -- ended.
  local walking={scout=true,trail=true,escort=true}
  local scouts={}
  local function track_scout(d,entry,tick)
    local id=tostring(entry.group)
    local kind,number=(entry.chosen or ""):match("^(%a+):(%d+):")
    local origin=walking[kind] and tonumber(number)
    if entry.event=="outcome" and d.scouts[id] then
      d.scouts[id].outcome,d.scouts[id].outcome_tick,d.scouts[id].summary=entry.outcome,entry.tick,entry.summary
      scouts[id]=nil
    end
    if entry.event~="departure" or not origin or tick-entry.tick>120 or paired_megabase_snapshot then return end
    local n=known_nests[origin] or game.get_entity_by_unit_number(origin)
    local row={kind=kind,origin=origin,departure=entry.tick,chosen=entry.chosen,samples={},farthest=0}
    d.scouts[id]=row
    if not (n and n.valid) then return end
    for _,u in ipairs(n.surface.find_entities_filtered{force="enemy",type="unit",position=n.position,radius=96}) do
      local g=u.commandable and u.commandable.parent_group
      if g and tostring(g.unique_id)==id then
        row.unit,row.species,row.home=u.unit_number,u.name,pos(n)
        row.sight=math.min(36,u.prototype.vision_distance or 30)
        scouts[id]=u
        return
      end
    end
  end
  local function sample_scouts(d,tick)
    for id,u in pairs(scouts) do
      local row=d.scouts[id]
      local g=u.valid and u.commandable and u.commandable.parent_group
      if not g or tostring(g.unique_id)~=id then
        row.last_tracking_tick=tick;scouts[id]=nil
      else
        local s={tick=tick,position=pos(u),health=u.health,group_position=pos(g),group_state=g.state,
          moving_state=g.moving_state,local_pollution=u.surface.get_pollution(u.position),
          nearest_building=building_band(u)}
        local dx,dy=u.position.x-row.home.x,u.position.y-row.home.y
        row.farthest=math.max(row.farthest,math.sqrt(dx*dx+dy*dy))
        if s.nearest_building and (not row.nearest_building or s.nearest_building<row.nearest_building) then
          row.nearest_building=s.nearest_building
        end
        local cmd=g.command
        if cmd and cmd.type==defines.command.go_to_location and cmd.destination then
          local dest=cmd.destination
          s.destination={x=dest.x,y=dest.y}
          s.destination_tile=u.surface.get_tile(dest).name
          s.destination_collision=u.surface.entity_prototype_collides(u.name,dest,false)
        end
        for _,b in ipairs(u.surface.find_entities_filtered{position=u.position,radius=row.sight,force="player"}) do
          local dx,dy=b.position.x-u.position.x,b.position.y-u.position.y
          if hostile_building(u,b) and dx*dx+dy*dy<=row.sight^2 then
            if not s.visible_distance or dx*dx+dy*dy<s.visible_distance^2 then
              s.visible_building,s.visible_distance=b.name,math.sqrt(dx*dx+dy*dy)
            end
          end
        end
        row.samples[#row.samples+1]=s
      end
    end
  end
  local function remember_choice(d,entry,tick)
    local key=table.concat({entry.tick,entry.event,tostring(entry.order),tostring(entry.group),tostring(entry.chosen)},"/")
    if d.seen[key] then return end
    d.seen[key]=true; d.trace[#d.trace+1]=entry
    track_scout(d,entry,tick)
    for _,id in ipairs(entry.options or {}) do
      local n=known_nests[tonumber(id:match("^[%a%-]+:(%d+):")) or 0]
      if n and n.valid then
        local k=tostring(n.unit_number)
        if not d.menu_origins[k] then
          local origin=origin_info(n,tick,targets(n))
          origin.nearest_player_building=nearest_building(n)
          d.menu_origins[k]=origin
        end
      end
    end
  end
  local function director(d,tick)
    if not (remote.interfaces["factorio-enemy-director"] or {}).status then return end
    local state=remote.call("factorio-enemy-director","status")
    for _,entry in ipairs(state.recent_decisions or {}) do remember_choice(d,entry,tick) end
    for _,row in ipairs(state.raid_reviews or {}) do d.raid_reviews[tostring(row.start_tick)]=row end
    for _,row in ipairs(state.recruitment_flow or {}) do d.recruitment_flow[tostring(row.start_tick)]=row end
    return {status=state.status,credits=state.credits,cap=state.credit_cap,income=state.last_income,
      pollution=state.local_pollution,active_fronts=state.active_fronts,committed=state.units_committed,
      paid_hits=state.combat and state.combat.paid_objective_hits,operations=state.operation_count,
      counts=state.decision_counts,observed_structures=state.combat and state.combat.observed_structures,
      funnel=state.funnel,assaults=state.assaults}
  end
  local function new_data() return {samples={},trace={},seen={},scouts={},menu_origins={},raid_reviews={},
    recruitment_flow={},census={},front_samples={},hit_groups={}} end
  local function hook(id,fn)
    local previous=script.get_event_handler(id)
    if previous and id~=defines.events.on_tick then
      local filter=script.get_event_filter(id)
      assert(not filter or #filter==0,"Cannot chain a filtered scenario damage handler")
    end
    script.on_event(id,function(e) if previous then previous(e) end;fn(e) end)
  end
  hook(defines.events.on_entity_damaged,function(e)
    local d=storage.paired_mega
    if not d or d.complete or not e.entity.valid or e.entity.surface.name~="nauvis" or
        e.entity.force.name~="player" or not e.entity.prototype.is_building or
        not e.force or e.force.name~="enemy" or e.final_damage_amount<=0 then return end
    local u=e.cause
    local ai=u and u.valid and u.type=="unit" and u.commandable
    local g=ai and ai.parent_group
    local key=g and tostring(g.unique_id) or ai and "ungrouped unit" or "other or unknown cause"
    local row=d.hit_groups[key] or {hits=0,damage=0,targets={},script_driven=g and g.is_script_driven or false}
    d.hit_groups[key]=row
    row.hits=row.hits+1;row.damage=row.damage+e.final_damage_amount;count(row.targets,e.entity.name)
    local spawner=ai and ai.spawner
    if spawner and spawner.valid and spawner.type=="unit-spawner" then
      row.hits_with_home=(row.hits_with_home or 0)+1
      row.homes=row.homes or {}
      local id=tostring(spawner.unit_number)
      local h=row.homes[id] or {name=spawner.name,position=pos(spawner),hits=0,damage=0}
      row.homes[id]=h
      h.hits=h.hits+1;h.damage=h.damage+e.final_damage_amount
      local distance=math.sqrt(dist2(spawner,e.entity))
      h.min_target_distance=math.min(h.min_target_distance or distance,distance)
      h.max_target_distance=math.max(h.max_target_distance or distance,distance)
    else
      row.hits_without_home=(row.hits_without_home or 0)+1
    end
  end)
  hook(defines.events.on_tick,function(e)
    if paired_megabase_snapshot then
      if storage.paired_mega_snapshot_done then return end
      storage.paired_mega_snapshot_done=true
      local d=new_data()
      d.census[1]=census(game.surfaces.nauvis,e.tick); d.status=director(d,e.tick);d.seen=nil
      local encoded=helpers.table_to_json(d)
      log("PAIRED-MEGABASE-SNAPSHOT "..encoded)
      helpers.write_file("paired-megabase-snapshot.json",encoded,false)
      return
    end
    local base=storage.paired_campaign
    if not base or (storage.paired_mega and storage.paired_mega.complete) then return end
    local elapsed=e.tick-base.start_tick
    if elapsed%120~=0 and e.tick~=base.end_tick then return end
    local d=storage.paired_mega
    if not d then d=new_data();storage.paired_mega=d end
    if elapsed%10200==0 or e.tick==base.end_tick then d.census[#d.census+1]=census(game.surfaces.nauvis,e.tick) end
    local state=director(d,e.tick)
    sample_scouts(d,e.tick)
    if elapsed%600~=0 and e.tick~=base.end_tick then return end
    for _,n in ipairs(observed_fronts) do
      if n.valid and n.active then
        local seen=targets(n)
        local k=tostring(n.unit_number)
        local f=d.front_samples[k] or {sample_count=0,with_targets=0,with_targets_and_surplus=0}
        d.front_samples[k]=f;f.sample_count=f.sample_count+1
        if #seen>0 then
          f.with_targets=f.with_targets+1
          if native_stock(n)>2 then f.with_targets_and_surplus=f.with_targets_and_surplus+1 end
        end
      end
    end
    d.samples[#d.samples+1]={tick=e.tick,elapsed=elapsed,game_speed=game.speed,director=state,
      hits=base.combat.enemy_structure_hits,damage=base.combat.enemy_structure_damage,
      buildings_destroyed=base.combat.player_structures_destroyed,enemy_units_killed=base.combat.enemy_units_killed_by_player}
    d.complete=e.tick==base.end_tick
    if d.complete then d.seen=nil;d.end_funnel,d.end_assaults=state and state.funnel,state and state.assaults end
    helpers.write_file("paired-megabase.json",helpers.table_to_json(d),false,0)
  end)
end
