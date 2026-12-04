-- The plan and breach questions to the field model (Laya; spec 5.2.14 point
-- 7, 5.2.6, 5.2.13). A wave of at least the base's B slots (8 / 12 / 16 / 20
-- by difficulty) that stands at its staging point with a fixed target is
-- asked how to attack, a witness wave of that size how to use the breach it
-- saw open. Both have a 120-tick window and a deterministic default, share
-- the tactic role's capacity and count in decisions.status(). An answer
-- replaces the default only while it still fits what the wave knows.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
helpers.recv_udp,helpers.send_udp=function() end,function() end
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
local evolution=0
f.enemy.get_evolution_factor=function() return evolution end
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={}

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
prototypes.item={['firearm-magazine']={ammo_category={name='bullet'},
  get_ammo_type=function() return {action=damage(5,'physical'),range_modifier=1} end}}
prototypes.get_item_filtered=function() return prototypes.item end
local function turret_prototype(name,health,own)
  prototypes.entity[name]={name=name,type='ammo-turret',get_max_health=function() return health end,
    attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1,
      ammo_type=own and {action=damage(own,'physical')}}}
end
turret_prototype('gun-turret',480)
turret_prototype('light-turret',240)
-- A turret no wave of this spec survives.
turret_prototype('heavy-turret',480,400)
-- The turrets standing in this world, by unit number.
local live={}
f.placed=function() return live end

local waves=require('campaign.waves')
local decisions=require('campaign.wave_decisions')
local order=require('campaign.target_order')
local session=require('inference.map_session')
local breach=require('field.breach')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local contract=dofile('qa/lua/host_contract.lua')
local s=engagements.state()
local link=storage.fed_link

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

local function equal(v,w,label) assert(v==w,(label or '')..': expected '..tostring(w)..' got '..tostring(v)) end

-- What the members newly see: the sightings given for a wave, once.
local sightings={}
notes.observe=function(_,wave,tick)
  local new=sightings[wave.id] or {}
  sightings[wave.id]=nil
  local own=notes.of(wave)
  own.scanned=tick
  for _,d in ipairs(new) do own.defenses[#own.defenses+1]=d end
  return new
end

local next_group=900
local function vanilla(x,y,count)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members={},log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
  end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    if old then
      for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  -- A member bites 60 physical every 30 ticks and has 300 health.
  for i=1,count do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.health,u.commandable=300,{parent_group=g}
    u.prototype.speed=.25
    u.prototype.attack_parameters={cooldown=30,damage_modifier=1,ammo_type={action=damage(60,'physical')}}
    g.members[i]=u
  end
  return g
end
local function move(g,p)
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
end
local function gathered(g,tick)
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return waves.state().records[g.unique_id]
end
local function finish(g,tick)
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
end
-- Binding rule: one next order in the same event.
local function complete(g,tick)
  local before=#g.log
  finish(g,tick)
  assert(#g.log==before+1 and g.command,'a completion did not give exactly one order')
end
local function arrive(g,tick)
  move(g,g.command.destination)
  complete(g,tick)
end
local RULES={difficulty='medium'}
-- The host link's tick, which comes before the wave layer's in control.lua.
-- The link of this spec was never opened, which a single player game would
-- take for a loaded save and reset.
local function host(tick)
  local single=game.is_multiplayer
  game.tick,game.is_multiplayer=tick,function() return true end
  session.tick(tick,{})
  game.is_multiplayer=single
end
local function decide(tick)
  host(tick)
  waves.decide(tick,RULES)
end
local function field(tick)
  host(tick)
  waves.field(tick,RULES)
end
-- The engine takes the wave's group apart: its units live on without it, and
-- the record stays until the next check.
local function apart(wave)
  for _,u in ipairs(wave.group.members) do u.commandable.parent_group=nil end
  wave.group.valid=false
end
local function die(wave,count)
  for _=1,count do
    local u=wave.group.members[#wave.group.members]
    waves.entity_died{entity=u,tick=game.tick}
    table.remove(wave.group.members)
    u.valid=false
  end
end

local function card(id,x,y,rank,name)
  return {id=id,name=name or 'assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=0,purpose_rank=rank}
end
local function turret(id,name,x,y)
  live[id]={unit_number=id,name=name,type='ammo-turret',valid=true,position={x=x,y=y},
    health=prototypes.entity[name].get_max_health(),prototype=prototypes.entity[name]}
  return {id=id,name=name,type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points,base.book.breaches=cards,defenses,{},nil,nil
  base.book.repair,base.book.fire=nil,nil
end
-- The operation model is off unless a case asks for it: the target is then
-- fixed once the wave stands at its staging point.
local function reset(roles)
  waves.dissolve_all('disabled')
  book({},{})
  live,sightings,evolution={},{},0
  settings.global['fed-difficulty'].value='medium'
  RULES={difficulty='medium'}
  storage.fed_questions,storage.fed_breaches,storage.fed_cycle,storage.fed_decision_counts=nil,nil,nil,nil
  link.pending,link.closed,link.median_ms={},nil,nil
  link.roles={operation=roles and roles.operation or 'off',tactic=roles and roles.tactic or 'ready',brain='off'}
end
-- An outpost: a light turret and two guns cover the objective at 200,0.
local function outpost()
  book({card(50,200,0,3)},{turret(30,'light-turret',190,-12),turret(20,'gun-turret',215,8),turret(10,'gun-turret',188,10)})
end
-- Another card of the base, north, in a sector of heavy losses: the
-- objective at 200,0 stays the wave's default target.
local function north()
  base.book.cards[2]=card(60,0,-200,1)
  base.book.deaths[contacts.sector{x=0,y=-200}]={count=20,tick=0,by_type={}}
end
-- A filed gap at 180,60 leads to the objective.
local function gap()
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
end
-- The open question of the kind about the wave, as the host link holds it.
local function open(kind,wave)
  local role=(kind=='plan' or kind=='breach') and 'tactic' or 'operation'
  return link.pending[role..':'..kind..':'..wave.id]
end
local function reply(kind,wave,option,tick,p,ms)
  p=p or assert(open(kind,wave),'no '..kind..' question is open')
  session.receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',
    role=(kind=='plan' or kind=='breach') and 'tactic' or 'operation',group=kind..':'..wave.id,request=p.request,generation=1,
    tick=p.tick,expires=p.expires,option=option,medianMs=ms},source_port=10,player_index=1,tick=tick}
end
-- The last request packet sent about the wave, as the host reads it.
local function sent(kind,wave)
  for i=#f.packets,1,-1 do
    local p=f.packets[i]
    if p.kind=='observe' and p.group==kind..':'..wave.id then return p end
  end
end
local function ids(options)
  local list={}
  for i,o in ipairs(options) do list[i]=o.id end
  return table.concat(list,' ')
end
local function count(field,kind) return decisions.status()[field][kind] end
local function plan(wave,kind) return 'plan:'..wave.id..':'..kind end
local function steps(wave)
  local out={}
  for i=1,#wave.steps do out[i]=wave.steps[i].type..(wave.steps[i].target_id and ' '..wave.steps[i].target_id or '') end
  return table.concat(out,'; ')
end

-- Point 7: a wave of B slots at its staging point is asked its plan menu
-- with a 120-tick window, at most four options, each labelled with its time
-- under fire, expected destroyed value and win chance. It holds while its
-- reply may come, also at its target size, then goes as Laya chose.
do
  reset()
  outpost()
  gap()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local other=gathered(vanilla(5,0,3),10)
  assert(other.phase=='staging')
  arrive(g,300)
  local p=assert(open('plan',wave),'a wave of B slots at its staging point was not asked its plan')
  assert(p.tick==300 and p.expires==420,'the plan window is not 120 ticks')
  local packet=sent('plan',wave)
  equal(packet.role,'tactic','the plan question\'s role')
  equal(ids(packet.options),plan(wave,'suppress')..' '..plan(wave,'direct')..' '..plan(wave,'breach:180,60')..' '..plan(wave,'merge'),
    'the plan menu')
  contract(packet.options,'plan menu','plan')
  for i=1,3 do
    assert(packet.options[i].label:find(' · %d+ s under fire · value 6 · win %l+$'),'an option lacks its estimate: '..packet.options[i].label)
  end
  equal(packet.options[4].label,'Wait and merge · 55 s left','the merge label')
  assert(wave.phase=='holding' and wave.slots>=wave.target_slots,'the wave did not wait for its reply')
  decide(360)
  assert(wave.phase=='holding' and wave.plan=='suppress','the wave did not wait on its default plan')
  reply('plan',wave,plan(wave,'direct'),365)
  decide(420)
  assert(wave.phase=='dispatched' and wave.plan=='direct' and g.command.type==defines.command.compound,
    'the answer did not decide the plan: '..wave.phase..' '..tostring(wave.plan))
  assert(count('asked','plan')==1 and count('answered','plan')==1 and count('defaulted','plan')==0,'the plan counts are wrong')
end
print('PASS a wave of B slots at its staging point is asked its plan menu and goes as answered')

-- Every other option is followed too: the breach through its gap, and the
-- suppression over a default of another plan.
do
  reset()
  outpost()
  gap()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  reply('plan',wave,plan(wave,'breach:180,60'),310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='breach' and wave.corridor.section=='180,60','the breach answer was not taken')
  local gap_step=false
  for _,step in ipairs(wave.steps) do gap_step=gap_step or (step.destination and step.destination.y==60) end
  assert(gap_step,'the breach does not pass its gap')
  reset()
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  reply('plan',wave,plan(wave,'suppress'),310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and steps(wave):find('attack 30; attack 10; attack 20; attack_area',1,true),
    'the suppression was not taken: '..steps(wave))
end
print('PASS the chosen plan is the one the wave leaves on')

-- The default decides on timeout, for a wave below B slots and with the
-- tactic model off. The wave waits 120 ticks, not longer.
do
  reset()
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  local p=open('plan',wave)
  decide(420)
  assert(wave.phase=='holding','the wave did not wait its whole window')
  decide(421)
  assert(wave.phase=='dispatched' and wave.plan=='suppress','the default did not decide after the window')
  assert(count('defaulted','plan')==1,'the timeout does not count decided by default')
  reply('plan',wave,plan(wave,'direct'),430,p)
  assert(wave.plan=='suppress' and count('late','plan')==1 and count('answered','plan')==0,'a reply after the default was not late')
  -- B is 8 / 12 / 16 / 20 by difficulty; one slot below it the wave takes
  -- its default at once.
  for _,row in ipairs{{'easy',8},{'medium',12},{'hard',16},{'nightmare',20}} do
    local name,least=row[1],row[2]
    for _,size in ipairs{least-1,least} do
      reset()
      settings.global['fed-difficulty'].value=name
      outpost()
      g=vanilla(5,0,size)
      wave=gathered(g,0)
      arrive(g,300)
      equal(open('plan',wave)~=nil,size==least,name..': a wave of '..size..' slots asked')
      if size<least then
        -- Below its target size it holds by the size rule.
        RULES.difficulty=name
        decide(360)
        assert(wave.phase=='holding' and wave.plan=='suppress' and not open('plan',wave),name..': the small wave is not on its default')
      end
    end
  end
  -- A wave that goes unasked is decided by default, once.
  reset()
  outpost()
  g=vanilla(5,0,11)
  wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and count('defaulted','plan')==1 and count('asked','plan')==0,
    'the small wave did not go by its default')
  reset{tactic='off'}
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  assert(not open('plan',wave) and wave.phase=='dispatched' and wave.plan=='suppress','with the model off the wave did not go at once')
  equal(count('defaulted','plan'),1,'the model off counts decided by default')
  -- A menu of one option is no question.
  reset()
  book({card(50,200,0,3)},{})
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  assert(wave.phase=='dispatched' and wave.plan=='direct' and count('asked','plan')==0 and count('defaulted','plan')==1,
    'a menu without a choice did not decide by default')
end
print('PASS the default decides on timeout, below B slots and with the model off')

-- The target is fixed first: while the wave's own question (5.2.9) is open
-- it has no plan question. A go answer fixes its target and sends the wave,
-- so its menu holds no wait to merge; an answer for another sector brings
-- it there, where it is asked.
do
  reset{operation='ready'}
  outpost()
  north()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  gathered(vanilla(5,0,3),10)
  arrive(g,300)
  assert(open('wave',wave) and not open('plan',wave),'the plan was asked before the target was fixed')
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=200,y=0},310)
  decide(360)
  local p=assert(open('plan',wave),'the plan was not asked once the target was fixed')
  assert(p.options[plan(wave,'suppress')] and p.options[plan(wave,'direct')] and not p.options[plan(wave,'merge')],
    'a wave sent by the operation model was offered to wait')
  assert(wave.phase=='holding','the wave did not wait for its plan')
  reply('plan',wave,plan(wave,'direct'),365)
  decide(420)
  assert(wave.phase=='dispatched' and wave.plan=='direct','the sent wave did not take its plan')
  -- Turned to another sector.
  reset{operation='ready'}
  outpost()
  north()
  base.book.defenses[4]=turret(40,'gun-turret',8,-195)
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=0,y=-200},310)
  decide(360)
  assert(wave.phase=='staging' and not open('plan',wave),'the turning wave was asked its plan on the way')
  arrive(g,900)
  assert(wave.phase=='holding' and open('plan',wave),'the turned wave was not asked at its new staging point')
  reply('plan',wave,plan(wave,'direct'),910)
  decide(960)
  assert(wave.phase=='dispatched' and wave.plan=='direct','the turned wave did not go')
  -- The turned wave is sent too: no wait to merge with a wave on its way
  -- there, and no peripheral strike, also where it wins nothing.
  for _,name in ipairs{'gun-turret','heavy-turret'} do
    reset{operation='ready'}
    outpost()
    north()
    base.book.cards[3]=card(70,0,300,1,'radar')
    base.book.deaths[contacts.sector{x=0,y=300}]={count=40,tick=0,by_type={}}
    base.book.defenses[4]=turret(40,name,0,-190)
    g=vanilla(5,0,12)
    wave=gathered(g,0)
    arrive(g,300)
    reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=0,y=-200},310)
    decide(360)
    local mate=gathered(vanilla(5,0,3),400)
    mate.target,mate.staging=wave.target,wave.staging
    arrive(g,900)
    assert(wave.plan=='suppress' and wave.target.card.id==60,name..': the turned wave\'s default '..wave.plan)
    local menu=assert(open('plan',wave),name..': the turned wave was not asked').options
    assert(menu[plan(wave,'suppress')] and not menu[plan(wave,'merge')] and not menu[plan(wave,'peripheral')],
      name..': the menu of a wave sent elsewhere')
  end
  -- A wave that still waits for a place in the operation role's capacity has
  -- no fixed target either; with room, both waves arriving in one tick are
  -- asked their target.
  for _,room in ipairs{1,2} do
    reset{operation='ready'}
    link.median_ms={tactic=500,operation=5000/room}
    evolution=.5
    outpost()
    north()
    local pair={}
    for i=1,2 do
      g=vanilla(5,0,12)
      pair[i]=gathered(g,0)
      pair[i].staging={x=10+30*i,y=0}
      g.command.destination=pair[i].staging
      arrive(g,300)
    end
    assert(open('wave',pair[1]),'the first wave was not asked its target')
    equal(open('wave',pair[2])~=nil,room==2,'the second wave asked its target with room for '..room)
    assert(not open('plan',pair[1]) and not open('plan',pair[2]),'a plan was asked before the target was fixed')
  end
