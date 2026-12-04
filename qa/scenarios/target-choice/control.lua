-- Match the approaches on real Nauvis and read the cards of a wave member's
-- scan: a facility that turrets cover does not displace an exposed one.
local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local wave_notes=require('campaign.wave_notes')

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
  local observer=place('small-biter',1,3,'enemy')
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
  local scan=wave_notes.of({})
  intel.wave_scan(scan,observer,event.tick,nest.position,nil,{})
  local targets=scan.cards
  assert(targets[1].id==safe.unit_number,'covered target displaced the exposed facility')
  local cover={}
  for _,v in ipairs(targets) do cover[v.id]=v.guns end
  for _,v in ipairs(extra) do assert(cover[v.unit_number]==(infrastructure and 0 or 2),'missing real infrastructure or coverage') end
  assert(cover[factory.unit_number]==(side==1 and 2 or 0) and not cover[unseen.unit_number])
  if radar then assert(cover[radar.unit_number]==(side==1 and 0 or 2)) end
  if script.test_arg=='reinforced' then
    local bare=contacts.front_key(nest,safe)
    local crossing=place('gun-turret',-4,6,'player')
    local first,_,guns,route=contacts.front_key(nest,safe)
    assert(guns==0 and route>0 and first~=bare)
    crossing.destroy()
    crossing=place('gun-turret',-9,9,'player')
    local moved=contacts.front_key(nest,safe)
    assert(first~=moved,'distinct approach layouts contaminated each other')
    crossing.destroy()
    assert(contacts.front_key(nest,safe)==bare,'removing the approach gun lost the original front')
  end
  log('ED-TARGET-CHOICE '..helpers.table_to_json{variant=script.test_arg,target=safe.name,cover=cover[safe.unit_number],cards=#targets})
  log('ENEMY-DIRECTOR-PASS target-choice')
  script.finish_test(true)
end)
