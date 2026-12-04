-- The plan of a wave at its staging point (spec 5.2.14 point 7): it takes the
-- default plan at once, whatever models the host has, waits to merge only while a
-- wave is on its way, and follows the sector the operation model chose.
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
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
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
-- The engine takes the wave's group apart: its units live on without it, and
-- the record stays until the next check.
local function apart(wave)
  for _,u in ipairs(wave.group.members) do u.commandable.parent_group=nil end
  wave.group.valid=false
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
local function reset(operation)
  waves.dissolve_all('disabled')
  book({},{})
  live,sightings,evolution={},{},0
  settings.global['fed-difficulty'].value='medium'
  RULES={difficulty='medium'}
  storage.fed_questions,storage.fed_breaches,storage.fed_cycle,storage.fed_decision_counts=nil,nil,nil,nil
  link.pending,link.closed,link.median_ms={},nil,nil
  link.roles={operation=operation or 'off',tactic='ready',brain='off'}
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
-- The open question about the wave, as the host link holds it.
local function open(wave) return link.pending['operation:wave:'..wave.id] end
local function reply(wave,option,tick)
  local p=assert(open(wave),'no question about the wave is open')
  session.receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role='operation',group='wave:'..wave.id,
    request=p.request,generation=1,tick=p.tick,expires=p.expires,option='wave:'..wave.id..':'..option},
    source_port=10,player_index=1,tick=tick}
end
-- The last request packet sent about the wave, as the host reads it.
local function sent(wave)
  for i=#f.packets,1,-1 do
    local p=f.packets[i]
    if p.kind=='observe' and p.group=='wave:'..wave.id then return p end
  end
end
local function steps(wave)
  local out={}
  for i=1,#wave.steps do out[i]=wave.steps[i].type..(wave.steps[i].target_id and ' '..wave.steps[i].target_id or '') end
  return table.concat(out,'; ')
end

-- A wave at its staging point goes on its default plan at once and asks nothing
-- about it: here the suppression of the turrets that cover its objective.
do
  for _,size in ipairs{12,30} do
    reset()
    outpost()
    gap()
    local g=vanilla(5,0,size)
    local wave=gathered(g,0)
    gathered(vanilla(5,0,3),10)
    arrive(g,300)
    assert(wave.phase=='dispatched' and wave.plan=='suppress','the wave did not go on its default: '..wave.phase..' '..tostring(wave.plan))
    assert(steps(wave):find('attack 30; attack 10; attack 20; attack_area',1,true),'the suppression is '..steps(wave))
  end
  -- Below its target size it holds on it, to its deadline.
  reset()
  evolution=.5
  outpost()
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  decide(360)
  assert(wave.phase=='holding' and wave.plan=='suppress','the small wave is not on its default')
  complete(g,3599)
  assert(wave.phase=='holding','the wave left before its hold deadline')
  complete(g,3600)
  assert(wave.phase=='dispatched' and wave.plan=='suppress','the wave did not leave at its hold deadline')
end
print('PASS a wave goes on its default plan at once, whatever its size and the models')


