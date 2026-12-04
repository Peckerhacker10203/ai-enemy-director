local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local map_rules=require('campaign.map_rules')
local bridge=require("inference.map_session")
local intelligence=require('field.intelligence')
local bases=require('field.bases')
local paired={['two-split']='split',['two-concentrate']='reinforce',['one-concentrate']='reinforce',
  ['split-rebuilt']='split'}
local function two_gaps(mode) return paired[mode] and mode~='one-concentrate' end
-- In these variants a paid bearer carries the opening report home through
-- the homecoming refusal checks, exactly once.
local function bears_report(mode) return mode=='factory' or paired[mode] and mode~='split-rebuilt' end

local function place(surface,name,x,y,force)
  return assert(surface.create_entity{name=name,position={x,y},force=force or 'player',raise_built=true})
end

local function book(q,tick,secondary)
  local s=game.surfaces.nauvis
  local y=secondary and 325 or 317
  local nest=place(s,'biter-spawner',script.test_arg=='factory' and 298 or 303,y,'enemy')
  for i=0,7 do
    local guard=script.test_arg=='factory' and i>=4
    place(s,script.test_arg=='wall-loss' and 'small-biter' or 'medium-biter',
      (guard and 299 or 314)+i%3,(guard and 310 or y)+math.floor(i/3),'enemy')
  end
  local rules=budget.rules(map_rules.get())
  rules.recruit_limit,rules.model_missions=4,true
  local st=combat.state()
  local id,cost=combat.launch(st,rules,tick,nest,secondary and q.radar or q.wall or q.gun,'objective',true)
  assert(id and cost==4 and budget.book(storage.fed_director,id,cost,tick,rules),'independently paid group missing')
  return st.operations[id]
end

