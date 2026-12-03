-- Attack chains (spec 5.6): a dispatched wave with melee and ranged members
-- moves its spitters and artillery into a support group that follows the
-- front group at range and fires from behind it. The support group's orders,
-- completions, losses and its end belong to the one wave.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.enemy.get_evolution_factor=function() return 0 end
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local registered=0
script.register_on_object_destroyed=function() registered=registered+1 return registered end
prototypes.mod_data={['fed-roles']={data={units={
  ['fed-artillery-spitter-1']={role='artillery',tier=1,chassis='spitter',slots=1},
  ['fed-tank-biter-3']={role='tank',tier=3,chassis='biter',slots=10}}}}}

local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
prototypes.item={['firearm-magazine']={ammo_category={name='bullet'},
  get_ammo_type=function() return {action=damage(5,'physical'),range_modifier=1} end}}
prototypes.get_item_filtered=function() return prototypes.item end
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 480 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

-- The turrets standing in this world, by unit number.
local live={}
game.get_entity_by_unit_number=function(id) return live[id] end

local waves=require('campaign.waves')
local chain=require('campaign.wave_chain')
local order=require('campaign.target_order')
local breach=require('field.breach')
local notes=require('campaign.wave_notes')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()
local G,C,D=defines.group_state,defines.command,defines.distraction

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- A biter bites 60 physical every 30 ticks (120 per second); a spitter spits
-- 36 acid every 60 ticks (36 per second) at 13 tiles, an artillery spitter
-- at 20.
local function unit(name,x,y)
  local u=f.entity('unit',name,x,y,f.enemy)
  u.health,u.commandable=300,{}
  if name:find('spitter') then
    u.prototype.attack_parameters={cooldown=60,damage_modifier=36,range=name:find('artillery') and 20 or 13}
  else u.prototype.attack_parameters={cooldown=30,damage_modifier=1,range=1,ammo_type={action=damage(60,'physical')}} end
  return u
end

