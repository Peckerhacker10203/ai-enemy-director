-- A container no rule of the mod names, from another mod, becomes a card by its prototype
-- alone: what it holds says nothing about it. What is out of sight, cannot be destroyed or
-- belongs to no enemy of the nest is no card. The base's next wave goes for it and hits it.
local combat=require('field.engagements')
local intelligence=require('field.intelligence')
local bases=require('field.bases')
local waves=require('campaign.waves')
local adoption=require('campaign.wave_adoption')
local NAME='unfamiliar-depot-qa'

local function setup(tick)
  assert(script.active_mods['factorio-enemy-director-qa'], 'warehouse content mod did not load')
  local map=game.surfaces.nauvis
  map.request_to_generate_chunks({352,0},4)
  map.force_generate_chunk_requests()
  for _,entity in ipairs(map.find_entities_filtered{force='enemy'}) do entity.destroy() end
  for _,entity in ipairs(map.find_entities_filtered{area={{266,-45},{450,45}}}) do
    if entity.type~='character' then entity.destroy() end
  end
  local tiles={}
  for x=266,449 do
    for y=-44,44 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  map.set_tiles(tiles)
  map.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  storage.fed_combat=nil
  local function place(name,x,y,force)
    return assert(map.create_entity{name=name,position={320+x,y},force=force,raise_built=name=='biter-spawner'})
  end
  local nest=place('biter-spawner',0,0,'enemy')
  local warehouse=place(NAME,60,0,'player')
  local others={hidden=place(NAME,110,0,'player'),protected=place(NAME,56,8,'player'),neutral=place(NAME,56,-8,'neutral')}
  others.protected.destructible=false
  local allied=game.create_force('warehouse-qa-friendly')
  game.forces.enemy.set_friend(allied,true)
  others.friendly=place(NAME,52,4,allied)
  assert(warehouse.prototype.is_building and warehouse.type=='container')
  assert(warehouse.insert{name='firearm-magazine',count=100}==100)

  -- What a unit of the base sees twelve tiles before the depot.
  local s=combat.state()
  local observer=place('small-biter',48,0,'enemy')
  local notes={cards={},defenses={}}
  local defenses,cards=intelligence.wave_scan(notes,observer,tick,nest.position,nil,bases.lures(bases.book(s,nest),tick))
  observer.destroy()
  for name,e in pairs(others) do
    for _,card in ipairs(cards) do assert(card.id~=e.unit_number,'the '..name..' depot became a card') end
  end
  assert(#cards==1 and cards[1].id==warehouse.unit_number,'the unknown depot is no card: '..serpent.line(cards))
  assert(cards[1].purpose=='infrastructure' and cards[1].purpose_rank==0,'what the depot holds influenced its purpose')
  intelligence.file_sightings(s,nest,notes.cards,defenses,tick)
  assert(#bases.book(s,nest).cards==1,'the base did not take the card')

  local group=map.create_unit_group{position={320,16},force='enemy'}
  for i=1,12 do
    local unit=place('small-biter',i%4-2,14+math.floor(i/4),'enemy')
    group.add_member(unit)
  end
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  local wave=assert(waves.state().records[group.unique_id],'the product did not adopt the group')
  return {wave=wave,warehouse=warehouse,others=others,start=tick}
end

-- The mod itself has the handler of every 15 ticks.
script.on_nth_tick(1,function(event)
  local tick=event.tick
  if not script.test_arg or tick<600 or tick%15~=1 then return end
  local q=storage.qa_warehouse
  if not q then storage.qa_warehouse=setup(tick) return end
  for name,e in pairs(q.others) do assert(e.valid and e.health==e.max_health,'the '..name..' depot was hit') end
  local target=q.wave.target
  if target then
    assert(target.card and target.card.id==q.warehouse.unit_number,'the wave does not go for the depot: '..serpent.line(target))
    q.left=q.left or tick-q.start
  end
  assert(q.warehouse.valid,'the depot fell within 15 ticks')
  if q.warehouse.health<q.warehouse.max_health then
    assert(q.left and q.wave.group.valid,'the depot was hit without the wave')
    log('ED-WAREHOUSE '..helpers.table_to_json{prototype=q.warehouse.name,left=q.left,hit=tick-q.start,members=#q.wave.group.members})
    log('ENEMY-DIRECTOR-PASS unknown-warehouse')
    script.finish_test(true)
    return
  end
  assert(tick-q.start<12000,'the wave did not hit the depot: '..serpent.line{left=q.left,phase=q.wave.phase})
end)
