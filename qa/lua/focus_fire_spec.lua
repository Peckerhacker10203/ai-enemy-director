-- Focus fire, the plan default, the repair abort and the re-plan (spec
-- 5.2.14 points 4-7): a wave kills the seen turrets covering its way one by
-- one with per-entity attacks (distraction none), then strikes its
-- objective and razes the rest; it suppresses only when that pays, aborts
-- when repair outpaces its damage, and re-plans on a newly seen turret at
-- most once per 120 ticks, keeping its corridor.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
-- The default order is the subject: with the models off no wave or plan
-- question holds a wave at its staging point (wave_questions_spec,
-- plan_questions_spec).
storage.fed_link.roles.operation,storage.fed_link.roles.tactic='off','off'
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.enemy.get_evolution_factor=function() return 0 end
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={}

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
-- The bullet magazine: 5 physical per shot, the gun turret's prior.
prototypes.item={['firearm-magazine']={ammo_category={name='bullet'},
  get_ammo_type=function() return {action=damage(5,'physical'),range_modifier=1} end}}
prototypes.get_item_filtered=function() return prototypes.item end
local function turret_prototype(name,health,cooldown,own)
  prototypes.entity[name]={name=name,type='ammo-turret',get_max_health=function() return health end,
    attack_parameters={cooldown=cooldown,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1,
      ammo_type=own and {action=damage(own,'physical')}}}
end
turret_prototype('gun-turret',480,6)
turret_prototype('light-turret',240,6)
turret_prototype('frail-turret',120,6)
-- A turret no wave of this spec survives: 400 per shot every 6 ticks.
turret_prototype('heavy-turret',480,6,400)

-- The turrets standing in this world, by unit number.
local live={}
f.placed=function() return live end

local waves=require('campaign.waves')
local order=require('campaign.target_order')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local weapons=require('compat.weapons')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- A member bites 60 physical every 30 ticks (120 per second) and has 300
-- health.
local function units(x,y,count)
  local list={}
  for i=1,count do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.health,u.commandable=300,{}
    u.prototype.speed=.25
    u.prototype.attack_parameters={cooldown=30,damage_modifier=1,ammo_type={action=damage(60,'physical')}}
    list[i]=u
  end
  return list
