local active_mods=require('active-mods')
-- The companion and its GGUFs make every choice. This fixture creates two
-- independent encounters and observes synchronized choices, paid groups and
-- native distractions through the shipping read-only status interface.
local config=require('qa-config')
local function prep()
  local map=game.surfaces.nauvis
  map.request_to_generate_chunks({273,30},3)
  map.force_generate_chunk_requests()
  for _,e in pairs(map.find_entities_filtered{area={{193,-32},{353,94}}}) do e.destroy() end
  local tiles={}
  for x=194,352 do for y=-32,94 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  map.set_tiles(tiles)
  map.peaceful_mode=false
  storage.ledger={tactic={},operation={},invalid={}}
end
local function create(name,x,y,force,raised)
  return assert(game.surfaces.nauvis.create_entity{name=name,position={x,y},force=force,raise_built=raised or false},name)
end
local function start(tick,snap)
  local q={start=tick,guards={},fires={},n=(storage.total or 0)+1}
  storage.total=q.n
  storage.round=q
  local angle=(q.n%3-1)*2
  q.gun=create(config.full and q.n%2==0 and 'bob-gun-turret-2' or 'gun-turret',310,64,'player')
  q.patrol=game.surfaces.nauvis.create_unit_group{position={x=323,y=64},force='enemy'}
  q.key='fire:g'..q.patrol.unique_id
  q.patrol_units={}
  for i=1,2 do
    local u=create('behemoth-biter',322+i,63+i+angle,'enemy')
    u.health=u.max_health*(q.n%2==0 and .39 or .42)
    q.patrol.add_member(u)
    q.patrol_units[u.unit_number]=u
  end
  q.patrol.set_autonomous()
  q.gun.insert{name='firearm-magazine',count=6}
  q.nest=create('biter-spawner',231,0,'enemy',true)
  q.nest_id=q.nest.unit_number
  for i=1,5 do q.guards[i]=create('small-biter',224,-5+2*i,'enemy') end
  q.attacker=create('character',240,angle,'player')
  q.aggressor=q.attacker.unit_number
  q.tactic_before=snap.turret_reaction.applied or 0
  q.op_before=((snap.decision_counts or {}).operation or {}).applied or 0
  -- Exactly the same source and two positive, distinct damage events as in
  -- the shipped single-incident nest defence regression.
  q.nest.damage(7,game.forces.player,'physical',q.attacker)
  q.nest.damage(11,game.forces.player,'physical',q.attacker)
end
local function remove(e) if e and e.valid then e.destroy() end end
local function cleanup(q)
  remove(q.gun);remove(q.attacker);remove(q.nest)
  for _,u in ipairs(q.guards) do remove(u) end
  for _,u in pairs(q.patrol_units) do remove(u) end
  remove(q.patrol)
end
script.on_event(defines.events.on_entity_damaged,function(e)
  local q=storage.round
  if not q or e.final_damage_amount<=0 then return end
  if e.cause==q.gun and q.patrol_units[e.entity.unit_number] then
    q.first_gun_hit=q.first_gun_hit or e.tick
    -- Factorio can disband its own patrol before the first shot. Correlate
    -- either lifecycle against the specific physically hit test animal.
    local ai=e.entity.commandable
    local group=ai and ai.parent_group
    local key
    if group and not group.is_script_driven then key='fire:g'..group.unique_id
    elseif ai and not group then
      local p=e.entity.position
      key='fire:'..(ai.spawner and 'n'..ai.spawner.unit_number or 'loose')..':'..math.floor(p.x/16)..':'..math.floor(p.y/16)
    end
    if key and not q.fires[key] then q.fires[key]={tick=e.tick,unit=e.entity} end
  end
  if e.cause==q.attacker and e.entity==q.nest then q.first_alarm=q.first_alarm or e.tick end
end)
local function add(role,q,row,trigger,proof)
  local l=storage.ledger[role]
  if not trigger or row.observed<trigger or row.tick<row.observed then return end
  l[#l+1]={n=q.n,issued=row.observed,applied=row.tick,trigger=trigger,choice=row.chosen,
    offered=row.options,request_ticks=row.tick-row.observed,event_ticks=row.tick-trigger,proof=proof}
  q[role]=true
