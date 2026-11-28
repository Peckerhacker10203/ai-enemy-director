-- This companion mod creates the private scene and observes the production
-- director through its public status, real engine groups and UDP events.
local configuration=require('qa-config')
local function status() return remote.call('factorio-enemy-director','status') end
local function output() helpers.write_file('engine-model.json',helpers.table_to_json(storage.report),false,0) end
local centers=configuration.large and {0,320,640} or {0}

local function native_networks(s)
  storage.nests={}
  game.forces.enemy.set_evolution_factor(.8,s)
  if not configuration.normal_damage then
    -- The capacity fixture retains its three targets while all groups arrive.
    for _,category in ipairs{'melee','biological'} do game.forces.enemy.set_ammo_damage_modifier(category,-.99) end
  end
  for _,x in ipairs(centers) do
    s.request_to_generate_chunks({x,0},3)
    s.force_generate_chunk_requests()
    local tiles={}
    for _,entity in ipairs(s.find_entities_filtered{area={{x-55,-55},{x+55,55}}}) do entity.destroy() end
    for dx=-55,55 do for dy=-55,55 do tiles[#tiles+1]={name='grass-1',position={x+dx,dy}} end end
    s.set_tiles(tiles)
    for i=-3,2 do for j=-3,2 do
      local name=(i+j)%2==0 and 'biter-spawner' or 'spitter-spawner'
      storage.nests[#storage.nests+1]=assert(s.create_entity{name=name,force='enemy',
        position={x+(i+.5)*13,(j+.5)*13}})
    end end
  end
  -- Register all three neighborhoods in turn so that the ordinary four-origin
  -- observation window can see each. The model is free to scout or hold.
  for at=1,36 do for area=1,#centers do
    script.raise_script_built{entity=storage.nests[(area-1)*36+at]}
  end end