end
print('PASS the plan is asked once the target is fixed')

-- A default that strikes a peripheral target leaves the menu about the
-- target the wave came for: another answer takes that target back. A wave
-- the operation model sent at the peripheral target itself has no plan to
-- choose.
do
  local function covered(roles)
    reset(roles)
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
    local g=vanilla(5,0,12)
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.plan=='peripheral' and wave.target.card.id==70,'the default is not the peripheral strike')
    return g,wave
  end
  local _,wave=covered()
  equal(ids(sent('plan',wave).options),plan(wave,'suppress')..' '..plan(wave,'direct')..' '..plan(wave,'peripheral'),'the covered menu')
  reply('plan',wave,plan(wave,'suppress'),310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==60,'the answer did not take the wave\'s own target back')
  _,wave=covered()
  base.book.defenses[2]=turret(62,'light-turret',190,4)
  reply('plan',wave,plan(wave,'suppress'),310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and wave.target.card.id==70,'an answer that no longer fits took the target')
  _,wave=covered()
  reply('plan',wave,plan(wave,'peripheral'),310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and wave.target.card.id==70,'the peripheral strike was not kept')
  _,wave=covered()
  decide(421)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and wave.target.card.id==70,'the default strike was lost with the timeout')
  _,wave=covered{operation='ready'}
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=0,y=300},310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and count('asked','plan')==0 and count('defaulted','plan')==1,
    'a wave sent at the peripheral target was asked about another')
  -- Also when the target it came for lies open by then.
  _,wave=covered{operation='ready'}
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=0,y=300},310)
  base.book.defenses={}
  decide(360)
  assert(wave.phase=='dispatched' and wave.target.card.id==70,'a wave sent at the peripheral target attacks another')
end
print('PASS the menu is about the target the wave came for')