end
local function sample(q,snap)
  for _,r in ipairs(snap.recent_decisions or {}) do
    if r.event=='choice' and r.tick>=q.start then
      local fire=q.fires[r.group]
      if not q.tactic and r.role=='tactic' and fire and snap.turret_reaction.applied>q.tactic_before and
          q.first_gun_hit and q.gun.valid and q.gun.damage_dealt>0 then
        local proof
        local carrier=fire.unit.valid and fire.unit.commandable
        if r.chosen=='continue' and carrier and (not carrier.parent_group or not carrier.parent_group.is_script_driven) then
          proof='native order retained'
        elseif r.chosen=='withdraw' or r.chosen=='leave-impact' then
          for _,u in pairs(q.patrol_units) do
            local cmd=u.valid and u.commandable.distraction_command
            if cmd and cmd.type==defines.command.go_to_location then proof='native withdrawal' end
          end
        elseif r.chosen=='strike' then
          for _,u in pairs(q.patrol_units) do
            local cmd=u.valid and u.commandable.distraction_command
            if cmd and cmd.target==q.gun then proof='native counterstrike' end
          end
        end
        if proof then add('tactic',q,r,fire.tick,proof) end
      elseif not q.operation and r.role=='operation' and r.group=='front' and
          ((snap.decision_counts or {}).operation or {}).applied and snap.decision_counts.operation.applied>q.op_before then
        local offered=false
        for _,v in ipairs(r.options or {}) do
          if v=='defend:'..q.nest_id..':'..q.aggressor then offered=true end
        end
        if offered then
          if r.chosen=='wait' then add('operation',q,r,q.first_alarm,'reserve held')
          else
            for _,op in ipairs(snap.combat.operations) do
              if op.started==r.tick and op.target_id==q.aggressor and op.phase=='defend' and op.committed>0 then
                add('operation',q,r,q.first_alarm,'paid '..op.committed..' defenders')
              end
            end
          end
        end
      end
    end
  end
end
local function result(phase,snap,message)
  helpers.write_file('engine-model.json',helpers.table_to_json{phase=phase,error=message,scene='endurance',active_mods=active_mods(),
    rounds=storage.total,ledger=storage.ledger,counters=snap.decision_counts,role_turret=snap.turret_reaction},false,0)
end
script.on_event(defines.events.on_tick,function(e)
  if storage.finished then return end
  if not storage.round and e.tick%60~=58 then return end
  local snap=remote.call('factorio-enemy-director','status')
  if snap.status~='ready' then return end
  if not storage.ledger then prep() end
  local q=storage.round
  if not q then
    if e.tick<(storage.next or 0) then return end
    game.speed=1
    start(e.tick,snap)
    return
  end
  sample(q,snap)
  if q.tactic and q.operation or e.tick-q.start>=270 then
    if not q.tactic or not q.operation then
      local l=storage.ledger.invalid
      l[#l+1]={n=q.n,start=q.start,gun=q.first_gun_hit,alarm=q.first_alarm,
        missing_tactic=not q.tactic,missing_operation=not q.operation,credits=snap.credits,recent=snap.recent_decisions}
    end
    cleanup(q)
    storage.round=nil
    result('running',snap)
    if #storage.ledger.operation>=config.samples and #storage.ledger.tactic>=config.samples then
      result('complete',snap)
      storage.finished=true
      game.server_save('engine-model-proof')
    elseif q.n>=config.samples+12 then
      result('failed',snap,'insufficient physically confirmed decisions')
      storage.finished=true
    else
      storage.next=e.tick+300
      -- No measured encounter remains. Finish its contractual cooldown and
      -- restore 60 UPS before constructing the next physical incident.
      game.speed=8
    end
  end
end)
