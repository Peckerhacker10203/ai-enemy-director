-- A scout the base sends brings home a radar outside every nest's view, and the next
-- group of the base's own hatched units goes for it. Only the test world's terrain,
-- initial bank, peace until the scout may leave and the moment the group gathers are
-- fixed; whole-run in scout-loop shows groups the engine forms itself.
local combat=require("field.engagements")
local waves=require("campaign.waves")
local adoption=require("campaign.wave_adoption")
local VIEW=36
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
  storage.qa_distant={start=tick,nest=n,target=target}
end

local function near_nest(map,p)
  return map.count_entities_filtered{position=p,radius=VIEW,type="unit-spawner",limit=1}>0
end

-- The free units of the nest and its neighbors gather, and the product takes the group
-- over as it takes one the engine gathered.
local function gather(qa,tick)
  local map=qa.nest.surface
  local free={}
  for _,u in ipairs(map.find_entities_filtered{position=qa.nest.position,radius=48,type="unit",force="enemy"}) do
    if u.commandable.spawner and not u.commandable.parent_group then free[#free+1]=u end
  end
  assert(#free>=12,"only "..#free.." hatched units near the nest")
  table.sort(free,function(a,b) return a.unit_number<b.unit_number end)
  local group=map.create_unit_group{position=qa.nest.position,force="enemy"}
  for i=1,12 do group.add_member(free[i]) end
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  return assert(waves.state().records[group.unique_id],"the product did not take the group over")
end

script.on_nth_tick(1,function(e)
  local tick=e.tick
  if not game.get_player(1) or tick<600 then return end
  if not storage.qa_distant then arrange(tick) end
  local qa,s=storage.qa_distant,combat.state()
  local map=qa.nest.surface
  if tick==qa.start+5400 then
    map.peaceful_mode=false
    storage.fed_director.credits,storage.fed_director.maturity,storage.fed_director.income_tick=180,100,tick
  end
  -- Exercise this registered origin on each opportunity, without waiting for the
  -- campaign to visit unrelated starting-map sectors again.
  if not qa.delivered then s.offer=s.index[qa.nest.unit_number] end
  assert(qa.target.valid)
  if qa.target.health<qa.target.max_health then
    local wave=assert(qa.wave,"the radar was hit before a wave went for it")
    assert(wave.group.valid,"the radar was hit without the wave")
    local closest=math.huge
    for _,u in ipairs(wave.group.members) do
      closest=math.min(closest,dist(u.position,qa.target.position))
    end
    assert(closest<=20,"the radar was hit, but no member of the wave stands at it: "..closest)
    assert(qa.out,"the wave hit the radar without leaving the view of the nests")
    log("DISTANT-FRONT "..helpers.table_to_json{distance=dist(qa.nest.position,qa.target.position),carried=qa.carried,
      delivered=qa.delivered,gathered=qa.gathered,left=qa.left,out=qa.out,hit=tick,members=#wave.group.members,phase=wave.phase})
    log("ENEMY-DIRECTOR-PASS distant-front")
    script.finish_test(true)
    return
  end
  if tick%15~=1 then return end
  for id,trip in pairs(s.missions or {}) do
    local carried=trip.field_notes.cards[1]
    if carried and not qa.carried then
      -- The card is a remote sighting: its target lies beyond the nest's own
      -- 36 tiles. Hatchlings start in their nest's spawning area, a few
      -- tiles out, so the scout itself may still stand inside them when it
      -- sees the target.
      assert(carried.id==qa.target.unit_number and not near_nest(map,qa.target.position))
      -- The scout is reconnaissance: one recon credit, outside the front ledger.
      local ledger=storage.fed_director
      assert(ledger.recon_booked[id]==1 and not ledger.booked[id])
      qa.carried=tick
    end
  end
  if not qa.delivered then
    for _,base in pairs(s.bases or {}) do
      for _,card in ipairs(base.book.cards) do
        if card.id==qa.target.unit_number and card.delivered then
          assert(qa.carried,"the base knows the radar without a scout")
          qa.delivered=tick
        end
      end
    end
  elseif not qa.wave then
    qa.wave,qa.gathered=gather(qa,tick),tick
  elseif not qa.left then
    -- It gathers at the base until it has its mass or its time is over, and then chooses.
    local target=qa.wave.target
    if target then
      assert(target.card and target.card.id==qa.target.unit_number,"the wave does not go for the radar: "..serpent.line(target))
      assert(storage.fed_director.operations==0,"a front was paid for the radar")
      qa.left=tick
    end
  elseif qa.wave.group.valid and not qa.out and not near_nest(map,qa.wave.group.position) then
    qa.out=tick
  end
  if tick>qa.start+18000 then
    local trips,list={},{}
    for id,t in pairs(s.missions or {}) do trips[id]={type=t.spec.kind,stage=t.field_notes.stage,
      at=t.scout.valid and t.scout.position,target=t.destination} end
    for id,w in pairs(waves.state().records) do list[#list+1]={phase=w.phase,base=w.base,target=w.target and w.target.kind,card=w.target and w.target.card and w.target.card.name} end
    error("distant timeout "..helpers.table_to_json{carried=qa.carried,delivered=qa.delivered,gathered=qa.gathered,left=qa.left,out=qa.out,
      trips=trips,waves=list})
  end
end)