-- The sector the operation model chose is binding (ruling T37-6): the default
-- of a wave it sent is no peripheral strike, whatever decides its plan.
do
  local function go(wave,x,y) reply(wave,'go:'..contacts.sector{x=x,y=y},310) end
  -- The default struck the peripheral target before the answer came.
  for _,size in ipairs{8,12} do
    reset('ready')
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
    local g=vanilla(5,0,size)
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.phase=='holding' and wave.plan=='peripheral' and wave.target.card.id==70,size..': the default is not the peripheral strike')
    go(wave,200,0)
    decide(360)
    assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==60,
      size..': the sent wave attacks card '..wave.target.card.id..' by '..wave.plan)
  end
  -- A wave that turned to a sector it cannot win does not go back.
  reset('ready')
  book({card(60,200,0,3),card(70,0,300,1,'radar')},{turret(61,'heavy-turret',0,290)})
  local g=vanilla(5,0,8)
  local wave=gathered(g,0)
  arrive(g,300)
  go(wave,0,300)
  decide(360)
  assert(wave.phase=='staging' and wave.target.card.id==70,'the wave did not turn')
  arrive(g,900)
  assert(wave.phase=='dispatched' and wave.plan~='peripheral' and wave.target.card.id==70,'the turned wave went back to card '..wave.target.card.id)
  -- A wave that waits to merge.
  reset('ready')
  book({card(60,200,0,3),card(70,0,300,1,'radar')},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector{x=0,y=300}]={count=20,tick=0,by_type={}}
  evolution=.5
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  gathered(vanilla(5,0,3),10)
  arrive(g,300)
  assert(wave.phase=='holding' and wave.plan=='merge' and open(wave),'the wave does not wait to merge')
  go(wave,200,0)
  decide(360)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==60,
    'the sent wave attacks card '..wave.target.card.id..' by '..wave.plan)
  -- Its card goes while the reply comes, and the book holds another one of that
  -- sector: the wave turns to that card and is still the one the model sent.
  local find=f.map.find_non_colliding_position
  local function replaced(to)
    reset('ready')
    local far=card(70,0,300,1,'radar')
    book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
    base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
    local g=vanilla(5,0,8)
    local wave=gathered(g,0)
    arrive(g,300)
    go(wave,200,0)
    base.book.cards[1]=card(62,202,4,3)
    if to~=62 then f.map.find_non_colliding_position=function(name,p,...) if p.x<20 then return find(name,p,...) end end end
    decide(360)
    f.map.find_non_colliding_position=find
    assert(wave.phase=='staging' and wave.target.card.id==to,'the wave did not turn to card '..to)
    return g,wave
  end
  g,wave=replaced(62)
  arrive(g,900)
  assert(wave.phase=='dispatched' and wave.plan=='suppress' and wave.target.card.id==62,
    'the sent wave attacks card '..wave.target.card.id..' by '..wave.plan..', '..wave.phase)
  -- The answer is spent: the wave turns as any other from now on.
  base.book.cards[1]=card(63,200,2,3)
  assert(require('campaign.wave_cycle').retarget(s,wave,1080)=='turned' and wave.target.card.id==63)
  assert(not storage.fed_questions.waves[wave.id].turned,'a spent answer came back')
  -- With no staging point for that card it goes elsewhere, and the default decides
  -- there.
  g,wave=replaced(70)
  arrive(g,900)
  decide(960)
  assert(wave.phase=='holding' and wave.target.card.id==70,'the answer for one sector sent the wave at another')
  -- The card of a wave that is not asked yet, or goes by default, gives way to the
  -- other one without an answer.
  reset('ready')
  book({card(60,200,0,3),card(70,0,300,1,'radar')},{})
  g=vanilla(5,0,12)
  wave=gathered(g,0)
  base.book.cards[1]=card(62,202,4,3)
  arrive(g,300)
  assert(wave.phase=='staging' and wave.target.card.id==62)
  arrive(g,400)
  assert(wave.target.card.id==62 and open(wave),'the wave was not asked')
  base.book.cards[1]=card(63,200,2,3)
  decide(701)
  assert(wave.phase=='staging' and wave.target.card.id==63 and not storage.fed_questions.waves[wave.id].turned,
    'a wave that went by default counts as sent by the model')
end
print('PASS the sector the operation model chose is binding')

