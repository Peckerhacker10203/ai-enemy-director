-- A real gun fires on a stationary survivor. A second, unloaded gun covers
-- the retreat destination. Remove it during observation or after expiry.
local bridge=require('inference.map_session')

local function setup(tick)
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({320,320},2)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{276,276},{364,364}}}) do
    if e.type~='character' then e.destroy() end
  end
  local tiles={}
  for x=278,362 do for y=278,362 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  s.set_tiles(tiles)
  s.peaceful_mode=false
  local function place(name,x,force)
    return assert(s.create_entity{name=name,position={x,320},force=force})
  end
  local gun=place('gun-turret',300,'player')
  local unit=place('behemoth-biter',314,'enemy')
  local blocker=place('gun-turret',334,'player')
  unit.speed=0
  local group=assert(s.create_unit_group{position=unit.position,force=unit.force})
  group.add_member(unit)
  group.set_autonomous()
  gun.insert{name='firearm-magazine',count=20}
  storage.qa_window={gun=gun,unit=unit,blocker=blocker,group=group,start=tick}
end

script.on_nth_tick(1,function(e)
  local tick=e.tick
  if not script.test_arg or tick<60 then return end
  if not storage.qa_window then setup(tick) end
  local q,link=storage.qa_window,storage.fed_link
  link.world,link.session,link.roles,link.last_packet='qa','turret-window',{tactic='ready',operation='off',brain='off'},tick
  local incidents=storage.fed_turret_fire
  local key='fire:g'..q.group.unique_id
  local count=incidents and incidents.counters or {}
  local expire=script.test_arg=='contact-expired'
  if not q.first_seen and (count.observed or 0)>0 then q.first_seen=tick end
  -- Schedule the map change from the observed engine hit rather than the
  -- implementation's retry flag. The old and new versions see the same encounter.
  local delay=expire and 95 or 26
  if q.first_seen and not q.opened and tick-q.first_seen>=delay then
    assert(count.asked==0 and q.gun.damage_dealt>0,'blocked approach must have only continue')
    q.blocker.destroy()
    q.opened=tick
  end
  local pending=link.pending['tactic:'..key]
  if pending then
    assert(not expire and q.opened and tick>=q.opened and tick<=q.first_seen+75,'request outside the original window')
    assert(pending.options.withdraw and pending.options.continue,'reopened path did not offer a genuine choice')
    if not q.request then
      q.request=pending.request
      local console=bridge.console_input()
      local index
      if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
      bridge.receive({tick=tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
        v=1,kind='choice',world=link.world,session=link.session,role='tactic',group=key,request=q.request,
        generation=pending.generation,option='continue'}},console)
    else assert(q.request==pending.request,'duplicate request for the same contact') end
  end
  if q.opened and tick>=q.opened+45 then
    assert(q.unit.valid and q.group.valid and not q.group.is_script_driven,'lost the native group or its order')
    if expire then
      assert(count.asked==0 and (count.reopened or 0)==0 and count.no_alternative==1,'late opening reused an expired incident')
    else
      assert(q.request and count.asked==1 and count.reopened==1 and count.applied==1,'reopened incident was not applied exactly once')
    end
    log('ED-TURRET-WINDOW '..helpers.table_to_json{variant=script.test_arg,seen=q.first_seen,opened=q.opened,checked=tick,
      observed=count.observed,asked=count.asked,reopened=count.reopened,no_alternative=count.no_alternative})
    log('ENEMY-DIRECTOR-PASS turret-window')
    script.finish_test(true)
  end
  assert(tick-q.start<=360,'timed out: '..serpent.line{counts=count,seen=q.first_seen,alive=q.unit.valid})
end)
