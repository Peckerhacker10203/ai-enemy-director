-- Private observer for a supplied world. No entities are added in natural mode.
local cfg=require('qa-config')
local mass=cfg.mass and require('megabase-mass')
if mass then script.on_nth_tick(1,function(e) mass.tick(cfg,e.tick) end) end
local function inventory(s)
  local result={peaceful=s.peaceful_mode,no_enemies=s.no_enemies_mode}
  for _,kind in ipairs{'unit-spawner','ammo-turret','fluid-turret','electric-turret','assembling-machine','radar'} do
    result[kind]=s.count_entities_filtered{type=kind,force=kind=='unit-spawner' and 'enemy' or 'player'}
  end
  return result
end
local function point(p) return {x=p.x,y=p.y} end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

-- Test-only ground truth, never exported to either decision model.
local function artillery_at(surface,position)
  local guns=surface.find_entities_filtered{type={'artillery-turret','artillery-wagon'},force='player',limit=2048}
  local result={examined=#guns,saturated=#guns==2048,in_nominal_range=0,loaded_auto_stationary=0,wagons=0}
  for _,gun in ipairs(guns) do
    local params
    for _,weapon in pairs(gun.prototype.guns or {}) do params=weapon.attack_parameters;break end
    if params then
      local range=params.range*(1+gun.force.artillery_range_modifier)*gun.quality.range_multiplier
      local d=distance(gun.position,position)
      if d>= (params.min_range or 0) and d<=range then
        local wagon=gun.type=='artillery-wagon'
        local ammo=gun.get_inventory(wagon and defines.inventory.artillery_wagon_ammo or defines.inventory.artillery_turret_ammo)
        local ready=gun.artillery_auto_targeting and (not wagon or gun.speed==0) and ammo and not ammo.is_empty()
        result.in_nominal_range=result.in_nominal_range+1
        if wagon then result.wagons=result.wagons+1 end
        if ready then result.loaded_auto_stationary=result.loaded_auto_stationary+1 end
        if not result.nearest or d<result.nearest.distance then
          result.nearest={name=gun.name,distance=d,nominal_range=range,ready=ready or false}
        end
      end
    end
  end
  return result
end

local function encounter(s)
  s.peaceful_mode=false
  local machines=s.find_entities_filtered{type={'assembling-machine','furnace','mining-drill'},force='player',limit=256}
  local best
  local defenses={'ammo-turret','fluid-turret','electric-turret','artillery-turret'}
  for _,machine in ipairs(machines) do
    for _,delta in ipairs{{26,0},{-26,0},{0,26},{0,-26}} do
      local anchor={machine.position.x+delta[1],machine.position.y+delta[2]}
      local p=s.find_non_colliding_position('biter-spawner',anchor,8,1)
      if p and (p.x-machine.position.x)^2+(p.y-machine.position.y)^2<=34^2 then
        local guns=s.count_entities_filtered{position=p,radius=42,type=defenses,force='player',limit=32}
        if not best or guns<best.guns then best={position=p,machine=machine,guns=guns} end
      end
      if best and best.guns==0 then break end
    end
    if best and best.guns==0 then break end
  end
  if best then
    local nest=s.create_entity{name='biter-spawner',position=best.position,force='enemy',raise_built=true}
    if nest then
      local units={}
      for i=1,48 do
        local name=i%2==0 and 'medium-biter' or 'medium-spitter'
        local free=s.find_non_colliding_position(name,best.position,14,.5)
        local animal=free and s.create_entity{name=name,position=free,force='enemy'}
        if animal then units[#units+1]=animal end
      end
      storage.added_nest,storage.test_machine,storage.test_units=nest,best.machine,units
      return {animals_added=#units,nest_added=1,nearby_existing_machine=best.machine.name,nearby_defenses=best.guns,
        nest_id=nest.unit_number,nest_position=point(nest.position),machine_id=best.machine.unit_number,
        machine_position=point(best.machine.position),placed_tick=game.tick,artillery=artillery_at(s,nest.position),
        samples={},windows={}}
    end
  end
  error('Could not place the encounter near an existing production building')
end
local function field_contact(s)
  local best
  local species=cfg.ranged and 'behemoth-spitter' or 'behemoth-biter'
  for _,gun in ipairs(s.find_entities_filtered{force='player',type='electric-turret',limit=256}) do
    if gun.active and gun.energy>0 then
      for _,dx in ipairs{13,-13} do
        local p=s.find_non_colliding_position(species,{gun.position.x+dx,gun.position.y},4,1)
        if p then
          local nearby=s.count_entities_filtered{position=p,radius=28,force='player',
            type={'ammo-turret','electric-turret','fluid-turret'},limit=32}
          if not best or nearby<best.nearby then best={gun=gun,position=p,nearby=nearby} end
        end
      end
      if best and best.nearby==1 then break end
    end
  end
  assert(best,'No existing powered turret with accessible ground')
  local group=assert(s.create_unit_group{position=best.position,force='enemy'})
  local count=0
  for _=1,8 do
    local p=s.find_non_colliding_position(species,best.position,5,.5)
    local u=p and s.create_entity{name=species,position=p,force='enemy'}
    if u then group.add_member(u);count=count+1 end
  end
  assert(count>0)
  group.set_autonomous()
  return {group='fire:g'..group.unique_id,animals_added=count,species=species,turret=best.gun.name,nearby_defenses=best.nearby}
end

local function source(entity)
  if entity and entity.valid then return {name=entity.name,type=entity.type,force=entity.force.name} end
end

local function witnessed(event,death)
  local report=storage.encounter
  if not report or not report.nest_id then return end
  local id=event.entity.unit_number
  local which=id==report.nest_id and 'nest' or id==report.machine_id and 'machine'
  if not which then return end
  local key=which..(death and '_death' or '_last_hit')
  report[key]={tick=event.tick,cause=source(event.cause),force=event.force and event.force.name,
    damage_type=event.damage_type and event.damage_type.name}
  if not death then
    report[key].source=source(event.source)
    report[key].damage,report[key].health=event.final_damage_amount,event.final_health
  end
end
script.on_event(defines.events.on_entity_died,function(e)
  if mass then mass.event(e,true) else witnessed(e,true) end
end)

-- Track just the 48 seeded vanilla animals. The host does not expose private
-- pledges, garrisons or registry windows. This count is an upper bound.
local function encounter_sample(report,state,tick)
  local nest=storage.added_nest
  local machine=storage.test_machine
  local sample={tick=tick,fronts=state.active_fronts,credits=state.credits,
    nest_alive=nest.valid,machine_alive=machine.valid,alive=0,near=0,eligible_upper=0,commands={}}
  for _,u in ipairs(storage.test_units) do
    if u.valid then
      sample.alive=sample.alive+1
      if nest.valid and distance(u.position,nest.position)<=20 then
        sample.near=sample.near+1
        local ai=u.commandable
        local reason
        if not u.active or not ai or not u.ai_settings.join_attacks then reason='unavailable'
        elseif ai.parent_group then reason='group'
        elseif ai.spawner and ai.spawner~=nest then reason='other-home'
        elseif ai.distraction_command then reason='distracted'
        elseif not ai.command then reason='idle'
        else
          local cmd=ai.command
          if cmd.type==defines.command.compound and #cmd.commands==1 then cmd=cmd.commands[1] end
          local patrol=ai.spawner==nest and u.ai_settings.allow_try_return_to_spawner
            and cmd.type==defines.command.wander and cmd.radius==10 and not cmd.ticks_to_wait
          reason=patrol and 'native-idle' or 'command-'..cmd.type
        end
        sample.commands[reason]=(sample.commands[reason] or 0)+1
        if reason=='idle' or reason=='native-idle' then sample.eligible_upper=sample.eligible_upper+1 end
      end
    end
  end
  if #report.samples>=80 then table.remove(report.samples,2) end
  report.samples[#report.samples+1]=sample
  for _,row in ipairs(state.recent_decisions or {}) do
    if row.event=='departure' and row.chosen and (row.recruits or 0)>0 then
      local source,goal=row.chosen:match('^raid:(%d+):(%d+)$')
      if source and (tonumber(source)==report.nest_id or tonumber(goal)==report.machine_id) then
        report.raid={tick=row.tick,paid=row.recruits,group=row.group,choice=row.chosen}
      end
    end
    if row.event=='choice' and row.role=='operation' and row.tick>(report.last_window or -1) then
      local window={tick=row.tick,observed=row.observed,chosen=row.chosen,raid_options=0,nest_offered=false,machine_offered=false}
      for _,id in ipairs(row.options or {}) do
        local _,origin=id:match('^(%a+):(%d+):')
        if tonumber(origin)==report.nest_id then window.nest_offered=true end
        local goal=id:match('^raid:%d+:(%d+)$')
        if goal then
          window.raid_options=window.raid_options+1
          if tonumber(goal)==report.machine_id then window.machine_offered=true end
        end
      end
      if #report.windows>=64 then table.remove(report.windows,2) end
      report.windows[#report.windows+1]=window
      report.last_window=row.tick
    end
  end
end

script.on_event(defines.events.on_entity_damaged,function(e)
  if mass then mass.event(e,false) return end
  witnessed(e,false)
  local unit=e.cause
  if not (unit and unit.valid and unit.type=='unit' and unit.force==game.forces.enemy and
      e.entity.force==game.forces.player and e.final_damage_amount>0) then return end
  local group=unit.commandable and unit.commandable.parent_group
  if not group then return end
  local state=remote.call('factorio-enemy-director','status')
  for _,op in ipairs(state.combat and state.combat.operations or {}) do
    if op.id==group.unique_id then
      local hits=storage.hits or {}
      local name=e.entity.name
      hits[name]=(hits[name] or 0)+1
      storage.hits=hits
      return
    end
  end
end)
script.on_nth_tick(120,function(e)
  local s=game.surfaces.nauvis
  if not storage.start then
    storage.start=e.tick
    storage.map=inventory(s)
  end
  local state=remote.call('factorio-enemy-director','status')
  if cfg.encounter and not storage.encounter then storage.encounter=encounter(s) end
  if storage.encounter and storage.encounter.nest_id then encounter_sample(storage.encounter,state,e.tick) end
  if cfg.contact and state.status=='ready' and not storage.contact then storage.contact=field_contact(s) end
  if storage.contact and not storage.tactical_choice then
    for _,row in ipairs(state.recent_decisions or {}) do
      if row.event=='choice' and row.role=='tactic' and row.group==storage.contact.group then
        storage.tactical_choice={id=row.chosen,tick=row.tick,options=row.options}
      end
    end
  end
  local seen=storage.maximum or {fronts=0,physical=0,observed=0}
  seen.fronts=math.max(seen.fronts,state.active_fronts or 0)
  seen.observed=math.max(seen.observed,state.combat and state.combat.observed_structures or 0)
  for _,op in ipairs(state.combat and state.combat.operations or {}) do seen.physical=math.max(seen.physical,op.present or 0) end
  storage.maximum=seen
  helpers.write_file('megabase-live.json',helpers.table_to_json{ticks=e.tick-storage.start,status=state.status,
    map=storage.map,hit_events=storage.hits or {},difficulty=state.difficulty,encounter=storage.encounter,maximum=seen,paid=state.units_committed,operations=state.operation_count,
    roles=state.host and state.host.roles,decisions=state.decision_counts,
    raid_reviews=state.raid_reviews,corridor_counts=state.corridor_counts,paid_objective_hits=state.combat.paid_objective_hits,
    trace=state.recent_decisions,contact=storage.contact,tactical_choice=storage.tactical_choice,
    mass=storage.mass_state and storage.mass_state.report,
    turret_reaction=state.turret_reaction,added_nest_alive=storage.added_nest and storage.added_nest.valid,credits=state.credits},false,0)
end)