end
local function small_scene(s)
  s.request_to_generate_chunks({0,0},3)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{-64,-64},{64,64}}}) do
    if e.type~='character' then e.destroy() end
  end
  local ground={}
  for y=-40,40 do for x=-40,50 do ground[#ground+1]={name='grass-1',position={x,y}} end end
  s.set_tiles(ground)
  storage.nests={}
  -- Focus constrains competing raids originating in its own sector. Put
  -- all three origin nests in that sector when measuring this narrow case.
  local positions=configuration.shared_sector and {{2,2},{3,16},{16,4}} or {{0,0},{-8,-12},{-8,12}}
  for _,p in ipairs(positions) do
    local nest=assert(s.create_entity{name='biter-spawner',position=p,force='enemy',raise_built=true})
    storage.nests[#storage.nests+1]=nest
  end
end
local function replenish(s)
  for _,nest in ipairs(storage.nests) do
    local n=s.count_entities_filtered{type='unit',position=nest.position,radius=10,force='enemy'}
    for i=n+1,32 do
      local name=i%2==0 and 'small-spitter' or 'small-biter'
      local position=s.find_non_colliding_position(name,nest.position,10,0.5)
      if position then s.create_entity{name=name,force='enemy',position=position} end
    end
  end
end
local function setup(s)
  storage.report={phase='connecting',choices={},commands={},departures={},joint_peaks={},injuries={},ticks_per_second=60}
  storage.report.battle_ledger={}
  storage.member_groups={}
  storage.joint_recruits={}
  storage.target_health={}
  storage.last_group_hit={}
  storage.seen={}
  s.peaceful_mode=false
  if configuration.large then native_networks(s) else small_scene(s);replenish(s) end
  game.map_settings.enemy_expansion.enabled=false
  game.speed=1
  output()
end
local function goals(s)
  -- The brief obstacle gives the tactical model a real alternate approach.
  storage.radars={}
  storage.target_area={}
  local locations=configuration.large and {{0,0},{320,0},{640,0}} or {{31,0},{29,13}}
  for i,p in ipairs(locations) do
    -- Keep the same sparse native nesting grounds in either layout.
    -- Four separate walled stations allow every nest to see a real objective.
    local stations=configuration.fortified and {{-13,-13},{13,-13},{-13,13},{13,13}} or {{0,0}}
    for _,offset in ipairs(stations) do
      local x,y=p[1]+offset[1],p[2]+offset[2]
      local target=assert(s.create_entity{name='radar',force='player',position={x,y}})
      storage.radars[#storage.radars+1]=target
      storage.target_area[target.unit_number]=i
      if configuration.fortified then
        for dx=-3,3 do for dy=-3,3 do
          if math.max(math.abs(dx),math.abs(dy))==3 then
            local wall=assert(s.create_entity{name='stone-wall',position={x+dx,y+dy},force='player'})
            storage.target_area[wall.unit_number]=i
          end
        end end
      end
    end
  end
  if not configuration.large then
    local x=configuration.shared_sector and 22 or 14
    for y=-2,2 do s.create_entity{name='stone-wall',force='player',position={x,y}} end
  end
  for _,nest in ipairs(storage.nests) do script.raise_script_built{entity=nest} end
end
script.on_event(defines.events.on_udp_packet_received,function(e)
  local r=storage.report
  if not r or e.player_index~=0 or e.source_port~=configuration.port then return end
  local message=helpers.json_to_table(e.payload)
  if r.phase~='live' then
    if r.phase=='preparing' and message and message.kind=='choice' then
      r.preparation_replies=(r.preparation_replies or 0)+1
    end
    return
  end
  if message and message.kind=='choice' and not storage.seen[message.request] then
    log('ED-MODEL-TICK '..e.tick)
    storage.seen[message.request]=true
    r.choices[#r.choices+1]={request=message.request,role=message.role,group=message.group,option=message.option,
      issued=message.tick,received=e.tick,expires=message.expires}
  end
end)
script.on_event(defines.events.on_entity_damaged,function(e)
  local r=storage.report
  if not r or r.phase~='live' or e.final_damage_amount<=0 then return end
  local u=e.cause
  local group=u and u.valid and u.type=='unit' and u.commandable and u.commandable.parent_group
  local target=e.entity
  local damage=e.final_damage_amount
  local key=target.unit_number and tostring(target.unit_number)
  if configuration.normal_damage and target.force==game.forces.player and key then
    -- The test places full-health structures and never repairs them in this mode.
    -- Account for native hits too, so an overkill or a different last attacker
    -- cannot increase the Director's damage or destruction counters.
    local previous=storage.target_health[key] or target.max_health
    damage=math.min(previous,damage)
    storage.target_health[key]=math.max(0,e.final_health)
    storage.last_group_hit[key]=nil
  end
  if not group then return end
  if configuration.normal_damage and target.force==game.forces.player and target.unit_number then
    local group_key=tostring(group.unique_id)
    local row=r.battle_ledger[group_key]
    if not row then
      for _,op in ipairs(status().combat.operations) do
        if op.id==group.unique_id then
          row={damage=0,targets={},destroyed=0,losses=0}
          r.battle_ledger[group_key]=row
          break
        end
      end
    end
    if row then
      row.damage=row.damage+damage
      row.targets[key]=(row.targets[key] or 0)+damage
      storage.last_group_hit[key]={tick=e.tick,group=group_key}
    end
  end
  r.first_hits=r.first_hits or {}
  local id=tostring(group.unique_id)
  if #r.injuries>=16 and r.first_hits[id] then return end
  local cmd=group.command
  local direct=cmd and cmd.type==defines.command.attack and cmd.target==target
  -- A paid spitter's projectile can hit its assigned radar after a tactical
  -- command has changed. Verify the actual firing member against the original
  -- group roster and target instead of inferring its shot from the current order.
  local committed=storage.joint_recruits[id]
  if (committed and committed.goal==target.unit_number and committed.members[u.unit_number]) or
      (not configuration.joint and direct) then
    for _,op in ipairs(status().combat.operations) do
      if op.id==group.unique_id and e.entity.unit_number==op.base_target_id then
        r.injuries[#r.injuries+1]={tick=e.tick,group=op.id,member=u.unit_number,target=e.entity.unit_number,
          target_name=e.entity.name,damage=damage,remaining=e.final_health,direct_order=direct==true}
        r.first_hits[id]=r.first_hits[id] or e.tick
        break
      end
    end
  end
end)
script.on_event(defines.events.on_entity_died,function(e)
  local r=storage.report
  local id=e.entity.unit_number
  if not configuration.normal_damage or not r or r.phase~='live' or not id then return end
  local group=storage.member_groups[id]
  if group then
    local row=r.battle_ledger[group]
    if row then row.losses=row.losses+1 end
    storage.member_groups[id]=nil
  elseif e.entity.force==game.forces.player then
    local hit=(storage.last_group_hit or {})[tostring(id)]
    if hit and hit.tick==e.tick then
      local row=r.battle_ledger[hit.group]
      row.destroyed=row.destroyed+1
    end
  end
end)
local function verify_smart_ownership(r,g)
  if not script.active_mods['smart-enemy-ai'] or r.smart_ownership or not g.command then return end
  local paid
  for _,departure in ipairs(r.departures) do
    if departure.group==tostring(g.unique_id) and departure.recruits>0 then paid=departure.recruits;break end
  end
  if not paid then return end
  local member=g.members[1]
  if not member then return end
  local surface=g.surface
  local pos=assert(surface.find_non_colliding_position('small-biter',{84,62},12,1))
  local unclaimed=assert(surface.create_entity{name='small-biter',force='enemy',position=pos})
  local control=assert(surface.create_unit_group{force='enemy',position=pos})
  control.add_member(unclaimed)
  local destination={x=84,y=56}
  local squad=assert(remote.call('smart-enemy-ai','test_squad_from_group',control,destination))
  local before=g.command
  local accepted=remote.call('smart-enemy-ai','test_squad_from_group',g,destination)
  assert(not accepted and member.valid and member.commandable.parent_group==g)
  local after=g.command
  assert(after and after.type==before.type and before.target==after.target)
  if before.destination then
    assert(after.destination and before.destination.x==after.destination.x and before.destination.y==after.destination.y)
  end
  local active={}
  for name,version in pairs(script.active_mods) do active[name]=version end
  r.smart_ownership={tick=game.tick,active=active,control_group=control.unique_id,control_squad=squad,
    group=tostring(g.unique_id),recruits=paid,retained_member=member.unit_number,command=after.type,declined=true}
end
local function record(r,s,tick)
  for _,trace in ipairs(s.recent_decisions or {}) do
    if trace.event=='choice' then
      if configuration.console_reply and game.is_multiplayer() and trace.observed>=r.ready then
        -- The legacy server delivers replies as synchronized console commands.
        -- Only the Director's own trace proves that a reply was consumed.
        local key=table.concat({'console',trace.role,trace.group,trace.observed},'/')
        if not storage.seen[key] then
          storage.seen[key]=true
          r.choices[#r.choices+1]={request=key,role=trace.role,group=trace.group,
            option=trace.chosen,issued=trace.observed}
        end
      end
      for _,choice in ipairs(r.choices) do
        if choice.group==trace.group and choice.role==trace.role and choice.issued==trace.observed and choice.option==trace.chosen then
          choice.taken=trace.tick
          choice.options=trace.options
          choice.sector=trace.sector
          choice.order=trace.order
        end
      end
    elseif trace.event=='departure' then
      local key='departure/'..trace.group..'/'..trace.tick
      if not storage.seen[key] and trace.tick>=r.ready then
        storage.seen[key]=true
        r.departures[#r.departures+1]={group=trace.group,tick=trace.tick,recruits=trace.recruits}
      end
    end
  end
  local unique={}
  for _,x in ipairs(centers) do
    for _,u in ipairs(game.surfaces.nauvis.find_entities_filtered{area={{x-64,-64},{x+64,64}},type='unit',force='enemy',limit=500}) do
      local g=u.commandable and u.commandable.parent_group
      if g then unique[g.unique_id]=g end
    end
  end
  local full,animals,attackers,ids,goals,areas=0,0,0,{},{},{}
  local orders={}
  for _,op in ipairs(s.combat.operations) do
    local g=unique[op.id]
    local cmd=g and g.command
    if g then
      verify_smart_ownership(r,g)
      if configuration.normal_damage then
        local id=tostring(op.id)
        r.battle_ledger[id]=r.battle_ledger[id] or {damage=0,targets={},destroyed=0,losses=0}
        for _,u in ipairs(g.members) do
          if u.valid then storage.member_groups[u.unit_number]=id end
        end
      end
      local area=storage.target_area[op.base_target_id]
      local id=tostring(op.id)
      if op.joint_order and not storage.joint_recruits[id] and #g.members==op.committed and op.present==op.committed then
        local members={}
        for _,u in ipairs(g.members) do
          if u.valid and u.commandable.parent_group==g then members[u.unit_number]=true end
        end
        storage.joint_recruits[id]={goal=op.base_target_id,members=members}
      end
      if configuration.large and not storage.decoy and area and op.phase=='objective' and
          ((r.peak_full_fronts or 0)==3 or tick-r.ready>=3000) then
        local surface=g.surface
        local p=surface.find_non_colliding_position('radar',{x=centers[area],y=14},8,1)
        local decoy=p and surface.create_entity{name='radar',position=p,force='player'}
        if decoy then
          storage.decoy=decoy
          storage.radars[#storage.radars+1]=decoy
          storage.target_area[decoy.unit_number]=area
        end
      end
      local count
      if configuration.large then
        count=0
        for _,u in ipairs(g.members) do
          if u.valid and not ids[u.unit_number] and u.commandable and u.commandable.parent_group==g then
            count=count+1
            ids[u.unit_number]=true
          end
        end
        attackers=attackers+math.min(op.present,count)
        if area and not areas[area] and op.committed==60 and op.present==60 and count==60 then
          areas[area]=true
          goals[op.base_target_id]=true
          full=full+1
          animals=animals+count
        end
        if op.joint_order and area then
          local row=orders[op.joint_order] or {areas={},fronts=0,animals=0}
          if not row.areas[area] and count>0 then
            row.areas[area]=true
            row.fronts=row.fronts+1
            row.animals=row.animals+math.min(count,op.present)
          end
          orders[op.joint_order]=row
        end
        r.peak_front_size=math.max(r.peak_front_size or 0,math.min(op.present,count))
      end
      local key=op.id..'/'..op.generation..'/'..(cmd and cmd.type or 'waiting')
      if not storage.seen[key] then
        storage.seen[key]=true
        local p=cmd and cmd.destination
        local target=cmd and cmd.target
        r.commands[#r.commands+1]={tick=tick,id=op.id,started=op.started,phase=op.phase,generation=op.generation,
          members=#g.members,committed=op.committed,present=op.present,arrived=op.arrived,goal=op.base_target_id,
          command=cmd and cmd.type,order_tick=op.order_tick,choice=op.choice,
          joint_order=op.joint_order,target_area=area,physical=count,
          target=target and target.valid and target.unit_number,destination=p and {x=p.x,y=p.y}}
      end
    end
  end
  for order,row in pairs(orders) do
    local peak=r.joint_peaks[order]
    if not peak or row.animals>peak.animals then
      r.joint_peaks[order]={tick=tick,fronts=row.fronts,animals=row.animals}
    end
  end
  if configuration.large then r.peak_commanded=math.max(r.peak_commanded or 0,attackers) end
  if full>(r.peak_full_fronts or 0) then
    r.peak_full_fronts=full;r.peak_tick=tick;r.peak_full_animals=animals;r.peak_targets={}
    for id in pairs(goals) do r.peak_targets[#r.peak_targets+1]=id end
    table.sort(r.peak_targets)
    if full==3 and animals==180 and not storage.peak_saved then
      storage.peak_saved=true
      game.server_save('engine-model-180')
    end
  end
end
local function joint_fought(r)
  if not r.first_hits then return false end
  local orders={}
  for _,cmd in ipairs(r.commands) do
    if cmd.joint_order and r.first_hits[tostring(cmd.id)] and cmd.target_area then
      local areas=orders[cmd.joint_order] or {}
      areas[cmd.target_area]=true
      orders[cmd.joint_order]=areas
    end
  end
  for order,areas in pairs(orders) do
    if areas[1] and areas[2] and areas[3] and r.joint_peaks[order] and r.joint_peaks[order].animals==180 then
      return true
    end
  end
  return false
end
script.on_event(defines.events.on_tick,function(e)
  local surface=game.surfaces.nauvis
  if not storage.report then setup(surface) end
  local r=storage.report
  -- Exploration can earn a strategic plan before radar targets appear.
  -- Capture the Director's own consumption trace throughout the session.
  if configuration.brain and e.tick%15==0 then
    r.strategic_choices=r.strategic_choices or {}
    local snapshot=status()
    r.plan_counts=snapshot.decision_counts and snapshot.decision_counts.plan
    r.planner_status=snapshot.host and snapshot.host.brain_status
    r.planner_detail=snapshot.host and snapshot.host.brain_detail
    r.chain=r.chain or {}
    for _,choice in ipairs(snapshot.recent_decisions or {}) do
      if r.ready and choice.tick>=r.ready and choice.event~='choice' and choice.plan and #r.chain<100 then
        local key=table.concat({'chain',choice.event,choice.tick,choice.group or '',choice.order or ''},'/')
        if not storage.seen[key] then storage.seen[key]=true;r.chain[#r.chain+1]=choice end
      end
      if choice.event=='choice' and choice.role=='plan' and choice.tick>(r.last_plan_choice or -1) then
        r.strategic_choices[#r.strategic_choices+1]=choice
        r.last_plan_choice=choice.tick
      end
    end
  end
  if r.phase=='preparing' then
    if not configuration.large and e.tick%600==0 then replenish(surface) end
    local elapsed=e.tick-r.begin_preparation
    if elapsed>=36500 and (not configuration.large or (e.tick%120==0 and status().credits>=180) or elapsed>=108000) then
      game.speed=1
      local s=status()
      r.opening={tick=e.tick,credits=s.credits,credit_cap=s.credit_cap,active_units=s.active_units}
      goals(surface)
      if not configuration.large then replenish(surface) end
      r.phase='live';r.ready=e.tick
      log('ED-MODEL-TICK '..e.tick)
      output()
    end
    return
  end
  if r.phase=='connecting' and e.tick%15==0 then
    local s=status()
    if s.host and s.host.roles.tactic=='ready' and s.host.roles.operation=='ready' then
      r.phase='preparing';r.begin_preparation=e.tick;r.roles=s.host.roles
      game.speed=32;output()
    end
    return
  end
  if r.phase~='live' then return end
  -- A player adds two independent outposts after initial contact. Fresh
  -- objectives allow a slower planner to affect a later paid mission after
  -- the opening radar has already fallen. Neither site is ever repaired.
  if configuration.live_profile and not configuration.large then
    local elapsed=e.tick-r.ready
    if elapsed==1800 or elapsed==3600 then
      local site=elapsed==1800 and {28,-13} or {23,23}
      local pos=surface.find_non_colliding_position('radar',site,5,.5)
      if pos then
        local radar=surface.create_entity{name='radar',position=pos,force='player'}
        if radar then
          storage.radars[#storage.radars+1]=radar
          storage.target_area[radar.unit_number]=elapsed
        end
      end
    end
  end
  if not configuration.normal_damage then
    for _,radar in ipairs(storage.radars) do if radar.valid then radar.health=radar.max_health end end
  end
  if e.tick%15==0 then
    log('ED-MODEL-TICK '..e.tick)
    local s=status()
    record(r,s,e.tick)
    r.tick=e.tick;r.credits=s.credits;r.active_units=s.active_units;r.total_committed=s.units_committed
    if e.tick%60==0 then output() end
    local operational,tactical
    for _,choice in ipairs(r.choices) do
      if choice.taken and choice.role=='operation' then operational=true end
      if choice.taken and choice.role=='tactic' then tactical=true end
    end
    local enough=not configuration.large or (r.peak_full_fronts or 0)==3
    if configuration.joint then enough=joint_fought(r) end
    local linked=not configuration.live_profile
    if not linked then
      for _,plan in ipairs(r.strategic_choices or {}) do
        for _,event in ipairs(r.chain or {}) do
          local selected=event.chosen or ''
          local focus=plan.chosen:match('^focus:(%d+)$')
          local attacks=selected:match('^raid:') or selected:match('^joint:') or selected:match('^lead:')
          if event.plan==plan.order and event.event=='departure' and attacks and r.first_hits and r.first_hits[event.group]
              and (plan.chosen=='pressure' or focus and selected:match(':(%d+)$')==focus) then
            linked=true break
          end
        end
        if linked then break end
      end
    end
    if e.tick-r.ready>=(configuration.large and 9000 or configuration.live_profile and 7200 or 4500)
      or (enough and #r.injuries>0 and #r.commands>0 and operational and tactical and e.tick-r.ready>=600
          and linked and (not configuration.brain or #(r.strategic_choices or {})>0)) then
      r.phase='complete';output()
      game.server_save('engine-model-proof')
    end
  end
end)
