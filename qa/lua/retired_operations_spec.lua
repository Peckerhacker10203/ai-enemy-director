-- Retired operations (spec 5.2.12, 5.8 lost): every attack is a commanded
-- wave. Raids, leads, joint and mass operations and mobilization are gone:
-- no planner menu offers them, idle units are never recruited for an attack,
-- and a delivered card is a wave target. Defense (relieve, screen), the
-- battle rally and colony jobs stay. A defense operation whose units all
-- died ends lost.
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
local colonies=require('campaign.colonies')
local menus={}
session.request=function(role,_,_,_,_,_,options)
  if role=='operation' then
    local ids={}
    for _,v in ipairs(options) do ids[#ids+1]=v.id end
    menus[#menus+1]=ids
  end
  return true
end
local function reset()
  storage={fed_generation=1,fed_link={roles={operation='ready'},pending={},outbox={},session='test'}}
  storage.fed_director=budget.new(0)
  combat.on_spawned{spawner=nest}
  menus,formed={},0
end
local function retired(id)
  for _,prefix in ipairs{'raid:','lead:','joint:','mass:'} do
    if id:sub(1,#prefix)==prefix then return true end
  end
end
local offer={difficulty='medium',model_missions=true,recruit_limit=2,alternate_route=true,recon_open=true,reserve=true}

-- A nest that sees a factory building and holds a delivered remote card
-- offers neither a raid nor a lead. The card is a wave target instead: a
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
  -- card offer both of its missions.
  for _,tick in ipairs{180,3780,3840} do
    planner.model_operation(offer,tick,{brain='off',difficulty='medium'})
  end
  local seen={}
  for _,ids in ipairs(menus) do
    for _,id in ipairs(ids) do
      assert(not retired(id),'a planner menu offered a retired operation: '..id)
      seen[id]=true
    end
  end
  assert(seen['search:1:30:100'],'the old card was not searched')
  local target=require('campaign.wave_targets').candidates(s,base.id,180)[1]
  assert(target and target.kind=='sector' and target.card.id==30,'a delivered card is no wave target')
end
print('PASS no menu offers a raid, lead, joint or mass operation; a delivered card is a wave target')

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
  -- A raid still on a 0.20 menu when the save loaded launches nothing when
  -- chosen, even while its target is the attacker the nest is alarmed about.
  local s=combat.state()
  s.alarm={nest=nest,attacker=drill,tick=675,episode=1,burst={hits=2,damage=18,started=650,remaining=80}}
  s.proposed={{id='raid:1:2',label='raid',kind='objective',nest=nest,target=drill,capacity=2},{id='wait',label='wait'}}
  local take=session.take
  session.take=function(role) if role=='operation' then session.take=take return 'raid:1:2' end end
  assert(planner.model_operation(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},675,0,false),675,
    {brain='off',difficulty='hard'})==nil and formed==0,'a chosen 0.20 raid recruited idle units')
  session.take=take
  s.alarm=nil
  assert(combat.launch==nil and combat.adopt==nil,'the attack launch or the lead hand-over is still there')
  for _,name in ipairs{'campaign.front_recruits','campaign.coordinated_operation','campaign.mobilization'} do
    assert(not pcall(require,name),name..' still loads')
  end
end
print('PASS idle units are never recruited for an attack; the retired modules do not load')

-- Defense stays: an attacker hitting a nest offers defend and screen, and a
-- nest without spare defenders gets relief from its neighbor. Colony jobs
-- are still offered.
do
  reset()
  scan={}
  local attacker=entity(60,'character',4,0)
  attacker.health=63
  local function hit(tick)
    assert(combat.on_damage{entity=nest,cause=attacker,final_damage_amount=9,tick=tick,final_health=90})
  end
  hit(601) hit(620)
  planner.model_operation(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},660,0,true),660,{brain='off',difficulty='hard'})
  local ids=table.concat(menus[#menus] or {},',')
  assert(ids:find('defend:1:60',1,true) and ids:find('screen:1:60',1,true),'defense options went: '..ids)
  -- The alarmed nest has no defender to spare; its neighbor relieves it.
  reset()
  local neighbor=entity(3,'unit-spawner',6,0,enemy)
  neighbor.name='biter-spawner'
  combat.on_spawned{spawner=neighbor}
  local recruitment=require('field.recruitment')
  local capacity=recruitment.capacity
  recruitment.capacity=function(n,...) if n==nest then return 0 end return capacity(n,...) end
  surface.find_entities_filtered=function(q)
    if q.type=='unit-spawner' then return {nest,neighbor} end
    if q.type=='unit' then
      for _,u in ipairs(idle) do u.commandable.spawner=neighbor end
      return idle
    end
    return {}
  end
  hit(1201) hit(1220)
  planner.model_operation(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},1260,0,true),1260,{brain='off',difficulty='hard'})
  ids=table.concat(menus[#menus] or {},',')
  assert(ids:find('relieve:1:3:60',1,true),'relief went: '..ids)
  recruitment.capacity=capacity
  for _,u in ipairs(idle) do u.commandable.spawner=nest end
  surface.find_entities_filtered=function(q) if q.type=='unit' then return idle end return {} end
  -- A colony job of the nest is offered.
  reset()
  local propose,valid=colonies.propose,colonies.valid
  colonies.propose=function(_,n) return n==nest and {{id='supply:1:9',label='Supply a daughter',kind='colony',nest=nest}} or {} end
  colonies.valid=function() return true end
  planner.model_operation(budget.offer(storage.fed_director,budget.rules{difficulty='hard'},1800,0,false),1800,{brain='off',difficulty='hard'})
  colonies.propose,colonies.valid=propose,valid
  ids=table.concat(menus[#menus] or {},',')
  assert(ids:find('supply:1:9',1,true),'colony jobs went: '..ids)
end
print('PASS defend, screen and relief, and colony jobs are still offered')

-- The battle rally still runs with the defense operations.
do
  reset()
  local rally=require('field.battle_rally')
  local update,ran=rally.update,false
  rally.update=function() ran=true end
  combat.update(1860,budget.rules{difficulty='hard'})
  rally.update=update
  assert(ran,'the battle rally no longer runs')
end
print('PASS the battle rally still runs')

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
-- lead, a joint order, savings, the mobilization roster, a focus plan and
-- the lead counts of the funnel. The raid and the lead dissolve in place,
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
  s.corridors={pending={[7]={id=801,expires=90}},counts={requested=1},window=0,issued=1}
  s.nests[1].donor_cursor=3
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
  assert(not s.operations[801] and not s.missions[805] and s.joint==nil and s.corridors==nil and s.nests[1].donor_cursor==nil,
    'retired storage stayed')
  assert(director.booked[801]==nil and director.booked[805]==nil and director.booked[804]==3 and director.recon_booked[806]==1,
    'the front ledger kept a retired booking or lost a live one')
  assert(director.credits==credits,'credits moved in migration')
  assert(table.concat(cancelled,','):find('operation/muster:801',1,true) and table.concat(cancelled,','):find('tactic/801',1,true),
    'the retired raid kept its model questions')
  assert(link.savings==nil and link.mobilization==nil and link.plan==nil,'the link kept savings, the roster or a focus plan')
  local counts=storage.fed_funnel
  assert(counts.leads_offered==nil and counts.assaults_started==nil and counts.recon_launched==2,'the funnel kept retired counts')
  assert(counts.by_kind.leads_offered==nil and counts.by_kind.recon_launched.scout==2
    and counts.by_kind.raids_launched.objective==nil and counts.by_kind.raids_launched.defend==1,'the funnel kept retired kinds')
  -- A reserve or a test-route plan is no retired plan.
  link.plan={id='reserve',expires=9000}
  require('campaign.directives').migrate(link)
  assert(link.plan and link.plan.id=='reserve','migration dropped a reserve plan')
end
print('PASS 0.20 raids, leads, joint orders, savings and lead counts retire in migration with no stuck credits')

-- A 0.20 menu still awaiting its answer offers a brood purchase for a lead,
-- and a 0.20 draft still awaiting its plan offers the lead itself. Migration
-- drops both, so the answer buys nothing and the draft is never submitted. A
-- menu without a retired option stays.
do
  reset()
  local s=combat.state()
  local lead={id='lead:1:30',label='lead',kind='lead',source='intel',nest=nest,front='f',report={id=30,seen=100}}
  local purchase={id='research-stagger',label='research',source='brood',kind='brood',nest=nest,lead=lead,front='f',
    sector='nauvis/0,0'}
  s.proposed={purchase,{id='wait',label='wait'}}
  s.proposed_order,s.proposed_wait_key={order='operation:1:100',recommended={}},'key'
  s.awaiting_plan={brief='brief',candidates={lead,{id='wait',label='wait'}},sector='nauvis/0,0',session='test',
    generation=1,deadline=150}
  combat.retire(s,storage.fed_director)
  assert(s.proposed==nil and s.proposed_order==nil and s.proposed_wait_key==nil,
    'a 0.20 menu with a brood purchase for a lead stayed')
  assert(s.awaiting_plan==nil,'a 0.20 draft offering a lead stayed')
  local credits=storage.fed_director.credits
  local take=session.take
  session.take=function(role) if role=='operation' then session.take=take return 'research-stagger' end end
  planner.model_operation(offer,180,{brain='off',difficulty='medium'})
  session.take=take
  assert(storage.fed_director.credits==credits and require('campaign.brood').status(nil,nil,180).queued==0,
    'the answer to a retired brood purchase bought it')
  local defense={{id='defend:1:60',label='defend',kind='defend',nest=nest},{id='wait',label='wait'}}
  s.proposed=defense
  combat.retire(s,storage.fed_director)
  assert(s.proposed==defense,'migration dropped a menu without a retired option')
end
print('PASS a 0.20 menu or draft holding a brood purchase for a lead is dropped in migration')

-- A 0.20 plan request still open after migration: its answer names an
-- intent the planner no longer offers. The planner installs no plan from
-- it, so a chosen probe can still start a route test, and the request's
-- sector and purchases go with the answer.
do
  for _,answer in ipairs{'research-stagger','save:4','pressure'} do
    reset()
    local link=storage.fed_link
    link.plan_sector='nauvis/0,0'
    link.plan_purchases={[answer]={area='nauvis/0,0',source='brood'}}
    local take=session.take
    session.take=function(role)
      if role=='plan' then return answer end
    end
    planner.model_operation(offer,180,{brain='off',difficulty='medium'})
    session.take=take
    assert(link.plan==nil,'the 0.20 plan answer '..answer..' installed a plan')
    assert(link.plan_sector==nil and link.plan_purchases==nil,'the 0.20 plan request kept its sector or purchases')
  end
  -- The planner's own reserve intent still installs its plan.
  reset()
  local link=storage.fed_link
  link.plan_sector,link.plan_purchases='nauvis/0,0',{}
  local take=session.take
  session.take=function(role) if role=='plan' then return 'reserve' end end
  storage.fed_director.credits=20
  planner.model_operation(offer,180,{brain='off',difficulty='medium'})
  session.take=take
  assert(link.plan and link.plan.id=='reserve','the reserve answer installed no plan')
end
print('PASS a 0.20 plan answer naming a retired intent installs no plan')

-- The path check through a wall opening stays for the breach push
-- (corridor.validated, F8): a path inside the witness's sight that crosses
-- the wall line once through the aperture and ends at the stage point is
-- sampled; one through another aperture, out of sight or too long is not.
do
  local corridor=require('field.breach_corridor')
  local function opening()
    return {start={x=2,y=0},radius=30,stage={x=18,y=0},length=16,axis='x',side='y',sign=1,plane=10,low=-1.5,high=1.5}
  end
  local samples=corridor.validated(opening(),{{position={x=18,y=0}}},{})
  assert(samples and #samples==8 and samples[#samples].x==18,'a clear path through the opening was not sampled')
  assert(not corridor.validated(opening(),{{position={x=11,y=3}},{position={x=18,y=0}}},{}),'a path through another aperture passed')
  assert(not corridor.validated(opening(),{{position={x=9,y=31}},{position={x=18,y=0}}},{}),'a path out of sight passed')
  local short=opening()
  short.radius=10
  assert(not corridor.validated(short,{{position={x=18,y=0}}},{}),'a stage point beyond the witness sight passed')
  assert(not corridor.validated(opening(),{{position={x=10,y=0},needs_destroy_to_reach=true},{position={x=18,y=0}}},{}),
    'a path that needs destruction passed')
  assert(not corridor.validated(opening(),{},{}) and not corridor.validated(opening(),nil,{}),'an empty path passed')
end
print('PASS the path check through a wall opening stays')
