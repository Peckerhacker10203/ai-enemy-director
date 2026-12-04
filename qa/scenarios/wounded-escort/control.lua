-- A nest's defense against an attacker loses a fighter and has a wounded one: asked, the
-- model sends an escort home with it. Only the injury and the death are the scene's.
local combat=require("field.engagements")
local budget=require("campaign.wave_budget")
local ruleset=require("campaign.map_rules")
local bridge=require("inference.map_session")

local function distance(a,b)
  return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2)
end

local function arrange(tick)
  local mode=script.test_arg
  local surface=game.surfaces.nauvis
  local origin={x=352,y=128}
  surface.request_to_generate_chunks(origin,2)
  surface.force_generate_chunk_requests()
  for _,e in ipairs(surface.find_entities_filtered{area={{310,94},{403,162}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=310,403 do for y=94,162 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  surface.set_tiles(tiles)
  surface.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_ammo_damage_modifier("melee",-.95)
  local nest=assert(surface.create_entity{name="biter-spawner",position=origin,force="enemy",raise_built=true})
  -- The attacker: a gun turret without ammunition, 30 tiles from the nest.
  local turret=assert(surface.create_entity{name="gun-turret",position={382,128},force="player"})
  for i=1,9 do
    assert(surface.create_entity{name="medium-biter",position={364+math.floor(i/3)*1.5,125+(i%3)*2},force="enemy"})
  end
  local link=storage.fed_link
  link.roles,link.world,link.session={operation="off",tactic="ready"},"qa","wounded-escort"
  local bank=storage.fed_director
  bank.credits=12
  local rules=budget.rules(ruleset.get())
  rules.recruit_limit=mode=="whole" and 4 or 6
  local s=combat.state()
  local id,count=combat.defend(s,rules,tick,nest,turret,true)
  assert(id and count==rules.recruit_limit and budget.book(bank,id,count,tick,rules),"failed to commit the real fighters")
  bank.next_wave=tick+36000
  local op=s.operations[id]
  assert(#op.group.members==count and op.group.command.target==turret)
  -- A controlled injury and death establish the trigger. They go through the
  -- engine while the group's commands, escrow, movement and reports remain live.
  local members=op.group.members
  local injured,casualty=members[2],members[count]
  return {start=tick,op=op,nest=nest,turret=turret,injured=injured,casualty=casualty,origin=nest.position,spent=bank.spent}
end

-- Walking home targets the operation's one home tile: a free tile next to the
-- spawner, outside its collision box and within the 12-tile search radius.
local function home_tile(q)
  local home=assert(q.op.home_tile,"walk home without a home tile")
  local box=q.nest.prototype.collision_box
  local dx,dy=home.x-q.origin.x,home.y-q.origin.y
  assert(distance(home,q.origin)<=12 and (dx<box.left_top.x or dx>box.right_bottom.x or
    dy<box.left_top.y or dy>box.right_bottom.y),"home tile is not next to the spawner: "..serpent.line(home))
  return home
end

script.on_nth_tick(1,function(e)
  local tick=e.tick
  local mode=script.test_arg
  if not mode or tick<600 or not game.get_player(1) then return end
  if not storage.qa_escort then storage.qa_escort=arrange(tick) end
  local q,link=storage.qa_escort,storage.fed_link
  link.last_packet=tick
  local op=q.op
  if not q.hurt and distance(q.injured.position,q.origin)>23 then
    q.hurt=tick
    q.injured.damage(q.injured.max_health*.75,game.forces.player,"physical",q.turret)
    assert(q.injured.valid and q.injured.health<q.injured.max_health*.45)
    q.casualty.die(game.forces.player,q.turret)
    assert(op.deaths==1,"native death event did not reach the committed roster")
  end
  local pending=link.pending["tactic:"..op.id]
  if not q.choice and pending and pending.options.evacuate then
    bridge.receive{tick=tick,source_port=link.host_port,
      player_index=game.is_multiplayer() and 0 or game.connected_players[1].index,
      payload=helpers.table_to_json{v=1,kind="choice",world=link.world,session=link.session,
        role="tactic",group=tostring(op.id),request=pending.request,generation=pending.generation,option="evacuate"}}
    q.choice=tick
  end
  local rescue=op.battle and op.battle.rescue
  if rescue and not q.detached then
    local g=rescue.group
    assert(q.choice and #g.members==2 and rescue.members[q.injured.unit_number]=="injured")
    assert(#op.group.members==3 and op.group.command.target==q.turret)
    q.home=home_tile(q)
    assert(g.command.type==defines.command.go_to_location and distance(g.command.destination,q.home)<.1 and
      distance(rescue.command_point,q.home)<.1,"expected home tile at "..serpent.line(q.home)..", got "..serpent.line(g.command))
    assert(storage.fed_director.spent==q.spent and not storage.fed_director.booked[g.unique_id],"escort was charged a second time")
    q.detached=tick
    q.initial_distance=distance(q.injured.position,q.home)
    q.escort_group=g
    assert(q.initial_distance>20,"escort started inside the nest recruitment area")
    if mode=="foreign" then
      q.foreign_point={x=398,y=156}
      g.set_command{type=defines.command.go_to_location,destination=q.foreign_point,distraction=defines.distraction.none}
      g.start_moving()
    end
    q.turret.destroy()
  elseif rescue and op.primary_end then
    assert(q.escort_group.valid and storage.fed_director.booked[op.id],"objective loss orphaned the rescue")
    q.outlived_target=true
  elseif op.battle and op.battle.rescue_all and not q.detached then
    assert(mode=="whole" and q.choice and #op.group.members==3 and op.phase=="evacuate")
    q.home=home_tile(q)
    assert(op.group.command.type==defines.command.go_to_location and distance(op.group.command.destination,q.home)<.1,
      "expected home tile at "..serpent.line(q.home)..", got "..serpent.line(op.group.command))
    q.detached,q.initial_distance=tick,distance(q.injured.position,q.home)
    assert(q.initial_distance>20)
  end
  local result=op.battle and op.battle.rescue_result
  if result then
    if mode=="foreign" then
      assert(result.status=="ownership changed" and result.returned==0 and result.injured_returned==0)
      assert(q.escort_group.valid and distance(q.escort_group.command.destination,q.foreign_point)<.1)
    else
      if mode=="detached" then
        assert(q.outlived_target and not q.escort_group.valid and result.returned==2 and result.status=="home")
      else
        assert(result.returned==3 and result.status=="survivors returned","whole escort: "..serpent.line(result))
      end
      assert(result.injured_returned==1 and result.deaths==0)
      assert(q.injured.valid and distance(q.injured.position,q.home)<=14 and
        q.initial_distance-distance(q.injured.position,q.home)>7,"wounded fighter did not walk back")
    end
    assert(not combat.state().operations[op.id] and not storage.fed_director.booked[op.id] and storage.fed_director.spent==q.spent)
    log(string.format("WOUNDED-ESCORT mode=%s status=%s returned=%d wounded_home=%d home=%.1f,%.1f start_distance=%.2f end_distance=%.2f ticks=%d spent=%d",
      mode,result.status,result.returned,result.injured_returned,q.home.x,q.home.y,q.initial_distance,
      distance(q.injured.position,q.home),tick-q.detached,q.spent))
    log("ENEMY-DIRECTOR-PASS wounded-escort")
    script.finish_test(true)
  end
  assert(tick-q.start<1500,"no completed wounded escort")
end)
