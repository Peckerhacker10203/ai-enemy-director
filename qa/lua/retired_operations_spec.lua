-- Retired operations (spec 5.2.12, 5.8 lost): every attack is a commanded
-- wave. Raids, leads, joint and mass operations and mobilization are gone:
-- the planner starts none, idle units are never recruited for an attack, and a
-- delivered card is a wave target. Defense and relief (nest_defense_spec) and colony
-- jobs (mission_drafts_spec) stay. A defense operation whose units all died ends lost.
package.path='mod/?.lua;'..package.path
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
game={forces={enemy=enemy,neutral={}},tick=0}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
defines={command={attack=1,go_to_location=2,wander=3,stop=9},distraction={none=0,by_enemy=1}}
storage={}
local surface={name='nauvis',index=1,peaceful_mode=false,get_tile=function() return {collides_with=function() return false end} end,
  find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end,get_random_chunk=function() end}
game.surfaces={nauvis=surface}
local function entity(id,kind,x,y,force)
  return {unit_number=id,name=kind,type=kind,position={x=x,y=y or 0},health=100,max_health=100,destructible=true,
    valid=true,active=true,surface=surface,force=force or player,prototype={vision_distance=30,speed=.2}}
end
local nest=entity(1,'unit-spawner',0,0,enemy)
nest.name='biter-spawner'
local drill=entity(2,'mining-drill',15)
local idle={}
for i=1,8 do
  local u=entity(40+i,'unit',2,0,enemy)
  u.name,u.commandable,u.ai_settings='small-biter',{spawner=nest},{join_attacks=true,allow_try_return_to_spawner=true}
  idle[i]=u
end
local formed=0
surface.create_unit_group=function()
  formed=formed+1
  local g={unique_id=500+formed,valid=true,is_script_driven=true,members={},surface=surface,force=enemy}
  g.add_member=function(u) u.commandable.parent_group=g g.members[#g.members+1]=u end
  g.set_command=function(c) g.command=c end
  g.start_moving=function() end
  g.destroy=function() g.valid=false end
  return g
end
local scan={}
surface.find_entities_filtered=function(q)
  if q.type=='unit' then return idle end
  return scan
end

local planner=require('campaign.operation_planner')
local session=require('inference.map_session')
local combat=require('field.engagements')
local bases=require('field.bases')
local budget=require('campaign.wave_budget')
local missions=require('field.missions')
-- The missions the planner starts. None of them leaves here.
local started={}
missions.launch=function(_,v) started[#started+1]=v.id end
session.request=function(role) error('the '..role..' model was asked for a mission') end
local function reset()
  storage={fed_generation=1,fed_link={roles={operation='ready'},pending={},outbox={},session='test'}}
  storage.fed_director=budget.new(0)
  combat.on_spawned{spawner=nest}
  started,formed={},0
end
local function retired(id)
  for _,prefix in ipairs{'raid:','lead:','joint:','mass:'} do
    if id:sub(1,#prefix)==prefix then return true end
  end
end
local offer={difficulty='medium',model_missions=true,recruit_limit=2,alternate_route=true,recon_open=true,reserve=true}

-- A nest that sees a factory building and holds a delivered remote card
-- starts neither a raid nor a lead. The card is a wave target instead: a
-- witnessed sector the base's waves aim at (regression, F10). An old card is
-- still searched by a scout.
do
  reset()
  local remote=entity(30,'mining-drill',120)
  local scout=entity(7,'unit',118,0,enemy)
  scout.commandable,scout.prototype={spawner=nest},{vision_distance=25}
  scan={drill}
  combat.report_contact{entity=remote,cause=scout,tick=100}
  local s=combat.state()
  local book,base=bases.book(s,nest)
  assert(book.cards[1] and book.cards[1].delivered==100,'the remote card was not delivered')
  -- The draft rotates its one reconnaissance place: two drafts of the old
  -- card start both of its missions.
  local seen={}
  for _,tick in ipairs{210,3810,3870} do planner.launch(offer,tick,{brain='off',difficulty='medium'}) end
  for _,id in ipairs(started) do
    assert(not retired(id),'the planner started a retired operation: '..id)
    seen[id]=true
  end
  assert(seen['search:1:30:100'],'the old card was not searched')
  local target=require('campaign.wave_targets').candidates(s,base.id,210)[1]
  assert(target and target.kind=='sector' and target.card.id==30,'a delivered card is no wave target')
end
print('PASS the planner starts no raid, lead, joint or mass operation; a delivered card is a wave target')

-- Idle units are never recruited for an attack: reference play only defends,
-- and the attack launch, the lead hand-over and the mobilization roster are
-- gone.
do
  reset()
  scan={drill}
  assert(planner.try_operation(budget.offer(storage.fed_director,budget.rules{difficulty='medium'},600,0,false),600)==nil)
  -- Hard keeps the reserve that defends; without an alarm it sends nothing.
  assert(planner.try_operation(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},660,0,false),660)==nil)
  assert(formed==0 and not next(combat.state().operations),'idle units were recruited for an attack')
  assert(planner.launch(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},690,0,false),690,
    {brain='off',difficulty='hard'})==nil and formed==0,'the planner recruited idle units for an attack')
  assert(combat.launch==nil and combat.adopt==nil,'the attack launch or the lead hand-over is still there')
  for _,name in ipairs{'campaign.front_recruits','campaign.coordinated_operation','campaign.mobilization'} do
    assert(not pcall(require,name),name..' still loads')
  end
