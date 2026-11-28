local bridge=require("inference.map_session")
local function distance(a,b)
  return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end

local function setup(tick)
  local s=game.surfaces.nauvis
  local point={x=288,y=64}
  s.request_to_generate_chunks(point,2)
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{255,28},{335,100}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=255,335 do for y=28,100 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  s.set_tiles(tiles)
  s.peaceful_mode=false
  local turret=assert(s.create_entity{name="gun-turret",position=point,force="player"})
  local a=assert(s.create_entity{name="behemoth-biter",position={302,64},force="enemy"})
  local b=assert(s.create_entity{name="behemoth-biter",position={303,65},force="enemy"})
  local group
  if script.test_arg~="loose" then
    group=s.create_unit_group{position={302,64},force="enemy"}
    group.add_member(a);group.add_member(b)
    group.set_autonomous()
  end
  -- The gun really fires. The script controls only the model reply.
  turret.insert{name="firearm-magazine",count=10}
  storage.qa_fire={gun=turret,a=a,b=b,start=tick,group=group,x=a.position.x}
end

script.on_nth_tick(1,function(event)
  local tick=event.tick
  if not script.test_arg or tick<60 then return end
  if not storage.qa_fire then setup(tick) end
  local q,link=storage.qa_fire,storage.fed_link
  link.world,link.session,link.roles,link.last_packet="qa","turret-fire",{tactic="ready",operation="off",brain="off"},tick
  local counts=remote.call("factorio-enemy-director","status").turret_reaction
  for key,p in pairs(link.pending) do
    if not q.choice and key:sub(1,11)=="tactic:fire" and p.options.withdraw then
      local console=bridge.console_input()
      local index
      if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
      local input={tick=tick,player_index=index,source_port=link.host_port,
        payload=helpers.table_to_json{v=1,kind="choice",world=link.world,session=link.session,role="tactic",
          group=key:sub(8),request=p.request,generation=p.generation,option="withdraw"}}
      bridge.receive(input,console)
      q.choice=tick
    end
  end
  local outside=false
  for _,u in ipairs({q.a,q.b}) do
    if u.valid and q.gun.valid and distance(u.position,q.gun.position)>q.gun.prototype.attack_parameters.range+1 then outside=true end
  end
  if counts and counts.applied>0 and outside then
    assert(q.choice and q.gun.damage_dealt>0 and counts.observed>=1 and counts.asked==1)
    assert(not q.group or not q.group.valid or not q.group.is_script_driven,"tactic stole the native group's main order")
    log("ENEMY-DIRECTOR-PASS turret-fire")
    script.finish_test(true)
  end
  if tick-q.start>300 then
    local d=q.a.valid and distance(q.a.position,q.gun.position)
    error("Lockversuch fehlgeschlagen: "..serpent.line{counters=counts,choice=q.choice,distance=d,
      base=q.a.valid and q.a.commandable.command,distraction=q.a.valid and q.a.commandable.distraction_command,
      group=q.group and q.group.valid and q.group.command,group_distraction=q.group and q.group.valid and q.group.distraction_command})
  end
end)