end
local next_group=900
local function vanilla(x,y,count)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=units(x,y,count),log={}}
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
  for _,u in ipairs(g.members) do u.commandable.parent_group=g end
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
local function complete(g,tick,result)
  local before=#g.log
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event.
  assert(#g.log==before+1 and g.command,'a completion did not give exactly one order')
end
-- A member's hit on the turret, which loses no health to it here.
local function bite(g,id,amount,tick)
  waves.hit{cause=g.members[1],entity=live[id],final_damage_amount=amount,tick=tick}
end
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
local function card(id,x,y,rank,name)
  return {id=id,name=name or 'assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=0,purpose_rank=rank}
end
-- A seen turret: a book sighting, standing in the world unless dead.
local function turret(id,name,x,y,health)
  live[id]={unit_number=id,name=name,type='ammo-turret',valid=true,position={x=x,y=y},health=health or 480,
    prototype=prototypes.entity[name]}
  return {id=id,name=name,type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points,base.book.breaches=cards,defenses or {},{},nil,nil
  base.book.repair,base.book.fire=nil,nil
end
local function reset()
  waves.dissolve_all('disabled')
  live={}
end
local function finite(value,path,seen)
  seen=seen or {}
  if type(value)=='number' then
    assert(value==value and value~=math.huge and value~=-math.huge,'a non-finite number at '..path)
  elseif type(value)=='table' and not seen[value] then
    seen[value]=true
    for k,v in pairs(value) do finite(v,path..'.'..tostring(k),seen) end
  end
end
local function by_id(options)
  local out={}
  for _,o in ipairs(options) do out[o.id]=o end
  return out
end

-- The outpost of case 1: the objective (rank 3) at 200,0 and the cards to
-- raze around it, whose sectors cost the base heavy losses, so the wave
-- aims at the objective. Three turrets cover the objective: a light turret
-- (240 health) and two gun turrets; the one at 215,8 also covers the card
-- at 230,0, so it protects more.
local function outpost()
  book({card(50,200,0,3),card(53,230,0,5),card(54,240,4,5),card(52,200,40,5),card(51,160,0,5),card(55,180,-50,2),
    card(56,212,5,1),card(57,300,0,5),card(58,160,-40,1)},
    {turret(30,'light-turret',190,-12,240),turret(20,'gun-turret',215,8),turret(10,'gun-turret',188,10)})
  local own=contacts.sector({x=200,y=0})
  for _,c in ipairs(base.book.cards) do
    local sector=contacts.sector(c.position)
    if sector~=own then base.book.deaths[sector]={count=20,tick=0,by_type={}} end
  end
end

-- Point 5 and point 7: the suppress option kills the set one by one in
-- focus order (shortest time to kill, then the higher protection value,
-- then the lower unit number) with per-entity attacks, distraction none,
-- then strikes the objective (attack_area, radius 16, by_enemy) and razes
-- the rest by purpose rank, then distance, then the lower id. It is the
-- default: the highest destroyed value with a high win chance, ties to the
-- less time under fire, then menu order.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.phase=='holding' and wave.plan=='suppress','the default plan is not the suppression: '..tostring(wave.plan))
  local options,default=order.options(s,wave,300)
  local ids=by_id(options)
  local suppress,direct=ids['plan:'..wave.id..':suppress'],ids['plan:'..wave.id..':direct']
  assert(#options==2 and suppress and direct and default==suppress.id,'the menu is not suppress and direct with suppress first')
  assert(table.concat(suppress.estimate.focus,',')=='30,20,10','the focus order is '..table.concat(suppress.estimate.focus,','))
  assert(suppress.band=='high' and suppress.destroyed_value==6 and direct.destroyed_value==6,'the objective is not worth 6')
  local expected=string.format('Suppress 1 light turret and 2 gun turrets, then the objective · %d s under fire · value 6 · win high',
    math.floor(suppress.time_under_fire/60+.5))
  assert(suppress.label==expected,'the label reads '..suppress.label)
  assert(direct.label:find('^Strike the objective directly · %d+ s under fire · value 6 · win '),direct.label)
  -- The direct strike lets every turret of the set fire until the last dies.
  assert(direct.estimate.damage_taken>suppress.estimate.damage_taken,'an unfocused strike took no more fire')
  local steps=suppress.steps
  assert(steps[1].type=='go_to' and steps[1].destination.x==wave.corridor.staging.x and steps[1].distraction=='by_damage'
    and steps[1].radius==8,'the plan does not start at the corridor staging point')
  for i,id in ipairs{30,20,10} do
    local step=steps[1+i]
    assert(step.type=='attack' and step.target_id==id and step.distraction=='none','focus step '..i..' is wrong')
  end
  local strike=steps[5]
  assert(strike.type=='attack_area' and strike.destination.x==200 and strike.radius==16 and strike.distraction=='by_enemy')
  -- Razing: rank 5 at 30 tiles, the two rank-5 cards at 40 tiles by id
  -- (51 before 52), then rank 2; 240,4 lies within 16 of 230,0, 212,5
  -- inside the objective's attack and 300,0 beyond 64 tiles; the rank-1
  -- card at 160,-40 would be a fifth step, past the cap of 4.
  local razed={}
  for i=6,#steps do razed[#razed+1]=steps[i].destination.x..','..steps[i].destination.y end
  assert(table.concat(razed,';')=='230,0;160,0;200,40;180,-50','the razing order is '..table.concat(razed,';'))
  for i=6,#steps do assert(steps[i].type=='attack_area' and steps[i].radius==16 and steps[i].distraction=='by_enemy') end
  finite(wave.corridor,'corridor')
  finite(options,'options')
end
print('PASS the suppression kills the covering turrets one by one, then strikes the objective and razes the rest')

-- The default takes a medium win chance too: under the turrets' observed
-- fire of 250 per second the suppression wins half the wave (medium), and
-- it stays the default over the peripheral strikes the base could make.
do
  reset()
  outpost()
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=250,tick=0}}
  local wave=gathered(vanilla(5,0,10),0)
  local options,default=order.options(s,wave,100)
  local suppress=by_id(options)['plan:'..wave.id..':suppress']
  assert(suppress.band=='medium' and default==suppress.id,'a medium win chance is not the default: '..tostring(default))
end
print('PASS a medium win chance is enough for the default')

-- Point 5: each turret of the set dies in turn. The attack on a turret is
-- the per-entity command on it; its death gives the next attack from the
-- completion (success, or a failure once it no longer stands, without a
-- retry), or from the poll within 15 ticks; a turret already gone is
-- skipped.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  assert(wave.phase=='dispatched' and g.command.type==defines.command.go_to_location)
  arrive(g,3700)
  assert(g.command.type==defines.command.attack and g.command.target==live[30]
    and g.command.distraction==defines.distraction.none,'the first focus step is not the attack on the light turret')
  assert(wave.focus and wave.focus.id==30)
  live[30].valid=false
  complete(g,3800)
  assert(g.command.type==defines.command.attack and g.command.target==live[20],'the next turret was not attacked')
  live[20].valid=false
  complete(g,3900,'fail')
  assert(g.command.type==defines.command.attack and g.command.target==live[10] and wave.retry==nil,
    'a failed attack on a dead turret was retried')
  live[10].valid=false
  local before=#g.log
  waves.poll(3915,{})
  assert(#g.log==before+1 and g.command.type==defines.command.attack_area and g.command.destination.x==200
    and wave.focus==nil,'the poll did not give the strike after the last turret died')
  -- A plan whose first turret is gone when its turn comes skips it.
  reset()
  outpost()
  local h=vanilla(5,0,10)
  local other=gathered(h,0)
  arrive(h,300)
  complete(h,3600)
  live[30]=nil
  arrive(h,3700)
  assert(h.command.type==defines.command.attack and h.command.target==live[20] and other.focus.id==20,
    'a gone turret was not skipped')
end
print('PASS each covering turret dies in turn, from the completion or the poll')

-- Repair abort: a focused turret whose health has not fallen over 300 ticks
-- in which members hit it makes the wave abort: it files the repair rate it
-- saw (the damage done plus the health regained, per second), regroups to its
-- staging point without fighting and holds there as a reserve for a merge. The
-- 300 ticks start with the first hit on the turret: in the engine a group that
-- attacks a turret behind a wall attacks its target from the moment it sees it
-- and while it tears the wall down. A fall, or more than 200 ticks without a
-- hit, starts them again. The group's state does not: one that attacks its
-- target reads finished and moving for 2 ticks of every 30.
do
  reset()
  outpost()
  live[30].health=200
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  g.state=defines.group_state.attacking_target
  -- A wall stands before the turret: what the members hit is another entity.
  for tick=3715,4075,30 do
    waves.hit{cause=g.members[1],entity={unit_number=999},final_damage_amount=9,tick=tick}
    waves.poll(tick,{})
  end
  assert(wave.phase=='dispatched' and wave.focus,'the wave gave up on a turret it had not hit')
  bite(g,30,50,4080)
  waves.poll(4090,{})
  live[30].health=190
  bite(g,30,50,4200)
  waves.poll(4210,{})
  bite(g,30,50,4380)
  waves.poll(4390,{})
  assert(wave.phase=='dispatched' and wave.focus,'the wave aborted while the turret lost health')
  waves.poll(4581,{})
  bite(g,30,50,4582)
  waves.poll(4590,{})
  assert(wave.phase=='dispatched','more than 200 ticks without a hit did not start the 300 ticks again')
  live[30].health=220
  local outcomes=waves.status().cycle.outcomes.regrouped or 0
  for tick=4605,4875,30 do
    g.state=defines.group_state.finished
    if tick%180==105 then bite(g,30,35,tick) end
    waves.poll(tick,{})
    g.state=defines.group_state.attacking_target
    waves.poll(tick+15-(tick==4875 and 1 or 0),{})
  end
  assert(wave.phase=='dispatched','the wave aborted before its 300 ticks')
  waves.poll(4890,{})
  assert(wave.phase=='regrouping' and wave.arrival=='reserve' and wave.focus==nil,'a repaired turret did not abort the suppression')
  assert(g.command.type==defines.command.go_to_location and g.command.distraction==defines.distraction.none
    and g.command.destination.x==wave.staging.x,'the wave did not regroup to its staging point')
  local class=weapons.profile(prototypes.entity['light-turret'],'light-turret','ammo-turret').class
  local filed=notes.of(wave).repair[class]
  -- 70 damage done and 30 health regained over 300 ticks; what was done
  -- before they started again does not count.
  assert(filed and math.abs(filed.rate-20)<1e-9 and filed.tick==4890,'the repair rate was not filed: '..tostring(filed and filed.rate))
  assert(waves.status().cycle.outcomes.regrouped==outcomes+1,'the abort reported no outcome')
  arrive(g,5000)
  assert(wave.reserve and wave.phase=='holding','the wave does not hold as a reserve')
end
print('PASS a turret repaired faster than it falls aborts the suppression and files the repair rate')

-- The repair rate an aborting wave filed counts in its next plan, before
-- its base has heard of it: in the merged wave's, whether it takes units in
-- or its notes go to the host, which plans again at once although it
-- planned for the same turrets 60 ticks before.
do
  -- A wave of the given size that aborts at 4015 against a turret that keeps
  -- its health although every member bites it: 120 per second and member.
  local function aborted(count)
    reset()
    outpost()
    local g=vanilla(5,0,count)
    local wave=gathered(g,0)
    arrive(g,300)
    complete(g,3600)
    arrive(g,3700)
    g.state=defines.group_state.attacking_target
    bite(g,30,0,3710)
    waves.poll(3715,{})
    bite(g,30,600*count,4010)
    waves.poll(4015,{})
    assert(wave.phase=='regrouping','the wave did not abort')
    return g,wave
  end
  -- The group arrives and its units go to the other wave: it ends without a
  -- next order.
  local function join(g,tick)
    move(g,g.command.destination)
    g.command,game.tick=nil,tick
    waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
    assert(not g.valid,'the wave did not merge')
  end
  local g,wave=aborted(8)
  arrive(g,4100)
  local h=vanilla(5,0,4)
  gathered(h,4110)
  join(h,4200)
  -- 12 members deal 1440 per second, less the 960 filed: 240 health falls in
  -- 30 ticks.
  assert(wave.slots==12 and wave.corridor.estimate.ttk[30]==30,'the merged wave plans without the rate it filed: '..
    tostring(wave.corridor.estimate.ttk[30]))
  g,wave=aborted(6)
  h=vanilla(5,0,8)
  local host=gathered(h,4020)
  arrive(h,4100)
  assert(host.planned.tick==4100,'the host did not plan as it arrived')
  join(g,4160)
  -- 14 members deal 1680 per second, less the 720 the donor filed.
  assert(host.slots==14 and not waves.state().records[wave.id] and host.planned.tick==4160
    and host.corridor.estimate.ttk[30]==15,'the host plans without the rate its donor filed: '..host.corridor.estimate.ttk[30])
end
print('PASS the repair rate a wave filed counts in its next plan before its base has it')

-- T20-F c1: a wave plans with the units it has. Six members are too weak for
-- the outpost under 250 observed fire per second; with the six of the wave
-- that merges into them, the suppression wins, although the host planned for
-- the same turrets before. The halves of a split plan with their own size.
do
  reset()
  outpost()
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=250,tick=0}}
  local g,h=vanilla(5,0,6),vanilla(5,0,6)
  local wave=gathered(g,0)
  gathered(h,10)
  arrive(g,300)
  assert(wave.phase=='holding' and wave.merging and order.corridors(s,wave,300)[1].estimate.band=='low',
    'six members do not wait to merge: '..tostring(wave.plan))
  -- The host goes with the merge, the donor's group is unlinked.
  move(h,h.command.destination)
  h.command,game.tick=nil,400
  waves.on_command_completed{unit_number=h.unique_id,result=defines.behavior_result.success,tick=400}
  assert(not h.valid and wave.slots==12 and wave.phase=='dispatched' and wave.plan=='suppress',
    'the merged wave planned with its size before the merge: '..tostring(wave.plan))
  assert(wave.corridor.estimate.ttk[30]==10 and wave.corridor.estimate.band~='low')
  reset()
  turret_prototype('bunker-turret',240000,6)
  book({card(50,200,0,3)},{turret(31,'bunker-turret',190,0,240000)})
  local big=vanilla(5,0,160)
  local whole=gathered(big,0)
  arrive(big,300)
  assert(whole.slots==80 and whole.phase=='dispatched','the wave did not split')
  -- 160 members deal 19,200 per second, 80 half of it.
  assert(whole.corridor.estimate.ttk[31]==750 and order.corridors(s,whole,310)[1].estimate.ttk[31]==1500,
    'half a split plans with the size of the whole')