end
print('PASS idle units are never recruited for an attack; the retired modules do not load')

-- A defense operation whose units all died ends lost: the death check comes
-- before the ownership check, whatever the engine did to the emptied group.
do
  reset()
  local records={}
  session.record=function(sector,outcome,tick,note) records[#records+1]={outcome=outcome,note=note} end
  local attacker=entity(61,'character',4,0)
  local g=surface.create_unit_group()
  for i=1,3 do g.add_member(idle[i]) end
  local op={id=g.unique_id,group=g,scout=idle[1],nest=nest,origin=nest.position,kind='defend',model=true,
    objective=attacker,objective_id=attacker.unit_number,objective_name='character',target=attacker,target_id=attacker.unit_number,
    destination=attacker.position,cost=3,deaths=0,hits=0,damage=0,generation=0,started=1900,
    sector='nauvis/0,0',recruits={}}
  for i=1,3 do op.recruits[idle[i].unit_number]=true end
  local s=combat.state()
  s.operations[op.id]=op
  for i=1,3 do
    combat.death(idle[i])
    idle[i].valid=false
  end
  -- The engine emptied the group and gave it a command of its own.
  g.members,g.command={},{type=defines.command.wander}
  combat.update(1920,budget.rules{difficulty='hard'})
  assert(not s.operations[op.id],'the lost defense stayed')
  local last=records[#records]
  assert(last and last.outcome=='failure' and last.note:find('End: lost.',1,true),
    'a defense whose units all died did not end lost: '..tostring(last and last.note))
  dofile('qa/lua/host_contract.lua').note(last.note,'the outcome note of a lost defense')
  for i=1,3 do idle[i].valid=true end
  -- A defense keeps the guards it is given at the nest, and one attacker is
  -- engaged by one defense at a time.
  reset()
  for _,u in ipairs(idle) do u.commandable.parent_group=nil end
  local defense_rules={recruit_limit=6,reserve=true,front_limit=1}
  local id,count=combat.defend(combat.state(),defense_rules,1930,nest,attacker,true,5)
  assert(id and count==3,'a defense took guards it was told to keep: '..tostring(count))
  assert(combat.defend(combat.state(),defense_rules,1931,nest,attacker,true)==nil,'a second defense engaged the same attacker')
  for _,u in ipairs(idle) do u.commandable.parent_group=nil end
end
print('PASS a defense operation whose units all died ends lost')

-- A 0.20 save: an in-flight raid with its stagger reserve and its escort, a
-- lead, a joint order, a raid rally, savings, the mobilization roster, a focus
-- plan and the lead counts of the funnel. The raid and the lead dissolve in place,
-- leave the front ledger (their credits were spent at launch, so none moves)
-- and drop their model questions; a defense, a scout trip and every other
-- booking stay. Migrating twice changes nothing.
do
  reset()
  local s=combat.state()
  local director=storage.fed_director
  local cancelled={}
  local cancel=session.cancel
  session.cancel=function(role,group) cancelled[#cancelled+1]=role..'/'..group end
  local function group(id)
    local g={unique_id=id,valid=true,is_script_driven=true,members={}}
    g.destroy=function() g.valid=false end
    return g
  end
  local raid,reserve,escort,defense,lead,trip=group(801),group(802),group(803),group(804),group(805),group(806)
  s.operations[801]={id=801,group=raid,kind='objective',joint_order='joint:1:9',recruits={},
    battle={reserve={group=reserve},rescue={group=escort,members={}}}}
  s.operations[804]={id=804,group=defense,kind='defend',recruits={}}
  s.missions={[805]={id=805,group=lead,spec={kind='lead'},recruits={}},[806]={id=806,group=trip,spec={kind='scout'},recruits={}}}
  s.joint={id='joint:1:9',legs={}}
  s.repair_windows={{x=0,y=0,surface=1,expires=99999}}
  s.corridors={pending={[7]={id=801,expires=90}},counts={requested=1},window=0,issued=1}
  s.nests[1].donor_cursor=3
  s.rally={ids={801},points={},costs={},expires=9000}
  director.booked={[801]=12,[804]=3,[805]=9}
  director.recon_booked={[806]=1}
  local credits=director.credits
  local link=storage.fed_link
  link.savings={points=20,expires=9000}
  link.mobilization={session='test',areas={}}
  link.plan={id='focus:30',focus={id='raid:1:30'},expires=9000}
  storage.fed_funnel={leads_offered=4,recon_launched=2,assaults_started=1,
    by_kind={leads_offered={lead=4},recon_launched={scout=2},raids_launched={objective=3,defend=1}}}
  local funnel=require('field.funnel')
  for _=1,2 do
    combat.retire(s,director)
    require('campaign.directives').migrate(link)
    funnel.migrate()
  end
  session.cancel=cancel
  assert(not raid.valid and not reserve.valid and not escort.valid and not lead.valid,'a retired group stayed commanded')
  assert(defense.valid and trip.valid and s.operations[804] and s.missions[806],'a defense or a scout trip was retired')
  assert(not s.operations[801] and not s.missions[805] and s.joint==nil and s.corridors==nil and s.rally==nil and s.repair_windows==nil and s.nests[1].donor_cursor==nil,
    'retired storage stayed')
  assert(director.booked[801]==nil and director.booked[805]==nil and director.booked[804]==3 and director.recon_booked[806]==1,
    'the front ledger kept a retired booking or lost a live one')
  assert(director.credits==credits,'credits moved in migration')
  assert(table.concat(cancelled,','):find('operation/muster:801',1,true) and table.concat(cancelled,','):find('tactic/801',1,true) and
    table.concat(cancelled,','):find('operation/rally',1,true),
    'the retired raid kept its model questions')
  assert(link.savings==nil and link.mobilization==nil and link.plan==nil,'the link kept savings, the roster or a focus plan')
  local counts=storage.fed_funnel
  assert(counts.leads_offered==nil and counts.assaults_started==nil and counts.recon_launched==2,'the funnel kept retired counts')
  assert(counts.by_kind.leads_offered==nil and counts.by_kind.recon_launched.scout==2
    and counts.by_kind.raids_launched.objective==nil and counts.by_kind.raids_launched.defend==1,'the funnel kept retired kinds')
  -- The supply check of a raid's effect retired as well.
  link.plan={id='verify-supply',stage='recon',goal=7,expires=9000}
  require('campaign.directives').migrate(link)
  assert(link.plan==nil,'the link kept the plan of a supply check')
  -- So did the time a plan kept for a raid once its probe was back.
  link.plan={id='test-route',stage='exploit',goal=7,expires=9000}
  require('campaign.directives').migrate(link)
  assert(link.plan==nil,'the link kept a plan whose probe is back')
  -- A reserve plan and one whose probe is out are no retired plans.
  for _,plan in ipairs{{id='reserve',expires=9000},{id='test-route',stage='recon',goal=7,expires=9000}} do
    link.plan=plan
    require('campaign.directives').migrate(link)
    assert(link.plan==plan,'migration dropped a plan that is still offered: '..plan.id)
  end
end
print('PASS 0.20 raids, leads, joint orders, savings and lead counts retire in migration with no stuck credits')

-- A 0.20 menu still awaiting its answer, a 0.20 draft still awaiting its plan and the
-- menus a model declined go in migration, whatever they offer: the planner decides in
-- its next draft (spec 5.9.3), and an answer that still comes starts nothing.
do
  reset()
  local s=combat.state()
  local purchase={id='research-stagger',label='research',source='brood',kind='brood',nest=nest,front='f',sector='nauvis/0,0'}
  local scout={id='scout:1:2:0',label='scout',kind='scout',source='intel',nest=nest,position={x=64,y=0}}
  s.proposed={purchase,scout,{id='wait',label='wait'}}
  s.proposed_order,s.proposed_wait_key,s.proposed_alarm={order='operation:1:100',recommended={}},'key',{tick=90}
  s.awaiting_plan={brief='brief',candidates={scout,{id='wait',label='wait'}},sector='nauvis/0,0',session='test',
    generation=1,deadline=150}
  s.liquid_waits={key={tick=90}}
  local cancelled={}
  local cancel,take=session.cancel,session.take
  session.cancel=function(role,group) cancelled[role..'/'..group]=true end
  combat.retire(s,storage.fed_director)
  session.cancel=cancel
  assert(s.proposed==nil and s.proposed_order==nil and s.proposed_wait_key==nil and s.proposed_alarm==nil
    and s.awaiting_plan==nil and s.liquid_waits==nil,'a 0.20 menu, draft or decline stayed')
  assert(cancelled['operation/front'],'the question about the 0.20 menu stayed open')
  local credits=storage.fed_director.credits
  session.take=function(role) assert(role=='plan','the answer of the '..role..' model was read') end
  planner.launch(offer,210,{brain='off',difficulty='medium'})
  session.take=take
  assert(#started==1 and not started[1]:find('research'),'the planner did not decide on its own')
  assert(storage.fed_director.credits==credits and require('campaign.brood').status(nil,nil,210).queued==0,
    'a retired brood purchase was bought')
end
print('PASS a 0.20 menu or draft is dropped in migration, and code decides')

-- A 0.20 plan request still open after migration: its answer names an
-- intent the planner no longer offers. The planner installs no plan from
-- it, and the request's sector and purchases go with the answer.
do
  for _,answer in ipairs{'research-stagger','save:4','pressure'} do
    reset()
    local link=storage.fed_link
    link.plan_sector,link.pending['plan:front']='nauvis/0,0',{request='plan:front:200'}
    link.plan_purchases={[answer]={area='nauvis/0,0',source='brood'}}
    local take=session.take
    session.take=function(role)
      if role=='plan' then return answer end
    end
    planner.launch(offer,210,{brain='off',difficulty='medium'})
    session.take=take
    assert(link.plan==nil,'the 0.20 plan answer '..answer..' installed a plan')
    assert(link.plan_sector==nil and link.plan_purchases==nil,'the 0.20 plan request kept its sector or purchases')
  end
  -- The planner's own reserve intent still installs its plan.
  reset()
  local link=storage.fed_link
  link.plan_sector,link.plan_purchases,link.pending['plan:front']='nauvis/0,0',{},{request='plan:front:200'}
  local take=session.take
  session.take=function(role) if role=='plan' then return 'reserve' end end
  storage.fed_director.credits=20
  planner.launch(offer,210,{brain='off',difficulty='medium'})
  session.take=take
  assert(link.plan and link.plan.id=='reserve','the reserve answer installed no plan')
end
print('PASS a 0.20 plan answer naming a retired intent installs no plan')