-- A wave not sent yet takes its target anew when another sector has become clearly weaker
-- (spec 5.2.3): its own score is at least twice the other's and 3 more. It turns as it
-- comes to its staging point or leaves it, and not for less, so it does not turn back.
do
  local function guns(n,x,y)
    local list={}
    for i=1,n do list[i]=turret(math.floor(100*x+y)+1000+i,'light-turret',x+i,y+6) end
    return list
  end
  -- The wave came for the sector at 200,0 while its base knew no turret there.
  local function coming(slots,operation)
    reset(operation)
    evolution=.5
    book({card(60,200,0,3),card(70,0,300,1)},{})
    local g=vanilla(5,0,slots or 12)
    local wave=gathered(g,0)
    assert(wave.target.card.id==60 and wave.phase=='staging','the wave came for card '..wave.target.card.id)
    return g,wave
  end
  local g,wave=coming()
  base.book.defenses=guns(3,208,0)
  arrive(g,300)
  assert(wave.phase=='staging' and wave.target.card.id==70 and g.command.destination.y>0,'the wave kept a target with 3 turrets more')
  -- It turns back for no less than it left for.
  base.book.defenses=guns(3,208,0)
  for _,d in ipairs(guns(8,0,308)) do table.insert(base.book.defenses,d) end
  arrive(g,900)
  assert(wave.target.card.id==70,'the wave turned back for a sector less than twice as weak')
  -- Below the margin it stays.
  g,wave=coming()
  base.book.defenses=guns(2,208,0)
  arrive(g,300)
  assert(wave.target.card.id==60,'the wave turned for 2 turrets')
  -- A weak point makes a sector no weaker than an open one.
  g,wave=coming()
  base.book.defenses=guns(2,208,0)
  base.book.cards[2].weak_point={id='5,200',position={x=5,y=200},seen=0}
  base.book.weak_points={{id='5,200',position={x=5,y=200},span=30,seen=0}}
  arrive(g,300)
  assert(wave.target.card.id==60,'a weak point alone turned the wave')
  -- Turrets only the wave saw count as well.
  g,wave=coming()
  notes.of(wave).defenses=guns(3,208,0)
  arrive(g,300)
  assert(wave.target.card.id==70,'the wave went past the turrets it saw itself')
  -- The knowledge comes while it holds: it turns as it leaves.
  g,wave=coming()
  arrive(g,300)
  base.book.deaths[contacts.sector{x=200,y=0}]={count=12,tick=300,by_type={}}
  complete(g,900)
  assert(wave.phase=='holding' and wave.target.card.id==60,'the wave turned before its hold ended')
  complete(g,3600)
  assert(wave.phase=='staging' and wave.target.card.id==70,'the wave left for a target with 12 losses')
  arrive(g,4200)
  assert(wave.phase=='dispatched' and wave.target.card.id==70,'the turned wave did not go past its hold deadline')
  -- Once it was sent the target stays.
  g,wave=coming()
  arrive(g,300)
  complete(g,3600)
  assert(wave.phase=='dispatched','the wave did not go')
  base.book.deaths[contacts.sector{x=200,y=0}]={count=12,tick=3600,by_type={}}
  complete(g,3700)
  decide(3720)
  assert(wave.target.card.id==60,'the wave left its target in its strike')
  -- A target the operation model chose stays, and so does one its plan chose.
  g,wave=coming(40,'ready')
  base.book.deaths[contacts.sector{x=0,y=300}]={count=1,tick=0,by_type={}}
  arrive(g,300)
  base.book.deaths[contacts.sector{x=200,y=0}]={count=12,tick=300,by_type={}}
  reply(wave,'go:'..contacts.sector{x=200,y=0},310)
  decide(360)
  assert(wave.phase=='dispatched' and wave.target.card.id==60,'the wave left the target the model sent it at')
  g,wave=coming(12,'ready')
  base.book.deaths[contacts.sector{x=0,y=300}]={count=12,tick=0,by_type={}}
  arrive(g,300)
  reply(wave,'outpost:70',310)
  decide(360)
  arrive(g,900)
  assert(wave.target.card.id==70,'the wave turned back from the target the model turned it to')
  -- The question about the old target ends with the turn.
  g,wave=coming(12,'ready')
  arrive(g,300)
  assert(open(wave),'the wave was not asked')
  base.book.defenses=guns(3,208,0)
  decide(360)
  assert(wave.phase=='staging' and wave.target.card.id==60 and open(wave),'the wave did not move out of reach')
  arrive(g,500)
  assert(wave.target.card.id==70 and not open(wave),'the question about the old target stayed open')
  -- A lured sector is no choice, though it comes before one out of reach.
  g,wave=coming()
  base.book.defenses=guns(3,208,0)
  base.book.unreachable={[contacts.sector{x=200,y=0}]={seen=10}}
  base.book.cards[2].guns,base.book.lures=0,{{position={x=0,y=290},seen=5}}
  arrive(g,300)
  assert(wave.target.card.id==60,'the wave turned to a lured sector')
  base.book.unreachable,base.book.lures=nil,nil
  -- A sector without a staging point is no choice.
  g,wave=coming()
  base.book.deaths[contacts.sector{x=200,y=0}]={count=12,tick=300,by_type={}}
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(name,p,...) if p.y<20 then return find(name,p,...) end end
  arrive(g,300)
  f.map.find_non_colliding_position=find
  assert(wave.phase=='holding' and wave.target.card.id==60,'the wave turned to a sector without a staging point')
