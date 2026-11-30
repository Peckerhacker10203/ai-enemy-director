-- Appended to the level script in private copies of a save. The original
-- scenario handlers still run. Both measured arms use this same observer.
-- The runner supplies paired_prepare_only, paired_fixture, paired_window_ticks.
do
  local duration = paired_window_ticks or 10800
  local point = function(p) return {x=p.x, y=p.y} end
  local function count(counts, key, amount)
    counts[key] = (counts[key] or 0) + (amount or 1)
  end

  local function add_handler(id, fn)
    local previous = script.get_event_handler(id)
    -- Replaying a filtered handler on unfiltered events would change the save.
    if previous and id ~= defines.events.on_tick then
      local filter = script.get_event_filter(id)
      assert(not filter or #filter == 0, "Existing level event filter requires explicit integration")
    end
    script.on_event(id, function(e)
      if previous then previous(e) end
      fn(e)
    end)
  end

  local function nearest_nests(s)
    local origin = game.forces.player.get_spawn_position(s)
    s.request_to_generate_chunks(origin, 14)
    s.force_generate_chunk_requests()
    local nests = s.find_entities_filtered{position=origin, radius=446, force="enemy", type="unit-spawner"}
    local function distance(n)
      return (n.position.x-origin.x)^2 + (n.position.y-origin.y)^2
    end
    table.sort(nests, function(a,b)
      local da,db=distance(a),distance(b)
      return da<db or (da==db and a.unit_number<b.unit_number)
    end)
    return nests,origin
  end

  local function site(s)
    local nests,spawn=nearest_nests(s)
    local directions={{1,0},{0,1},{-1,0},{0,-1}}
    for _,nest in ipairs(nests) do
      local candidates={}
      for i,d in ipairs(directions) do
        local x=math.floor(nest.position.x+0.5)+d[1]*31
        local y=math.floor(nest.position.y+0.5)+d[2]*31
        candidates[#candidates+1]={x=x,y=y,i=i,dist=(x-spawn.x)^2+(y-spawn.y)^2}
      end
      table.sort(candidates,function(a,b) return a.dist<b.dist or (a.dist==b.dist and a.i<b.i) end)
      for _,p in ipairs(candidates) do
        local area={{p.x-8,p.y-8},{p.x+8,p.y+8}}
        local dry=s.count_tiles_filtered{area=area,collision_mask="water_tile",limit=1}==0
        if dry and s.count_entities_filtered{area=area,force={"player","enemy"},limit=1}==0 then
          return nest,p,area
        end
      end
    end
    error("No land site for the outpost near a natural enemy nest")
  end

  local function prepare(s)
    local n,p,area=site(s)
    local fixture={kind="supplied outpost at a natural nest",tick=game.tick,position={x=p.x,y=p.y},
      closest_site_nest_id=n.unit_number,nest_name=n.name,nest_position=point(n.position),
      center_to_nest_tiles=math.sqrt((n.position.x-p.x)^2+(n.position.y-p.y)^2),
      cleared={},placed={},pollution_at_nest_added=1000}
    for _,e in ipairs(s.find_entities_filtered{area=area,force="neutral"}) do
      if e.valid and (e.type=="tree" or e.type=="cliff" or e.type=="simple-entity" or e.type=="resource") then
        count(fixture.cleared,e.name)
        e.destroy()
      end
    end
    local function building(name,x,y)
      local e=assert(s.create_entity{name=name,position={x,y},force="player"}, "Outpost placement failed: "..name)
      fixture.placed[#fixture.placed+1]={name=name,position=point(e.position),unit=e.unit_number}
      return e
    end
    local function put(e,name,amount)
      assert(e.insert{name=name,count=amount}==amount,"Fixture inventory rejected "..name)
    end
    local gun=building("gun-turret",p.x,p.y)
    put(gun,"firearm-magazine",20)
    building("radar",p.x+4.5,p.y+3.5)
    building("solar-panel",p.x-4.5,p.y+3.5)
    building("medium-electric-pole",p.x+0.5,p.y+3.5)
    for _,offset in ipairs({-4,4}) do
      local furnace=building("stone-furnace",p.x+offset,p.y-4)
      put(furnace,"coal",30)
      put(furnace,"iron-ore",50)
    end
    local drill_x,drill_y=p.x-4,p.y
    for x=drill_x-1,drill_x do
      for y=drill_y-1,drill_y do
        assert(s.create_entity{name="iron-ore",position={x+.5,y+.5},amount=3000})
      end
    end
    local drill=building("burner-mining-drill",drill_x,drill_y)
    put(drill,"coal",40)
    local drop=drill.drop_position
    building("wooden-chest",math.floor(drop.x)+.5,math.floor(drop.y)+.5)
    s.pollute(n.position,fixture.pollution_at_nest_added)
    return fixture
  end

  local buildings
  local function inventory(s)
    if not buildings then
      buildings={}
      for name,p in pairs(prototypes.entity) do if p.is_building then buildings[#buildings+1]=name end end
      table.sort(buildings)
    end
    return {player_structures=s.count_entities_filtered{force="player",name=buildings},
      enemy_units=s.count_entities_filtered{force="enemy",type="unit"},
      enemy_nests=s.count_entities_filtered{force="enemy",type="unit-spawner"},
      peaceful=s.peaceful_mode,no_enemies=s.no_enemies_mode,total_pollution=s.get_total_pollution(),
      evolution=game.forces.enemy.get_evolution_factor(s)}
  end

  local function director()
    if not (remote.interfaces["factorio-enemy-director"] or {}).status then return nil end
    local state=remote.call("factorio-enemy-director","status")
    return {status=state.status,difficulty=state.difficulty,roles=state.host and state.host.roles,
      credits=state.credits,operations=state.operation_count,units_committed=state.units_committed,
      decisions=state.decision_counts,reference=state.reference,
      paid_objective_hits=state.combat and state.combat.paid_objective_hits,funnel=state.funnel,assaults=state.assaults}
  end

  local function recording(e)
    local r=storage.paired_campaign
    return r and r.start_tick and e.tick>=r.start_tick and e.tick<r.end_tick and r
  end

  add_handler(defines.events.on_entity_damaged,function(e)
    local r=recording(e)
    local target=e.entity
    if not r or not target.valid or target.surface.name~="nauvis" or target.force.name~="player" or
       not target.prototype.is_building or not e.force or e.force.name~="enemy" or e.final_damage_amount<=0 then return end
    local h=r.combat
    h.enemy_structure_hits=h.enemy_structure_hits+1
    h.enemy_structure_damage=h.enemy_structure_damage+e.final_damage_amount
    count(h.enemy_structure_damage_by_name,target.name,e.final_damage_amount)
    h.first_enemy_structure_hit_tick=h.first_enemy_structure_hit_tick or e.tick
  end)

  add_handler(defines.events.on_entity_died,function(e)
    local r=recording(e)
    local target=e.entity
    if not r or not target.valid or target.surface.name~="nauvis" then return end
    local h=r.combat
    if target.force.name=="enemy" and target.type=="unit" then
      h.enemy_units_lost=h.enemy_units_lost+1
      if e.force and e.force.name=="player" then
        h.enemy_units_killed_by_player=h.enemy_units_killed_by_player+1
        count(h.player_kills_by_unit,target.name)
      end
    elseif target.force.name=="enemy" and target.type=="unit-spawner" then
      h.enemy_nests_lost=h.enemy_nests_lost+1
    elseif target.force.name=="player" and target.prototype.is_building and e.force and e.force.name=="enemy" then
      h.player_structures_destroyed=h.player_structures_destroyed+1
      count(h.destroyed_by_name,target.name)
    end
  end)

  add_handler(defines.events.on_tick,function(e)
    local s=game.surfaces.nauvis
    if paired_prepare_only then
      if not storage.paired_preparation then
        local prep=paired_fixture and prepare(s) or {kind="unchanged supplied world",tick=e.tick}
        storage.paired_preparation=prep
        helpers.write_file("paired-prepared.json",helpers.table_to_json(prep),false,0)
        game.tick_paused=true
      end
      return
    end
    local r=storage.paired_campaign
    if not r then
      assert(not paired_fixture or storage.paired_preparation, "Prepared outpost missing from paired input")
      r={start_tick=e.tick,end_tick=e.tick+duration,window_ticks=duration,
        prepared=storage.paired_preparation,seed=s.map_gen_settings.seed,
        start_inventory=inventory(s),director_at_start=director(),active_mods=script.active_mods,
        combat={enemy_structure_hits=0,enemy_structure_damage=0,enemy_units_lost=0,enemy_units_killed_by_player=0,
          player_structures_destroyed=0,enemy_nests_lost=0,destroyed_by_name={},player_kills_by_unit={},
          enemy_structure_damage_by_name={}}}
      storage.paired_campaign=r
    end
    if r.complete or (e.tick~=r.end_tick and (e.tick-r.start_tick)%600~=0) then return end
    r.elapsed_ticks=e.tick-r.start_tick
    r.ticks=r.elapsed_ticks
    r.complete=e.tick==r.end_tick
    r.tick=e.tick
    if paired_performance then r.game_speed=game.speed end
    r.director=director()
    if r.complete then
      r.end_inventory=inventory(s)
      r.end_funnel,r.end_assaults=r.director and r.director.funnel,r.director and r.director.assaults
    end
    helpers.write_file("paired-campaign.json",helpers.table_to_json(r),false,0)
  end)
end
