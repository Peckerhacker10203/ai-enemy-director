local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local ruleset=require('campaign.map_rules')
local bridge=require("inference.map_session")

local function distance(p,q)
  return math.sqrt((p.x-q.x)^2+(p.y-q.y)^2)
end

local function setup(p,tick)
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({640,640},2)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{585,575},{725,705}}}) do
    if e.type~='character' and e.type~='resource' then e.destroy() end
  end
  local tiles={}
  for x=597,703 do for y=598,687 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  s.set_tiles(tiles)
  if not p.character then
    p.set_controller{type=defines.controllers.god}
    assert(p.create_character())
  end
  assert(p.connected and p.controller_type==defines.controllers.character,'fixture needs a connected engineer')
  assert(p.teleport({640,652},s))
  p.get_inventory(defines.inventory.character_guns)[1].set_stack{name='pistol',count=1}
  p.get_inventory(defines.inventory.character_ammo)[1].set_stack{name='firearm-magazine',count=1}
  p.character.selected_gun_index=1
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_cease_fire(p.force,false)
  local function build(name,x,y,force)
    return assert(s.create_entity{name=name,position={x,y},force=force,raise_built=true})
  end
  local nest=build('biter-spawner',630,640,'enemy')
  for i=0,7 do build('medium-biter',637+i%3,639+math.floor(i/3),'enemy') end
  local factory=build('assembling-machine-2',661,640,p.force)
  local rules=budget.rules(ruleset.get())
  local link=storage.fed_link
  link.roles,link.world,link.session={operation='ready',tactic='ready',brain='off'},'qa','foot-search'
  storage.fed_director.credits=24
  rules.recruit_limit=4
  local scombat=combat.state()
  local id,cost=combat.launch(scombat,rules,tick,nest,factory,'objective',true)
  assert(id and cost==4 and budget.book(storage.fed_director,id,cost,tick,rules),'paid raid missing')
  storage.fed_director.next_wave=tick+36000
  return {start=tick,op=scombat.operations[id],phase='pass',factory=factory,spent=storage.fed_director.spent}
end

script.on_nth_tick(1,function(event)
  if not script.test_arg or not game.get_player(1) or event.tick<60 then return end
  local p,tick=game.get_player(1),event.tick
  if not storage.qa_foot then storage.qa_foot=setup(p,tick) end
  local q,link=storage.qa_foot,storage.fed_link
  local op=q.op
  link.last_packet=tick
  if q.phase=='pass' then
    assert(not op.foot_contact and op.phase=='objective','passerby diverted the paid attack')
    if tick-q.start>=20 then
      q.phase='fire'
      local u=op.scout
      assert(p.teleport({u.position.x,u.position.y+10}))
      q.spot=p.position
    end
  elseif q.phase=='fire' then
    if op.foot_contact then
      assert(op.foot_contact.seen>q.start and op.foot_contact.point.y==q.spot.y)
      p.shooting_state={state=defines.shooting.not_shooting,position=p.position}
      assert(p.teleport({700,680}))
      q.phase='offered'
    else
      p.selected=op.scout
      p.shooting_state={state=defines.shooting.shooting_selected,position=op.scout.position}
    end
  elseif q.phase=='offered' then
    local pending=link.pending['tactic:'..op.id]
    if pending and pending.options[op.foot_contact.id] and not pending.choice then
      assert(pending.options['objective/'..q.factory.unit_number],'original factory missing from the model menu')
      bridge.receive{tick=tick,source_port=link.host_port,player_index=p.index,payload=helpers.table_to_json{
        v=1,kind='choice',world=link.world,session=link.session,role='tactic',group=tostring(op.id),
        request=pending.request,generation=pending.generation,option=op.foot_contact.id}}
    end
    if op.phase=='foot_search' then
      local cmd=op.group.command
      assert(cmd.type==defines.command.go_to_location and cmd.distraction==defines.distraction.none)
      assert(cmd.destination.x==q.spot.x and cmd.destination.y==q.spot.y,'search followed the escaped engineer')
      assert(op.objective==q.factory and op.cost==4 and storage.fed_director.spent==q.spent)
      local status=remote.call('factorio-enemy-director','status').combat.operations
      local listed
      for _,row in ipairs(status) do if row.id==op.id then listed=row end end
      assert(listed and listed.phase=='foot_search' and listed.base_target_id==q.factory.unit_number and
        not listed.target_id,'diagnostics lost the paid objective or exposed a live engineer target')
      q.ordered=tick
      q.witness=op.foot_contact.witness
      q.start_distance=distance(q.witness.position,q.spot)
      q.initial={}
      for _,u in ipairs(op.group.members) do q.initial[u.unit_number]=distance(u.position,q.spot) end
      if script.test_arg=='takeover' then
        op.group.set_command{type=defines.command.wander,radius=4,distraction=defines.distraction.none}
        q.phase='foreign'
      else q.phase='return' end
    end
  elseif q.phase=='return' then
    for _,u in ipairs(op.group.members) do
      q.nearest=math.max(q.nearest or 0,q.initial[u.unit_number]-distance(u.position,q.spot))
    end
    if op.phase=='objective' then
      assert(op.group.command.target==q.factory and op.id==op.group.unique_id)
      assert(q.nearest>1,'no recruit approached the remembered spot: '..serpent.line{
        q.nearest,q.start_distance,distance(q.witness.position,q.spot),op.group.position,q.spot,tick-q.ordered})
      assert(tick-q.ordered<=105,'time limit exceeded')
      q.previous_hits=op.hits
      q.phase='hit'
    end
  elseif q.phase=='hit' then
    if op.hits>q.previous_hits then
      assert(q.factory.health<q.factory.max_health and storage.fed_director.spent==q.spent)
      q.phase='done'
    end
  elseif q.phase=='foreign' and not combat.state().operations[op.id] then
    assert(op.group.valid and op.group.command.type==defines.command.wander,'foreign order lost')
    q.phase='done'
  end
  if q.phase=='done' then
    log('ENEMY-DIRECTOR-PASS foot-search')
    script.finish_test(true)
  end
  assert(tick-q.start<1200,'foot-search timed out in '..q.phase)
end)
