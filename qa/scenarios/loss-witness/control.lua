-- Exercise native damage/death events on a bought group. Scripted hits keep
-- the order and damage types identical on both engine series.
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local trials=require('campaign.brood_trials')
local brief=require('campaign.strategy_brief')

script.on_nth_tick(60,function(event)
  if not script.test_arg or event.tick<600 then return end
  local tick=event.tick
  local map=game.surfaces.nauvis
  map.request_to_generate_chunks({320,320},2)
  map.force_generate_chunk_requests()
  for _,e in ipairs(map.find_entities_filtered{area={{272,272},{368,368}}}) do if e.type~='character' then e.destroy() end end
  local tiles={}
  for x=272,368 do for y=272,368 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  map.set_tiles(tiles)
  local function place(name,x,y,force)
    return assert(map.create_entity{name=name,position={320+x,320+y},force=force or 'enemy'})
  end
  local nest=place('biter-spawner',0,0)
  local target=place('lab',18,0,'player')
  storage.fed_combat=nil
  combat.on_spawned{spawner=nest}
  for i=1,18 do place(i%2==1 and 'small-biter' or 'small-spitter',i%4-2,4+math.floor(i/4)) end
  local r=budget.rules{difficulty='nightmare',experience=true,economy={start_credits=90,credit_cap=90,recruit_max=12}}
  r.model_missions=true
  local ledger=budget.new(0,r)
  ledger.maturity=100
  storage.fed_director=ledger
  local offer=assert(budget.offer(ledger,r,tick,0,false))
  local state=combat.state()
  local id,count=combat.launch(state,offer,tick,nest,target,'objective',true,12)
  assert(id and count>6 and budget.book(ledger,id,count,tick,offer),'could not buy a native trial')
  local op=state.operations[id]
  local trial=assert(op.trial)
  local victims={}
  for _,u in ipairs(op.group.members) do
    if u~=op.scout then victims[#victims+1]=u end
    assert(u.teleport{325+#victims%2,320+math.floor(#victims/2)})
  end
  local one,two=victims[1],victims[2]
  local friendly=script.test_arg=='observed'
  -- Control injuries from the victims' own force must never connect to a
  -- hostile killing blow. The later blast and physical finisher do connect.
  if friendly then
    one.damage(math.ceil(one.max_health*.36),nest.force,'fire',nest)
    assert(not (op.battle.hits and #op.battle.hits>0),'friendly injuries entered the hostile journal')
  end
  if script.test_arg=='changed-layout' then place('gun-turret',16,6,'player') end
  if script.test_arg=='unpaid-witness' or script.test_arg=='detached-reporter' then
    -- Keep both victims together. The only surviving observer in sight of
    -- their deaths joined the native group after the Director paid for it.
    for _,u in ipairs(op.group.members) do
      if u~=one and u~=two then assert(u.teleport{420,420}) end
    end
    local bystander=place('small-biter',6,4)
    op.group.add_member(bystander)
    assert(not op.recruits[bystander.unit_number])
    if script.test_arg=='detached-reporter' then
      local other=assert(map.create_unit_group{position={326,324},force='enemy'})
      assert(op.scout.teleport{326,324})
      other.add_member(op.scout)
      assert(op.scout.commandable.parent_group==other and op.recruits[op.scout.unit_number])
    end
  end
  assert(one.damage(math.ceil(one.max_health*.30),game.forces.player,'explosion',target)>0)
  assert(one.damage(10000,game.forces.player,'physical',target)>0)
  assert(two.damage(10000,game.forces.player,'physical',target)>0)
  local result=trials.effects(trial.sector,trial.front,tick)
  if friendly then
    assert(result.mixed_finish and result.clustered_losses,'real mixed or clustered loss missing')
    assert(brief.loss_pattern(trial.sector,trial.front,tick):find('different damage type',1,true))
    assert(not brief.loss_pattern(trial.sector,trial.front,tick+36001),'expired witness report')
  else
    assert(not result.mixed_finish and not result.clustered_losses,'credited an obsolete layout or an unpaid observer')
  end
  log('ED-LOSS '..helpers.table_to_json{variant=script.test_arg,paid=count,deaths=op.deaths,effects=result})
  log('ENEMY-DIRECTOR-PASS loss-witness')
  script.finish_test(true)
end)
