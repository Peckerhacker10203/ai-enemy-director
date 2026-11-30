-- Real native units report and reacquire a radar outside every registered nest's
-- view. Only the test world's terrain, initial bank, and model choices are fixed.
local session=require("inference.map_session")
local combat=require("field.engagements")
local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end

local function arrange(tick)
  local map=game.surfaces.nauvis
  map.peaceful_mode=true
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_evolution_factor(.8,map)
  game.forces.enemy.set_ammo_damage_modifier("melee",-.99)
  game.forces.enemy.set_ammo_damage_modifier("biological",-.99)
  local center={x=320,y=0}
  map.request_to_generate_chunks(center,5)
  map.force_generate_chunk_requests()
  for _,e in ipairs(map.find_entities_filtered{area={{205,-115},{435,115}}}) do if e.type~="character" then e.destroy() end end
  local tiles={}
  for x=205,435 do for y=-115,115 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  map.set_tiles(tiles)
  local n=assert(map.create_entity{name="biter-spawner",position=center,force="enemy"})
  combat.on_spawned{spawner=n}
  local d=({{1,0},{0,1},{-1,0},{0,-1}})[n.unit_number%4+1]
  local function relative(forward,across)
    return {x=center.x+forward*d[1]+across*d[2],y=center.y+forward*d[2]-across*d[1]}
  end
  for row=0,3 do for col=-3,3 do
    if row~=0 or col~=0 then
      local nest=assert(map.create_entity{name=(row+col)%2==0 and "biter-spawner" or "spitter-spawner",
        position=relative(-row*19,col*20),force="enemy"})
      combat.on_spawned{spawner=nest}
    end
  end end
  local target=assert(map.create_entity{name="radar",position=relative(70,0),force="player"})
  local ledger=storage.fed_director
  ledger.maturity,ledger.credits,ledger.income_tick=100,180,tick
  ledger.next_wave,ledger.grace_until=tick+5400,tick
  local link=storage.fed_link
  link.roles,link.world,link.session={operation="ready",tactic="ready",brain="off"},"qa","distant-front"
  storage.qa_distant={start=tick,nest=n,target=target,sources={},homes={},ids={}}
end

local function choose(qa,s,link,key,p,tick)
  local role,group=key:match("^([^:]+):(.+)$")
  local choice
  if role=="operation" and group=="front" then
    for _,v in ipairs(s.proposed or {}) do
      if v.nest==qa.nest and v.kind=="scout" and not qa.dispatched then
        choice=v.id
        qa.dispatched=true
      elseif v.nest==qa.nest and v.kind=="lead" and v.capacity==60 and v.contact_id==qa.target.unit_number then
        assert(qa.carried and not v.target and v.report and not v.report.valid)
        choice=v.id
        qa.offered=tick
      end
    end
    choice=choice or "wait"
  elseif group:match("^muster:") then choice="advance"
  elseif role=="tactic" then choice="objective/"..qa.target.unit_number end
  if not choice or not p.options[choice] then return end
  session.receive{source_port=link.host_port,player_index=game.is_multiplayer() and 0 or game.connected_players[1].index,
    tick=tick,payload=helpers.table_to_json{v=1,kind="choice",world=link.world,session=link.session,
      role=role,group=group,request=p.request,generation=p.generation,option=choice}}
end

script.on_nth_tick(1,function(e)
  local tick=e.tick
  if not game.get_player(1) or tick<600 then return end
  if not storage.qa_distant then arrange(tick) end
  local qa,s,link=storage.qa_distant,combat.state(),storage.fed_link
  if tick==qa.start+5400 then
    game.surfaces.nauvis.peaceful_mode=false
    storage.fed_director.credits,storage.fed_director.maturity,storage.fed_director.income_tick=180,100,tick
  end
  -- Exercise this registered origin on each opportunity, without waiting for the
  -- campaign to visit unrelated starting-map sectors again.
  s.offer=s.index[qa.nest.unit_number]
  if not qa.group and tick%120==0 then
    for _,u in ipairs(qa.nest.surface.find_entities_filtered{position=qa.nest.position,radius=110,type="unit",force="enemy"}) do
      if u.commandable.spawner then qa.homes[u.unit_number]=u.commandable.spawner.unit_number end
    end
  end
  assert(qa.target.valid)
  qa.target.health=qa.target.max_health
  link.last_packet=tick
  for key,p in pairs(link.pending) do if not p.choice then choose(qa,s,link,key,p,tick) end end
  if tick%15~=1 then return end
  for id,trip in pairs(s.missions or {}) do
    if trip.spec.kind=="scout" then
      local carried=trip.field_notes.cards[1]
      if carried and not qa.carried then
        -- The card is a remote sighting: its target lies beyond the nest's own
        -- 36 tiles. Hatchlings start in their nest's spawning area, a few
        -- tiles out, so the scout itself may still stand inside them when it
        -- sees the target.
        assert(carried.id==qa.target.unit_number and dist(qa.nest.position,qa.target.position)>36)
        -- The scout is reconnaissance: one recon credit, outside the front ledger.
        local ledger=storage.fed_director
        assert(ledger.recon_booked[id]==1 and not ledger.booked[id])
        qa.carried=tick
      end
    elseif trip.large_lead then
      assert(qa.offered and trip.cost==60)
      if not qa.group then
        assert(trip.battle.muster and not trip.group.command)
        qa.group=id
        for _,u in ipairs(trip.group.members) do
          assert(trip.recruits[u.unit_number] and u.commandable.parent_group==trip.group)
          qa.ids[u.unit_number]=true
          local home=qa.homes[u.unit_number]
          if home then qa.sources[home]=true end
        end
        assert(table_size(qa.ids)==60 and table_size(qa.sources)>=2)
      end
      if not qa.marched and not trip.battle.muster then
        assert(trip.group.command.destination and dist(trip.group.command.destination,qa.target.position)<1)
        assert(dist(trip.scout.position,qa.target.position)>36)
        qa.marched=tick
      end
    end
  end
  local op=qa.group and s.operations[qa.group]
  if op then
    assert(qa.marched and op.objective==qa.target and not s.missions[qa.group])
    for _,u in ipairs(op.group.members) do assert(qa.ids[u.unit_number]) end
    if not qa.seen then
      qa.seen=tick
      assert(dist(op.scout.position,qa.target.position)<=math.min(36,op.scout.prototype.vision_distance or 30)+1)
    end
    if op.hits>0 then
      -- The lead is the only front: 60 recruits from the main bank, one operation.
      assert(storage.fed_director.spent==60 and storage.fed_director.operations==1)
      log("DISTANT-FRONT "..helpers.table_to_json{distance=dist(qa.nest.position,qa.target.position),
        recruits=table_size(qa.ids),sources=table_size(qa.sources),paid=storage.fed_director.spent,
        carried=qa.carried,offered=qa.offered,departed=qa.marched,reacquired=qa.seen,hit=tick,group=qa.group})
      log("ENEMY-DIRECTOR-PASS distant-front")
      script.finish_test(true)
    end
  end
  if tick>qa.start+9800 then
    local trips={}
    for id,t in pairs(s.missions or {}) do trips[id]={type=t.spec.kind,stage=t.field_notes.stage,
      at=t.scout.valid and t.scout.position,target=t.destination} end
    error("distant timeout "..helpers.table_to_json{dispatched=qa.dispatched,seen=qa.carried,
      offered=qa.offered,march=qa.marched,group=qa.group,spent=storage.fed_director.spent,trips=trips})
  end
end)