-- The sector the operation model chose is binding (ruling T37-6): the default
-- of a wave it sent is no peripheral strike, whatever decides its plan.
do
  local function go(wave,x,y) reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=x,y=y},310) end
  -- The default struck the peripheral target before the answer came: below B
  -- slots, with the tactic model off, and as the plan question times out.
  for name,row in pairs{small={8,'ready'},off={12,'off'},late={12,'ready'}} do
    reset{operation='ready',tactic=row[2]}
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
    local g=vanilla(5,0,row[1])
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.phase=='holding' and wave.plan=='peripheral' and wave.target.card.id==70,name..': the default is not the peripheral strike')
    go(wave,200,0)
    decide(360)
    if name=='late' then
      assert(open('plan',wave) and not open('plan',wave).options[plan(wave,'peripheral')],name..': the menu of a sent wave')
      decide(481)
    end
    assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==60,
      name..': the sent wave attacks card '..wave.target.card.id..' by '..wave.plan)
  end
  -- A wave that turned to a sector it cannot win does not go back.
  reset{operation='ready'}
  book({card(60,200,0,3),card(70,0,300,1,'radar')},{turret(61,'heavy-turret',0,290)})
  local g=vanilla(5,0,8)
  local wave=gathered(g,0)
  arrive(g,300)
  go(wave,0,300)
  decide(360)
  assert(wave.phase=='staging' and wave.target.card.id==70,'the wave did not turn')
  arrive(g,900)
  assert(wave.phase=='dispatched' and wave.plan~='peripheral' and wave.target.card.id==70,'the turned wave went back to card '..wave.target.card.id)
  -- A wave that waits to merge, by its default or by its plan's answer.
  for _,how in ipairs{'default','answer'} do
    reset{operation=how=='default' and 'ready' or 'off',tactic=how=='default' and 'off' or 'ready'}
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
    evolution=.5
    g=vanilla(5,0,12)
    wave=gathered(g,0)
    gathered(vanilla(5,0,3),10)
    arrive(g,300)
    if how=='answer' then
      link.roles.operation='ready'
      reply('plan',wave,plan(wave,'merge'),305)
      decide(306)
    end
    assert(wave.phase=='holding' and wave.plan=='merge' and open('wave',wave),how..': the wave does not wait to merge')
    go(wave,200,0)
    decide(360)
    if open('plan',wave) then decide(481) end
    assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==60,
      how..': the sent wave attacks card '..wave.target.card.id..' by '..wave.plan)
  end
  -- Its card goes while the reply comes, and the book holds another one of that
  -- sector: the wave turns to that card and is still the one the model sent. So is one
  -- that had turned to the sector, as its plan question ends.
  local find=f.map.find_non_colliding_position
  local function replaced(slots,turned,to)
    reset{operation='ready',tactic=turned and 'ready' or 'off'}
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(turned and {x=200,y=0} or far.position)]={count=20,tick=0,by_type={}}
    local g=vanilla(5,0,slots)
    local wave=gathered(g,0)
    arrive(g,300)
    go(wave,200,0)
    if turned then
      decide(360)
      assert(wave.phase=='staging' and wave.target.card.id==60,'the wave did not turn')
      arrive(g,400)
      assert(wave.phase=='holding' and open('plan',wave),'the turned wave was not asked its plan')
    end
    base.book.cards[1]=card(62,202,4,3)
    if to~=62 then f.map.find_non_colliding_position=function(name,p,...) if p.x<20 then return find(name,p,...) end end end
    decide(turned and 521 or 360)
    f.map.find_non_colliding_position=find
    assert(wave.phase=='staging' and wave.target.card.id==to,'the wave did not turn to card '..to)
    return g,wave
  end
  for _,turned in ipairs{false,true} do
    local slots=turned and 12 or 8
    local g,wave=replaced(slots,turned,62)
    arrive(g,900)
    if open('plan',wave) then decide(1021) end
    assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==62,
      slots..' slots: the sent wave attacks card '..wave.target.card.id..' by '..wave.plan..', '..wave.phase)
    -- The answer is spent: the wave turns as any other from now on.
    base.book.cards[1]=card(63,200,2,3)
    assert(require('campaign.wave_cycle').retarget(s,wave,1080)=='turned' and wave.target.card.id==63)
    assert(not storage.fed_questions.waves[wave.id].turned,slots..' slots: a spent answer came back')
  end
  -- With no staging point for that card it goes elsewhere, and the default decides
  -- there.
  local g,wave=replaced(8,false,70)
  arrive(g,900)
  decide(960)
  assert(wave.phase=='holding' and wave.target.card.id==70,'the answer for one sector sent the wave at another')
  -- The card of a wave that is not asked yet, or goes by default, gives way to the
  -- other one without an answer.
  reset{operation='ready',tactic='off'}
  book({card(60,200,0,3),card(70,0,300,1,'radar')},{})
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  base.book.cards[1]=card(62,202,4,3)
  arrive(g,300)
  assert(wave.phase=='staging' and wave.target.card.id==62)
  arrive(g,400)
  assert(wave.target.card.id==62 and open('wave',wave),'the wave was not asked')
  base.book.cards[1]=card(63,200,2,3)
  decide(701)
  assert(wave.phase=='staging' and wave.target.card.id==63 and not storage.fed_questions.waves[wave.id].turned,
    'a wave that went by default counts as sent by the model')
end
print('PASS the sector the operation model chose is binding')

-- The wave's menu counts the turrets the wave itself saw, which its base was not
-- told of yet, at its own target and at the alternatives. A card near one is no
-- outpost, and an outpost chosen is none any more once the wave sees one there.
do
  local function menu(seen)
    reset{operation='ready',tactic='off'}
    book({card(60,200,0,3),card(70,0,300,1,'radar')},{})
    base.book.deaths[contacts.sector{x=0,y=300}]={count=5,tick=0,by_type={}}
    local g=vanilla(5,0,14)
    local wave=gathered(g,0)
    notes.of(wave).defenses=seen
    wave.restaged=2
    arrive(g,300)
    local options=sent('wave',wave).options
    return wave,options[1].label,options[2].id..' '..options[2].label
  end
  local far='wave:%d:%s Attack the %s with %s, 5 recent losses, 14 slots now'
  local wave,own,other=menu({})
  equal(own,'Attack the outpost with no seen turrets, no recent losses, 14 slots now','the label of an outpost')
  equal(other,far:format(wave.id,'outpost:70','outpost','no seen turrets'),'the label of another outpost')
  wave,own,other=menu({turret(101,'gun-turret',190,0),turret(102,'gun-turret',210,5)})
  equal(own,'Attack the sector with 2 seen gun turrets, no recent losses, 14 slots now','the label of a defended sector')
  equal(other,far:format(wave.id,'outpost:70','outpost','no seen turrets'),'the label far from the turrets')
  wave,own,other=menu({turret(101,'gun-turret',0,290)})
  equal(own,'Attack the outpost with no seen turrets, no recent losses, 14 slots now','the label of the open target')
  equal(other,far:format(wave.id,'go:'..contacts.sector{x=0,y=300},'sector','1 seen gun turret'),'the label of a defended alternative')
  -- 40 tiles off, out of reach of the card and of the walk there.
  wave,own,other=menu({turret(101,'gun-turret',40,310)})
  equal(other,far:format(wave.id,'go:'..contacts.sector{x=0,y=300},'sector','no seen turrets'),'the label 40 tiles from a turret')
  wave=menu({})
  notes.of(wave).defenses={turret(101,'gun-turret',0,290)}
  reply('wave',wave,'wave:'..wave.id..':outpost:70',310)
  decide(360)
  assert(wave.phase~='staging' and wave.target.card.id==60,'the wave turned to an outpost it saw defended')
end
print('PASS the wave question counts the turrets the wave saw')

-- The operation model's word while the plan question is open. A wave it sent
-- is asked about the target it was sent at. When the model comes on only while
-- a wave below its target size has its plan question open, the wave waits for
-- that reply too, and an answer for another sector brings it there, where it
-- is asked anew.
do
  reset{operation='ready'}
  local far=card(70,0,300,1,'radar')
  book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  gathered(vanilla(5,0,3),10)
  arrive(g,300)
  assert(wave.plan=='merge' and wave.target.card.id==60,'the default is not to wait and merge: '..wave.plan)
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=200,y=0},310)
  decide(360)
  assert(open('plan',wave) and wave.plan=='suppress' and wave.target.card.id==60,'the sent wave\'s default: '..wave.plan)
  decide(420)
  assert(wave.phase=='holding' and open('plan',wave),'the wave left while its plan question was open')
  reply('plan',wave,plan(wave,'direct'),430)
  decide(480)
  assert(wave.phase=='dispatched' and wave.plan=='direct' and wave.target.card.id==60,'the wave did not attack where it was sent')
  reset()
  evolution=.5
  outpost()
  north()
  base.book.defenses[4]=turret(40,'gun-turret',8,-195)
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  link.roles.operation='ready'
  decide(360)
  assert(open('plan',wave) and open('wave',wave),'the operation model was not asked once it came on')
  reply('plan',wave,plan(wave,'direct'),365)
  decide(420)
  assert(wave.phase=='holding','the wave left with its target still to be answered')
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=0,y=-200},425)
  decide(480)
  assert(wave.phase=='staging' and not open('plan',wave),'the wave did not turn')
  arrive(g,900)
  assert(open('plan',wave) and count('asked','plan')==2,'the turned wave was not asked anew')
end
print('PASS the operation model sends or turns a wave whose plan question is open')

