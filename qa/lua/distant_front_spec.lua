package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local trips=require('field.missions')
local intel=require('field.intelligence')
local planner=require('campaign.operation_planner')
local budget=require('campaign.wave_budget')
local session=require('inference.map_session')
local function scenario(change,preferred)
  local f=fixture()
  local opts={brain='off',difficulty='nightmare',experience=preferred~=nil,economy={start_credits=180,credit_cap=180,
    recruit_max=60,active_limit=180,max_fronts=3}}
  local rules=budget.rules(opts)
  rules.model_missions=true
  local state=budget.new(0,rules)
  state.maturity=100
  storage.fed_director=state
  local s=combat.state()
  local n
  for i=0,2 do
    local origin=f.entity('unit-spawner','biter-spawner',-24*i,0,f.enemy)
    combat.on_spawned{spawner=origin}
    n=n or origin
    for j=1,40 do f.guard(origin,j%2==0 and 'small-spitter' or 'small-biter') end
  end
  local scout
  for _,v in ipairs(intel.propose(s,n,600,rules)) do if v.kind=='scout' then scout=v end end
  local p=scout.position
  local target=f.entity('radar','radar',p.x*1.58,p.y*1.58,f.player)
  local scout_offer=budget.offer(state,rules,600,0,false)
  local id,count=trips.launch(s,scout,scout_offer,600)
  assert(budget.book(state,id,count,600,scout_offer) and count==1)
  local courier=s.missions[id]
  courier.scout.position=p
  trips.update(s,630,rules)
  local carried=courier.field_notes.cards[1]
  assert(carried and carried.id==target.unit_number)
  if preferred then
    local key=carried.front
    local sector=require('field.contact_map').sector(target.position)
    local trials=require('campaign.brood_trials')
    for i=1,4 do
      local ranged=i%2==0 and 8*preferred or 4
      assert(trials.record({sector=sector,front=key,objective=target.name,target_id=target.unit_number,
        started=10*i,cost=8,melee=8-ranged,ranged=ranged,dead_melee=0,dead_ranged=0,
        max_health=target.max_health,damage=i%2==0 and 80 or 12,observed=true},10*i+5))
    end
    assert(trials.evidence(sector,key,630,target).preferred_ranged==preferred)
  end
  courier.scout.position=n.position
  budget.release_missing(state,trips.update(s,645,rules))
  assert(not s.missions[id])
  if preferred==.75 then
    f.enemy.get_evolution_factor=function() return .95 end
    game.forces.player=f.player
    f.player.recipes={['gun-turret']={enabled=true},['laser-turret']={enabled=true}}
    prototypes={entity={['small-biter']={collision_mask={layers={player=true}}},['gun-turret']={attack_parameters={range=18}},['laser-turret']={attack_parameters={range=24}},
      ['fed-siege-spitter']={attack_parameters={range=20}},['fed-reserve-spitter']={attack_parameters={range=14}}}}
    local actions=require('campaign.strategy_actions')
    local candidates=actions.brood_candidates(intel.propose(s,n,645,rules),645,rules)
    local choice
    for _,v in ipairs(candidates) do if v.id=='incubate-ranged' then choice=v end end
    assert(choice and not choice.target and actions.current(choice,645,rules),'returned report cannot propose remote research')
    local card=require('field.bases').book(s,n).cards[1]
    card.health=card.health-25
    assert(not actions.purchase(choice,646,rules),'delayed research used an outdated scout report')
    card.health=card.health+25
    assert(not actions.purchase(choice,choice.lead.fresh_until+1,rules),'expired report purchased research')
  end
  local old_position={x=target.position.x,y=target.position.y}
  if change=='gone' then target.valid=false
  elseif change=='moved' then target.position={x=old_position.x+9,y=old_position.y}
  elseif change=='wall' then f.entity('wall','stone-wall',old_position.x+2,old_position.y,f.player) end
  local offer=assert(budget.offer(state,rules,900,0,false))
  planner.model_operation(offer,900,opts)
  local spec
  for _,v in ipairs(s.proposed or {}) do if v.kind=='lead' then spec=v end end
  assert(spec and spec.capacity==60 and not spec.target,'returned fresh report never offered 60 physical animals')
  local pending=storage.fed_link.pending['operation:front']
  local reply={v=1,kind='choice',world='w',session='s',role='operation',group='front',
    request=pending.request,generation=pending.generation,option=spec.id}
  session.receive{source_port=10,player_index=1,tick=906,payload=helpers.table_to_json(reply)}
  local gid,size=planner.model_operation(offer,915,opts)
  assert(size==60 and budget.book(state,gid,size,915,offer))
  local trip=s.missions[gid]
  assert(trip and trip.battle.muster and not trip.group.command,'group skipped physical gathering')
  if preferred then
    assert(trip.trial.requested_ranged==preferred,'distant report lost the learned front ratio')
    assert(trip.trial.ranged==size*preferred,'paid animals do not match the learned mix')
  end
  assert(not trips.launch(s,spec,offer,920),'duplicate raid on the same reported objective')
  local point=trip.battle.muster.point
  for _,u in ipairs(trip.group.members) do u.position=point end
  trips.update(s,1020,rules)
  assert(trip.group.command.destination.y==old_position.y and not trip.group.command.target)
  if change=='foreign' then trip.group.set_command{type=defines.command.attack,target=target} end
  if change=='joined' then trip.group.add_member(f.guard(n,'small-biter')) end
  for _,u in ipairs(trip.group.members) do u.position={x=old_position.x,y=old_position.y-12} end
  if change=='expired' then
    -- The window the card's delivery opened ends during the march, before
    -- the march deadline does.
    spec.fresh_until=1100
    trips.update(s,spec.fresh_until+15,rules)
  else trips.update(s,1140,rules) end
  if change=='present' then
    local op=s.operations[gid]
    assert(op and not s.missions[gid] and op.objective==target and op.group==trip.group and op.phase=='objective')
    assert(op.group.command.target==target and state.operations==2 and state.spent==61)
    if preferred then
      local melee={}
      for _,u in ipairs(op.group.members) do if op.recruits[u.unit_number]=='melee' then melee[#melee+1]=u end end
      local turret=f.entity('ammo-turret','gun-turret',target.position.x+1,target.position.y,f.player)
      local function bounds(u)
        return {left_top={x=u.position.x-1,y=u.position.y-1},right_bottom={x=u.position.x+1,y=u.position.y+1}}
      end
      target.bounding_box=bounds(target)
      for i=1,3 do
        melee[i].prototype.attack_parameters={range=1}
        melee[i].bounding_box=bounds(melee[i])
      end
      assert(combat.hit(melee[1],target,1,99))
      combat.death(melee[1],turret);combat.death(melee[2],turret);combat.death(melee[3])
      assert(op.trial.engaged_losses==1 and op.trial.approach_losses==1 and op.trial.dead_melee==3,
        'unknown loss should count in total deaths only')
      -- A party which dies at the distant objective cannot deliver its combat measurements.
      local trials=require('campaign.brood_trials')
      local samples=trials.summary(1140).samples
      op.trial.uncertain=false
      op.lethal_hit=true
      op.deaths=op.cost
      target.valid=false
      op.group.destroy()
      combat.update(1155,rules)
      assert(trials.summary(1155).samples==samples,'lost expedition supplied a new combat trial')
      local last=storage.fed_recent_decisions[#storage.fed_recent_decisions]
      assert(last.event=='outcome' and last.outcome=='lost-contact' and
        not last.summary:find('lethal') and not last.summary:find('damage'),
        'an unwitnessed distant kill reached strategic history')
    end
  elseif change=='foreign' then
    assert(not s.operations[gid] and not s.missions[gid] and trip.group.valid and trip.group.command.target==target)
  elseif change=='joined' then
    assert(not s.operations[gid] and not s.missions[gid] and trip.group.valid and #trip.group.members==61)
  else
    for _,u in ipairs(trip.group.members) do u.position=old_position end
    trips.update(s,change=='expired' and spec.fresh_until+30 or 1155,rules)
    assert(not s.operations[gid] and trip.group.command.destination.x==n.position.x and
      trip.group.command.destination.y==n.position.y,'changed or expired report did not recall the paid group: '..change)
  end
end
for _,change in ipairs{'present','gone','moved','wall','expired','foreign','joined'} do scenario(change) end
scenario('present',.25)
scenario('present',.75)
print('PASS physical scout report, 60 paid recruits to a distant radar, local reacquisition, stale/missing/changed targets and foreign ownership')
