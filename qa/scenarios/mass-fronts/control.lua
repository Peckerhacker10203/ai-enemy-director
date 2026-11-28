-- Only the isolated copy staged by Run-Scenario loads this module. Set up a
-- mature funded world and feed allowlisted model replies into the real event
-- receiver. The live mod's tick handler owns offers, commands and all costs.
local session=require("inference.map_session")
local combat=require("field.engagements")
local brood=require("campaign.brood")
local contacts=require("field.contact_map")
local function measure(qa,name,tick)
  if qa[name.."_done"] then return end
  if not qa[name] then qa[name]=tick;qa[name.."_timer"]=helpers.create_profiler() end
  if tick-qa[name]>=600 then
    local timer=qa[name.."_timer"]
    timer.stop()
    timer.divide(tick-qa[name])
    log{"","MASS-TICK-MS ",name," ticks=",tostring(tick-qa[name])," mean=",timer}
    qa[name.."_done"]=true
  end
end
local function arrange(tick)
  local map=game.surfaces.nauvis
  map.peaceful_mode=true
  local qa={targets={},centers={},sources={},cohorts={},counts={},hit={},start=tick,peak=0,nests={},
    comparison=script.test_arg=="composition",joint=script.test_arg=="joint-order"}
  storage.qa_mass=qa
  game.map_settings.enemy_expansion.enabled=false
  if not qa.comparison then
    game.forces.enemy.set_ammo_damage_modifier("melee",-.99)
    game.forces.enemy.set_ammo_damage_modifier("biological",-.99)
  end
  game.forces.enemy.set_evolution_factor(.8,map)
  for i=1,qa.comparison and 1 or 3 do
    local x=i*320
    map.request_to_generate_chunks({x,0},4)
    map.force_generate_chunk_requests()
    local area={{x-90,-90},{x+90,90}}
    for _,e in ipairs(map.find_entities_filtered{area=area}) do if e.type~="character" then e.destroy() end end
    local tiles={}
    for xx=x-90,x+90 do for yy=-90,90 do tiles[#tiles+1]={name="grass-1",position={xx,yy}} end end
    map.set_tiles(tiles)
    local target=assert(map.create_entity{name="radar",position={x,0},force="player"})
    qa.targets[target.unit_number]=target
    for j=-3,2 do for k=-3,2 do
      local name=(j+k)%(qa.comparison and 3 or 2)==0 and "biter-spawner" or "spitter-spawner"
      local nest=assert(map.create_entity{name=name,position={x+(j+.5)*26,(k+.5)*26},force="enemy",raise_built=true})
      combat.on_spawned{spawner=nest}
      qa.nests[#qa.nests+1]=nest
      qa.centers[nest.unit_number]=nest.position
    end end
  end
  local ledger=storage.fed_director
  ledger.maturity,ledger.credits,ledger.income_tick=100,180,tick
  ledger.next_wave,ledger.grace_until=tick+5400,tick
  local link=storage.fed_link
  link.roles,link.world,link.session={operation="ready",tactic="ready",brain="off"},"qa","mass-fronts"
end

local function reply(link,key,p,tick)
  local role,group=key:match("^([^:]+):(.+)$")
  local choice
  local qa=storage.qa_mass
  if role=="operation" and group=="front" and qa.joint then
    choice=p.options["joint:3:60"] and not qa.joint_choice and "joint:3:60" or "wait"
  elseif role=="operation" and group=="front" then
    for _,v in ipairs(storage.fed_combat.proposed or {}) do
      if v.kind=="objective" and v.capacity==60 and storage.qa_mass.targets[v.target.unit_number] then
        choice=v.id
        break
      end
    end
    choice=choice or "wait"
  elseif role=="tactic" then
    local op=storage.fed_combat.operations[tonumber(group)]
    choice=op and "objective/"..op.objective_id
  elseif group:match("^muster:") then choice="advance"
  elseif group=="rally" then choice=p.options.separate and "separate" or "advance" end
  if not choice or not p.options[choice] then return end
  local packet={v=1,kind="choice",world=link.world,session=link.session,role=role,group=group,
    request=p.request,generation=p.generation,option=choice}
  session.receive{source_port=link.host_port,player_index=game.is_multiplayer() and 0 or game.connected_players[1].index,
    tick=tick,payload=helpers.table_to_json(packet)}
  if choice=="joint:3:60" and p.choice==choice then
    qa.joint_choice={request=p.request,option=choice,reply_tick=tick}
  end
end

script.on_nth_tick(1,function(e)
  if not game.get_player(1) or e.tick<600 then return end
  if not storage.qa_mass then arrange(e.tick) end
  local qa,s,link=storage.qa_mass,combat.state(),storage.fed_link
  if not qa.launch and e.tick>=qa.start+5400 then
    qa.launch=e.tick
    game.surfaces.nauvis.peaceful_mode=false
    storage.fed_director.credits,storage.fed_director.maturity,storage.fed_director.income_tick=180,100,e.tick
  end
  if e.tick%120==0 or (qa.launch and e.tick<=qa.launch+2) then
    for _,nest in ipairs(qa.nests) do
      for _,u in ipairs(nest.surface.find_entities_filtered{position=nest.position,radius=20,type="unit",force=nest.force,limit=64}) do
        local home=u.commandable.spawner
        if home then qa.sources[u.unit_number]=home.unit_number end
      end
    end
  end
  link.last_packet=e.tick
  if not qa.comparison then
    for _,target in pairs(qa.targets) do
      assert(target.valid,"uncontrolled native group destroyed the fixture objective")
      target.health=target.max_health
    end
  end
  for key,p in pairs(link.pending) do if not p.choice then reply(link,key,p,e.tick) end end
  if e.tick%15~=1 then return end
  if qa.comparison and qa.first and not s.operations[qa.first.group] and not qa.first_end then
    assert(qa.first.trial.destroyed and not qa.first.trial.uncertain,"first target destruction was not attributable to its group")
    local old=qa.targets[qa.first.goal]
    assert(not old.valid)
    qa.first_end=e.tick
    qa.targets={}
    -- Reset the synthetic test stand. Let the same untouched native nests
    -- supply a new cohort for the full warm-up, after the spent acid expires.
    local map=game.surfaces.nauvis
    map.peaceful_mode=true
    for _,u in ipairs(map.find_entities_filtered{area={{225,-95},{415,95}},type="unit",force="enemy"}) do u.destroy() end
  end
  if qa.first_end and not qa.second_goal and e.tick>=qa.first_end+5400 then
    local map=game.surfaces.nauvis
    map.peaceful_mode=false
    storage.fed_director.maturity,storage.fed_director.income_tick=100,e.tick
    local next_target=assert(map.create_entity{name="radar",position={320,0},force="player"})
    qa.targets={[next_target.unit_number]=next_target}
    qa.second_goal=next_target.unit_number
    assert(brood.mix(contacts.sector(next_target.position),qa.first.trial.front,e.tick,next_target)==.75,"missing field evidence for the next trial")
  end
  local seen,goals,fronts,total,near={},{},0,0,0
  for id,op in pairs(s.operations) do
    assert(qa.targets[op.objective_id] and not goals[op.objective_id],"duplicate/foreign front")
    goals[op.objective_id]=true
    assert(op.cost==60 and op.group.valid,"short or invalid paid group")
    local recruited,sources,at,ranged=0,{},0,0
    for _,u in ipairs(op.group.members) do
      assert(u.valid and op.recruits[u.unit_number] and u.commandable.parent_group==op.group and not seen[u.unit_number])
      seen[u.unit_number]=true
      recruited=recruited+1
      if brood.role(u.name)=="ranged" then ranged=ranged+1 end
      local source=qa.sources[u.unit_number]
      if source then sources[source]=true end
      local p,q=u.position,op.destination
      if (p.x-q.x)^2+(p.y-q.y)^2<=20^2 then at=at+1 end
    end
    if not qa.cohorts[id] then
      assert(recruited==60 and table_size(sources)>=2,"cohort lacked distinct native sources")
      qa.cohorts[id]={sources=table_size(sources),target=op.objective_id,ranged=ranged,melee=recruited-ranged,
        started=op.started,joint_order=op.joint_order}
      if qa.joint then
        assert(qa.joint_choice and op.joint_order,"group had no selected joint order")
        qa.order=qa.order or op.joint_order
        assert(qa.order==op.joint_order,"groups belong to different joint orders")
      end
      if qa.comparison then
        assert(op.trial and op.trial.cost==60,"different funding for the two trials")
        if not qa.first then
          assert(ranged==30,"first trial needs 30 real spitters")
          qa.first={group=id,goal=op.objective_id,trial=op.trial}
        elseif qa.second_goal==op.objective_id then
          assert(ranged==45,"second trial needs 45 real spitters, got "..ranged)
          assert(storage.fed_director.spent==120)
          log("MASS-MIX "..helpers.table_to_json{cohorts=qa.cohorts,paid=storage.fed_director.spent,
            damage=qa.first.trial.damage,outcome="confirmed objective destroyed",front=op.trial.front})
          log("ENEMY-DIRECTOR-PASS mass-fronts")
          script.finish_test(true)
        end
      end
    end
    qa.counts[id]=math.max(qa.counts[id] or 0,at)
    if op.hits>0 then qa.hit[id]=true end
    if at==60 and qa.hit[id] then near=near+1 end
    fronts,total=fronts+1,total+recruited
  end
  qa.peak=math.max(qa.peak,total)
  if not qa.launch and e.tick>=qa.start+4500 then measure(qa,"idle",e.tick) end
  if total==180 then measure(qa,"three_fronts",e.tick) end
  if qa.launch and (e.tick-qa.start)%300==1 then
    log("MASS-PROGRESS "..helpers.table_to_json{elapsed=e.tick-qa.start,total=total,spent=storage.fed_director.spent,
      fronts=combat.status().operations,arrived=qa.counts})
  end
  if fronts==3 and near==3 and qa.peak==180 and qa.three_fronts_done then
    assert(storage.fed_director.spent==180 and storage.fed_director.operations==3)
    log("MASS-FRONTS "..helpers.table_to_json{peak=qa.peak,fronts=qa.cohorts,arrived=qa.counts,hit=qa.hit,
      elapsed=e.tick-qa.start,joint_choice=qa.joint_choice})
    log("ENEMY-DIRECTOR-PASS mass-fronts")
    script.finish_test(true)
  end
  if qa.launch and e.tick-qa.launch>(qa.comparison and 14500 or 5000) then
    error("mass fronts timeout: "..helpers.table_to_json{peak=qa.peak,fronts=qa.cohorts,arrived=qa.counts,
      hit=qa.hit,operations=combat.status().operations,spent=storage.fed_director.spent})
  end
end)