-- Waiting to merge: the answer holds a wave at its target size while the
-- other wave walks here, and the merged wave is asked again, with its new
-- size. An answer whose other wave is gone gives way to the default.
do
  reset()
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local h=vanilla(5,0,3)
  local other=gathered(h,10)
  arrive(g,300)
  reply('plan',wave,plan(wave,'merge'),310)
  decide(360)
  decide(600)
  assert(wave.phase=='holding' and wave.merging and wave.plan=='merge','the answer to merge did not hold the wave')
  move(h,h.command.destination)
  finish(h,700)
  assert(not waves.state().records[other.id] and wave.slots==15,'the waves did not merge')
  local p=assert(open('plan',wave),'the merged wave was not asked its plan')
  assert(p.tick==700 and not p.options[plan(wave,'merge')],'the merged menu is the old one')
  reply('plan',wave,plan(wave,'suppress'),710)
  decide(720)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.dispatch_slots==15)
  reset()
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  other=gathered(vanilla(5,0,3),10)
  arrive(g,300)
  reply('plan',wave,plan(wave,'merge'),310)
  waves.dissolve(other,'small')
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='suppress','the wave waited for one that is gone')
  -- The other wave goes, or turns elsewhere, after the answer was taken. A
  -- wave below its target size holds on for its size alone.
  for _,gone in ipairs{'dissolved','turned'} do
    for _,size in ipairs{12,20} do
      reset()
      evolution=size==12 and 0 or .5
      outpost()
      g=vanilla(5,0,12)
      wave=gathered(g,0)
      other=gathered(vanilla(5,0,3),10)
      arrive(g,300)
      reply('plan',wave,plan(wave,'merge'),310)
      decide(360)
      decide(420)
      assert(wave.phase=='holding' and wave.plan=='merge','the answer to merge did not hold the wave')
      if gone=='dissolved' then waves.dissolve(other,'small')
      else other.target,other.staging={kind='sector',card=card(60,0,-200,1),sector=contacts.sector{x=0,y=-200},goal={x=0,y=-200}},{x=0,y=-140} end
      decide(480)
      if size==12 then
        assert(wave.phase=='dispatched' and wave.plan=='suppress',gone..': the wave waited on for one no longer on its way')
      else
        assert(wave.phase=='holding',gone..': the small wave left')
        decide(3600)
        assert(wave.phase=='dispatched' and wave.plan=='suppress',gone..': the small wave did not leave at its deadline')
      end
    end
  end
  -- The wait by default, with the model off.
  reset{tactic='off'}
  book({card(60,200,0,3)},{turret(61,'heavy-turret',190,0)})
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  other=gathered(vanilla(5,0,3),10)
  arrive(g,300)
  decide(360)
  assert(wave.phase=='holding' and wave.plan=='merge','the default is not to wait and merge')
  waves.dissolve(other,'small')
  decide(420)
  assert(wave.phase=='dispatched' and wave.plan~='merge','by default the wave waited on for one no longer on its way')
end
print('PASS a wait to merge, answered or by default, ends with the wave on its way, and the merged wave is asked again')

-- A merge while the question is open closes it: its menu counted the units
-- before. A reply to it is late, whichever of the two waves it was about.
do
  for _,donor in ipairs{false,true} do
    reset()
    link.median_ms={tactic=donor and 2000 or 500}
    outpost()
    evolution=.5                                     -- target size 30
    local g=vanilla(5,0,12)
    local wave=gathered(g,0)
    arrive(g,300)
    local old=assert(open('plan',wave))
    local h=vanilla(5,0,donor and 14 or 5)
    local other=gathered(h,10)
    move(h,h.command.destination)
    finish(h,330)
    local host=donor and other or wave
    assert(waves.state().records[host.id] and host.slots==(donor and 26 or 17) and host.phase=='holding')
    local p=assert(open('plan',host),'the merged wave was not asked')
    assert(p.tick==330 and p.request~=old.request,'the menu from before the merge stayed open')
    reply('plan',wave,plan(wave,'direct'),340,old)
    decide(360)
    assert(count('late','plan')==1 and host.plan=='suppress','a reply to the menu from before the merge counted')
    reply('plan',host,plan(host,'direct'),365)
    decide(420)
    assert(host.plan=='direct' and host.phase=='holding','the merged wave did not take its answer')
  end
end
print('PASS a merge closes the open plan question and asks the merged wave')

