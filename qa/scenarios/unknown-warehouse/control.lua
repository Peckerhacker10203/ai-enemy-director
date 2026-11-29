local contacts = require('field.contact_map')
local combat = require('field.engagements')
local planner = require('campaign.operation_planner')
local budget = require('campaign.wave_budget')
local bridge = require('inference.map_session')

local function launch(tick)
  assert(script.active_mods['factorio-enemy-director-qa'], 'warehouse content mod did not load')
  local map = game.surfaces.nauvis
  map.request_to_generate_chunks({320,0}, 3)
  map.force_generate_chunk_requests()
  for _, entity in pairs(map.find_entities_filtered{area={{266,-45},{374,45}}}) do
    if entity.type ~= 'character' then entity.destroy() end
  end
  local tiles = {}
  for x=266,374 do
    for y=-20,20 do tiles[#tiles+1] = {name='grass-1',position={x,y}} end
  end
  map.set_tiles(tiles)
  local function place(name, x, y, force)
    return assert(map.create_entity{name=name,position={320+x,y},force=force})
  end
  local nest = place('biter-spawner',0,0,'enemy')
  local name = 'unfamiliar-depot-qa'
  local warehouse = place(name,22,0,'player')
  local hidden = place(name,46,0,'player')
  local protected = place(name,-15,8,'player')
  protected.destructible = false
  local neutral = place(name,-15,-8,'neutral')
  local allied = game.create_force('warehouse-qa-friendly')
  game.forces.enemy.set_friend(allied,true)
  local friendly = place(name,-18,0,allied)
  assert(warehouse.prototype.is_building and warehouse.type=='container')
  assert(warehouse.insert{name='firearm-magazine',count=100}==100)

  local rows = contacts.model_targets(nest,tick)
  assert(#rows==1 and rows[1].entity==warehouse, 'hidden, protected or nonhostile target admitted')
  assert(rows[1].purpose=='infrastructure' and rows[1].purpose_rank==0, 'warehouse contents influenced its purpose')
  storage.fed_combat = nil
  combat.on_spawned{spawner=nest}
  for i=1,12 do place('small-biter',i%4-2,4+math.floor(i/4),'enemy') end
  local options = {brain='off',difficulty='nightmare',experience=true,economy={start_credits=90,credit_cap=90,recruit_max=6}}
  local rules = budget.rules(options)
  rules.model_missions = true
  storage.fed_director = budget.new(0,rules)
  storage.fed_director.maturity = 100
  local link = storage.fed_link
  link.roles,link.world,link.session,link.pending = {operation='ready',tactic='ready',brain='off'},'qa','warehouse',{}
  local offer = assert(budget.offer(storage.fed_director,rules,tick,0,false))
  planner.model_operation(offer,tick,options)
  local pending = assert(link.pending['operation:front'])
  local function raid(e) return 'raid:'..nest.unit_number..':'..e.unit_number end
  assert(pending.options[raid(warehouse)], 'unknown warehouse missing from funded choices')
  for _,e in ipairs{hidden,protected,neutral,friendly} do assert(not pending.options[raid(e)]) end
  local console = bridge.console_input()
  local index
  if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
  bridge.receive({tick=tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
    v=1,kind='choice',world=link.world,session=link.session,role='operation',group='front',request=pending.request,
    generation=pending.generation,option=raid(warehouse)}},console)
  local id = assert(planner.model_operation(offer,tick,options), 'warehouse raid failed to depart')
  local op = assert(combat.state().operations[id])
  assert(op.objective==warehouse and op.group.valid and #op.group.members>0)
  return {op=op,warehouse=warehouse,paid=op.cost,launched=tick}
end

script.on_nth_tick(15,function(event)
  if not script.test_arg or event.tick<600 then return end
  local scene = storage.qa_warehouse
  if not scene then storage.qa_warehouse=launch(event.tick);return end
  assert(event.tick-scene.launched<1800,'paid group did not hit the unknown warehouse')
  if scene.op.hits>0 and scene.op.damage>0 then
    assert((combat.state().paid_objective_hits or 0)>0 and scene.warehouse.health<scene.warehouse.max_health)
    log('ED-WAREHOUSE '..helpers.table_to_json{prototype=scene.warehouse.name,purpose='infrastructure',paid=scene.paid,
      hits=scene.op.hits,damage=scene.op.damage,tick=event.tick})
    log('ENEMY-DIRECTOR-PASS unknown-warehouse')
    script.finish_test(true)
  end
end)
