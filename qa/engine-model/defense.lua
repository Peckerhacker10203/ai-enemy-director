local active_mods=require('active-mods')
-- Private live-host regression: the model chooses from a real alarm. Count a
-- hit only if the paid group that received that choice delivered it.
local function status() return remote.call("factorio-enemy-director","status") end
local neighbor=require('qa-config').neighbor_defense

local function attack(nest,tick)
  local attacker=assert(nest.surface.create_entity{name="character",position={247,0},force="player"})
  storage.attacker,storage.started=attacker,tick
  nest.damage(7,game.forces.player,"physical",attacker)
  nest.damage(11,game.forces.player,"physical",attacker)
end

local function setup(s,tick)
  s.request_to_generate_chunks({240,0},3)
  s.force_generate_chunk_requests()
  s.peaceful_mode=false
  for _,e in pairs(s.find_entities_filtered{area={{195,-40},{285,40}}}) do e.destroy() end
  local tiles={}
  for x=200,280 do for y=-32,32 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles)
  local nest=assert(s.create_entity{name="biter-spawner",position={240,0},force="enemy",raise_built=true})
  storage.nest=nest
  if neighbor then
    storage.donor=assert(s.create_entity{name="biter-spawner",position={271,0},force="enemy",raise_built=true})
    storage.donor_units={}
    s.peaceful_mode=true
    game.forces.enemy.set_evolution_factor(.6,s)
    game.speed=4
  else
    for i=1,5 do assert(s.create_entity{name="small-biter",position={233,-5+2*i},force="enemy"}) end
    attack(nest,tick)
  end
end

-- Keep the initial garrisons reproducible while awaiting a free model choice.
script.on_event(defines.events.on_entity_spawned,function(event)
  if neighbor and not storage.order then
    if event.spawner==storage.nest and storage.nest then event.entity.destroy()
    elseif event.spawner==storage.donor and storage.donor then storage.donor_units[event.entity.unit_number]=event.entity end
  end
end)

script.on_event(defines.events.on_entity_damaged,function(event)
  if event.entity~=storage.attacker or not storage.order then return end
  local cause=event.cause
  local command=cause and cause.valid and cause.type=="unit" and cause.commandable
  local group=command and command.parent_group
  if group and group.unique_id==storage.order.id and event.final_damage_amount>0 then
    storage.hit={tick=event.tick,group=group.unique_id,damage=event.final_damage_amount,unit=cause.unit_number,
      donor_member=neighbor and storage.donor_units[cause.unit_number]~=nil or nil}
  end
end)

script.on_event(defines.events.on_tick,function(event)
  if storage.finished then return end
  local snap=status()
  if not storage.started then
    if not storage.nest and snap.status=="ready" and event.tick%60==58 then setup(game.surfaces.nauvis,event.tick)
    elseif neighbor and storage.donor and #storage.donor.units>=5 and event.tick%60==58 then
      local s=storage.nest.surface
      for index,u in ipairs(storage.donor.units) do
        assert(u.commandable.spawner==storage.donor and u.teleport({278,-9+2*index}))
        storage.donor_units[u.unit_number]=u
      end
      storage.native_guards=#storage.donor.units
      storage.local_count=s.count_entities_filtered{position=storage.nest.position,radius=20,type='unit',force='enemy'}
      assert(storage.local_count==0,'Expected no local units before relief trial')
      s.peaceful_mode=false
      game.speed=1
      attack(storage.nest,event.tick)
    elseif neighbor and storage.donor and event.tick%600==0 then
      log('ED-RELIEF-BIRTHS tick='..event.tick..' native='..#storage.donor.units)
    end
    return
  end
  for _,row in ipairs(snap.recent_decisions or {}) do
    if neighbor and row.event=='choice' and row.role=='operation' and row.tick>=storage.started and
        (not storage.last_trace or row.tick>storage.last_trace) then
      storage.last_trace=row.tick
      log('ED-RELIEF-CHOICE '..helpers.table_to_json{chosen=row.chosen,options=row.options,tick=row.tick})
    end
    if row.event=="choice" and row.role=="operation" and row.tick>=storage.started and
      (row.chosen:match("^defend:") or row.chosen:match("^screen:") or row.chosen:match("^relieve:")) then
      storage.choice={id=row.chosen,options=row.options,tick=row.tick}
    end
  end
  if neighbor and not storage.order and event.tick%60==59 and event.tick-storage.started<370 then
    local roster={}
    for id,u in pairs(storage.donor_units) do
      if u.valid then
        local a=u.commandable
        roster[#roster+1]={id=id,x=u.position.x,y=u.position.y,command=a.command and a.command.type,
          distracted=a.distraction_command and a.distraction_command.type,group=a.parent_group and a.parent_group.unique_id}
      end
    end
    log('ED-RELIEF-GARRISON '..helpers.table_to_json{tick=event.tick,roster=roster})
  end
  for _,op in ipairs(snap.combat.operations) do
    if not storage.order and op.phase=="defend" and storage.attacker.valid and op.target_id==storage.attacker.unit_number then
      storage.order={id=op.id,started=op.started,paid=op.committed}
      if neighbor then
        local sent,kept=0,0
        for _,u in pairs(storage.donor_units) do
          if u.valid then
            local group=u.commandable.parent_group
            if group and group.unique_id==op.id then sent=sent+1
            elseif not group then kept=kept+1 end
          end
        end
        local at_dispatch=0
        for _,u in pairs(storage.nest.surface.find_entities_filtered{position=storage.nest.position,radius=20,type='unit',force='enemy'}) do
          if u.commandable.spawner~=storage.donor and not storage.donor_units[u.unit_number] then at_dispatch=at_dispatch+1 end
        end
        storage.relief={local_count=storage.local_count,local_at_dispatch=at_dispatch,sent=sent,kept=kept,native_guards=storage.native_guards,
          attacked_nest=storage.nest.unit_number,donor_nest=storage.donor.unit_number,attacker=op.target_id,
          credit_delta=storage.credits-snap.credits,spent_delta=snap.units_committed-storage.spent,
          expected=('relieve:%s:%s:%s'):format(storage.nest.unit_number,storage.donor.unit_number,op.target_id)}
      end
    end
  end
  if storage.hit and storage.choice then
    local report={phase="complete",active_mods=active_mods(),choice=storage.choice,order=storage.order,hit=storage.hit,
      alarms=snap.combat.alarms,relief=storage.relief}
    helpers.write_file("engine-model.json",helpers.table_to_json(report),false,0)
    storage.finished=true
    game.server_save("engine-model-proof")
    return
  end
  storage.credits,storage.spent=snap.credits,snap.units_committed
  if event.tick-storage.started>=1800 then
    helpers.write_file('engine-model.json',helpers.table_to_json{phase='failed',
      error='No paid model-selected defense group hit the observed aggressor within 1800 ticks',
      native_guards=storage.native_guards,local_count=storage.local_count,alarms=snap.combat.alarms,
      choice=storage.choice,order=storage.order},false,0)
    storage.finished=true
  end
end)