-- A wave that holds for a peripheral strike stands at the staging point of the
-- target it came for, and so does the reserve that fell back from that strike. The
-- next wave of its base for that target walks there and merges with it (5.2.4), and
-- the two plan for that target again.
for _,case in ipairs{'holds','comes back'} do
  reset()
  book({card(50,200,0,3),card(70,0,300,1,'radar')},{turret(30,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector{x=0,y=300}]={count=20,tick=0,by_type={}}
  local ga=vanilla(5,0,5)
  local a=gathered(ga,0)
  arrive(ga,300)
  assert(a.phase=='holding' and a.plan=='peripheral' and a.target.card.id==70,case..': the wave does not hold for a peripheral strike')
  if case=='comes back' then
    decide(a.hold_deadline)
    assert(a.phase=='dispatched')
    require('campaign.wave_orders').regroup(a)
    waves.advance(a,3700)
  end
  local gb=vanilla(5,0,6)
  local tick=case=='comes back' and 3800 or 1000
  local b=gathered(gb,tick)
  assert(b.staging.x==a.staging.x and b.staging.y==a.staging.y,case..': the second wave stages elsewhere')
  if case=='comes back' then
    assert(a.phase=='regrouping' and b.target.card.id==50)
    arrive(ga,tick+100)
    assert(a.phase=='holding' and a.reserve)
  end
  arrive(gb,tick+400)
  assert(a.phase=='merged' and b.phase=='holding' and b.slots==11 and not b.reserve,case..': the waves did not merge')
  assert(b.aim.card.id==50,case..': the merged wave does not plan for the target they came for')
end
-- The reserve meets the wave that stands there already, the larger of the two or the
-- smaller; and it comes along when that wave moves to another staging point.
for _,case in ipairs{'larger','smaller','moves'} do
  reset()
  book({card(50,200,0,3),card(70,0,300,1,'radar')},{turret(30,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector{x=0,y=300}]={count=20,tick=0,by_type={}}
  local ga,gb=vanilla(5,0,5),vanilla(5,0,case=='larger' and 3 or 6)
  local a=gathered(ga,0)
  arrive(ga,300)
  decide(a.hold_deadline)
  assert(a.phase=='dispatched' and a.target.card.id==70)
  require('campaign.wave_orders').regroup(a)
  waves.advance(a,3700)
  local b=gathered(gb,3800)
  arrive(gb,4100)
  assert(b.phase=='holding' and a.phase=='regrouping')
  if case=='moves' then
    local old=b.staging
    base.book.defenses[2]=turret(31,'heavy-turret',old.x+10,0)
    decide(4200)
    assert(b.phase=='staging' and b.staging.x~=old.x and a.staging==b.staging and a.phase=='regrouping'
      and a.target.card.id==50 and not a.aim and not b.aim,'the reserve did not come along to the new staging point')
  else
    move(ga,ga.command.destination)
    finish(ga,4200)
    local host,donor=a,b
    if case=='smaller' then host,donor=b,a end
    assert(donor.phase=='merged' and host.phase=='holding' and host.aim.card.id==50,case..': the reserve did not merge for the target it came for')
  end
end
print('PASS waves merge by the target they came for, also while one holds for a peripheral strike')

-- A wave below its target size holds on the plan it was answered, and the
-- hold deadline bounds the wait for a reply: none is asked at or after it.
do
  reset()
  evolution=.5
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  reply('plan',wave,plan(wave,'direct'),310)
  decide(360)
  assert(wave.phase=='holding' and wave.plan=='direct' and steps(wave)=='stop; compound','the holding wave is not on its answer: '..steps(wave))
  decide(420)
  assert(not open('plan',wave) and count('asked','plan')==1,'a wave was asked twice at one staging point')
  complete(g,3600)
  assert(wave.phase=='dispatched' and g.command.type==defines.command.compound,'the wave did not leave on its answer')
  reset()
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,3540)
  local p=assert(open('plan',wave))
  complete(g,3599)
  assert(wave.phase=='holding','the wave left before its hold deadline')
  complete(g,3600)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and count('defaulted','plan')==1,'the wait for a reply ran past the hold deadline')
  reply('plan',wave,plan(wave,'direct'),3610,p)
  assert(wave.plan=='suppress' and count('late','plan')==1)
  reset()
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,3600)
  assert(wave.phase=='dispatched' and count('asked','plan')==0,'a wave at its hold deadline was asked')
end
print('PASS the hold deadline bounds the wait for the plan')

-- The answer still fits the wave's knowledge: one whose way a turret seen
-- since the menu now covers changes nothing, whether a member saw it (the
-- wave re-planned) or the base heard of it; a turret that fell since leaves
-- the suppression of the others.
do
  for _,how in ipairs{'member','book'} do
    reset()
    evolution=.5
    book({card(50,200,0,3)},{turret(10,'gun-turret',175,13)})
    gap()
    local g=vanilla(5,0,12)
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.plan=='direct' and #wave.corridor.set==0,'the open way is not the default')
    local own=wave.corridor
    local new=turret(40,'light-turret',205,10)
    if how=='member' then
      sightings[wave.id]={new}
      waves.poll(315,RULES)
      assert(steps(wave):find('attack 40',1,true),'the holding wave did not re-plan')
    else base.book.defenses[2]=new end
    reply('plan',wave,plan(wave,'breach:180,60'),330)
    local before=steps(wave)
    decide(360)
    assert(wave.phase=='holding' and wave.plan=='direct' and wave.corridor.kind==own.kind and steps(wave)==before,
      how..': an answer a new turret covers was taken: '..steps(wave))
    equal(count('answered','plan'),1,'the answer came in time')
  end
  reset()
  evolution=.5
  outpost()
  gap()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  reply('plan',wave,plan(wave,'breach:180,60'),310)
  base.book.defenses[1].destroyed=320
  decide(360)
  assert(wave.plan=='breach' and not steps(wave):find('attack 30',1,true) and steps(wave):find('attack 20',1,true),
    'a fallen turret spoiled the answer: '..steps(wave))
  -- A menu built for the question counts every turret known by then, also
  -- one the wave re-planned for less than 120 ticks before.
  reset{operation='ready'}
  evolution=.5
  outpost()
  north()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  sightings[wave.id]={turret(41,'light-turret',196,-14)}
  waves.poll(315,RULES)
  reply('wave',wave,'wave:'..wave.id..':go:'..contacts.sector{x=200,y=0},320)
  decide(360)
  assert(sent('plan',wave).options[1].label:find('^Suppress 2 light turrets and 2 gun turrets'),
    'the menu left out a turret the wave saw: '..sent('plan',wave).options[1].label)
  assert(steps(wave):find('attack 41',1,true),'the question took the re-planned turret out of the wave\'s plan')
end
print('PASS an answer no longer fitting the seen turrets leaves the wave on its default')

-- A wave that goes away while its question is open: called to a breach, its
-- question closes at once and the reply is late; dead, it leaves nothing.
do
  reset()
  evolution=.5
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  local p=assert(open('plan',wave))
  local v=gathered(vanilla(5,0,4),0)
  v.phase,v.sent='dispatched',true
  move(v.group,{x=150,y=0})
  local wall=f.entity('wall','stone-wall',160,0,f.player)
  game.tick=310
  waves.entity_died{entity=wall,cause=v.group.members[1],tick=310}
  wall.valid=false
  field(360)
  assert(wave.phase=='breach' and not open('plan',wave) and not storage.fed_questions.open['plan:'..wave.id],
    'a wave called to a breach kept its plan question')
  local before=steps(wave)
  reply('plan',wave,plan(wave,'direct'),370,p)
  decide(420)
  assert(steps(wave)==before and wave.phase=='breach' and count('late','plan')==1 and count('defaulted','plan')==0,
    'a late answer moved a wave at a breach')
  -- It falls back and holds as a reserve, which attacks nothing: not asked.
  wave.phase,wave.reserve,wave.breach='holding',true,nil
  decide(480)
  assert(not open('plan',wave) and wave.phase=='holding','a reserve was asked its plan')
  -- Dead: the next decision of any wave frees the place of its question.
  reset()
  evolution=.5
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  p=open('plan',wave)
  waves.dead(wave,305)
  local h=vanilla(5,0,13)
  local next_wave=gathered(h,10)
  arrive(h,310)
  assert(open('plan',next_wave) and not open('plan',wave),'the dead wave kept the only place')
  reply('plan',wave,plan(wave,'direct'),320,p)
  equal(count('late','plan'),1,'the reply for the dead wave')
  -- A reply nobody asked for, or naming an option not offered, changes
  -- nothing.
  reply('plan',next_wave,plan(wave,'direct'),321)
  reply('plan',next_wave,plan(next_wave,'direct'),322,{request='s:999',tick=310,expires=430})
  decide(360)
  assert(next_wave.plan=='suppress' and open('plan',next_wave),'a foreign answer decided the plan')
end
print('PASS a late or foreign answer changes nothing')

-- A wave that stages again for its target keeps the wave question open about
-- it. One that turns to another candidate, or goes as it moved twice, closes
-- it at once, and so does a wave on its way that turns with it.
do
  local find=f.map.find_non_colliding_position
  for _,way in ipairs{'stays','turns','goes'} do
    reset{operation='ready'}
    link.median_ms={operation=500}
    outpost()
    north()
    local g,w={},{}
    for i=1,2 do
      g[i]=vanilla(5,0,3)
      w[i]=gathered(g[i],0)
      w[i].staging={x=160-60*i,y=0}
      g[i].command.destination=w[i].staging
      arrive(g[i],300+i)
      assert(open('wave',w[i]),way..': the wave was not asked its target')
    end
    w[2].phase,w[2].arrival,w[2].staging='staging','staging',w[1].staging
    base.book.defenses[4]=turret(40,'gun-turret',100,5)
    if way=='turns' then f.map.find_non_colliding_position=function(_,p) return p.x<50 and p.y<-50 and {x=p.x,y=p.y} or nil end end
    if way=='goes' then w[1].restaged=2 end
    decide(360)
    f.map.find_non_colliding_position=find
    equal(w[1].phase,way=='goes' and 'dispatched' or 'staging',way..': the phase')
    equal(w[1].target.card.id,way=='turns' and 60 or 50,way..': the target')
    equal(open('wave',w[1])~=nil,way=='stays',way..': the question of the wave')
    if way~='goes' then
      equal(w[2].staging,w[1].staging,way..': the staging point of the wave on its way')
      equal(open('wave',w[2])~=nil,way=='stays',way..': the question of the wave on its way')
    end
  end
end
print('PASS a wave that leaves its staging point for another target closes its question')

-- A wave whose group the engine took apart keeps its record until the next
-- check (the groups of this spec raise on every read of an invalid one). No
-- other wave's decision reads it, asks it or waits for it.
do
  for _,how in ipairs{'arrives','completes','decides'} do
    -- An attack on the outpost, and a strike at a peripheral target.
    for _,peripheral in ipairs{false,true} do
      reset()
      evolution=.5
      outpost()
      if peripheral then
        book({card(60,200,0,3),card(70,0,300,1,'radar')},{turret(61,'heavy-turret',190,0)})
        base.book.deaths[contacts.sector{x=0,y=300}]={count=20,tick=0,by_type={}}
      end
      local g,w={},{}
      for i,size in ipairs{12,14,12} do
        g[i]=vanilla(5,0,size)
        w[i]=gathered(g[i],0)
        w[i].staging={x=10+30*i,y=0}
        g[i].command.destination=w[i].staging
      end
      arrive(g[1],300)
      arrive(g[2],310)
      if how~='arrives' then arrive(g[3],320) end
      assert(open('plan',w[1]) and not open('plan',w[2]),'the second wave does not wait for a place')
      equal(w[2].plan=='peripheral',peripheral,'the waiting wave strikes a peripheral target')
      reply('plan',w[1],plan(w[1],'direct'),330)
      if how~='decides' then complete(g[1],340) end
      apart(w[2])
      if how=='arrives' then arrive(g[3],345) elseif how=='completes' then complete(g[3],345) else decide(360) end
      assert(not open('plan',w[2]) and open('plan',w[3]),how..': the place did not go to the wave that still has its group')
    end
  end
  -- The wave question: a wave without its group is not asked, and is no wave
  -- on its way to hold for.
  reset{operation='ready',tactic='off'}
  evolution=.5
  outpost()
  north()
  local g,w={},{}
  for i,size in ipairs{12,14,12} do
    g[i]=vanilla(5,0,size)
    w[i]=gathered(g[i],0)
    w[i].staging={x=10+30*i,y=0}
    g[i].command.destination=w[i].staging
  end
  local mate=gathered(vanilla(5,0,3),10)
  mate.staging=w[3].staging
  arrive(g[1],300)
  arrive(g[2],310)
  reply('wave',w[1],'wave:'..w[1].id..':go:'..contacts.sector{x=200,y=0},330)
  complete(g[1],340)
  apart(w[2])
  apart(mate)
  arrive(g[3],345)
  local p=assert(open('wave',w[3]),'the place did not go to the wave that still has its group')
  assert(not open('wave',w[2]) and not p.options['wave:'..w[3].id..':hold'],'a wave without its group was asked or waited for')
  -- Waiting to merge, as answered and by default.
  for _,tactic in ipairs{'ready','off'} do
    reset{tactic=tactic}
    outpost()
    if tactic=='off' then book({card(60,200,0,3)},{turret(61,'heavy-turret',190,0)}) end
    local h=vanilla(5,0,12)
    local wave=gathered(h,0)
    local other=gathered(vanilla(5,0,3),10)
    arrive(h,300)
    if tactic=='ready' then reply('plan',wave,plan(wave,'merge'),310) end
    decide(360)
    assert(wave.phase=='holding' and wave.merging,tactic..': the wave does not wait to merge')
    apart(other)
    decide(420)
    assert(wave.phase=='dispatched' and wave.plan~='merge',tactic..': the wave waited for one without its group')
  end
end
print('PASS no question reads, asks or waits for a wave whose group is gone')

-- The budget (5.2.13): the plan and breach questions share the tactic
-- role's capacity. Waiting waves are asked by slots x witnessed value, ties
-- by unique_id; one that goes before its turn takes its default.
do
  reset()
  evolution=.5
  book({card(50,200,0,1),card(60,0,-200,3),card(70,-200,0,1)},
    {turret(10,'gun-turret',190,0),turret(11,'gun-turret',0,-190),turret(12,'gun-turret',-190,0)})
  local function staged(target,count)
    local g=vanilla(5,0,count)
    local wave=gathered(g,0)
    local c=base.book.cards[target]
    wave.target={kind='sector',card=c,sector=contacts.sector(c.position),goal={x=c.position.x,y=c.position.y}}
    wave.staging={x=c.position.x*.7,y=c.position.y*.7}
    g.command.destination=wave.staging
    return g,wave
  end
  local g1,first=staged(1,14)
  local g2,low=staged(3,16)
  local g3,high=staged(2,12)                         -- 12 x 3 = 36
  arrive(g1,300)
  arrive(g2,301)
  arrive(g3,302)
  assert(open('plan',first) and not open('plan',low) and not open('plan',high),'the capacity of 1 was not kept')
  -- A breach opens for a wave of B slots: no room for its question.
  local v=gathered(vanilla(5,0,12),0)
  v.phase,v.sent,v.dispatch_slots='dispatched',true,12
  move(v.group,{x=0,y=400})
  local wall=f.entity('wall','stone-wall',0,405,f.player)
  game.tick=310
  waves.entity_died{entity=wall,cause=v.group.members[1],tick=310}
  wall.valid=false
  assert(not open('breach',v),'the breach question did not count in the tactic capacity')
  reply('plan',first,plan(first,'suppress'),320)
  decide(360)
  assert(open('plan',high) and not open('plan',low),'the best-informed wave was not asked first')
  low.target_slots,evolution=16,0
  decide(420)
  assert(low.phase=='dispatched' and low.plan=='suppress' and count('defaulted','plan')==1,'the unasked wave did not go by its default')
  equal(count('asked','plan'),2,'asked plans')
end
print('PASS the plan and breach questions share the tactic capacity, the best-informed wave first')

-- The breach question (5.2.6).
local function out(x,y,size,o)
  o=o or {}
  local g=vanilla(x,y,size)
  local wave=waves.register(g,base.id,0)
  wave.phase,wave.sent,wave.dispatch_slots,wave.staging='dispatched',true,o.dispatch_slots or size,{x=x-30,y=y}
  wave.steps,wave.step={{type='attack_area',destination={x=x,y=y},radius=16,distraction='by_enemy'}},1
  waves.advance(wave,0)
  return g,wave
end
local function sees(wave,list)
  for _,d in ipairs(list) do table.insert(notes.of(wave).defenses,d) end
end
local function kill(wave,x,y,tick)
  local e=f.entity('wall','stone-wall',x,y,f.player)
  game.tick=tick
  waves.entity_died{entity=e,cause=wave.group.members[1],tick=tick}
  e.valid=false
end
local function attacks(g,x,y,radius)
  local c=g.command
  return c.type==defines.command.attack_area and c.radius==radius and c.destination.x==x and c.destination.y==y
end

-- As the breach opens its witness of at least B slots is asked its moves,
-- with a 120-tick window. It fights on while the reply may come, the alarm
-- call does not wait, and then it takes the move.
do
  reset()
  local g,wave=out(0,500,12)
  local mate=select(2,out(-20,500,3))
  sees(wave,{turret(20,'gun-turret',10,508),turret(21,'gun-turret',10,485),turret(22,'gun-turret',12,480)})
  kill(wave,10,500,100)
  local p=assert(open('breach',wave),'the witness of B slots was not asked as the breach opened')
  assert(p.tick==100 and p.expires==220,'the breach window is not 120 ticks')
  local packet=sent('breach',wave)
  equal(packet.role,'tactic','the breach question\'s role')
  equal(ids(packet.options),'breach:widen-left breach:widen-right breach:push breach:hold','the breach menu')
  contract(packet.options,'breach menu','breach')
  equal(packet.options[1].label,'Widen the breach to the left, where 2 seen turrets stand','the left label')
  equal(packet.options[2].label,'Widen the breach to the right, where 1 seen turret stands','the right label')
  equal(packet.options[3].label,'Push through the breach with 12 of 12 slots','the push label')
  equal(packet.options[4].label,'Hold outside the breach with 12 of 12 slots','the hold label')
  local orders=#g.log
  field(120)
  assert(#g.log==orders and wave.phase=='dispatched','the witness did not fight on while its reply may come')
  assert(mate.phase=='breach','the alarm call waited for the witness\'s reply')
  reply('breach',wave,'breach:hold',130)
  field(180)
  assert(wave.phase=='breach' and wave.breach.holding and g.command.type==defines.command.stop and #g.log==orders+1,
    'the witness did not take its move')
  assert(count('asked','breach')==1 and count('answered','breach')==1 and count('defaulted','breach')==0,'the breach counts are wrong')
  field(240)
  assert(#g.log==orders+1,'the witness took its move twice')
end
print('PASS the witness is asked as the breach opens, fights on and takes the chosen move')

-- The answer before the entry is processed; each move; and the default on
-- timeout, below B slots, with the model off.
do
  local function opened(o)
    reset(o)
    local g,wave=out(0,500,o and o.size or 12,o)
    sees(wave,{turret(20,'gun-turret',10,508),turret(21,'gun-turret',10,485)})
    kill(wave,10,500,100)
    return g,wave
  end
  local g,wave=opened()
  reply('breach',wave,'breach:widen-left',101)
  field(120)
  assert(wave.phase=='breach' and attacks(g,10,485,12),'the witness did not widen to the left')
  g,wave=opened()
  reply('breach',wave,'breach:widen-right',101)
  field(120)
  assert(attacks(g,10,508,12),'the witness did not widen to the right')
  g,wave=opened{dispatch_slots=40}
  equal(breach.default(wave,breach.state().queue[1]),'widen-left','a worn wave\'s default')
  reply('breach',wave,'breach:push',101)
  field(120)
  assert(wave.breach.pushed and g.command.radius==16,'the witness did not push')
  -- Timeout.
  g,wave=opened()
  local p=open('breach',wave)
  field(120)
  field(180)
  field(220)
  assert(wave.phase=='dispatched','the default came within the window')
  field(221)
  assert(wave.phase=='breach' and wave.breach.pushed and count('defaulted','breach')==1,'the default did not decide after the window')
  local orders=#g.log
  reply('breach',wave,'breach:hold',230,p)
  field(281)
  assert(#g.log==orders and not wave.breach.holding and count('late','breach')==1,'a late answer moved the witness')
  -- Below B slots and with the model off: the default at the next field
  -- step.
  for _,o in ipairs{{size=11},{tactic='off'}} do
    g,wave=opened(o)
    assert(not open('breach',wave),'asked below B slots or with the model off')
    field(120)
    assert(wave.phase=='breach' and wave.breach.pushed and count('defaulted','breach')==1 and count('asked','breach')==0,
      'the unasked witness did not take its default')
  end
  for _,row in ipairs{{'easy',8},{'medium',12},{'hard',16},{'nightmare',20}} do
    for _,size in ipairs{row[2]-1,row[2]} do
      reset()
      settings.global['fed-difficulty'].value=row[1]
      wave=select(2,out(0,500,size))
      sees(wave,{turret(20,'gun-turret',10,508)})
      kill(wave,10,500,100)
      equal(open('breach',wave)~=nil,size==row[2],row[1]..': a witness of '..size..' slots asked')
    end
  end
  -- Only a breach in the queue, and only a witness that can take a move.
  reset()
  link.median_ms={tactic=500}
  wave=select(2,out(0,500,12))
  local second=select(2,out(0,800,12))
  kill(select(2,out(0,200,3)),10,200,50)
  sees(wave,{turret(20,'gun-turret',10,508)})
  kill(wave,10,500,100)
  assert(#breach.state().queue==1 and not open('breach',wave),'the witness of a breach that calls nobody was asked')
  second.phase='regrouping'
  sees(second,{turret(21,'gun-turret',10,808)})
  kill(second,10,800,700)
  assert(#breach.state().queue==2 and not open('breach',second),'a witness that regroups was asked')
end
print('PASS each breach move is followed; the default decides on timeout, below B slots and with the model off')

-- The witness may not be there for its answer any more: a wave that
-- regrouped, was called to another breach or died takes nothing, and its
-- question closes. An answer naming a side whose turrets the called waves
-- took gives way to the default, and a rebuilt breach to nothing.
do
  for _,how in ipairs{'regroups','is called','dies','loses its group'} do
    reset()
    local g,wave=out(0,500,12)
    sees(wave,{turret(20,'gun-turret',10,508)})
    kill(wave,10,500,100)
    local p=open('breach',wave)
    if how=='regroups' then
      wave.phase='regrouping'
    elseif how=='is called' then wave.redirected=110
    elseif how=='loses its group' then apart(wave)
    else waves.dead(wave,110) end
    reply('breach',wave,'breach:hold',112)
    local orders=#g.log
    field(120)
    assert(#g.log==orders and not (wave.breach and wave.breach.holding) and not open('breach',wave),'a witness that '..how..' took its move')
    equal(next(storage.fed_questions.open),nil,'the question of a witness that '..how..' stayed open')
    reply('breach',wave,'breach:push',125,p)
    equal(count('late','breach'),1,'the reply for a witness that '..how)
    field(180)
    assert(#g.log==orders,'a witness that '..how..' took a move later')
  end
  reset()
  local g,wave=out(0,500,12)
  local mate=select(2,out(-20,500,3))
  sees(wave,{turret(20,'gun-turret',10,508)})
  kill(wave,10,500,100)
  field(120)
  assert(mate.phase=='breach' and mate.breach.done[20],'the called wave did not take the only turret')
  reply('breach',wave,'breach:widen-right',130)
  field(180)
  assert(wave.breach.pushed and g.command.radius==16,'a side with no turret left did not give way to the default')
  reset()
  g,wave=out(0,500,12)
  sees(wave,{turret(20,'gun-turret',10,508)})
  kill(wave,10,500,100)
  base.book.defenses={{id=79,name='gun-turret',type='ammo-turret',position={x=11,y=501},reach=18,seen=110}}
  reply('breach',wave,'breach:push',115)
  field(120)
  assert(wave.phase=='dispatched' and not wave.breach,'the witness went to a breach its base saw rebuilt')
end
print('PASS an answer for a witness that left, or for a side already taken, changes nothing')

-- While the breach question is open the support group of a chain may take
-- over from its fallen front: it takes the move under the wave's record. A
-- witness answered before the queue reaches its entry takes its move at
-- once, and not again as the entry calls. A question left open past the life
-- of its entry (no field work in between) ends with it and moves nobody.
do
  reset()
  local g,wave=out(0,500,12)
  sees(wave,{turret(20,'gun-turret',10,508)})
  kill(wave,10,500,100)
  local h=vanilla(0,500,0)
  for _=1,7 do h.add_member(g.members[#g.members]) end
  wave.support={id=h.unique_id,group=h,slots=12,followed=100}
  waves.state().groups[h.unique_id]=wave.id
  die(wave,5)
  game.tick=105
  waves.poll(105,RULES)
  assert(wave.group==h and not wave.support and open('breach',wave),'the support group did not take over with the question open')
  reply('breach',wave,'breach:hold',110)
  field(120)
  assert(wave.phase=='breach' and wave.breach.holding and h.command.type==defines.command.stop,'the support group did not take the move')
  -- The answer before the entry's turn in the queue.
  reset()
  link.median_ms={tactic=500}
  local _,first=out(0,500,12)
  local g2,second=out(0,900,12)
  second.base=nil
  sees(first,{turret(20,'gun-turret',10,508)})
  sees(second,{turret(30,'gun-turret',10,908)})
  kill(first,10,500,100)
  kill(second,10,900,101)
  assert(open('breach',first) and open('breach',second),'two witnesses were not asked')
  reply('breach',second,'breach:widen-right',105)
  field(120)
  assert(second.phase=='breach' and first.phase=='dispatched','the answered witness waited for its entry\'s turn')
  local orders=#g2.log
  second.redirected=nil
  field(180)
  assert(breach.state().queue[2].called==180 and #g2.log==orders,'the witness took its move again as its entry called')
  -- The life of the entry.
  for _,recorded in ipairs{false,true} do
    reset()
    evolution=.5
    outpost()
    link.median_ms={tactic=500}
    g=vanilla(5,0,12)
    wave=gathered(g,0)
    arrive(g,300)
    sees(wave,{turret(25,'gun-turret',g.position.x+10,g.position.y+8)})
    kill(wave,g.position.x+10,g.position.y,310)
    assert(open('breach',wave))
    -- A breach of another wave prunes the queue too.
    if recorded then kill(select(2,out(0,900,3)),10,900,3910) end
    orders=#g.log
    field(3910)
    assert(#g.log==orders and not wave.breach,'the witness went to a breach that is no longer open')
    assert(not storage.fed_questions.open['breach:'..wave.id],'the question outlived its entry')
  end
end
print('PASS the open breach question stays with its witness and ends with its entry')

-- Before its dispatch a witness has no breach:hold: a wave that only stands
-- holds at its staging point by its own deadline (5.2.9), and a breach
-- order would launch it. Any other move launches it, and closes its plan
-- question.
do
  reset()
  evolution=.5
  link.median_ms={tactic=500}
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(open('plan',wave) and not wave.sent)
  sees(wave,{turret(25,'gun-turret',g.position.x+10,g.position.y+8)})
  kill(wave,g.position.x+10,g.position.y,310)
  equal(ids(sent('breach',wave).options),'breach:widen-right breach:push','the menu before the dispatch')
  equal(sent('breach',wave).options[2].label,'Push through the breach with 12 slots','the push label before the dispatch')
  assert(wave.phase=='holding')
  reply('breach',wave,'breach:widen-right',315)
  reply('plan',wave,plan(wave,'direct'),316)
  field(360)
  assert(wave.phase=='breach' and wave.sent and wave.dispatch_slots==12 and not open('plan',wave) and not open('breach',wave),
    'the holding witness did not leave with its move')
  assert(attacks(g,g.position.x+10,g.position.y+8,12))
  -- With no seen turret around the breach only the push is left: no choice.
  reset()
  evolution=.5
  link.median_ms={tactic=500}
  book({card(50,200,0,3)},{})
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,300)
  kill(wave,g.position.x+10,g.position.y,310)
  assert(not open('breach',wave),'a menu of one move was asked')
  field(360)
  assert(wave.phase=='breach' and wave.breach.pushed)
end
print('PASS a witness not yet dispatched is not offered to hold')

-- A reply that arrives within its window counts, also when the window ended
-- before the wave layer read it: it reads every 60 ticks, and a question may
-- be asked at any tick.
do
  for _,row in ipairs{{359,430},{330,445},{330,450}} do
    reset()
    outpost()
    local g=vanilla(5,0,12)
    local wave=gathered(g,0)
    arrive(g,row[1])
    reply('plan',wave,plan(wave,'direct'),row[2])
    decide(480)
    assert(wave.phase=='dispatched' and wave.plan=='direct' and count('answered','plan')==1 and count('defaulted','plan')==0,
      'the plan reply of '..row[2]..' was thrown away')
  end
  reset()
  local g,wave=out(0,500,12)
  sees(wave,{turret(20,'gun-turret',10,508)})
  kill(wave,10,500,119)
  reply('breach',wave,'breach:hold',190)
  field(240)
  assert(wave.breach and wave.breach.holding and count('answered','breach')==1 and count('defaulted','breach')==0,'the breach reply was thrown away')
  -- One tick after the window it is refused, whoever reads when.
  reset()
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,330)
  reply('plan',wave,plan(wave,'direct'),451)
  decide(480)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and count('late','plan')==1 and count('defaulted','plan')==1,
    'a reply after the window decided')
  -- A wave that goes away leaves no stored reply.
  reset()
  evolution=.5
  outpost()
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  arrive(g,359)
  reply('plan',wave,plan(wave,'direct'),430)
  waves.dead(wave,440)
  g=vanilla(5,0,12)
  gathered(g,0)
  arrive(g,480)
  assert(not open('plan',wave) and not storage.fed_questions.open['plan:'..wave.id],'the reply to a dead wave stayed')
end
print('PASS a reply within its window counts however late it is read')

-- Every question: a reply of the window's last tick is kept for 600 ticks
-- past the window and then dropped, one a tick later is refused. So it is
-- for the Director's four kinds and for the requests of the older askers,
-- which take theirs from the same link.
do
  local two={{id='a',label='A'},{id='b',label='B'}}
  local asks,packets={},#f.packets
  for _,row in ipairs{{'wave','operation',300},{'mix','operation',300},{'plan','tactic',120},{'breach','tactic',120}} do
    asks[#asks+1]={name=row[1],role=row[2],group=row[1]..':77',
      ask=function(tick) assert(decisions.ask(row[1],77,two,'a',row[3],tick)) end,
      read=function(tick)
        local choice,how=decisions.answer(row[1],77,tick)
        return how=='answered' and choice or nil
      end}
  end
  for _,row in ipairs{{'tactic','9',75},{'operation','front',180},{'operation','rally',150},{'plan','front',1800}} do
    asks[#asks+1]={name=row[1]..' '..row[2],role=row[1],group=row[2],
      ask=function(tick) assert(session.request(row[1],row[2],1,tick,row[3],'State',two)) end,
      read=function(tick) return (session.take(row[1],row[2],tick)) end}
  end
  for _,a in ipairs(asks) do
    local function asked(late)
      reset{operation='ready'}
      a.ask(7)
      local p=link.pending[a.role..':'..a.group]
      game.tick=p.expires+late
      session.receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role=a.role,group=a.group,request=p.request,
        generation=1,tick=p.tick,expires=p.expires,option='b'},source_port=10,player_index=1,tick=p.expires+late}
      return p.expires
    end
    for _,wait in ipairs{0,1,600} do
      local last=asked(0)
      for tick=0,last+wait,60 do if tick>last then host(tick) end end
      equal(a.read(last+wait),'b',a.name..': a reply in time read '..wait..' ticks after the window')
      equal(next(link.pending),nil,a.name..': a read reply stayed')
    end
    local last=asked(0)
    equal(a.read(last+601),nil,a.name..': a reply read 601 ticks after the window')
    equal(next(link.pending),nil,a.name..': a lapsed reply stayed after its read')
    last=asked(0)
    for tick=0,last+660,60 do if tick>last then host(tick) end end
    equal(next(link.pending),nil,a.name..': a reply nobody read stayed for good')
    last=asked(1)
    equal(a.read(last+1),nil,a.name..': a reply after the window counted')
    last=asked(1)
    host(last-last%60+60)
    equal(next(link.pending),nil,a.name..': a question without a reply outlived its window')
  end
  -- The older askers' requests are none of the wave layer's (below).
  for i=#f.packets,packets+1,-1 do f.packets[i]=nil end
end
print('PASS a reply in time is kept for 600 ticks past its window, for every asker')

-- A pass leaves the open questions alone, and passes over a wave that turns
-- to another sector in the same tick. A wave that merges is due anew, also in
-- the tick of a pass it waited in.
do
  local function stand(sizes)
    local g,w={},{}
    for i,size in ipairs(sizes) do
      g[i]=vanilla(5,0,size)
      w[i]=gathered(g[i],0)
      w[i].staging={x=10+30*i,y=0}
      g[i].command.destination=w[i].staging
    end
    return g,w
  end
  reset()
  evolution,link.median_ms=.5,{tactic=500}
  outpost()
  local g,w=stand{14,12}
  arrive(g[1],300)
  local first=open('plan',w[1])
  arrive(g[2],310)
  assert(first and open('plan',w[1])==first and open('plan',w[2]) and count('asked','plan')==2,'a pass touched an open question')
  local north_sector='go:'..contacts.sector{x=0,y=-200}
  for _,asked in ipairs{false,true} do
    reset{operation='ready',tactic='off'}
    evolution,link.median_ms=.5,{tactic=500,operation=500}
    outpost()
    north()
    base.book.defenses[4]=turret(40,'gun-turret',8,-195)
    g,w=stand{12,12}
    if asked then link.roles.operation,link.roles.tactic='off','ready' end
    arrive(g[1],300)
    link.roles.operation='ready'
    arrive(g[2],310)
    if asked then decide(360) end
    equal(open('plan',w[1])~=nil,asked,'the turning wave asked its plan before')
    link.roles.tactic='ready'
    reply('wave',w[1],'wave:'..w[1].id..':'..north_sector,370)
    reply('wave',w[2],'wave:'..w[2].id..':go:'..contacts.sector{x=200,y=0},370)
    decide(420)
    assert(w[1].phase=='staging' and open('plan',w[2]),'the waves did not follow their answers')
    if asked then decide(480) end
    assert(not open('plan',w[1]) and not storage.fed_questions.open['plan:'..w[1].id],'a wave that turns has a plan question on its way')
  end
  -- The first wave waited in the pass of tick 420, then the second read its
  -- answer; the third comes in the same tick.
  reset()
  evolution=.5
  outpost()
  g,w=stand{12,14,5}
  w[3].staging=w[1].staging
  g[3].command.destination=w[3].staging
  arrive(g[2],310)
  arrive(g[1],320)
  assert(open('plan',w[2]) and not open('plan',w[1]),'the first wave does not wait for a place')
  reply('plan',w[2],plan(w[2],'direct'),370)
  decide(420)
  assert(not open('plan',w[1]),'the place came free before the pass')
  move(g[3],g[3].command.destination)
  finish(g[3],420)
  assert(w[1].slots==17 and open('plan',w[1]),'the merged wave was not asked')
  -- A merge reads the answer that turns the first wave, which turns at its next
  -- decision. The wave that arrives before that has the place to itself.
  reset{operation='ready'}
  evolution=.5
  outpost()
  north()
  base.book.defenses[4]=turret(40,'gun-turret',8,-195)
  g,w=stand{12,14,5}
  w[3].staging=w[1].staging
  g[3].command.destination=w[3].staging
  arrive(g[1],300)
  reply('wave',w[1],'wave:'..w[1].id..':'..north_sector,310)
  move(g[3],g[3].command.destination)
  finish(g[3],320)
  assert(w[1].slots==17 and w[1].phase=='holding' and not open('plan',w[1]),'the merged wave does not stand with its turn')
  link.roles.operation='off'
  arrive(g[2],330)
  assert(not open('plan',w[1]),'a wave with a turn to take was asked its plan')
  assert(open('plan',w[2]),'the arriving wave had no place')
  decide(360)
  assert(w[1].phase=='staging','the wave did not turn')
end
print('PASS a pass asks only waves that stand with their plan to choose')

-- One pass over the waiting waves per tick, not one per wave; a wave below B
-- slots starts none.
do
  local ordered=require('field.ordered')
  local keys=ordered.keys
  local function passes(count,size)
    reset()
    evolution=.9
    outpost()
    for i=1,count do
      local g=vanilla(5,0,size)
      local wave=gathered(g,0)
      wave.staging={x=-5000+40*i,y=0}
      wave.steps,wave.step={{type='go_to',destination=wave.staging,radius=8,distraction='by_damage'}},1
      g.command.destination=wave.staging
      arrive(g,300)
      assert(wave.phase=='holding')
    end
    local n=0
    ordered.keys=function(t)
      if t==storage.fed_questions.waves then n=n+1 end
      return keys(t)
    end
    decide(360)
    ordered.keys=keys
    return n
  end
  equal(passes(12,5),1,'passes with 12 waves below B slots')
  equal(passes(12,12),2,'passes with 12 waves of B slots')
end
print('PASS the waiting waves are ranked once per tick')

-- The plan question replaces the flank question: the approach is part of
-- the plan, and the field model is asked about waves in plan and breach
-- menus only.
do
  for _,p in ipairs(f.packets) do
    if p.kind=='observe' and p.role=='tactic' then
      local kind=p.group:match('^(%l+):%d+$')
      assert(kind=='plan' or kind=='breach','another question to the field model: '..p.group)
      assert(#p.options>=2 and #p.options<=4,'a menu of '..#p.options..' options')
      for _,o in ipairs(p.options) do assert(not o.id:find('flank',1,true),'a flank option: '..o.id) end
    end
  end
  local kinds={}
  for kind in pairs(decisions.status().asked) do kinds[#kinds+1]=kind end
  table.sort(kinds)
  equal(table.concat(kinds,' '),'breach mix plan wave','the question kinds')
end
print('PASS no separate flank question exists')

-- Two peers fed the same replies decide the same, whatever the order their
-- tables were filled in.
do
  local function dump(v,seen)
    if type(v)~='table' then return type(v)=='function' and 'f' or tostring(v) end
    if seen[v] then return '^' end
    seen[v]=true
    local keys={}
    for k in pairs(v) do keys[#keys+1]=k end
    table.sort(keys,function(a,b) return tostring(a)<tostring(b) end)
    local out={}
    for i,k in ipairs(keys) do out[i]=tostring(k)..'='..dump(v[k],seen) end
    return '{'..table.concat(out,',')..'}'
  end
  local function peer(reversed)
    reset()
    link.seq,link.median_ms,next_group=0,{tactic=900},3000
    evolution=.5
    outpost()
    gap()
    local groups,list={},{}
    for i=1,4 do
      groups[i]=vanilla(5,0,11+i)
      list[i]=gathered(groups[i],0)
      list[i].staging={x=10+30*i,y=0}
      groups[i].command.destination=list[i].staging
    end
    if reversed then
      local records=waves.state().records
      local copy={}
      for i=4,1,-1 do copy[list[i].id]=records[list[i].id] end
      waves.state().records=copy
    end
    for i=1,4 do arrive(groups[i],300+i) end
    local asked={}
    for i=1,4 do asked[i]=open('plan',list[i]) and i or 0 end
    equal(table.concat(asked,' '),'1 2 0 0','the waves asked at once')
    for i=1,4 do if asked[i]>0 then reply('plan',list[i],plan(list[i],i%2==0 and 'breach:180,60' or 'direct'),310+i) end end
    for tick=360,600,60 do decide(tick) end
    local out={table.concat(asked,',')}
    for i=1,4 do out[#out+1]=list[i].plan..' '..steps(list[i]) end
    return table.concat(out,'|')..dump(storage.fed_questions,{})..dump(storage.fed_decision_counts,{})
  end
  equal(peer(true),peer(false),'two peers')
end
print('PASS two peers fed the same replies decide the same')