local function setup(tick)
  local mode=script.test_arg
  local s=game.surfaces.nauvis
  s.request_to_generate_chunks({320,320},3)
  s.force_generate_chunk_requests()
  for _,entity in ipairs(s.find_entities_filtered{area={{260,250},{380,390}}}) do
    if entity.type~='character' then entity.destroy() end
  end
  local tiles={}
  for x=260,380 do for y=250,390 do
    local wet=mode=='hidden-detour' and x>=321 and x<=323 and y>=270 and y<=370
    tiles[#tiles+1]={name=wet and 'water' or 'grass-1',position={x,y}}
  end end
  s.set_tiles(tiles)
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_ammo_damage_modifier('melee',-.94)
  game.forces.player.set_ammo_damage_modifier('bullet',mode=='factory' and -.5 or -.93)
  local link=storage.fed_link
  link.roles,link.world,link.session={operation='ready',tactic='ready',brain='off'},'qa','factory-opening'
  storage.fed_director.credits=24
  local q={start=tick}
  q.gun=place(s,'gun-turret',mode=='factory' and 323 or 316,mode=='factory' and 327 or 332)
  if mode~='wall-loss' then
    local magazines=two_gaps(mode) and 1 or 30
    assert(q.gun.insert{name='firearm-magazine',count=magazines}==magazines)
  end
  q.radar=place(s,'radar',320,332)
  if mode=='two-split' or mode=='two-concentrate' then q.radar.health=30 end
  q.decoy=place(s,'substation',317,310)
  q.plant=place(s,mode=='infrastructure' and 'steel-chest' or 'assembling-machine-2',mode=='same-side' and 317 or 340,320)
  for y=308,332 do
    local wall=y<317 or y>323
    if two_gaps(mode) then wall=y<312 or (y>=319 and y<=321) or y>328 end
    if wall then place(s,'stone-wall',327,y) end
  end
  if mode=='wall-loss' then
    q.helpers={}
    for y=317,323 do
      local wall=place(s,'stone-wall',327,y)
      if y==320 then q.wall=wall wall.health=.5 end
      if y>=318 and y<=322 and y~=320 then
        -- Existing unaffiliated biters damage the adjacent wall pieces in
        -- native combat. Only the lead's roster can earn an interior hit.
        wall.health=.5
        local ally=place(s,'small-biter',325,y,'enemy')
        ally.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
        q.helpers[#q.helpers+1]={unit=ally,wall=wall}
      end
    end
    -- Start with an unbroken perimeter; the paid group has to create the
    -- opening by ordinary engine combat before selecting the factory.
    game.forces.enemy.set_ammo_damage_modifier('melee',0)
  end
  if mode=='crossfire' then
    local gun=place(s,'gun-turret',332,328)
    gun.insert{name='firearm-magazine',count=20}
  elseif mode=='partial' then
    for x=322,331 do for y=303,306 do place(s,'stone-wall',x,y) end end
  end
  q.op=book(q,tick)
  if mode=='factory' then
    -- Reproducible live-fire challenge. The turret has ordinary magazines,
    -- an in-range paid target and the native firing and damage mechanics.
    q.gun.shooting_target=q.op.scout
  end
  q.spent=storage.fed_director.spent
  if not paired[mode] and mode~='keep' and mode~='reinforce' then storage.fed_director.next_wave=tick+36000 end
  return q
end

local function reply(link,role,group,option,tick)
  local p=link.pending[role..':'..group]
  if not p or not p.options[option] or p.choice then return end
  bridge.receive{tick=tick,source_port=link.host_port,
    player_index=game.is_multiplayer() and 0 or game.connected_players[1].index,
    payload=helpers.table_to_json{v=1,kind='choice',world=link.world,session=link.session,
      role=role,group=group,request=p.request,generation=p.generation,option=option}}
  return true
end

local function state(q,op,tick)
  local b,link=op.battle,storage.fed_link
  local r=b and b.corridor
  local p=link.pending['tactic:'..op.id]
  if p then
    for id in pairs(p.options) do
      if id:find('cross/',1,true)==1 then
        if q.wall and q.wall.valid then return end
        assert(r and r.goal==q.plant and r.goal~=q.decoy,'same-side bait selected')
        assert(script.test_arg~='crossfire' and script.test_arg~='same-side' and
          script.test_arg~='partial' and script.test_arg~='hidden-detour','unsafe opening offered')
        if op==q.rear then
          assert(q.operational=='reinforce' or q.operational=='split','second mission changed without a model decision')
          assert(script.test_arg~='split-rebuilt','sealed route offered to the model')
        end
        reply(link,'tactic',tostring(op.id),id,tick)
      end
    end
  end
  if op.phase=='cross_opening' and not q['cross'..op.id] then
    local cmd=op.group.command
    assert(cmd and cmd.type==defines.command.go_to_location and cmd.distraction==defines.distraction.none)
    assert(cmd.destination.x>327 and r and r.path and op.objective==q.plant)
    q['cross'..op.id]=tick
  elseif op.phase=='interior_attack' and not q['strike'..op.id] then
    local cmd=op.group.command
    assert(q['cross'..op.id] and cmd and cmd.type==defines.command.attack and cmd.target==q.plant
      and cmd.distraction==defines.distraction.none and r.inside)
    local count=0
    for _,u in ipairs(op.group.members) do
      if u.position.x>328 and r.crossed[u.unit_number] and op.recruits[u.unit_number] then count=count+1 end
    end
    assert(count>=2,'no physical crossing by the paid squad')
    q['strike'..op.id]=tick
  end
end

local function check_homecoming(q,op,tick)
  local campaign=combat.state()
  local book=assert(bases.book(campaign,op.nest),'paid nest has no base notebook')
  local hit=assert(op.battle.opening_hit,'distant interior hit had no paid bearer')
  local witness=hit.witness
  local home={x=op.nest.position.x+6,y=op.nest.position.y}
  assert(not book.opening,'the base notebook held an opening report before the paid bearer came home')
  assert(witness.teleport(home))
  local foreign=assert(op.nest.surface.create_unit_group{position=home,force=op.nest.force})
  foreign.add_member(witness)
  assert(witness.commandable.parent_group==foreign and op.recruits[witness.unit_number])
  intelligence.deliver_opening(campaign,op,tick)
  assert(not book.opening,'another group delivered a report from the old mission')
  op.group.add_member(witness)
  assert(witness.commandable.parent_group==op.group)
  op.group.set_command{type=defines.command.stop,distraction=defines.distraction.none}
  intelligence.deliver_opening(campaign,op,tick)
  assert(not book.opening,'a foreign command delivered the old mission report')
  op.group.set_command{type=defines.command.attack,target=op.target,distraction=defines.distraction.none}
  intelligence.deliver_opening(campaign,op,tick)
  assert(book.opening and book.opening.seen==hit.seen,'a paid bearer reaching home lost its report')
  q.homecoming=(q.homecoming or 0)+1
end

script.on_nth_tick(1,function(event)
  if not script.test_arg or event.tick<600 or not game.get_player(1) then return end
  local tick=event.tick
  if not storage.qa_factory then storage.qa_factory=setup(tick) end
  local q,link=storage.qa_factory,storage.fed_link
  local mode=script.test_arg
  link.last_packet=tick
  if q.op.battle.shot_tick and q.op.battle.source_name=='gun-turret' then q.observed_shot=q.op.battle.shot_tick end
  if q.helpers and not q.wall.valid then
    assert(q.op.battle.wall_loss,'outer wall loss was not witnessed by its paid attacker')
    for _,row in ipairs(q.helpers) do
      if row.wall.valid then
        if not row.sent then
          row.unit.commandable.set_command{type=defines.command.attack,target=row.wall,distraction=defines.distraction.none}
          row.sent=true
        end
      elseif not row.held and row.unit.valid then
        row.unit.commandable.set_command{type=defines.command.stop,distraction=defines.distraction.none}
        row.held=true
      end
    end
  end
  state(q,q.op,tick)
  local c=storage.fed_combat.corridors and storage.fed_combat.corridors.counts or {}
  if q['cross'..q.op.id] then
    if (mode=='rebuilt' or mode=='rebuilt-inside') and not q.rebuilt then
      for y=317,323 do place(game.surfaces.nauvis,'stone-wall',mode=='rebuilt' and 327 or 332,y) end
      q.rebuilt=true
    elseif mode=='new-crossfire' and not q.second_gun then
      q.second_gun=place(game.surfaces.nauvis,'gun-turret',332,328)
      q.second_gun.insert{name='firearm-magazine',count=20}
    elseif mode=='foreign' and not q.foreign then
      q.foreign=place(game.surfaces.nauvis,'small-biter',314,322,'enemy')
      q.op.group.add_member(q.foreign)
      q.prior=q.op.group.command.destination
    elseif (paired[mode] or mode=='reinforce' or mode=='keep') and not q.rear and tick>=storage.fed_director.next_wave then
      q.rear=book(q,tick,true)
      q.spent=storage.fed_director.spent
      storage.fed_director.next_wave=tick+36000
    end
  end
  if q.rear then
    local key='opening:'..q.rear.id
    local menu=link.pending['operation:'..key]
    if menu and paired[mode] and not q.answer_tick then
      assert(menu.options.keep and menu.options.reinforce,'missing independently checked shared opening')
      assert((menu.options.split==true)==(two_gaps(mode)==true),'wrong observable pair of approaches '..
        serpent.line{menu.options,c,q.rear.scout.position,q.rear.battle.corridor.gap,q.op.battle.corridor.gap})
    end
    local choice=paired[mode] or (mode=='keep' and 'keep' or 'reinforce')
    if not q.answer_tick and reply(link,'operation',key,choice,tick) then
      q.operational=choice
      q.answer_tick=tick
      if mode=='split-rebuilt' then
        local y0=q.op.battle.corridor.gap.y<320 and 322 or 312
        for y=y0,y0+6 do place(game.surfaces.nauvis,'stone-wall',327,y) end
      end
    end
    state(q,q.rear,tick)
  end
  assert(q.spent==storage.fed_director.spent,'crossing charged the wave budget again')
  local passed
  if mode=='factory' or mode=='reinforce' or mode=='wall-loss' or mode=='infrastructure' then
    local op=q.rear or q.op
    passed=q['strike'..op.id] and op.hits>0 and op.damage>0 and q.plant.health<q.plant.max_health
      and (c.hits or 0)>0 and (mode~='reinforce' or c.reinforced==1)
    if passed then assert(q.spent==(mode=='reinforce' and 8 or 4) and (not q.wall or not q.wall.valid)) end
    if passed and mode=='factory' then
      assert(q.observed_shot and q.gun.valid and q.gun.health>0 and q.gun.damage_dealt>0,
        'expected an observed shot from the surviving gun: '..tostring(q.gun.valid and q.gun.damage_dealt))
      check_homecoming(q,op,tick)
    end
  elseif mode=='split-rebuilt' then
    passed=q.answer_tick and tick-q.answer_tick>=120 and not q['cross'..q.rear.id] and q.rear.objective==q.radar
  elseif paired[mode] then
    passed=q.rear and q['strike'..q.rear.id] and q.rear.hits>0 and q.op.hits>0
    if passed then
      local lead,rear=q.op.battle.corridor,q.rear.battle.corridor
      assert(q.spent==8 and lead.goal==q.plant and rear.goal==q.plant)
      assert((lead.key~=rear.key)==(q.operational=='split'),'formation used the wrong physical opening')
      local st=combat.state()
      -- Both nests stand eight tiles apart and share one base notebook, and
      -- the plant lies beyond nest sight. The rear's bearer must find the
      -- notebook empty and fill it by coming home (counted in ED-FACTORY).
      local book=assert(bases.book(st,q.rear.nest),'rear nest has no base notebook')
      assert(bases.book(st,q.op.nest)==book,'lead and rear nests keep separate notebooks')
      check_homecoming(q,q.rear,tick)
      local history=intelligence.opening_history(book,q.plant.position,tick)
      assert(book.opening.approach==q.operational and history and
        history:find(q.operational=='split' and 'second opening' or 'shared opening',1,true),
        'paid outcome missing its chosen approach from delivered strategic evidence')
      q.lead_gap,q.rear_gap=lead.gap,rear.gap
    end
  elseif mode=='keep' then
    passed=q.answer_tick and tick-q.answer_tick>60 and not q['cross'..q.rear.id] and q.rear.objective==q.radar
  elseif mode=='rebuilt' or mode=='rebuilt-inside' then
    passed=q.rebuilt and (c.geometry or 0)>0 and q.op.phase=='retreat' and not q['strike'..q.op.id]
  elseif mode=='new-crossfire' then
    passed=q.second_gun and (c.crossfire or 0)>0 and q.op.phase=='retreat' and not q['strike'..q.op.id]
  elseif mode=='foreign' then
    passed=q.foreign and not storage.fed_combat.operations[q.op.id] and q.op.group.valid and
      q.foreign.commandable.parent_group==q.op.group and q.op.group.command and
      q.op.group.command.destination.x==q.prior.x and not storage.fed_director.booked[q.op.id]
  elseif mode=='hidden-detour' then passed=(c.geometry or 0)>0
  elseif mode=='crossfire' then passed=(c.crossfire or 0)>0
  elseif mode=='partial' then passed=(c.partial or 0)>0
  elseif mode=='same-side' then passed=tick-q.start>=90 and (c.requested or 0)==0 end
  if passed then
    assert((q.homecoming or 0)==(bears_report(mode) and 1 or 0),'homecoming checks ran '..(q.homecoming or 0)..' times')
    log('ED-FACTORY '..helpers.table_to_json{mode=mode,counts=c,spent=q.spent,paid=q.rear and 8 or 4,
      objective_hits=q.op.hits,rear_hits=q.rear and q.rear.hits or nil,goal_damage=q.op.damage,liquid=q.operational,
      lead_gap=q.lead_gap,rear_gap=q.rear_gap,observed_shot=q.observed_shot,gun_health=q.gun.valid and q.gun.health or 0,
      gun_damage=q.gun.valid and q.gun.damage_dealt or 0,homecoming=q.homecoming or 0})
    log('ENEMY-DIRECTOR-PASS factory-opening')
    script.finish_test(true)
  end
  assert(tick-q.start<1100,'factory opening timed out '..serpent.line(c)..' phase '..tostring(q.op.phase)
    ..' rear '..tostring(q.rear and q.rear.phase)..' scout '..serpent.line(q.op.scout.valid and q.op.scout.position)
    ..' rear scout '..serpent.line(q.rear and q.rear.scout.valid and q.rear.scout.position))
end)
