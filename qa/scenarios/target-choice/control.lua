-- Match the approaches on real Nauvis and inspect the operation allowlist before
-- accepting the identified raid through the same bridge used by the host.
local contacts=require('field.contact_map')
local combat=require('field.engagements')
local planner=require('campaign.operation_planner')
local budget=require('campaign.wave_budget')
local bridge=require('inference.map_session')

script.on_nth_tick(60,function(event)
  if not script.test_arg or event.tick<600 or storage.qa_target_checked then return end
  storage.qa_target_checked=true
  local map=game.surfaces.nauvis
  local center=320
  map.request_to_generate_chunks({center,0},2)
  map.force_generate_chunk_requests()
  for _,e in ipairs(map.find_entities_filtered{area={{center-48,-48},{center+48,48}}}) do
    if e.type~='character' then e.destroy() end
  end
  local tiles={}
  for x=center-48,center+48 do for y=-34,34 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  map.set_tiles(tiles)
  map.peaceful_mode=false
  local function place(name,x,y,force)
    return assert(map.create_entity{name=name,position={center+x,y},force=force})
  end
  local nest=place('biter-spawner',0,0,'enemy')
  storage.fed_combat=nil
  combat.on_spawned{spawner=nest}
  for i=1,12 do place('small-biter',i%4-2,5+math.floor(i/4),'enemy') end
  local infrastructure=script.test_arg=='infrastructure-only'
  local radar=not infrastructure and script.test_arg~='without-radar' and place('radar',-22,0,'player')
  local factory=place(infrastructure and 'transport-belt' or 'assembling-machine-2',22,0,'player')
  local side=script.test_arg=='factory-guarded' and 1 or -1
  if not infrastructure then for i=1,2 do place('gun-turret',side*25,i*4,'player') end end
  local extra={}
  if script.test_arg=='three-fortified-sides' then
    for _,direction in ipairs{-1,1} do
      extra[#extra+1]=place('lab',0,direction*24,'player')
      for i=1,2 do place('gun-turret',i*4,direction*26,'player') end
    end
  elseif infrastructure then
    for i,name in ipairs{'straight-rail','steel-chest','pipe'} do extra[#extra+1]=place(name,-26+i*2,-16,'player') end
  end
  local unseen=place('lab',47,0,'player')
  local safe=side==1 and radar or factory
  local targets=contacts.model_targets(nest,event.tick)
  assert(targets[1].entity==safe,'covered target displaced the exposed facility')
  local cover={}
  for _,v in ipairs(targets) do cover[v.id]=v.guns end
  for _,v in ipairs(extra) do assert(cover[v.unit_number]==(infrastructure and 0 or 2),'missing real infrastructure or coverage') end
  assert(cover[factory.unit_number]==(side==1 and 2 or 0) and not cover[unseen.unit_number])
  if radar then assert(cover[radar.unit_number]==(side==1 and 0 or 2)) end
  if script.test_arg=='reinforced' then
    local bare=contacts.front_key(nest,safe)
    local crossing=place('gun-turret',-4,6,'player')
    local first,_,guns,route=contacts.front_key(nest,safe)
    assert(guns==0 and route>0 and first~=bare and contacts.same_destination(first,bare))
    crossing.destroy()
    crossing=place('gun-turret',-9,9,'player')
    local moved=contacts.front_key(nest,safe)
    assert(first~=moved and contacts.same_destination(first,moved),'distinct approach layouts contaminated each other')
    crossing.destroy()
    assert(contacts.front_key(nest,safe)==bare,'removing the approach gun lost the original front')
  end
  local options={brain='off',difficulty='nightmare',experience=true,economy={start_credits=90,credit_cap=90,recruit_max=6}}
  local rules=budget.rules(options)
  rules.model_missions=true
  local tick=event.tick
  storage.fed_director=budget.new(0,rules)
  storage.fed_director.maturity=100
  local link=storage.fed_link
  link.roles,link.world,link.session,link.pending={operation='ready',tactic='ready',brain='off'},'qa','target-choice',{}
  local offer=assert(budget.offer(storage.fed_director,rules,tick,0,false))
  planner.model_operation(offer,tick,options)
  local pending=assert(link.pending['operation:front'],'no funded native operation offered')
  local function raid(entity) return 'raid:'..nest.unit_number..':'..entity.unit_number end
  assert(pending.options[raid(factory)] and not pending.options[raid(unseen)])
  if radar then assert(pending.options[raid(radar)]) end
  if script.test_arg=='reinforced' then
    for i=1,2 do place('gun-turret',25,i*4,'player') end
  end
  local console=bridge.console_input()
  local index
  if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
  bridge.receive({tick=tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
    v=1,kind='choice',world=link.world,session=link.session,role='operation',group='front',request=pending.request,
    generation=pending.generation,option=raid(safe)}},console)
  if script.test_arg=='reinforced' then
    assert(not planner.model_operation(offer,tick,options),'stale low-risk raid launched after reinforcement')
    local revised=assert(link.pending['operation:front'],'no fresh decision for the newly covered facility')
    assert(revised.request~=pending.request and revised.options[raid(safe)],'new menu lost the chosen facility')
    bridge.receive({tick=tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
      v=1,kind='choice',world=link.world,session=link.session,role='operation',group='front',request=revised.request,
      generation=revised.generation,option=raid(safe)}},console)
  end
  local id=assert(planner.model_operation(offer,tick,options),'chosen raid did not launch')
  local op=assert(combat.state().operations[id])
  assert(op.objective==safe and op.group.valid and #op.group.members>0,'selected native group attacked the wrong objective')
  local before=op.damage
  safe.damage(10,nest.force,'physical',op.group.members[1])
  assert(op.damage>before,'the native target-damage event did not reach the Director trial')
  log('ED-TARGET-CHOICE '..helpers.table_to_json{variant=script.test_arg,target=safe.name,cover=cover[safe.unit_number],members=#op.group.members,damage=op.damage-before})
  log('ENEMY-DIRECTOR-PASS target-choice')
  script.finish_test(true)
end)