-- The engine reports a unit that changes groups as removed from the old one
-- and added to the new one: at once, or when flush() runs, both with
-- deferred 'both' or only one with 'added' or 'removed'.
local deferred,queue=false,{}
local function raise(handler,event)
  if deferred=='both' or (deferred=='added' and handler==waves.unit_added)
      or (deferred=='removed' and handler==waves.unit_removed) then queue[#queue+1]={handler,event} else handler(event) end
end
local function flush()
  local list=queue
  queue={}
  for _,row in ipairs(list) do row[1](row[2]) end
end
local function leave(u)
  local old=u.commandable.parent_group
  u.commandable.parent_group=nil
  if not old then return end
  for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
  if old.valid then raise(waves.unit_removed,{group=old,unit=u}) end
end
local next_group=700
local function group_of(members,x,y,scripted)
  next_group=next_group+1
  local g={unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=scripted or false,force=f.enemy,surface=f.map,
    position={x=x,y=y},state=G.moving,members=members,log={},started=0,joined=0,command=not scripted and {type=C.attack_area} or nil}
  g.set_autonomous=function() error('set_autonomous() was called') end
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.start_moving=function() assert(g.command,'the group started without an order') g.started=g.started+1 end
  g.destroy=function()
    assert(g.valid,'an invalid group was destroyed')
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
  end
  g.add_member=function(u)
    assert(g.valid,'a unit joined an invalid group')
    g.joined=g.joined+1
    leave(u)
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
    raise(waves.unit_added,{group=g,unit=u})
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
-- Every script group the Director makes, oldest first.
local made={}
f.map.create_unit_group=function(q)
  local g=group_of({},q.position.x,q.position.y,true)
  made[#made+1]=g
  return g
end
local function mixed(x,y,melee,spitters,artillery)
  local list={}
  for _=1,melee do list[#list+1]=unit('small-biter',x,y) end
  for _=1,spitters do list[#list+1]=unit('small-spitter',x,y) end
  for _=1,artillery or 0 do list[#list+1]=unit('fed-artillery-spitter-1',x,y) end
  return group_of(list,x,y)
end
local function move(g,x,y)
  g.position={x=x,y=y or 0}
  for _,u in ipairs(g.members) do u.position={x=x,y=y or 0} end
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
  local own=waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event, or the group unlinked.
  assert(own and (not g.valid or (#g.log==before+1 and g.command)),'a completion did not give exactly one order')
end
local function arrive(g,tick)
  local c=g.command
  if c.type==C.compound then c=c.commands[1] end
  if c.destination then move(g,c.destination.x,c.destination.y) end
  complete(g,tick)
end
local function die(u,tick)
  local g=u.commandable.parent_group
  waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
  leave(u)
  u.valid=false
  return g
end
local function field(tick) waves.field(tick,{difficulty='medium'}) end
local function turret(id,x,y,standing)
  if standing then
    live[id]={unit_number=id,name='gun-turret',type='ammo-turret',valid=true,position={x=x,y=y},health=480,
      prototype=prototypes.entity['gun-turret']}
  end
  return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points,base.book.breaches=cards,defenses or {},{},nil,nil
end
local function reset()
  waves.dissolve_all('disabled')
  live,made,queue,deferred={},{},{},false
  storage.fed_breaches,storage.fed_cycle=nil,nil
  f.map.find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end
end
local function near(a,b) return math.abs(a-b)<1e-6 end
local function at(c,x,y) return near(c.destination.x,x) and near(c.destination.y,y or 0) end
local function count(t) return table_size(t) end

-- A wave of 12 that went at its target size from its staging point at 160,0
-- at the card at 200,0, under a turret at 190,0 whose reach is 18: the front
-- walks to the staging point, then attacks the turret while it stands, then
-- the area at the card.
local function sent(standing,melee,spitters,artillery)
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},
    {turret(10,190,0,standing)})
  local g=mixed(5,0,melee or 8,spitters or 3,artillery or 1)
  local wave=gathered(g,0)
  arrive(g,300)
  assert(wave.phase=='dispatched' and near(wave.staging.x,160),'the wave did not go from 160,0')
  return wave,g,wave.support and wave.support.group
end
-- The same wave whose front has left its staging point.
local function marching(standing,...)
  local wave,g,support=sent(standing,...)
  arrive(g,310)
  return wave,g,support
end

-- The split: the spitters and the artillery go into one script group made
-- where the wave stands at dispatch; everything else stays in the wave's own
-- group, which gets the dispatch order. The wave still counts and tracks all
-- of them, whenever the engine reports the change of groups.
for _,late in ipairs{false,'both','added','removed'} do
  reset()
  deferred=late
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0)})
  local g=mixed(5,0,8,3,1)
  local wave=gathered(g,0)
  assert(not wave.support and #made==0,'a wave split before its dispatch')
  arrive(g,300)
  assert(wave.slots==12 and count(wave.members)==12,'the split lost units before the engine reported them')
  flush()
  local support=made[1]
  assert(#made==1 and wave.support and wave.support.group==support and wave.support.id==support.unique_id,'the mixed wave did not split')
  assert(near(support.position.x,160) and support.started==1 and support.is_script_driven,'the support group does not start at the staging point')
  assert(#g.members==8 and #support.members==4,'the halves are '..#g.members..' and '..#support.members)
  for _,u in ipairs(g.members) do assert(u.name=='small-biter') end
  for i,u in ipairs(support.members) do
    assert(u.name~='small-biter' and (i==1 or u.unit_number>support.members[i-1].unit_number),'the units did not change by unit number')
  end
  assert(wave.slots==12 and wave.dispatch_slots==12 and count(wave.members)==12,'the support group left the wave')
  assert(g.command.type==C.go_to_location and at(g.command,160),'the front did not get the dispatch order')
  assert(count(waves.state().records)==1 and waves.is_wave(support),'the support group is a wave of its own')
  -- The engine reports the started script group as gathered: no second wave,
  -- whatever its script flag says.
  waves.on_gathered{group=support,tick=301}
  support.is_script_driven=false
  waves.on_gathered{group=support,tick=301}
  assert(count(waves.state().records)==1 and wave.support.group==support,'the support group was adopted as a wave')
end
print('PASS a dispatched wave\'s spitters and artillery become its support group, never a wave of its own')

do
  local wave=sent(false,12,0,0)
  assert(not wave.support and #made==0,'a wave of biters split')
  wave=sent(false,0,12,0)
  assert(not wave.support and #made==0,'a wave of spitters split')
end
print('PASS a wave of one kind does not split')

-- Following: 120 ticks after the last follow step the support group gets
-- go_to_location, by_damage, to the point on the approach that lies its
-- shortest range - 2 (13 - 2) behind the front, at most back at the start
-- of the approach.
do
  local wave,g,support=marching()
  move(g,185)
  local before=#support.log
  field(360)
  assert(#support.log==before,'a follow step came before 120 ticks')
  field(420)
  local c=support.command
  assert(#support.log==before+1 and c.type==C.go_to_location and at(c,174) and c.distraction==D.by_damage,
    'the support group does not follow 11 tiles behind the front')
  move(g,198)
  field(480)
  assert(#support.log==before+1,'a follow step came before 120 ticks')
  field(540)
  assert(#support.log==before+2 and at(support.command,187),'the second follow step is missing')
  -- A step that changes nothing leaves the running order alone.
  move(g,203)
  field(660)
  assert(#support.log==before+2,'the running walk was given again')
  -- A command of the engine's in its place is replaced by the next step.
  support.command={type=C.wander}
  field(780)
  assert(#support.log==before+3 and support.command.type==C.go_to_location,'the engine\'s command was left')
  -- Near the start of the approach it stays there.
  move(g,165)
  field(900)
  assert(at(support.command,160),'the support group goes behind the start of the approach')
  -- Around a corner the stand-off runs along the approach.
  wave.staging={x=100,y=0}
  wave.corridor={path={{x=0,y=0},{x=160,y=0},{x=160,y=60},{x=200,y=60}}}
  move(g,163,60)
  field(1020)
  assert(at(support.command,160,52),'the follow point leaves the approach at its corner')
  -- Only ground the members can stand on, else the front's own place.
  f.map.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
  move(g,190,60)
  field(1140)
  assert(at(support.command,182,60),'the follow point is not standable ground')
  f.map.find_non_colliding_position=function() end
  move(g,160,30)
  field(1260)
  assert(at(support.command,160,30),'without ground the support group does not go to the front')
end
print('PASS every 120 ticks the support group goes to the approach at its range - 2 behind the front')

-- While the front fights (attacking_target or attacking_distraction) the
-- support group attacks the area at that point, radius its shortest range -
-- 2, by_enemy. The shortest range is that of its living members.
for _,state in ipairs{'attacking_target','attacking_distraction'} do
  local wave,g,support=marching()
  move(g,188)
  g.state=G[state]
  field(420)
  local c=support.command
  assert(c.type==C.attack_area and at(c,177) and c.radius==11 and c.distraction==D.by_enemy,'the support group does not fight with the front: '..state)
  local before=#support.log
  move(g,189.5)
  field(540)
  assert(#support.log==before,'the running attack was given again for a step of the front')
  move(g,191)
  field(660)
  assert(#support.log==before+1 and at(support.command,180),'the attack did not move with the front')
  for _,u in ipairs{table.unpack(support.members)} do
    if u.name=='small-spitter' then die(u,700) end
  end
  waves.poll(705,{})
  field(780)
  assert(support.command.radius==18 and at(support.command,173),'the stand-off is not the artillery\'s once the spitters died')
  g.state=G.moving
  field(900)
  assert(support.command.type==C.go_to_location,'the support group does not follow on after the fight')
  assert(wave.support)
end
-- At the start of the approach the point stays while the range changes, and a
-- stand-off as long as a walk's radius is still an attack.
do
  local wave,g,support=marching()
  g.state=G.attacking_target
  field(420)
  assert(support.command.radius==11 and at(support.command,160))
  for _,u in ipairs{table.unpack(support.members)} do
    if u.name=='small-spitter' then die(u,430) end
  end
  waves.poll(435,{})
  field(540)
  assert(support.command.radius==18 and at(support.command,160),'the attack kept the range of dead spitters')
  g.state=G.moving
  for _,u in ipairs(support.members) do u.prototype.attack_parameters.range=10 end
  field(660)
  assert(support.command.type==C.go_to_location)
  g.state=G.attacking_target
  field(780)
  assert(support.command.type==C.attack_area and support.command.radius==8,'the support group walks on while the front fights')
  assert(wave.support)
end
print('PASS while the front fights the support group attacks the area at that point with its range')

-- A focus step (5.2.14 point 5): once the front attacks the focused turret,
-- the support group gets the same attack (distraction none) within 15 ticks
-- and keeps to it while the turret stands; the front leads until then.
do
  local wave,g,support=marching(true)
  assert(wave.focus and wave.focus.id==10 and g.command.target==live[10])
  move(g,180)
  waves.poll(405,{})
  field(420)
  assert(support.command.type==C.go_to_location and at(support.command,169),'the support group overtakes the front on its way')
  g.state=G.attacking_target
  waves.poll(435,{})
  local c=support.command
  assert(c.type==C.attack and c.target==live[10] and c.distraction==D.none,'the support group does not attack the focused turret')
  local before=#support.log
  waves.poll(450,{})
  g.state=G.moving
  field(540)
  field(660)
  assert(#support.log==before,'the support group left or repeated its attack while the turret stands')
  -- The turret falls: the support group's own completion gives its next
  -- order, also when it is reported before the front's.
  g.state=G.attacking_target
  live[10]=nil
  complete(support,700)
  assert(support.command.type==C.attack_area and at(support.command,169),'the support group did not go on after the turret fell')
  complete(g,700)
  assert(g.command.type==C.attack_area and at(g.command,200))
end
print('PASS in a focus step the support group makes the same attack as the front')

-- The next focused turret: the support group's attack goes over to it.
do
  local wave,g,support=marching(true)
  live[11]={unit_number=11,name='gun-turret',type='ammo-turret',valid=true,position={x=195,y=0},health=480,
    prototype=prototypes.entity['gun-turret']}
  table.insert(wave.steps,wave.step+1,{type='attack',target_id=11,distraction='none',plan=true})
  g.state=G.attacking_target
  waves.poll(315,{})
  assert(support.command.target==live[10])
  live[10]=nil
  complete(g,400)
  waves.poll(405,{})
  assert(support.command.type==C.attack and support.command.target==live[11],'the support group did not go over to the next turret')
end
print('PASS the support group goes over to the next turret with the front')

-- The support group's completions (5.2.2): each gives exactly one next order
-- in the same event.
do
  local wave,g,support=marching()
  move(g,185)
  field(420)
  -- Arrived, and the front stands: it waits in stops of 60 ticks.
  arrive(support,450)
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60 and support.command.distraction==D.by_damage,
    'the support group does not wait at its point')
  complete(support,510)
  assert(support.command.type==C.stop,'the wait was not renewed')
  -- The front went on: the next order follows it at once.
  move(g,198)
  complete(support,570)
  assert(support.command.type==C.go_to_location and at(support.command,187),'the support group does not follow on from its completion')
  -- A failed order waits 60 ticks, whatever the follow step says, and is
  -- given again.
  complete(support,580,'fail')
  assert(support.command.type==C.stop and support.command.ticks_to_wait==60,'a failed order did not wait')
  local before=#support.log
  chain.follow(waves.state(),wave,639)
  assert(#support.log==before,'a failed order came again within 60 ticks')
  complete(support,640)
  assert(support.command.type==C.go_to_location and at(support.command,187),'a failed order was not given again')
  complete(support,650,'deleted')
  chain.follow(waves.state(),wave,710)
  assert(support.command.type==C.go_to_location,'a follow step does not give a failed order again after 60 ticks')
  -- The event of an order the Director replaced changes nothing.
  before=#support.log
  assert(not waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.deleted,tick=720})
  assert(#support.log==before,'a replaced order\'s event gave an order')
  -- A command the engine gave in its place is replaced by the group's own.
  support.command={type=C.wander}
  assert(waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.deleted,tick=730})
  assert(#support.log==before+1 and support.command.type==C.go_to_location,'the support group did not get its order back')
  -- Left without a command, it gets one with the next follow step.
  support.command=nil
  field(900)
  assert(support.command and support.command.type==C.go_to_location,'a support group without an order was left so')
  -- While the front fights it waits by_enemy.
  g.state=G.attacking_target
  chain.follow(waves.state(),wave,960)
  complete(support,970)
  assert(support.command.type==C.stop and support.command.distraction==D.by_enemy,'the support group does not fight while it waits behind a fight')
  -- The front died this tick and the poll has not seen it yet.
  for _,u in ipairs{table.unpack(g.members)} do die(u,980) end
  complete(support,981)
  assert(support.command.type==C.stop,'without a front the support group got no order')
  -- So did the engine's end of the front, and the support group's last member.
  wave,g,support=marching()
  g.valid,g.position,g.state=false,nil,nil
  complete(support,320)
  assert(support.command.type==C.stop,'with an invalid front the support group got no order')
  wave,g,support=marching()
  for _,u in ipairs{table.unpack(support.members)} do die(u,320) end
  complete(support,321)
  assert(support.command.type==C.stop)
  -- The event of a group that is gone gives no order.
  support.valid,support.command=false,nil
  assert(not waves.on_command_completed{unit_number=support.unique_id,result=defines.behavior_result.deleted,tick=322})
end
print('PASS every completion of the support group gives its next order in the same event')

-- The support group's losses are the wave's: slots, notes, the first
-- casualty and the regroup at half the dispatch slots. The wave regroups as
-- one group: the support group's units join the front again and the emptied
-- group is unlinked. One outcome is reported.
for _,late in ipairs{false,'both','added','removed'} do
  local wave,g,support=marching(false,4,8,0)
  deferred=late
  move(g,185)
  move(support,174)
  for i=1,5 do die(support.members[1],400+i) end
  flush()
  assert(wave.slots==7 and wave.first_casualty==401,'the support group\'s losses are not the wave\'s')
  local row=notes.of(wave).deaths[require('field.contact_map').sector{x=174,y=0}]
  assert(row and row.physical==5,'the support group\'s deaths are not in the wave\'s notes')
  waves.poll(405,{})
  assert(wave.phase=='dispatched' and wave.support,'the wave regrouped with more than half its slots')
  die(support.members[1],410)
  local outcomes=waves.status().cycle.outcomes.regrouped or 0
  waves.poll(420,{})
  flush()
  assert(wave.phase=='regrouping' and not wave.support and not support.valid and #g.members==6,'the chain did not regroup as one wave')
  assert(wave.slots==6 and count(wave.members)==6 and next(waves.state().groups)==nil,'the wave lost units as it regrouped')
  assert(g.command.type==C.go_to_location and at(g.command,160) and g.command.distraction==D.none)
  assert(waves.status().cycle.outcomes.regrouped==outcomes+1,'the regroup did not report one outcome')
  waves.poll(435,{})
  assert(wave.slots==6 and wave.phase=='regrouping')
  arrive(g,600)
  assert(wave.reserve and wave.phase=='holding' and #made==1,'the regrouped chain does not hold as one reserve')
end
print('PASS the support group\'s losses are the wave\'s, and it regroups with the front')

-- A unit that goes over to a group of no wave or of another wave has left; a
-- unit that stands in a wave's group without being its member never counts.
do
  local wave,_,support=marching()
  local other=gathered(mixed(5,0,3,0),300)
  deferred='both'
  other.group.add_member(support.members[1])
  mixed(0,0,1,0).add_member(support.members[1])
  flush()
  assert(wave.slots==10 and count(wave.members)==10 and other.slots==4,'a unit that left the chain still counts')
  deferred=false
  local stray=unit('small-spitter',160,0)
  stray.commandable.parent_group=support
  support.members[#support.members+1]=stray
  waves.state().marked[wave.id]=true
  waves.poll(315,{})
  assert(wave.slots==10 and not wave.members[stray.unit_number],'a unit that is no member counts')
end
print('PASS a unit that leaves the chain is lost to the wave')

-- The repair abort regroups the whole chain; the filed rate and a re-plan's
-- estimate count the support group's damage (5.2.14 point 4).
do
  local wave,g,support=marching(true)
  g.state=G.attacking_target
  -- 8 biters deal 960 per second, 4 spitters 144.
  local e=order.refresh(s,wave,wave.corridor,320).estimate
  assert(e.ttk[10]==math.ceil(480/1104*60),'the support group\'s damage is not in the estimate: '..e.ttk[10])
end
-- The filed rate counts it only once it fires: it attacks the turret too and
-- stands in its range. The 300 ticks start again then, once.
for _,row in ipairs{{'moving',177,false},{'attacking_target',174,false},{'attacking_target',177,true}} do
  local wave,g,support=marching(true)
  move(g,189)
  g.state=G.attacking_target
  waves.poll(330,{})
  assert(support.command.type==C.attack)
  move(support,160)
  support.state=G.attacking_target
  waves.poll(465,{})
  move(support,row[2])
  support.state=G[row[1]]
  waves.poll(480,{})
  support.state=G.moving
  waves.poll(615,{})
  support.state=G[row[1]]
  waves.poll(630,{})
  if row[3] then
    assert(wave.phase=='dispatched','the 300 ticks did not start again with the support group\'s fire')
    waves.poll(765,{})
    assert(wave.phase=='dispatched')
    waves.poll(780,{})
  end
  assert(wave.phase=='regrouping' and not wave.support and not support.valid and #g.members==12,'the abort left the support group behind')
  local _,rate=next(notes.of(wave).repair)
  assert(near(rate.rate,row[3] and 1104 or 960),'the filed repair rate is '..rate.rate)
end
do
  -- A support group that fell after it fired, and one that is gone.
  local wave,g,support=marching(true)
  move(g,189)
  move(support,177)
  g.state,support.state=G.attacking_target,G.attacking_target
  waves.poll(330,{})
  assert(chain.fires(wave,live[10]))
  for _,u in ipairs{table.unpack(support.members)} do die(u,340) end
  waves.poll(345,{})
  waves.poll(630,{})
  local _,rate=next(notes.of(wave).repair)
  assert(wave.phase=='regrouping' and near(rate.rate,960))
  wave,g,support=marching(true)
  move(support,177)
  support.state,support.valid=G.attacking_target,false
  assert(not chain.fires(wave,live[10]),'a group that is gone fires')
end
print('PASS the support group\'s damage counts in the estimate, and in the repair rate once it fires')

-- The front dies: the support group is the wave now. It goes back to the
-- staging point without fighting and holds there as a reserve; the record
-- keeps its id, and nothing of the old front reaches it any more.
do
  local wave,g,support=marching()
  move(g,185)
  move(support,174)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  local old=wave.registration
  local outcomes=waves.status().cycle.outcomes
  local before=outcomes.regrouped or 0
  waves.poll(405,{})
  assert(waves.state().records[wave.id]==wave and wave.group==support and not wave.support and wave.slots==4,
    'the support group did not take over')
  assert(not g.valid,'the empty front group was left')
  assert(wave.phase=='regrouping' and support.command.type==C.go_to_location and at(support.command,160)
    and support.command.distraction==D.none,'the support group did not regroup')
  outcomes=waves.status().cycle.outcomes
  assert(outcomes.regrouped==before+1 and not outcomes.destroyed,'the dead front was reported as the dead wave')
  -- The old front's late events.
  local orders=#support.log
  support.command=nil
  assert(not waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.deleted,tick=420})
  support.command=support.log[orders]
  waves.on_destroyed{registration_number=old,useful_id=g.unique_id}
  assert(#support.log==orders and waves.state().records[wave.id]==wave,'the old front\'s end reached the wave')
  arrive(support,600)
  assert(wave.reserve and wave.phase=='holding','the support group does not hold as a reserve')
  -- The base's next wave takes it in, and the whole goes again, as a chain.
  local h=mixed(5,0,8,0)
  local host=gathered(h,610)
  move(h,h.command.destination.x)
  h.command,game.tick=nil,700
  waves.on_command_completed{unit_number=h.unique_id,result=defines.behavior_result.success,tick=700}
  assert(host.slots==12 and not waves.state().records[wave.id] and not support.valid,'the reserve did not merge')
  assert(host.phase=='dispatched' and host.support and #host.support.group.members==4,'the merged wave did not go as a chain')
  assert(count(waves.state().groups)==1 and waves.state().groups[host.support.id]==host.id,'the index kept a group that is gone')
end
print('PASS when the front dies the support group regroups as the wave')

-- The wave that fell back is a wave like any other: it dies once, with one
-- loss record, and its last registration cleans up.
do
  local wave,g,support=marching()
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  local own=wave.registration
  for _,u in ipairs{table.unpack(support.members)} do die(u,500) end
  waves.poll(510,{})
  assert(not waves.state().records[wave.id] and next(waves.state().groups)==nil,'the dead chain is still a wave')
  assert(waves.status().cycle.outcomes.destroyed==1,'the dead chain did not report one loss')
  local total=0
  for _,row in pairs(base.book.deaths) do total=total+row.count end
  assert(total==12,'the loss record is not the 12 slots sent: '..total)
  waves.on_destroyed{registration_number=own}
  assert(waves.state().registrations[own]==nil)
  -- Its group taken apart by the engine ends the record; another chain stays
  -- indexed.
  wave,g,support=marching()
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  local other=waves.register(mixed(0,0,2,2),base.id,405)
  other.steps[1]={type='stop',ticks=60}
  chain.split(waves.state(),other,405)
  support.valid=false
  waves.on_destroyed{registration_number=wave.registration}
  assert(not waves.state().records[wave.id] and count(waves.state().groups)==1
    and waves.state().groups[other.support.id]==other.id,'the end of one wave\'s group is not its own')
  -- Both groups dead at once: the wave is dead, not regrouped.
  wave,g,support=marching()
  for _,h in ipairs{g,support} do
    for _,u in ipairs{table.unpack(h.members)} do die(u,400) end
  end
  waves.poll(405,{})
  assert(not waves.state().records[wave.id] and next(waves.state().groups)==nil and waves.status().cycle.outcomes.destroyed==1
    and not waves.status().cycle.outcomes.regrouped,'a chain dead as a whole did not end as one dead wave')
end
print('PASS a chain dies once, with one loss record')

-- The engine took the front apart with its members alive: the record stays
-- until the next check, and the support group falls back.
do
  local wave,g,support=marching()
  g.valid=false
  waves.on_destroyed{registration_number=wave.registration}
  assert(waves.state().records[wave.id]==wave,'the support group was orphaned')
  waves.poll(405,{})
  assert(wave.group==support and wave.phase=='regrouping' and wave.slots==4,'the support group did not fall back')
  -- Without a support group the record goes as before.
  wave=marching(false,12,0,0)
  waves.on_destroyed{registration_number=wave.registration}
  assert(not waves.state().records[wave.id])
end
print('PASS a front the engine took apart leaves no orphaned support group')

-- The support group dies or the engine takes it apart: the front goes on
-- with its order.
for _,apart in ipairs{false,true} do
  local wave,g,support=marching()
  local command=g.command
  if apart then
    support.valid=false
    waves.state().marked[wave.id]=true
  else for _,u in ipairs{table.unpack(support.members)} do die(u,400) end end
  waves.poll(405,{})
  assert(not wave.support and next(waves.state().groups)==nil and not support.valid,'the lost support group is still the wave\'s')
  assert(wave.phase=='dispatched' and wave.slots==8 and count(wave.members)==8 and g.command==command,'the front did not go on')
  field(420)
end
print('PASS a lost support group leaves the front on its order')

-- Release (5.2.2): the chain walks home as one wave and is unlinked there;
-- with home out of reach, or when the map is switched off, both groups are
-- unlinked in place. set_autonomous() raises an error in this world.
do
  local wave,g,support=marching()
  waves.release(wave,'stale')
  assert(wave.phase=='home' and not wave.support and not support.valid and #g.members==12,'the support group does not go home with the wave')
  assert(wave.slots==12 and count(wave.members)==12)
  wave.steps={wave.steps[#wave.steps]}
  wave.step=1
  arrive(g,900)
  assert(not g.valid and not waves.state().records[wave.id],'the wave did not end at home')
  wave,g,support=marching()
  deferred='added'
  waves.release(wave,'stale')
  assert(wave.slots==12,'the wave on its way home lost count')
  flush()
  -- A support group the engine took apart has nobody to bring.
  wave,g,support=marching()
  support.valid=false
  waves.release(wave,'stale')
  assert(wave.phase=='home' and #g.members==8 and wave.slots==8)
  wave,g,support=marching()
  home.active=false
  waves.release(wave,'stale')
  home.active=true
  assert(not g.valid and not support.valid and not waves.state().records[wave.id],'a wave without a home left a group')
  wave,g,support=marching()
  waves.dissolve_all('disabled')
  assert(g.joined==0,'units joined a group that dissolves')
  assert(not g.valid and not support.valid and next(waves.state().records)==nil and next(waves.state().groups)==nil,
    'the switch left a group commanded')
end
print('PASS a chain is released home as one wave or unlinked in place')

-- A breach (5.2.6): a turret the support group kills is witnessed by its
-- wave; a chain called into a breach keeps its support group, which follows
-- the front along the way to the breach; a chain whose front dies there
-- regroups and is done with the breach.
do
  local wave,g,support=marching()
  -- The front stands far off: only the support group saw it.
  move(g,185,200)
  move(support,174)
  local gun=f.entity('ammo-turret','gun-turret',186,0,f.player)
  waves.entity_died{entity=gun,cause=support.members[1],tick=400}
  gun.valid=false
  move(g,185)
  local entry=breach.state().queue[1]
  assert(entry and entry.wave==wave.id,'the support group\'s kill was not its wave\'s')
  field(420)
  assert(wave.phase=='breach' and wave.support and wave.support.group==support and #made==1,'the breach took the chain apart')
  -- The call found it elsewhere: it follows on the way from there.
  wave.breach.from={x=186,y=-60}
  move(g,186,-20)
  field(540)
  assert(support.command.type==C.go_to_location and at(support.command,186,-31),'the support group does not follow on the way to the breach')
  for _,u in ipairs{table.unpack(g.members)} do die(u,550) end
  waves.poll(555,{})
  assert(wave.phase=='regrouping' and not wave.breach and wave.group==support,'the chain did not leave the breach to regroup')
end
-- A wave that joins a breach before it staged goes as a chain from where it
-- stands, and without a staging point its support group walks home.
do
  reset()
  book({})
  breach.state().queue[1]={id=1,position={x=90,y=0},tick=0,type='wall',base=base.id,turrets={},near={},waves=0,assigned={},called=0}
  local g=mixed(60,0,8,4)
  local wave=gathered(g,10)
  assert(wave.phase=='breach' and wave.support and near(made[1].position.x,60),'a wave that joined a breach is no chain')
  for _,u in ipairs{table.unpack(g.members)} do die(u,20) end
  waves.poll(30,{})
  assert(wave.group==made[1] and wave.phase=='home' and made[1].command.type==C.go_to_location,'a support group without a staging point does not go home')
end
-- A wave out on its trail march, sent whole, goes into a breach as a chain.
do
  reset()
  book({})
  local g=mixed(60,0,8,4)
  local wave=gathered(g,10)
  assert(wave.march and wave.sent and not wave.support)
  breach.state().queue[1]={id=1,position={x=90,y=0},tick=0,type='wall',base=base.id,turrets={},near={},waves=0,assigned={}}
  field(60)
  assert(wave.phase=='breach' and wave.support and #wave.support.group.members==4,'a marching wave went into the breach whole')
end
print('PASS a breach keeps the chain, and its support group is a witness of the wave')

-- A wave without a base attacks its target as a chain too.
do
  reset()
  book({})
  local g=mixed(500,0,8,4)
  local wave=gathered(g,0)
  assert(wave.base==nil and wave.march and not wave.support)
  local trail=require('campaign.wave_trail')
  local step=trail.step
  trail.step=function() return {target={kind='sector',card={id=9},goal={x=560,y=0}}} end
  arrive(g,100)
  trail.step=step
  assert(g.command.type==C.attack_area and wave.support and #made[1].members==4,'a wave without a base did not attack as a chain')
  move(g,550)
  field(240)
  assert(at(made[1].command,539),'its support group does not follow')
end
print('PASS a wave without a base attacks as a chain')

-- Bounds: one support group per wave, at most 64 chains; the 65th wave goes
-- whole, and a chain that ended makes room. A wave above 150 slots splits
-- into two waves, each a chain of its own.
do
  reset()
  local st=waves.state()
  local list={}
  for i=1,65 do
    local g=mixed(i,0,1,1)
    list[i]=waves.register(g,base.id,0)
    list[i].steps[1]={type='stop',ticks=60}
    chain.split(st,list[i],0)
    assert(not chain.split(st,list[i],0),'a wave split twice')
  end
  assert(list[64].support and not list[65].support and #made==64 and count(st.groups)==64,'the 65th chain was split')
  chain.finish(st,list[1],'regroup')
  assert(chain.split(st,list[65],0) and #made==65,'an ended chain made no room')
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0)})
  -- The split takes the highest unit numbers: 10 spitters and 8 tanks.
  local list_of={}
  for i=1,35 do list_of[i]=unit(i>10 and i<=25 and 'fed-tank-biter-3' or 'small-spitter',5,0) end
  local g=group_of(list_of,5,0)
  local wave=gathered(g,0)
  arrive(g,300)
  local second
  for _,other in pairs(waves.state().records) do if other~=wave then second=other end end
  assert(second and second.support and wave.support,'a half of the split is no chain')
  assert(#second.support.group.members==10 and #wave.support.group.members==10)
  assert(wave.slots+second.slots==170 and count(waves.state().groups)==2)
  assert(second.dispatch_slots==second.slots and wave.dispatch_slots==wave.slots)
end
print('PASS at most one support group per wave and 64 chains; both halves of a split are chains')

-- A save without waves (0.20) gets the empty index with the registry.
do
  reset()
  storage.fed_waves=nil
  waves.migrate()
  assert(storage.fed_waves.groups and next(storage.fed_waves.groups)==nil)
  local wave=sent()
  assert(wave.support,'a wave of a migrated save is no chain')
  reset()
end
print('PASS a migrated save forms chains')