end
print('PASS a merge and a split make the wave plan again with the units it has')

-- The scans of this spec: each wave reports the sightings given for it once,
-- as new to its notes.
local sightings={}
notes.observe=function(_,wave,tick)
  local new=sightings[wave.id] or {}
  sightings[wave.id]=nil
  local own=notes.of(wave)
  own.scanned=tick
  for _,d in ipairs(new) do own.defenses[#own.defenses+1]=d end
  return new
end
-- The wave's steps from the current one on, as "attack 40" or
-- "attack_area 200,0".
local function ahead(wave)
  local out={}
  for i=wave.step,#wave.steps do
    local step=wave.steps[i]
    local p=step.destination
    out[#out+1]=step.type..(step.target_id and ' '..step.target_id or p and string.format(' %.0f,%.0f',p.x,p.y) or '')
  end
  return table.concat(out,'; ')
end

-- Point 6: a turret a member newly sees re-plans a wave on a focus plan at
-- once, then at most once per 120 ticks; the wave keeps its corridor and
-- only its focus steps change.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  local corridor=wave.corridor
  sightings[wave.id]={turret(40,'light-turret',196,-14,240)}
  local before=#g.log
  waves.poll(3715,{})
  local focus={}
  for i=wave.step,#wave.steps do
    if wave.steps[i].type=='attack' then focus[#focus+1]=wave.steps[i].target_id end
  end
  assert(table.concat(focus,',')=='30,40,20,10','the re-plan focus is '..table.concat(focus,','))
  assert(wave.corridor.kind==corridor.kind and wave.corridor.path==corridor.path and #wave.corridor.set==4,
    'the suppressing wave changed its corridor')
  assert(#g.log==before and g.command.target==live[30],'the re-plan gave the running attack again')
  sightings[wave.id]={turret(41,'light-turret',196,14,240)}
  waves.poll(3730,{})
  for i=wave.step,#wave.steps do assert(wave.steps[i].target_id~=41,'a second re-plan came within 120 ticks') end
  waves.poll(3834,{})
  for i=wave.step,#wave.steps do assert(wave.steps[i].target_id~=41,'a second re-plan came within 120 ticks') end
  waves.poll(3835,{})
  local found=false
  for i=wave.step,#wave.steps do found=found or wave.steps[i].target_id==41 end
  assert(found,'the second new turret did not re-plan after 120 ticks')
  finite(wave.corridor,'corridor')
end
print('PASS a newly seen turret re-plans the focus at most once per 120 ticks on the same corridor')

-- A re-plan whose first target is the running one leaves the attack and its
-- 300-tick repair window alone, so turrets coming into sight one after
-- another never defer the repair abort; a new turret that comes first in
-- the focus order is attacked at once.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  g.state=defines.group_state.attacking_target
  bite(g,30,50,3710)
  waves.poll(3715,{})
  local before,focus=#g.log,wave.focus
  for i,tick in ipairs{3835,3955} do
    bite(g,30,50,tick)
    sightings[wave.id]={turret(40+i,'gun-turret',196,-14*i+21)}
    waves.poll(tick,{})
    assert(ahead(wave):find('attack '..40+i,1,true),'the re-plan did not add turret '..40+i)
  end
  assert(#g.log==before and wave.focus==focus,'a re-plan started the running attack again')
  waves.poll(4015,{})
  assert(wave.phase=='regrouping','turrets coming into sight deferred the repair abort')
  reset()
  outpost()
  g=vanilla(5,0,10)
  wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  before=#g.log
  sightings[wave.id]={turret(40,'frail-turret',196,-14,120)}
  waves.poll(3715,{})
  assert(#g.log==before+1 and g.command.target==live[40] and wave.focus.id==40,'a new first target was not attacked at once')
end
print('PASS a re-plan keeps the running attack while its first target is unchanged')

-- Point 6 on the direct plan: an outpost no seen turret covers. The one
-- known gun (175,13) covers the straight way from the staging point (147,0)
-- but not the left flank (173.5,-45.9), so the wave strikes directly along
-- the flank, one compound order. A turret its members then see covering the
-- objective turns the order into focus fire: on the way to the flank the
-- wave walks on to it first, past it the wave attacks the turret at once.
local function open_outpost(count)
  reset()
  book({card(50,200,0,3)},{turret(10,'gun-turret',175,13)})
  local g=vanilla(5,0,count)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.plan=='direct' and wave.corridor.kind=='left' and #wave.corridor.set==0,'the outpost is not struck along the open flank')
  return g,wave
end
do
  local g,wave=open_outpost(12)
  assert(wave.phase=='dispatched' and g.command.type==defines.command.compound)
  move(g,{x=160,y=-23})
  -- A new turret that does not cover the corridor changes nothing.
  local before=#g.log
  sightings[wave.id]={turret(39,'light-turret',100,-60,240)}
  waves.poll(400,{})
  assert(#g.log==before and ahead(wave)=='compound','a turret off the corridor changed the strike: '..ahead(wave))
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(600,{})
  assert(#g.log==before+1 and g.command.type==defines.command.go_to_location
    and g.command.distraction==defines.distraction.by_damage,'a new turret on the corridor did not re-plan the direct strike')
  assert(ahead(wave)=='go_to 174,-46; attack 40; attack_area 200,0','the re-plan is '..ahead(wave))
  -- A second new turret on the way to the flank keeps that walk.
  sightings[wave.id]={turret(41,'gun-turret',200,-12)}
  waves.poll(720,{})
  assert(#g.log==before+1 and ahead(wave)=='go_to 174,-46; attack 40; attack 41; attack_area 200,0','the second re-plan is '..ahead(wave))
  arrive(g,800)
  assert(g.command.type==defines.command.attack and g.command.target==live[40] and wave.focus.id==40)
  -- Past the flank the wave does not walk back to it.
  g,wave=open_outpost(12)
  move(g,{x=187,y=-23})
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(g.command.type==defines.command.attack and g.command.target==live[40] and ahead(wave)=='attack 40; attack_area 200,0',
    'past its staging point the wave does not attack the turret at once: '..ahead(wave))
  -- A wave still holding keeps its hold and goes with the new steps.
  g,wave=open_outpost(10)
  before=#g.log
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(wave.phase=='holding' and #g.log==before and ahead(wave)=='stop; go_to 174,-46; attack 40; attack_area 200,0',
    'the holding wave did not re-plan its strike: '..ahead(wave))
end
print('PASS a newly seen turret turns a direct strike into focus fire')

-- The first wave against an outpost of which its base knows no turret: it
-- strikes directly, and the turrets its members then see covering the
-- objective die one by one, the shortest time to kill first, before it.
do
  reset()
  book({card(50,200,0,3)},{})
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.plan=='direct' and wave.phase=='dispatched' and g.command.type==defines.command.compound)
  sightings[wave.id]={turret(20,'gun-turret',205,10),turret(30,'light-turret',195,-10,240)}
  waves.poll(315,{})
  assert(g.command.type==defines.command.attack and g.command.target==live[30]
    and g.command.distraction==defines.distraction.none and ahead(wave)=='attack 30; attack 20; attack_area 200,0',
    'the first wave at an outpost does not focus the turrets it meets: '..ahead(wave))
end
print('PASS the first wave at an unscouted outpost kills the turrets it meets one by one')

-- The two halves of a split start from one corridor, as a wave and its plan
-- cache do; a re-plan changes only the corridor of the wave that saw the
-- turret.
do
  local _,wave=open_outpost(160)
  local second
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
    if id~=wave.id then second=waves.state().records[id] end
  end
  local shared=wave.corridor
  assert(second and second.corridor==shared,'the halves do not start from one corridor')
  local estimate=shared.estimate
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(#wave.corridor.set==1 and wave.corridor.staging.x==shared.staging.x
    and wave.corridor.cost==wave.corridor.estimate.time_under_fire,'the wave did not re-plan on its corridor')
  assert(#second.corridor.set==0 and second.corridor.estimate==estimate and ahead(second)=='stop; compound',
    'the re-plan rewrote the other half\'s corridor')
  local _,single=open_outpost(12)
  local cached=single.planned.corridors[1]
  assert(cached==single.corridor,'the wave does not start from the planned corridor')
  estimate=cached.estimate
  sightings[single.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(400,{})
  assert(#single.corridor.set==1 and #cached.set==0 and cached.estimate==estimate,'the re-plan rewrote the planned corridor')
end
print('PASS a re-plan leaves the plan cache and the other half of a split as they are')

-- Only a standing turret new to the corridor's set re-plans. A turret the
-- plan already counts, first seen by the wave's own eyes, leaves the focus
-- as it runs, also when it is now the weakest; a turret gone by the time of
-- the re-plan leaves the strike as it is.
do
  reset()
  outpost()
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  complete(g,3600)
  arrive(g,3700)
  move(g,{x=195,y=0})
  live[20].health=100
  local before,steps=#g.log,ahead(wave)
  sightings[wave.id]={base.book.defenses[2]}
  waves.poll(3715,{})
  assert(#g.log==before and ahead(wave)==steps,'a turret the plan counts changed the focus: '..ahead(wave))
  g,wave=open_outpost(12)
  before=#g.log
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  live[40]=nil
  waves.poll(400,{})
  assert(#g.log==before and ahead(wave)=='compound','a turret already gone re-planned the strike: '..ahead(wave))
end
print('PASS only a standing turret new to the corridor re-plans the wave')

-- Point 6 on a breach option without a set: the re-plan replaces its one
-- compound order, so the new turret dies before the gap and the objective.
do
  reset()
  book({card(91,200,0,3)},{})
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local g=vanilla(5,0,10)
  local wave=gathered(g,0)
  arrive(g,300)
  local orders=require('campaign.wave_orders')
  orders.hold(wave,orders.take(wave,by_id((order.options(s,wave,300)))['plan:'..wave.id..':breach:180,60']))
  complete(g,3600)
  assert(wave.plan=='breach' and g.command.type==defines.command.compound)
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(3615,{})
  assert(g.command.type==defines.command.attack and ahead(wave)=='attack 40; attack_area 180,60; attack_area 200,0',
    'the re-planned breach is '..ahead(wave))
end
print('PASS a newly seen turret re-plans a breach whose corridor had no set')

-- The default without a medium or high win chance: wait and merge while
-- another wave of the base walks to the same staging point and the hold
-- deadline is ahead; the waiting wave holds even at its target size. At the
-- deadline it takes the default again, which no longer offers the merge.
do
  reset()
  -- The objective lies under a turret no wave survives; a second card of
  -- the base lies far off its reach, in a sector of heavy losses, so the
  -- wave targets the covered card first.
  local peripheral=card(70,0,300,1,'radar')
  book({card(60,200,0,3),peripheral},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(peripheral.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local h=vanilla(5,0,3)
  local other=gathered(h,10)
  assert(other.phase=='staging' and other.target.card.id==60)
  arrive(g,300)
  local options,default=order.options(s,wave,300)
  local merge=by_id(options)['plan:'..wave.id..':merge']
  assert(merge and default==merge.id and #merge.steps==0 and merge.label=='Wait and merge · 55 s left',
    'the default is not to wait and merge: '..tostring(default)..' '..tostring(merge and merge.label))
  for _,o in ipairs(options) do
    assert(o.kind=='merge' or o.band=='low','an option of '..o.kind..' is not low')
  end
  assert(wave.phase=='holding' and wave.merging,'the wave at its target size did not hold to merge')
  waves.decide(1200,{difficulty='medium'})
  assert(wave.phase=='holding','the wave waiting to merge went at its target size')
  -- At the deadline the wave goes with the peripheral strike: the far card
  -- no seen turret covers.
  complete(g,3600)
  assert(wave.phase=='dispatched' and not wave.merging and wave.plan=='peripheral' and wave.target.card.id==70,
    'the wave did not strike the peripheral target at its deadline: '..tostring(wave.plan))
  local last=wave.steps[#wave.steps]
  assert(last.type=='attack_area' and last.destination.y==300 and last.radius==16,'the strike does not end at the peripheral card')
end
print('PASS without a winnable option the wave waits to merge while allowed, then strikes the peripheral target')

-- The operation model launches a wave (5.2.4 go, 5.2.9) whose plan waits to
-- merge: it holds while its reply may come, and the go answer sends it now
-- at the sector chosen, not at a peripheral target (ruling T37-6). An answer
-- for the outpost brings it there, and it goes as it arrives.
for _,turned in ipairs{false,true} do
  reset()
  storage.fed_link.roles.operation='ready'
  local far=card(70,0,300,1,'radar')
  book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  gathered(vanilla(5,0,3),10)
  arrive(g,300)
  local p=assert(storage.fed_link.pending['operation:wave:'..wave.id],'the wave that waits to merge was not asked')
  complete(g,330)
  assert(wave.phase=='holding' and wave.merging,'the wave did not wait for its reply')
  require('inference.map_session').receive{payload=helpers.table_to_json{v=1,kind='choice',world='w',session='s',role='operation',
    group='wave:'..wave.id,request=p.request,generation=1,tick=p.tick,expires=p.expires,
    option='wave:'..wave.id..':'..(turned and 'outpost:70' or 'go:'..contacts.sector{x=200,y=0})},source_port=10,player_index=1,tick=340}
  complete(g,360)
  if turned then
    assert(wave.phase=='staging' and wave.target.card.id==70,'the wave that waits to merge did not turn: '..wave.phase)
    arrive(g,600)
  end
  assert(wave.phase=='dispatched' and not wave.merging and wave.target.card.id==(turned and 70 or 60)
    and wave.plan==(turned and 'direct' or 'suppress'),
    'the go answer did not send the wave that waits to merge: '..wave.phase..' '..tostring(wave.plan))
  storage.fed_link.roles.operation='off'
end
print('PASS a go answer sends a wave whose plan waits to merge')

-- The peripheral strike as the menu's default when no wave comes: offered
-- as its own option, labelled with its target and estimate.
do
  reset()
  local peripheral=card(70,0,300,1,'radar')
  book({card(60,200,0,3),peripheral},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(peripheral.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local options,default=order.options(s,wave,100)
  local strike=by_id(options)['plan:'..wave.id..':peripheral']
  assert(strike and default==strike.id and #options<=4,'the peripheral strike is not the default')
  assert(strike.label:find('^Strike the radar at 0,300 · %d+ s under fire · value 2 · win high'),strike.label)
  -- A wave at its target size takes it as it reaches its staging point.
  arrive(g,300)
  assert(wave.phase=='dispatched' and wave.plan=='peripheral' and wave.target.card.id==70,'the wave did not take the strike')
  -- With no other target either, the default is the option with the best
  -- win chance: the wave still attacks. Under 500 per second of observed
  -- fire the suppression keeps a tenth of the wave, the unfocused strike
  -- none.
  reset()
  book({card(50,200,0,3)},
    {turret(30,'light-turret',190,-12,240),turret(20,'gun-turret',215,8),turret(10,'gun-turret',188,10)})
  base.book.fire={[weapons.profile(prototypes.entity['gun-turret'],'gun-turret','ammo-turret').class]={rate=500,tick=0}}
  local lone=gathered(vanilla(5,0,10),0)
  options,default=order.options(s,lone,100)
  local ids=by_id(options)
  local suppress,direct=ids['plan:'..lone.id..':suppress'],ids['plan:'..lone.id..':direct']
  assert(#options==2 and suppress.band=='low' and direct.band=='low' and suppress.estimate.win>direct.estimate.win)
  assert(default==suppress.id,'a wave with no winnable option did not take its best chance')
end
print('PASS the peripheral strike is the default when no option wins and no wave comes')

-- A wave that holds on a peripheral strike stages again for the target it came
-- for (ruling N-3). Without another staging point it goes with the strike.
for _,ground in ipairs{true,false} do
  reset()
  local far=card(70,0,300,1,'radar')
  book({card(60,200,0,3),far},{turret(61,'heavy-turret',190,0)})
  base.book.deaths[contacts.sector(far.position)]={count=20,tick=0,by_type={}}
  local g=vanilla(5,0,8)
  local wave=gathered(g,0)
  arrive(g,300)
  local from=wave.staging
  assert(wave.phase=='holding' and wave.plan=='peripheral' and wave.target.card.id==70,'the wave does not hold on the strike')
  base.book.defenses[2]=turret(62,'gun-turret',from.x,from.y+10)
  local find=f.map.find_non_colliding_position
  if not ground then f.map.find_non_colliding_position=function() end end
  waves.decide(360,{difficulty='medium'})
  f.map.find_non_colliding_position=find
  if ground then
    assert(wave.phase=='staging' and wave.target.card.id==60 and wave.staging.y==0 and wave.staging.x<from.x and wave.restaged==1,
      'the wave does not stage again for the target it came for: '..wave.target.card.id)
  else
    assert(wave.phase=='dispatched' and wave.target.card.id==70,'the wave did not go with the strike')
  end
end
print('PASS a wave on a peripheral strike stages again for its own target')

-- The peripheral target (point 4): of at most three other candidates, the
-- first whose objective no seen turret covers, before one the wave would
-- only beat; with no uncovered one, the first it beats with at least a
-- medium chance. The cards' sectors hold losses that order them after the
-- wave's own target.
do
  local function losses(c,n) base.book.deaths[contacts.sector(c.position)]={count=n,tick=0,by_type={}} end
  local function peripheral(cards,defenses,counts)
    reset()
    book(cards,defenses)
    for i,c in ipairs(cards) do
      if counts[i] then losses(c,counts[i]) end
    end
    local wave=gathered(vanilla(5,0,12),0)
    assert(wave.target.card.id==cards[1].id,'the wave does not aim at the covered target')
    local options,default=order.options(s,wave,100)
    local strike=by_id(options)['plan:'..wave.id..':peripheral']
    return strike and default==strike.id and strike.target.card.id
  end
  local own,guarded,open=card(60,200,0,3),card(71,0,-300,1,'radar'),card(72,0,300,1,'radar')
  -- A card under a gun the wave beats comes first, the uncovered card after
  -- it: the uncovered one is taken.
  assert(peripheral({own,guarded,open},{turret(61,'heavy-turret',190,0),turret(62,'gun-turret',0,-290)},{nil,4,20})==72,
    'the uncovered card was not the peripheral target')
  -- Without the uncovered card, the beaten one.
  assert(peripheral({own,guarded},{turret(61,'heavy-turret',190,0),turret(62,'gun-turret',0,-290)},{nil,4})==71,
    'a card under a beatable turret was not the peripheral target')
  -- Three other candidates are tried, the wave's own target not among them:
  -- two under turrets no wave survives, then the uncovered card.
  local hidden=card(73,-300,0,1,'radar')
  assert(peripheral({own,guarded,hidden,open},{turret(61,'heavy-turret',190,0),turret(62,'heavy-turret',0,-290),
    turret(63,'heavy-turret',-290,0)},{nil,4,8,20})==72,'the third other candidate was not tried')
end
print('PASS the peripheral strike takes an uncovered card first, else one the wave beats, of three others')

-- The default is the highest destroyed value among the options with a
-- medium or high win chance: a line of turrets no wave survives covers the
-- approach, and the corridor through the filed gap meets only the one
-- turret that covers the objective, killed first, then the gap, then the
-- objective.
do
  reset()
  local line={}
  for i,y in ipairs{-60,-40,-20,0} do line[i]=turret(80+i,'heavy-turret',180,y) end
  book({card(90,200,0,3)},line)
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local g=vanilla(5,0,12)
  local wave=gathered(g,0)
  local options,default=order.options(s,wave,100)
  local ids=by_id(options)
  local breach=ids['plan:'..wave.id..':breach:180,60']
  assert(ids['plan:'..wave.id..':suppress'].band=='low' and ids['plan:'..wave.id..':direct'].band=='low')
  assert(breach and default==breach.id and breach.band~='low' and breach.destroyed_value==6,
    'the winnable breach is not the default: '..tostring(default))
  assert(breach.label:find('^Breach at section 180,60 · %d+ s under fire · value 6 · win '),breach.label)
  local steps=breach.steps
  assert(steps[1].type=='go_to' and steps[2].type=='attack' and steps[2].target_id==84
    and steps[3].type=='attack_area' and steps[3].destination.y==60 and steps[4].destination.x==200,
    'the breach does not kill its turret, pass the gap, then strike')
end
print('PASS the default is the highest destroyed value with at least a medium win chance')

-- A corridor through a filed weak point that no seen turret covers is one
-- compound order through the weak point to the goal (5.2.5), then the
-- razing.
do
  reset()
  book({card(91,200,0,3)},{})
  base.book.cards[1].weak_point={id='180,60',position={x=180,y=60},seen=0}
  base.book.weak_points={{id='180,60',position={x=180,y=60},span=30,seen=0}}
  local wave=gathered(vanilla(5,0,12),0)
  local ids=by_id((order.options(s,wave,100)))
  local breach=ids['plan:'..wave.id..':breach:180,60']
  assert(breach and #breach.corridor.set==0,'the open corridor through the gap is not offered')
  assert(not ids['plan:'..wave.id..':suppress'],'an approach no turret covers offers a suppression')
  local c=breach.steps[1]
  assert(#breach.steps==1 and c.type=='compound' and c.commands[1].type=='go_to' and c.commands[2].type=='attack_area'
    and c.commands[2].destination.y==60 and c.commands[3].destination.x==200,
    'the open breach is not one compound order through the weak point')
end
print('PASS an open corridor through a filed weak point is one compound order')

-- T37-1: a wave with a focus step on a turret that stands keeps its plan when a
-- turret of it or a wall on the way falls: it takes no move at that breach, is
-- asked none, and is not called to another wave's breach. The breach is filed and
-- still calls other waves. Once no turret of its set stands the wave takes its
-- move as any witness, the push by default.
do
  local breach=require('field.breach')
  local rules={difficulty='medium'}
  -- A wave at the outpost, on its attack on turret 30, and one of the same base
  -- without a plan that the call reaches.
  local function suppressing()
    reset()
    outpost()
    storage.fed_breaches=nil
    local g=vanilla(5,0,20)
    local wave=gathered(g,0)
    arrive(g,300)
    if wave.phase~='dispatched' then complete(g,3600) end
    arrive(g,3700)
    assert(wave.plan=='suppress' and wave.focus and wave.focus.id==30,'the wave is not in focus fire')
    local hg=vanilla(150,40,4)
    local helper=waves.register(hg,base.id,3700)
    helper.phase,helper.sent,helper.dispatch_slots='dispatched',true,4
    helper.steps,helper.step={{type='attack_area',destination={x=150,y=40},radius=16,distraction='by_enemy'}},1
    waves.advance(helper,3700)
    return g,wave,helper
  end
  -- The entity still stands while its death is reported, as in the engine.
  local function fall(e,g,tick)
    e.surface,e.force,e.prototype=f.map,f.player,e.prototype or {}
    game.tick=tick
    waves.entity_died{entity=e,cause=g.members[1],tick=tick}
    e.valid=false
  end
  for _,kind in ipairs{'turret','wall'} do
    local g,wave,helper=suppressing()
    storage.fed_link.roles.tactic='ready'
    fall(kind=='turret' and live[30] or f.entity('wall','stone-wall',180,0,f.player),g,3800)
    storage.fed_link.roles.tactic='off'
    assert(not breach.state().queue[1].question,kind..': a witness in focus fire was asked its move')
    assert(#notes.of(wave).breaches==1 and #breach.state().queue==1,kind..': the breach was not filed')
    local next_turret=30
    if kind=='turret' then
      complete(g,3801)
      next_turret=20
    end
    local before,steps=#g.log,ahead(wave)
    waves.field(3840,rules)
    assert(wave.phase=='dispatched' and not wave.breach and #g.log==before and ahead(wave)==steps
      and g.command.type==defines.command.attack and g.command.target==live[next_turret] and wave.focus.id==next_turret,
      'a wave in focus fire left its plan as a '..kind..' fell: '..ahead(wave))
    assert(helper.phase=='breach' and helper.breach.entry==breach.state().queue[1].id,kind..': the breach called no other wave')
  end
  -- A breach of another wave does not call it either, until its set is down.
  local g,wave,helper=suppressing()
  breach.state().queue[1]={id=1,position={x=170,y=20},tick=3790,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3800,rules)
  assert(wave.phase=='dispatched' and not wave.breach and helper.phase=='breach','a wave in focus fire was called away')
  for _,id in ipairs{30,20,10} do live[id].valid=false end
  breach.state().queue[1]={id=2,position={x=170,y=20},tick=3860,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3870,rules)
  assert(wave.phase=='breach' and wave.breach.entry==2,'a wave whose set is down was not called')
  -- So is one that gave up on a turret and went on to its objective.
  g,wave,helper=suppressing()
  while wave.steps[wave.step].type~='attack_area' do wave.step=wave.step+1 end
  waves.advance(wave,3790)
  breach.state().queue[1]={id=3,position={x=170,y=20},tick=3790,type='wall',wave=helper.id,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  waves.field(3800,rules)
  assert(wave.phase=='breach' and wave.breach.entry==3,'a wave past its turrets was not called')
  -- The last turret stands behind the objective: the wave pushes at the objective,
  -- not past it.
  g,wave=suppressing()
  live[30].valid,live[10].valid=false,false
  complete(g,3750)
  assert(wave.focus.id==20 and live[20].position.x>200)
  fall(live[20],g,3800)
  complete(g,3801)
  waves.field(3930,rules)
  assert(wave.phase=='breach' and wave.breach.pushed and g.command.destination.x==200 and g.command.destination.y==0,
    'the wave ran past its objective to '..g.command.destination.x)
  -- The last turret of the set falls: the wave is no more in focus fire, also while
  -- its death is reported.
  g,wave=suppressing()
  live[30].valid,live[20].valid=false,false
  complete(g,3750)
  assert(wave.focus.id==10)
  storage.fed_link.roles.tactic='ready'
  fall(live[10],g,3800)
  assert(breach.state().queue[1].question=='open','the witness was not asked its move as its last turret fell')
  storage.fed_link.roles.tactic='off'
  complete(g,3801)
  waves.field(3930,rules)
  assert(wave.phase=='breach' and wave.breach.pushed and g.command.type==defines.command.attack_area
    and g.command.destination.x==200,'the witness of the last turret did not push')
  -- T37-1b: after the push the wave razes what its plan meant to raze, in the same
  -- order, without the building it saw missing, then it goes home.
  base.book.cards[8].position,base.book.cards[8].purpose_rank={x=200,y=-60},4
  local observe=notes.observe
  notes.observe=function(...)
    notes.of(wave).missing={[51]=4000}
    return observe(...)
  end
  local razed={}
  for tick=4000,4300,100 do
    arrive(g,tick)
    if wave.phase~='breach' then break end
    -- A turret seen on the way changes none of it.
    if tick==4000 then sightings[wave.id]={turret(40,'light-turret',196,-14,240)} end
    notes.observe=observe
    waves.poll(tick+15,{})
    local c=g.command
    assert(c.type==defines.command.attack_area and c.radius==16 and c.distraction==defines.distraction.by_enemy)
    razed[#razed+1]=c.destination.x..','..c.destination.y
  end
  assert(table.concat(razed,';')=='230,0;200,40;200,-60;180,-50','after its push the wave razed '..table.concat(razed,';'))
  assert(wave.phase=='breach')
  arrive(g,4400)
  assert(wave.phase=='home','the wave did not go home after the razing')
end
print('PASS a wave in focus fire keeps its plan at a breach, and razes after a push')

-- T37-2: a sector a wave could not walk to ranks behind all others for 18,000
-- ticks, once that wave told its base: the walk to its staging point or its strike
-- failed for good. Card 50 stands on an island, card 60 can be reached.
do
  local far,reachable=card(50,200,0,5),card(60,0,300,3)
  local island=contacts.sector(far.position)
  -- The group's walks to a place that is lost fail, every other arrives.
  -- Returns the tick it was unlinked at home, and the failures on its way. untold:
  -- its base learns of it only there.
  local function play(g,wave,tick,out,untold)
    local fails=0
    for _=1,60 do
      if not g.valid then break end
      local c=g.command
      local to=c.type==defines.command.compound and c.commands[#c.commands].destination or c.destination
      local lost=to and out(to)
      if lost then fails=fails+1 elseif to then move(g,to) end
      tick=tick+(c.ticks_to_wait or 60)
      game.tick,g.command=tick,nil
      local before=#g.log
      waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[lost and 'fail' or 'success'],tick=tick}
      assert(not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
      if untold and g.valid then assert(not base.book.unreachable,'the base learned of it before the wave came home') end
    end
    assert(not g.valid,'the wave did not come home')
    return tick,fails
  end
  local function beyond(x) return function(to) return to.x>x end end
  -- The walk to the staging point fails, which lies at the target, or the strike
  -- alone: a turret beside each card, so many tiles off, moves the staging point
  -- away. The wave kills the nearer one first, and strikes past the other at once.
  for off,plan in pairs{[0]='none',[25]='suppress',[27]='direct'} do
    local guarded=off>0
    reset()
    book({far,reachable},guarded and {turret(41,'gun-turret',200,off),turret(42,'gun-turret',off,300)} or nil)
    base.book.unreachable=nil
    local g=vanilla(5,0,10)
    local wave=gathered(g,0)
    local line=beyond(190)
    assert(wave.target.card==far and line(wave.staging)~=guarded,'the island is not the best target, or the wave stages at '..wave.staging.x)
    local tick,fails=play(g,wave,0,line,true)
    assert(wave.plan==(guarded and plan or nil),'the wave went by '..tostring(wave.plan))
    assert(fails==3 and base.book.unreachable[island],'the base does not know the sector its wave could not walk to')
    local learned=base.book.unreachable[island].seen
    assert(learned<tick)
    g=vanilla(5,0,10)
    wave=gathered(g,tick+60)
    assert(wave.target.card==reachable,'the next wave went for the island again')
    play(g,wave,tick+60,line)
    assert(not base.book.unreachable[contacts.sector(reachable.position)],'a sector a wave reached counts as out of reach')
    local targets=require('campaign.wave_targets')
    local function first(at) return targets.candidates(s,base.id,at,10)[1] end
    assert(first(learned+17999).card==reachable and first(learned+18000).card==far,'the island does not rank last for 18,000 ticks')
    -- With nothing else known it stays a target, and the base may still commit.
    base.book.cards={far}
    assert(first(learned+60).card==far and first(learned+60).last=='unreachable')
    local near=card(61,0,100,1)
    near.guns=0
    base.book.cards={far,reachable,near}
    base.book.lures={{position={x=10,y=90},seen=0}}
    local list=targets.candidates(s,base.id,learned+60,10)
    assert(list[1].card==reachable and list[2].card==near and list[3].card==far,'a lured card came after the island')
    base.book.cards,base.book.lures={far,reachable},nil
    base.book.deaths[contacts.sector(reachable.position)]={count=20,tick=learned,by_type={}}
    assert(targets.commit(s,base.id,learned+60),'an island held back the commit')
    -- A wave that cannot win at the other target does not strike the island.
    base.book.defenses={turret(61,'heavy-turret',0,290)}
    local other=gathered(vanilla(5,0,12),learned+120)
    assert(other.target.card==reachable)
    local ids=by_id((order.options(s,other,learned+200)))
    assert(ids['plan:'..other.id..':direct'].band=='low' and not ids['plan:'..other.id..':peripheral'],
      'the peripheral strike goes at the island')
  end
  -- A leg on the way to the staging point, or a place razed after the target, says
  -- nothing about the target's sector.
  for _,part in ipairs{'leg','raze'} do
    reset()
    book({far,card(51,230,0,1)},{})
    base.book.unreachable=nil
    local g=vanilla(5,0,10)
    for _,u in ipairs(g.members) do u.prototype.speed=.02 end
    local wave=gathered(g,0)
    local first=wave.steps[1].destination
    assert(wave.target.card==far and #wave.steps>1,'the walk to the staging point has no legs')
    local _,fails=play(g,wave,0,function(to)
      if part=='leg' then return to.x==first.x end
      return to.x==230
    end)
    assert(fails==3 and not base.book.unreachable,part..': a walk elsewhere put the sector out of reach')
  end
  -- The notes of a merged wave go along; the newest 32 sectors are kept.
  local a,b={base=base.id,group={position={x=0,y=0}}},{base=base.id,group={position={x=0,y=0}}}
  for i=1,33 do bases.note_unreachable(notes.of(b),'nauvis/'..i..',0',i) end
  notes.absorb(s,a,b)
  assert(table_size(a.notes.unreachable)==32 and not a.notes.unreachable['nauvis/1,0'] and a.notes.unreachable['nauvis/33,0'].seen==33)
end
print('PASS a sector a wave could not walk to comes last for the next waves of its base')

-- T37-9: the engine ends an attack_area once the members struck once, whatever still
-- stands. The wave then attacks each target within the strike's 16 tiles that a member
-- sees standing, with an attack on the building itself: the one at its goal first,
-- then in the razing order. The same goes for each razing step.
do
  local place=f.entity
  -- A card of a building that stands in this world.
  local function standing(x,y,rank,name)
    name=name or 'assembling-machine-1'
    prototypes.entity[name]=prototypes.entity[name] or {}
    local e=place('assembling-machine',name,x,y,f.player)
    return card(e.unit_number,x,y,rank,e.name),e
  end
  -- The wave strikes the cards directly; it is on its compound order.
  local function striking(cards,count,defenses)
    reset()
    storage.fed_breaches=nil
    book(cards,defenses or {})
    local g=vanilla(5,0,count or 12)
    local wave=gathered(g,0)
    arrive(g,300)
    assert(wave.plan=='direct' and wave.phase=='dispatched' and g.command.type==defines.command.compound,'the wave does not strike directly')
    return g,wave
  end
  local function razes(g,wave,e,what)
    local c=g.command
    assert(c and c.type==defines.command.attack and c.target==e and c.distraction==defines.distraction.by_enemy,
      what..' is not attacked: '..ahead(wave))
  end
  -- The objective at 200,0, two cards beside it, one that fell in the strike, one
  -- that only the wave's own notes hold, and one 30 tiles off, which is razed next.
  local goal,assembler=standing(200,0,3)
  local pole_card,pole=standing(205,6,1,'small-electric-pole')
  local chest_card,chest=standing(196,-5,1,'iron-chest')
  local fallen,ruin=standing(204,-8,2)
  local own_card,belt=standing(190,0,9,'transport-belt')
  local far_card,far=standing(230,0,1)
  local far_side=standing(230,14,0)
  local g,wave=striking({goal,pole_card,chest_card,fallen,far_card,far_side})
  assert(ahead(wave)=='compound; attack_area 230,0','the plan is '..ahead(wave))
  notes.of(wave).cards={own_card}
  -- The objective left the book on the way; a turret beside it is no target.
  table.remove(base.book.cards,1)
  notes.of(wave).defenses={turret(46,'gun-turret',209,0)}
  place('ammo-turret','gun-turret',209,0,f.player).unit_number=46
  f.bury(ruin)
  arrive(g,900)
  razes(g,wave,assembler,'the objective')
  assert(wave.phase=='dispatched' and ahead(wave)==string.format('attack %d; attack %d; attack %d; attack %d; attack_area 230,0',
    goal.id,own_card.id,chest_card.id,pole_card.id),'after the strike the wave goes on with '..ahead(wave))
  -- It counts as no turret: repair or a standstill does not abort it, and its wave is
  -- open to the call of a breach.
  for tick=915,1515,30 do
    waves.hit{cause=g.members[1],entity=assembler,final_damage_amount=5,tick=tick}
    waves.poll(tick,{})
  end
  razes(g,wave,assembler,'the repaired objective')
  assert(wave.phase=='dispatched' and not next(notes.of(wave).repair),'the wave gave up a building it could not kill in 300 ticks')
  assert(require('field.breach').callable(wave,{},1515),'a wave that razes is not open to the call of a breach')
  -- The next one follows from the completion or the poll; one that fell is skipped.
  f.bury(assembler)
  f.bury(chest)
  waves.poll(1530,{})
  razes(g,wave,belt,'a target of its own notes')
  f.bury(belt)
  complete(g,1600)
  razes(g,wave,pole,'a target of the book')
  f.bury(pole)
  complete(g,1700)
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==230,'the razing did not go on: '..ahead(wave))
  arrive(g,1800)
  razes(g,wave,far,'the target of the razing step')
  f.bury(far)
  complete(g,1900)
  assert(g.command.type==defines.command.attack and g.command.target.unit_number==far_side.id,'the razing step left a target')
  f.bury(g.command.target)
  complete(g,2000)
  assert(wave.phase=='home','the wave did not go home with nothing left')

  -- Only what a member sees: the group may end its strike short of it. One building
  -- beside the strike's area is none of its targets.
  local near_card,near=standing(190,0,1)
  local goal_card,objective=standing(200,0,3)
  local beyond=standing(212,0,1)
  local outside=standing(200,17,1)
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=172,y=0})
  complete(g,900)
  assert(ahead(wave)==string.format('attack %d; attack %d; attack_area 200,17',goal_card.id,near_card.id),
    'the wave razes what it cannot see: '..ahead(wave))

  -- Nor does it raze the buildings of a force that keeps a cease fire by then.
  g,wave=striking({near_card,goal_card})
  near.force={name='neighbour'}
  local cease=f.enemy.get_cease_fire
  f.enemy.get_cease_fire=function(force) return force==near.force end
  arrive(g,900)
  assert(ahead(wave)=='attack '..goal_card.id,'the wave razes under a cease fire: '..ahead(wave))
  f.enemy.get_cease_fire,near.force=cease,f.player
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=172,y=0})
  complete(g,900)

  -- A target out of reach is given up after its retries, and an attack without an end
  -- by the stale rule; a stale strike goes on as well, with no more attacks.
  for tick=1000,1300,60 do
    if g.command.target~=objective and g.command.type~=defines.command.stop then break end
    complete(g,tick,g.command.type==defines.command.attack and 'fail' or 'success')
  end
  razes(g,wave,near,'the next target after one out of reach')
  g.state=defines.group_state.attacking_target
  for passed=0,17940,60 do waves.poll(wave.completed+passed,{}) end
  razes(g,wave,near,'a target in a long fight')
  waves.poll(wave.completed+18000,{})
  assert(g.command.type==defines.command.attack_area and g.command.destination.y==17,'an attack without an end went on: '..ahead(wave))
  g,wave=striking({near_card,goal_card,beyond,outside})
  move(g,{x=200,y=0})
  waves.poll(wave.completed+3600,{})
  assert(ahead(wave)=='attack_area 200,17','a stale strike was followed by '..ahead(wave))

  -- A turret newly seen while the wave razes gets the same answer as in the strike:
  -- it dies first, then the wave strikes again. Half the wave lost is a retreat.
  g,wave=striking({goal_card,near_card})
  arrive(g,900)
  razes(g,wave,objective,'the objective')
  sightings[wave.id]={turret(40,'light-turret',205,10,240)}
  waves.poll(1020,{})
  assert(ahead(wave)=='attack 40; attack_area 200,0' and g.command.target==live[40] and g.command.distraction==defines.distraction.none,
    'a turret seen while the wave razes does not re-plan it: '..ahead(wave))
  live[40].valid=false
  complete(g,1100)
  arrive(g,1200)
  razes(g,wave,objective,'the objective after the turret')
  for i=1,6 do
    local u=g.members[1]
    u.valid=false
    table.remove(g.members,1)
    waves.entity_died{entity=setmetatable({commandable={parent_group=g}},{__index=u}),tick=1210+i}
  end
  waves.poll(1230,{})
  assert(wave.phase=='regrouping','a wave that lost half its slots razes on')

  -- The other strikes: after a suppression, at a breach and in the razing after it.
  -- A widening and a weak point name a place on the way, not a target.
  local breach=require('field.breach')
  g,wave=striking({goal_card,near_card},12)
  breach.state().queue[1]={id=1,position={x=170,y=0},tick=900,type='wall',wave=0,base=base.id,turrets={turret(44,'gun-turret',188,10)},
    near={},waves=0,assigned={}}
  move(g,{x=160,y=0})
  waves.field(960,{difficulty='medium'})
  assert(wave.phase=='breach' and g.command.radius==breach.widen_radius,'the wave was not called')
  wave.notes.defenses[1].destroyed=1000
  arrive(g,1000)
  assert(g.command.type==defines.command.attack_area and g.command.radius==16 and g.command.destination.x==200,
    'the widening was followed by '..ahead(wave))
  arrive(g,1100)
  razes(g,wave,objective,'the target of a push')
  base.book.cards[3]=outside
  f.bury(objective)
  complete(g,1200)
  razes(g,wave,near,'the second target of a push')
  f.bury(near)
  complete(g,1300)
  assert(wave.phase=='breach' and ahead(wave)=='attack_area 200,17','the razing after the push is '..ahead(wave))
  arrive(g,1400)
  assert(g.command.type==defines.command.attack and g.command.target.unit_number==outside.id,'the razing after a push left its target')
  assert(not wave.steps[wave.step].plan,'a re-plan would lead back to the corridor')

  -- A wave without a base that ends its march at a turret kills it.
  reset()
  book({},{})
  g=vanilla(5,0,8)
  wave=waves.register(g,nil,0)
  local gun=turret(45,'gun-turret',100,0)
  notes.of(wave).defenses={gun}
  local gun_entity=place('ammo-turret','gun-turret',100,0,f.player)
  gun.id=gun_entity.unit_number
  wave.march={trail={},deadline=0}
  wave.target={kind='trail'}
  local trail=require('campaign.wave_trail')
  local step=trail.step
  trail.step=function() return {target={kind='trail',sector=contacts.sector(gun.position),goal={x=100,y=0}}} end
  g.command=nil
  complete(g,10)
  trail.step=step
  arrive(g,600)
  razes(g,wave,gun_entity,'the turret at the end of a march')
end
print('PASS a strike is done when its targets are gone')