end
print('PASS a wave turns to a clearly weaker sector until it is sent')

-- The wave's menu counts the turrets the wave itself saw, which its base was not
-- told of yet, at its own target and at the alternatives. A card near one is no
-- outpost, and an outpost chosen is none any more once the wave sees one there.
do
  local function menu(seen)
    reset('ready')
    book({card(60,200,0,3),card(70,0,300,1,'radar')},{})
    base.book.deaths[contacts.sector{x=0,y=300}]={count=5,tick=0,by_type={}}
    local g=vanilla(5,0,14)
    local wave=gathered(g,0)
    notes.of(wave).defenses=seen
    wave.restaged=2
    arrive(g,300)
    local options=sent(wave).options
    return wave,options[1].label,options[2].id..' '..options[2].label
  end
  local far='wave:%d:%s Attack the %s (turrets: %s; losses: few; medium wave): %s, 5 recent losses, 14 slots now'
  local wave,own,other=menu({})
  equal(own,'Attack the outpost (turrets: none; losses: none; medium wave): no seen turrets, no recent losses, 14 slots now','the label of an outpost')
  equal(other,far:format(wave.id,'outpost:70','outpost','none','no seen turrets'),'the label of another outpost')
  wave,own,other=menu({turret(101,'gun-turret',190,0),turret(102,'gun-turret',210,5)})
  equal(own,'Attack the sector (turrets: few; losses: none; medium wave): 2 seen gun turrets, no recent losses, 14 slots now','the label of a defended sector')
  equal(other,far:format(wave.id,'outpost:70','outpost','none','no seen turrets'),'the label far from the turrets')
  wave,own,other=menu({turret(101,'gun-turret',0,290)})
  equal(own,'Attack the outpost (turrets: none; losses: none; medium wave): no seen turrets, no recent losses, 14 slots now','the label of the open target')
  equal(other,far:format(wave.id,'go:'..contacts.sector{x=0,y=300},'sector','few','1 seen gun turret'),'the label of a defended alternative')
  -- 40 tiles off, out of reach of the card and of the walk there.
  wave,own,other=menu({turret(101,'gun-turret',40,310)})
  equal(other,far:format(wave.id,'go:'..contacts.sector{x=0,y=300},'sector','none','no seen turrets'),'the label 40 tiles from a turret')
  wave=menu({})
  notes.of(wave).defenses={turret(101,'gun-turret',0,290)}
  reply(wave,'outpost:70',310)
  decide(360)
  assert(wave.phase~='staging' and wave.target.card.id==60,'the wave turned to an outpost it saw defended')
end
print('PASS the wave question counts the turrets the wave saw')
-- A wait to merge ends with the wave on its way: it goes, is called elsewhere, or
-- loses its group, and a wave below its target size holds on for its size alone.
do
  for _,gone in ipairs{'dissolved','turned','apart'} do
    for _,size in ipairs{12,20} do
      reset()
      evolution=size==12 and 0 or .5
      book({card(60,200,0,3)},{turret(61,'heavy-turret',190,0)})
      local g=vanilla(5,0,12)
      local wave=gathered(g,0)
      local other=gathered(vanilla(5,0,3),10)
      arrive(g,300)
      decide(360)
      assert(wave.phase=='holding' and wave.plan=='merge' and wave.merging,gone..': the default is not to wait and merge')
      if gone=='dissolved' then waves.dissolve(other,'small')
      elseif gone=='apart' then apart(other)
      else other.target,other.staging={kind='sector',card=card(60,0,-200,1),sector=contacts.sector{x=0,y=-200},goal={x=0,y=-200}},{x=0,y=-140} end
      decide(420)
      if size==20 then
        assert(wave.phase=='holding',gone..': the small wave left')
        decide(3600)
      end
      assert(wave.phase=='dispatched' and wave.plan~='merge',gone..': the wave waited on for one no longer on its way')
    end
  end
end
print('PASS a wait to merge ends with the wave on its way')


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

