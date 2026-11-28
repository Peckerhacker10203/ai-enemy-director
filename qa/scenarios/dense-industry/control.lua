local contacts = require("field.contact_map")
script.on_nth_tick(5,function(event)
  if not script.test_arg then return end
  local map=game.surfaces.nauvis
  local total,offered,missed=0,0,0
  for placement=0,1 do
    for rotation=0,3 do
      local cx,cy=320+rotation*160,320+placement*160
      map.request_to_generate_chunks({cx,cy},2)
      map.force_generate_chunk_requests()
      for _,obj in ipairs(map.find_entities_filtered{area={{cx-40,cy-40},{cx+40,cy+40}}}) do
        if obj.type~='character' then obj.destroy() end
      end
      local tiles={}
      for dx=-36,36 do for dy=-36,36 do tiles[#tiles+1]={name='grass-1',position={cx+dx,cy+dy}} end end
      map.set_tiles(tiles)
      local function place(name,x,y,force)
        for _=1,rotation do x,y=-y,x end
        return assert(map.create_entity{name=name,position={cx+x,cy+y},force=force})
      end
      local n=place('biter-spawner',0,0,'enemy')
      local sole
      if placement==0 then sole=place('assembling-machine-2',-21,0,'player') end
      local protected={}
      for col=0,2 do for row=-2,2 do
        protected[#protected+1]=place('assembling-machine-2',13+col*4,row*4,'player')
      end end
      if placement==1 then sole=place('assembling-machine-2',-21,0,'player') end
      place('gun-turret',26,0,'player')
      local full=map.find_entities_filtered{position=n.position,radius=36,type='assembling-machine',force='player'}
      assert(#full==16)
      local _,_,sole_guns=contacts.front_key(n,sole)
      assert(sole_guns==0)
      for _,e in ipairs(protected) do local _,_,coverage=contacts.front_key(n,e);assert(coverage==1) end
      local offeredMachines,visible=0,false
      for _,entry in ipairs(contacts.model_targets(n,event.tick)) do
        if entry.entity.type=='assembling-machine' then offeredMachines=offeredMachines+1 end
        if entry.entity==sole then visible=true end
      end
      total=total+1
      if visible then offered=offered+1 else missed=missed+1 end
      log('DENSITY-ROW '..helpers.table_to_json{rotation=rotation,placement=placement,full=#full,observedMachines=offeredMachines,sole_in_list=visible})
    end
  end
  log('DENSITY-SUMMARY '..helpers.table_to_json{layouts=total,offered=offered,missing=missed})
  assert(total==8 and offered==8 and missed==0,'exposed plant absent from raid candidates')
  log('ENEMY-DIRECTOR-PASS dense-industry')
  script.finish_test(true)
end)