-- A wave that stages again for its target keeps the wave question open about
-- it. One that turns to another candidate, or goes as it moved twice, closes
-- it at once, and so does a wave on its way that turns with it.
do
  local find=f.map.find_non_colliding_position
  for _,way in ipairs{'stays','turns','goes'} do
    reset('ready')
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
      assert(open(w[i]),way..': the wave was not asked its target')
    end
    w[2].phase,w[2].arrival,w[2].staging='staging','staging',w[1].staging
    base.book.defenses[4]=turret(40,'gun-turret',100,5)
    if way=='turns' then f.map.find_non_colliding_position=function(_,p) return p.x<50 and p.y<-50 and {x=p.x,y=p.y} or nil end end
    if way=='goes' then w[1].restaged=2 end
    decide(360)
    f.map.find_non_colliding_position=find
    equal(w[1].phase,way=='goes' and 'dispatched' or 'staging',way..': the phase')
    equal(w[1].target.card.id,way=='turns' and 60 or 50,way..': the target')
    equal(open(w[1])~=nil,way=='stays',way..': the question of the wave')
    if way~='goes' then
      equal(w[2].staging,w[1].staging,way..': the staging point of the wave on its way')
      equal(open(w[2])~=nil,way=='stays',way..': the question of the wave on its way')
    end
  end
end
print('PASS a wave that leaves its staging point for another target closes its question')
-- A wave whose group the engine took apart keeps its record until the next
-- check (the groups of this spec raise on every read of an invalid one). No
-- other wave's decision reads it, asks it or takes it for a wave on its way.
do
  reset('ready')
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
  reply(w[1],'go:'..contacts.sector{x=200,y=0},330)
  complete(g[1],340)
  apart(w[2])
  apart(mate)
  arrive(g[3],345)
  local p=assert(open(w[3]),'the place did not go to the wave that still has its group')
  assert(not open(w[2]) and not p.options['wave:'..w[3].id..':hold'],'a wave without its group was asked or waited for')
end
print('PASS no question reads or asks a wave whose group is gone')


-- Every question: a reply of the window's last tick is kept for 600 ticks
-- past the window and then dropped, one a tick later is refused. So it is
-- for the Director's kinds and for the requests of the older askers,
-- which take theirs from the same link.
do
  local two={{id='a',label='A'},{id='b',label='B'}}
  local asks={}
  for _,row in ipairs{'wave','mix'} do
    asks[#asks+1]={name=row,role='operation',group=row..':77',
      ask=function(tick) assert(decisions.ask(row,77,two,'a',tick)) end,
      read=function(tick)
        local choice,how=decisions.answer(row,77,tick)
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
      reset('ready')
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
end
print('PASS a reply in time is kept for 600 ticks past its window, for every asker')
-- One pass over the waiting waves per tick, not one per wave.
do
  local ordered=require('field.ordered')
  local keys=ordered.keys
  reset('ready')
  evolution=.9
  outpost()
  for i=1,12 do
    local g=vanilla(5,0,12)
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
  equal(n,1,'passes with 12 waves')
end
print('PASS the waiting waves are ranked once per tick')

-- The field model is asked nothing about a wave.
do
  for _,p in ipairs(f.packets) do
    if p.kind=='observe' and p.group:match('^%l+:%d+$') then
      assert(p.role=='operation','a question to the field model: '..p.group)
    end
  end
  local kinds={}
  for kind in pairs(decisions.status().asked) do kinds[#kinds+1]=kind end
  table.sort(kinds)
  equal(table.concat(kinds,' '),'mix wave','the question kinds')
end
print('PASS no question about a plan exists')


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
    reset('ready')
    link.seq,link.median_ms,next_group=0,{operation=2000},3000
    evolution=.5
    outpost()
    gap()
    north()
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
    for i=1,4 do asked[i]=open(list[i]) and i or 0 end
    equal(table.concat(asked,' '),'1 2 0 0','the waves asked at once')
    for i=1,4 do if asked[i]>0 then reply(list[i],'go:'..contacts.sector(i%2==0 and {x=200,y=0} or {x=0,y=-200}),310+i) end end
    for tick=360,600,60 do decide(tick) end
    local out={table.concat(asked,',')}
    for i=1,4 do out[#out+1]=list[i].plan..' '..steps(list[i]) end
    return table.concat(out,'|')..dump(storage.fed_questions,{})..dump(storage.fed_decision_counts,{})
  end
  equal(peer(true),peer(false),'two peers')
end
print('PASS two peers fed the same replies decide the same')
