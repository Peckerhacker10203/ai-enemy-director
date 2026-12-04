-- Commanded waves (spec 5.2.2): the registry by unique_id, the next order in
-- every completion event, death by member tracking, the bounded poll, release
-- by the walk home or in place, the bound, unknown unit slots and the runtime
-- switches. Groups are stubs: set_autonomous() and is_script_driven error.
package.path='mod/?.lua;'..package.path
storage={}
defines={
  command={attack=1,go_to_location=2,compound=3,group=4,attack_area=5,wander=6,flee=7,stop=8,build_base=9},
  distraction={none=0,by_enemy=1,by_anything=2,by_damage=3},
  compound_command={logical_and=0,logical_or=1,return_last=2},
  behavior_result={in_progress=0,fail=1,success=2,deleted=3},
  group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4,pathfinding=5,wander_in_group=6}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local registered=0
script.register_on_object_destroyed=function(object)
  registered=registered+1
  return registered,object.unique_id,1
end
prototypes={entity={},mod_data={['fed-roles']={data={units={
  ['small-biter']={slots=1},['fed-tank-biter-3']={slots=3},['fed-swarm-biter-1']={slots=0.5}}}}}}
local surface={name='nauvis',index=1,peaceful_mode=false}
surface.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
surface.is_chunk_generated=function() return true end
surface.entity_prototype_collides=function() return false end
surface.get_pollution=function() return 0 end
game={tick=0,forces={enemy={name='enemy'}},surfaces={nauvis=surface},map_settings={unit_group={max_unit_group_size=200}}}
local enemy=game.forces.enemy
enemy.get_evolution_factor=function() return 0 end
local nest={valid=true,name='biter-spawner',type='unit-spawner',unit_number=1,active=true,force=enemy,surface=surface,
  position={x=50,y=0}}
storage.fed_combat={nests={{id=1,nest=nest,base=1}},index={[1]=1},
  bases={[1]={id=1,anchor={x=50,y=0},members={1},book={cards={},defenses={},visits={},radars={}}}}}
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
surface.find_entities_filtered=function() return {} end
local waves=require('campaign.waves')
local order=require('campaign.target_order')
local R=defines.behavior_result

local unit_number=1000
local function unit(name)
  unit_number=unit_number+1
  local u={valid=true,type='unit',name=name or 'small-biter',unit_number=unit_number,position={x=0,y=0},surface=surface,
    force=enemy,commandable={},prototype={speed=0.2,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}}
  u.die=function() error('the Director killed a unit') end
  u.destroy=function() error('the Director destroyed a unit') end
  return u
end

-- A vanilla group: reading members counts a touch, destroy() only unlinks.
local function group(id,units)
  local g={unique_id=id,valid=true,position={x=0,y=0},state=defines.group_state.moving,orders=0,destroyed=0,touched=0,list=units or {unit()}}
  local proxy=setmetatable(g,{__index=function(t,k)
    if k=='members' then rawset(t,'touched',t.touched+1) return t.list end
    if k=='is_script_driven' then error('is_script_driven was read after adoption') end
  end})
  g.set_autonomous=function() error('set_autonomous() was called') end
  g.set_command=function(c)
    assert(g.valid,'a command for an invalid group')
    g.command=c
    g.orders=g.orders+1
  end
  g.destroy=function()
    g.valid,g.command,g.destroyed=false,nil,g.destroyed+1
    for _,u in ipairs(g.list) do u.commandable.parent_group=nil end
    g.list={}
  end
  for _,u in ipairs(g.list) do u.commandable.parent_group=proxy end
  return proxy
end

-- The engine clears the group's command, then reports the completion.
local function complete(g,result,tick)
  game.tick=tick
  g.command=nil
  return waves.on_command_completed{unit_number=g.unique_id,result=R[result],tick=tick,was_distracted=false}
end

local function fresh()
  storage.fed_waves=nil
  storage.fed_funnel=nil
  nest.active=true
  surface.peaceful_mode=false
  return waves.state()
end

local function at(x) return {x=x,y=0} end
local function walk(x) return {type='go_to',destination=at(x),radius=8,distraction='by_damage'} end

-- Unknown unit slots (Review Focus 4): a unit fed-roles does not list counts
-- one slot, a role unit its table slots.
do
  fresh()
  local bob,tank=unit('bob-big-piercing-biter'),unit('fed-tank-biter-3')
  assert(waves.slots(bob)==1 and waves.slots(tank)==3)
  local wave=waves.register(group(7,{bob,tank}),1,0)
  assert(wave.slots==4 and wave.members[bob.unit_number] and wave.members[tank.unit_number])
  assert(wave.registration==registered and waves.state().registrations[registered]==7)
  local extra=unit('fed-swarm-biter-1')
  waves.unit_added{group=wave.group,unit=extra}
  assert(wave.slots==4.5 and wave.members[extra.unit_number]==extra,'an added member was not tracked')
end
print('PASS unknown units count one slot and role units their table slots')

-- Tracking by unique_id: two groups with the same members are two waves.
do
  local s=fresh()
  local a,b=unit(),unit()
  local first=waves.register(group(11,{a,b}),1,0)
  local second=waves.register(group(12,{a,b}),1,0)
  assert(table_size(s.records)==2 and s.records[11]==first and s.records[12]==second and first~=second)
end
print('PASS waves are tracked by group unique_id')

-- Success advances; fail and deleted wait as a stop of at most 60 ticks, are
-- re-issued at most twice, then the next step follows.
do
  fresh()
  local g=group(20)
  local wave=waves.register(g,1,0)
  wave.phase='dispatched'
  wave.steps={walk(-60),{type='attack_area',destination=at(-120),radius=16,distraction='by_enemy'},walk(-180)}
  waves.advance(wave,0)
  assert(g.command.type==defines.command.go_to_location and g.command.destination.x==-60)
  assert(g.command.distraction==defines.distraction.by_damage and g.command.radius==8)
  assert(complete(g,'success',50)==true and wave.step==2 and g.command.type==defines.command.attack_area)
  assert(g.command.destination.x==-120 and g.command.radius==16 and g.command.distraction==defines.distraction.by_enemy)
  complete(g,'fail',100)
  assert(wave.step==2 and g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'a failed order did not wait')
  complete(g,'success',130)
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==30,'a re-issue came before 60 ticks')
  complete(g,'success',160)
  assert(g.command.type==defines.command.attack_area and g.command.destination.x==-120,'the first re-issue is missing')
  complete(g,'deleted',200)
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==60,'deleted is not treated like fail')
  complete(g,'success',260)
  assert(g.command.type==defines.command.attack_area,'the second re-issue is missing')
  complete(g,'fail',300)
  assert(wave.step==3 and g.command.type==defines.command.go_to_location and g.command.destination.x==-180,
    'the third failure did not give the next step')
  assert(storage.fed_funnel.by_kind.command_failures.wave==3 and storage.fed_funnel.by_kind.command_reissues.wave==2)
  -- A group that already holds a newer command reports an order it replaced.
  local before=g.orders
  assert(waves.on_command_completed{unit_number=20,result=R.deleted,tick=310,was_distracted=false}==false)
  assert(g.orders==before,'a replaced order was answered')
  assert(waves.on_command_completed{unit_number=999,result=R.success,tick=310}==false,'an unknown group was handled')
end
print('PASS success advances, fail and deleted re-issue twice after 60 ticks, then the next step')

-- Binding rule: every completion of every phase gives exactly one next order
-- in the same call: the next step, a renewed hold, a re-issue wait, the way
-- home or destroy().
do
  local phases={'adopted','gathering','staging','holding','dispatched','breach','home'}
  local id=100
  -- Another wave counts as on its way to the one that holds.
  local coming=order.coming
  order.coming=function() return true end
  for _,phase in ipairs(phases) do
    for _,result in ipairs{'success','fail','deleted'} do
      for _,variant in ipairs{'middle','last','due','homeless'} do
        fresh()
        id=id+1
        local g=group(id)
        local wave=waves.register(g,variant~='homeless' and 1 or nil,0)
        wave.phase=phase
        wave.hold_deadline=phase=='holding' and 5000 or nil
        local stop={type='stop',ticks=600,distraction='by_enemy'}
        wave.gathers=phase=='gathering' and 0 or nil
        wave.steps=phase=='holding' and {stop,walk(-60)} or phase=='gathering' and {stop} or {walk(-60),walk(-120)}
        wave.step=variant=='last' and #wave.steps or 1
        if variant=='due' then wave.release_due='bound' end
        waves.advance(wave,0)
        local orders=g.orders
        assert(complete(g,result,1000)==true)
        local given=g.orders-orders+g.destroyed
        local label=phase..'/'..result..'/'..variant
        assert(given==1,label..': '..given..' orders instead of one')
        assert(not g.valid or g.command,label..': the group was left without a command')
        local c=g.command
        if c and c.type==defines.command.stop then
          assert(c.ticks_to_wait<=600,label..': an endless hold')
          if result~='success' then assert(c.ticks_to_wait<=60,label..': a re-issue waits longer than 60 ticks') end
        end
        if phase=='holding' and result=='success' and variant=='middle' then
          assert(c.type==defines.command.stop and wave.step==1,label..': the hold was not renewed')
        end
        if phase=='gathering' and result=='success' and (variant=='middle' or variant=='last') then
          assert(wave.phase=='gathering' and c.type==defines.command.stop and c.ticks_to_wait==600,label..': the wait was not renewed')
        end
      end
    end
  end
  order.coming=coming
end
print('PASS every completion in every phase gives exactly one next order in the same event')

-- Wave death: the last tracked member dying or leaving marks the wave, and the
-- next 15-tick check finds it dead outside the 4-record budget.
local wave_notes=require('campaign.wave_notes')
local file_loss=wave_notes.file_loss
for _,how in ipairs{'died','removed','vanished'} do
  local s=fresh()
  local losses=0
  wave_notes.file_loss=function(...) losses=losses+1 return file_loss(...) end
  for i=1,10 do waves.register(group(i),1,0) end
  local last=unit()
  local g=group(50,{last})
  local wave=waves.register(g,1,0)
  waves.advance(wave,0)
  s.cursor=0
  rawset(g,'list',{})
  if how=='removed' then waves.unit_removed{group=g,unit=last,tick=10}
  else waves.entity_died{entity=last,tick=10} end
  -- The engine may drop the emptied group before the next check.
  if how=='vanished' then rawset(g,'valid',false) end
  assert(s.marked[50] and not wave.members[last.unit_number],how..': the member event did not mark the wave')
  assert(waves.poll(15,{})==5,how..': the marked wave was not checked beside the 4-record budget')
  assert(not s.records[50] and wave.phase=='dead' and not s.marked[50],how..': the dead wave kept its record')
  assert(g.destroyed==0,how..': a dead wave group was destroyed')
  assert(losses==1,how..': the dead wave did not file its loss record once')
  -- The later on_object_destroyed only cleans up; an unknown one does nothing.
  waves.on_destroyed{registration_number=wave.registration,useful_id=50,tick=60}
  assert(not s.registrations[wave.registration] and not s.records[50])
  waves.on_destroyed{registration_number=wave.registration,useful_id=50,tick=61}
  waves.on_destroyed{registration_number=424242,useful_id=1,tick=61}
  assert(table_size(s.records)==10 and losses==1,how..': on_object_destroyed filed a second loss')
  wave_notes.file_loss=file_loss
end
print('PASS the last tracked member dying or leaving makes the wave dead at the next check')

-- The poll: each 15-tick slot touches exactly 4 records in unique_id order
-- and wraps; a record with an invalid group goes.
do
  local s=fresh()
  local groups={}
  for i=1,10 do
    groups[i]=group(i)
    local wave=waves.register(groups[i],1,0)
    wave.steps={walk(-60),walk(-120)}
    waves.advance(wave,0)
  end
  local function touched()
    local list={}
    for i=1,10 do
      if groups[i].touched>0 then list[#list+1]=i end
      rawset(groups[i],'touched',0)
    end
    return table.concat(list,',')
  end
  touched()
  for slot,expected in ipairs{'1,2,3,4','5,6,7,8','1,2,9,10','3,4,5,6'} do
    assert(waves.poll(slot*15,{})==4)
    local seen=touched()
    assert(seen==expected,'slot '..slot..' touched '..seen)
  end
  rawset(groups[7],'valid',false)
  for _,u in ipairs(groups[7].list) do u.valid=false end
  waves.poll(75,{})
  assert(not s.records[7] and table_size(s.records)==9,'a record with an invalid group stayed')
end
print('PASS the poll touches 4 records per slot in unique_id order and drops invalid groups')

-- The scan and the delivery run only on the budgeted visits: with 256 waves
-- marked by member losses a slot still scans at most 4 waves, and the marked
-- visits only settle the members.
do
  local s=fresh()
  local wave_notes=require('campaign.wave_notes')
  local observe,scans=wave_notes.observe,0
  wave_notes.observe=function(...) scans=scans+1 return observe(...) end
  for i=1,260 do
    local a,b=unit(),unit()
    local g=group(7000+i,{a,b})
    local wave=waves.register(g,1,0)
    wave.steps={walk(-60)}
    waves.advance(wave,0)
    if i<=256 then
      rawset(g,'list',{a})
      waves.unit_removed{group=g,unit=b,tick=5}
    end
  end
  assert(table_size(s.marked)==256)
  -- The 4 budgeted visits go to the first marked waves: 256 distinct waves.
  assert(waves.poll(15,{})==256,'the marked waves were not all settled')
  assert(scans==4,'a slot scanned '..scans..' waves')
  wave_notes.observe=observe
end
print('PASS a slot scans at most 4 waves however many are marked')

-- Stale: finished without a command, or 3,600 ticks without a completed
-- order; only a completion resets the count, so a stuck wave polled in every
-- 15-tick slot is released at its second verdict. A stale walk home ends in
-- place as home_unreachable.
do
  local s=fresh()
  local g=group(30)
  local wave=waves.register(g,1,0)
  wave.phase='dispatched'
  wave.steps={walk(-60),walk(-120),walk(-180),walk(-240)}
  waves.advance(wave,0)
  rawset(g,'state',defines.group_state.finished)
  g.command=nil
  waves.poll(15,{})
  assert(wave.stale==1 and wave.step==2 and g.command.destination.x==-120,'a finished group without a command was not stale')
  rawset(g,'state',defines.group_state.moving)
  complete(g,'success',20)
  assert(wave.stale==0 and wave.step==3,'a completion did not reset the stale count')
  local seen={}
  for tick=30,15000,15 do
    local step,phase=wave.step,wave.phase
    waves.poll(tick,{})
    if wave.step~=step or wave.phase~=phase then seen[#seen+1]=tick..':'..wave.phase..':'..wave.step end
    if not s.records[30] then break end
  end
  local trace=table.concat(seen,' ')
  assert(trace=='3630:dispatched:4 7230:home:1 10830:released:1',trace)
  assert(s.released.stale==1 and s.released.home_unreachable==1 and not g.valid and g.destroyed==1,
    'a stuck wave was not released as stale and dissolved after its stale walk home')
  s=fresh()
  g=group(31)
  wave=waves.register(g,nil,0)
  wave.steps={walk(-60),walk(-120),walk(-180)}
  waves.advance(wave,0)
  for tick=15,8000,15 do waves.poll(tick,{}) end
  assert(not g.valid and s.released.stale==1 and s.released.home_unreachable==1 and not s.records[31],
    'a stale wave without a home was not dissolved in place')
end
print('PASS a wave stale twice in a row is released')

-- A completion before the first step (the group's own vanilla order) gets
-- exactly one order and no script error: the failed order cannot be re-issued,
-- so the wave walks home.
do
  fresh()
  local g=group(32)
  waves.register(g,1,0)
  complete(g,'fail',10)
  assert(g.command.type==defines.command.stop and g.command.ticks_to_wait==60)
  local orders=g.orders
  complete(g,'success',70)
  assert(g.orders==orders+1 and g.command.type==defines.command.go_to_location and g.command.destination.x==53,
    'a failed order with no step of its own was not followed by the walk home')
end
print('PASS a failed order before the first step sends the wave home')

-- Release: the walk home, destroy() on its completion; in place with no
-- living member nest or after two failed walks home.
do
  local s=fresh()
  local g=group(40)
  local wave=waves.register(g,1,0)
  waves.release(wave,'stale')
  assert(wave.phase=='home' and g.command.type==defines.command.go_to_location)
  assert(g.command.destination.x==53 and g.command.destination.y==0,'the walk home missed the home tile')
  assert(g.command.distraction==defines.distraction.none,'a released wave fights on its way home')
  complete(g,'success',500)
  assert(not g.valid and g.destroyed==1 and not s.records[40] and s.released.stale==1,'the arrival did not dissolve the wave')
  fresh()
  nest.active=false
  g=group(41)
  wave=waves.register(g,1,0)
  waves.release(wave,'stale')
  assert(not g.valid and waves.state().released.home_unreachable==1,'a wave without a living nest was not dissolved')
  s=fresh()
  g=group(42)
  wave=waves.register(g,1,0)
  waves.release(wave,'stale')
  complete(g,'fail',100)
  assert(g.valid and g.command.type==defines.command.stop and g.command.ticks_to_wait==60)
  complete(g,'success',160)
  assert(g.command.type==defines.command.go_to_location,'the failed walk home was not given again')
  complete(g,'fail',400)
  assert(not g.valid and s.released.home_unreachable==1 and not s.records[42],'two failed walks home did not dissolve')
end
print('PASS a released wave walks home and dissolves there, or in place when home is out of reach')

-- A walk home under way for 3,600 ticks goes on while the wave came at least 16
-- tiles nearer to its home since the last verdict; else its home is out of reach.
do
  local s=fresh()
  local g=group(44)
  rawset(g,'position',{x=153,y=0})
  local wave=waves.register(g,1,0)
  waves.release(wave,'stale')
  local function waits(to,tick)
    rawset(g,'position',{x=to,y=0})
    for t=tick-3585,tick,15 do waves.poll(t,{}) end
  end
  waits(137,3600)
  local orders=g.orders
  assert(s.records[44] and orders==2 and g.command.destination.x==53,'a wave on its way home was dissolved, or not sent on')
  waits(121,7200)
  assert(s.records[44] and g.orders==3 and s.released.home_unreachable==nil,'a wave that came nearer again was dissolved')
  waits(106,10800)
  assert(not g.valid and s.released.home_unreachable==1,'a wave that came no nearer still walks')
end
print('PASS a slow walk home goes on while it comes nearer')

-- Nearer counts from the last completed leg: a wave stuck after one has gained
-- nothing since.
do
  local s=fresh()
  local g=group(45)
  rawset(g,'position',{x=753,y=0})
  local wave=waves.register(g,1,0)
  waves.release(wave,'stale')
  assert(#wave.steps==3,'the way home is not three legs')
  rawset(g,'position',{x=500,y=0})
  complete(g,'success',2000)
  for t=2010,5595,15 do waves.poll(t,{}) end
  assert(s.records[45] and wave.step==2)
  waves.poll(5610,{})
  assert(not g.valid and s.released.home_unreachable==1,'a wave stuck since its last leg still walks')
end
print('PASS a walk home that came no nearer since its last leg ends')

-- The engine, or a script of another mod, deletes the group of a living wave (ruling
-- T37-14). The engine reports the order as failed for a group that is invalid by then;
-- a script that destroys it reports nothing of the order, and every member as removed
-- from a group that is gone on 2.0, nothing on 2.1. The members form a new group under
-- the same record, and go on with the order they had.
local made
surface.create_unit_group=function(q)
  registered=registered+1
  local g=group(10000+registered,{})
  g.start_moving=function() assert(g.command,'a new group started without an order') g.started=(g.started or 0)+1 end
  g.add_member=function(u)
    assert(not u.commandable.parent_group,'a unit was taken out of another group')
    u.commandable.parent_group=g
    g.list[#g.list+1]=u
    waves.unit_added{group=g,unit=u}
  end
  assert(q.force==enemy and q.position)
  made[#made+1]=g
  return g
end
do
  local losses=0
  wave_notes.file_loss=function(...) losses=losses+1 return file_loss(...) end
  local function sent(id)
    local s=fresh()
    storage.fed_cycle=nil
    losses,made=0,{}
    local units={unit(),unit(),unit()}
    local g=group(id,units)
    local wave=waves.register(g,1,0)
    wave.phase,wave.target,wave.dispatch_slots='dispatched',{kind='sector',goal=at(-300)},3
    wave.steps={walk(-60),walk(-120),walk(-300)}
    waves.advance(wave,0)
    complete(g,'success',10)
    assert(wave.step==2)
    return s,wave,g,units
  end
  local function gone(g,units,how)
    rawset(g,'valid',false)
    for _,u in ipairs(units) do
      u.commandable.parent_group=nil
      if how=='script 2.0' then waves.unit_removed{group=g,unit=u,tick=20} end
    end
    if how=='engine' then
      assert(waves.on_command_completed{unit_number=43,result=R.fail,tick=20,was_distracted=false}==true,'the order of the lost group is nobody\'s')
      assert(#made==1,'the members waited for a check')
    end
  end
  for _,how in ipairs{'engine','script 2.0','script 2.1'} do
    local s,wave,g,units=sent(43)
    local first=wave.registration
    local own=wave_notes.of(wave)
    gone(g,units,how)
    waves.poll(30,{})
    local new=made[1]
    assert(#made==1 and s.records[43]==wave and wave.group==new,how..': the living wave has no new group')
    for i,u in ipairs(units) do assert(new.list[i]==u,how..': the members join in no order') end
    assert(#new.list==3 and wave.slots==3 and table_size(wave.members)==3,how..': the wave lost living members')
    assert(wave.phase=='dispatched' and wave.step==2 and wave.dispatch_slots==3 and wave.target.goal.x==-300 and wave_notes.of(wave)==own,
      how..': the wave lost what it was doing')
    assert(new.orders==1 and new.started==1 and new.command.destination.x==-120,how..': the new group did not get the order once')
    -- The engine reports the old group late; the wave is the new one's.
    waves.on_destroyed{registration_number=first,useful_id=43,tick=60}
    assert(not s.marked[43] and s.registrations[wave.registration]==43 and waves.is_wave(new),how)
    assert(complete(new,'success',100) and wave.step==3 and new.command.destination.x==-300,how..': the wave does not go on')
    assert(waves.status().cycle.outcomes.done==nil and losses==0)
    -- A death in the new group is one of the wave.
    waves.entity_died{entity=units[1],tick=110}
    assert(wave.slots==2 and s.marked[43],how..': the wave does not count a death any more')
  end

  -- Only what still lives and stands in no other group: the rest is not its own any more.
  do
    local s,wave,g,units=sent(43)
    gone(g,units)
    units[1].valid=false
    units[2].commandable.parent_group=group(99,{})
    waves.poll(30,{})
    assert(wave.group==made[1] and #made[1].list==1 and wave.slots==1 and not wave.members[units[2].unit_number])
    s,wave,g,units=sent(43)
    gone(g,units)
    local other=group(99,{})
    for _,u in ipairs(units) do u.commandable.parent_group=other end
    waves.poll(30,{})
    assert(#made==0 and not s.records[43] and waves.status().cycle.outcomes.done==1 and losses==0,
      'a wave whose members live in other groups is not at its end')
    s,wave,g,units=sent(43)
    gone(g,units)
    for _,u in ipairs(units) do u.valid=false end
    waves.poll(30,{})
    assert(#made==0 and not s.records[43] and waves.status().cycle.outcomes.destroyed==1 and losses==1,
      'a wave without a living member is not dead')
  end

  -- With many waves the next slot finds it, whichever waves it visits.
  do
    local s,wave,g,units=sent(43)
    for i=1,10 do waves.register(group(i),1,0) end
    s.cursor=0
    gone(g,units)
    waves.poll(30,{})
    assert(wave.group==made[1],'the lost group waits for its turn')
  end

  -- A wave that waits for the re-issue of its order waits on.
  do
    local _,wave,g,units=sent(43)
    complete(g,'fail',20)
    gone(g,units)
    waves.poll(45,{})
    assert(made[1].command.type==defines.command.stop and made[1].command.ticks_to_wait==35,'the wait began anew')
    complete(made[1],'success',80)
    assert(made[1].command.destination.x==-120 and made[1].orders==2)
  end

  -- The second time within 600 ticks the wave walks home, and one on its way home is
  -- dissolved in place; later it goes on again.
  do
    local s,wave,g,units=sent(43)
    gone(g,units)
    waves.poll(30,{})
    gone(made[1],units)
    waves.poll(630,{})
    assert(#made==2 and wave.phase=='dispatched' and made[2].command.destination.x==-120,'600 ticks later the wave did not go on')
    assert(table_size(s.groups)==1 and s.groups[made[2].unique_id]==43,'the index kept a group that is gone')
    gone(made[2],units)
    waves.poll(1215,{})
    assert(#made==3 and wave.phase=='home' and s.released.group_lost==1 and made[3].command.distraction==defines.distraction.none
      and made[3].started==1 and made[3].orders==1,'the second lost group did not send the wave home')
    gone(made[3],units)
    waves.poll(1800,{})
    assert(not s.records[43] and not made[4].valid and s.released.home_unreachable==1 and losses==1
      and not made[4].started,'a wave that lost its group again on its way home was not dissolved')
    for _,u in ipairs(units) do assert(u.valid and not u.commandable.parent_group) end
  end
  wave_notes.file_loss=file_loss
end
print('PASS a living wave whose group is deleted goes on in a new one, once in 600 ticks')

-- A wave below 1 slot dissolves in place; its units are never killed.
do
  local s=fresh()
  local small=unit('fed-swarm-biter-1')
  local g=group(60,{small,unit()})
  local wave=waves.register(g,1,0)
  waves.advance(wave,0)
  rawset(g,'list',{small})
  waves.unit_removed{group=g,unit={unit_number=small.unit_number+1,name='small-biter'},tick=5}
  waves.poll(15,{})
  assert(not g.valid and g.destroyed==1 and not s.records[60] and s.released.small==1,'a wave under 1 slot stayed')
  assert(small.valid,'a member was killed')
end
print('PASS a wave under 1 slot dissolves in place')

-- Bound: with 256 records a new group is still registered, and the oldest
-- dispatched wave is released when its current order completes.
do
  local s=fresh()
  local oldest
  for i=1,256 do
    local g=group(1000+i)
    local wave=waves.register(g,1,300-i)
    wave.phase=i<=250 and 'dispatched' or 'holding'
    wave.steps={walk(-60),walk(-120)}
    waves.advance(wave,0)
    if i==250 then oldest=wave end
  end
  local newest=waves.register(group(2000),1,400)
  assert(s.records[2000]==newest and table_size(s.records)==257,'the 257th group was not registered')
  assert(oldest.release_due=='bound','the oldest dispatched wave was not chosen')
  for id,wave in pairs(s.records) do assert(wave==oldest or not wave.release_due,'wave '..id..' was chosen too') end
  assert(oldest.group.command.destination.x==-60,'the bound cut the current order short')
  complete(oldest.group,'success',500)
  assert(oldest.phase=='home' and s.released.bound==1 and oldest.group.command.destination.x==53)
end
print('PASS above 256 records the oldest dispatched wave is released when its order completes')

-- The bound always holds: with no wave sent at a target, the oldest wave in
-- any phase is released when its current order completes.
do
  local s=fresh()
  local oldest
  for i=1,256 do
    local wave=waves.register(group(3000+i),1,300-i)
    wave.phase='holding'
    wave.hold_deadline=99999
    wave.steps={{type='stop',ticks=600},walk(-60)}
    waves.advance(wave,0)
    if i==256 then oldest=wave end
  end
  waves.register(group(4000),1,400)
  assert(oldest.release_due=='bound','with no dispatched wave the bound released nothing')
  for id,wave in pairs(s.records) do assert(wave==oldest or not wave.release_due,'wave '..id..' was chosen too') end
  complete(oldest.group,'success',500)
  assert(oldest.phase=='home' and s.released.bound==1)
end
print('PASS above 256 records the oldest wave of any phase goes when no wave is dispatched')

-- The bound never picks a wave already walking home: a released wave would
-- otherwise be sent home twice.
do
  local s=fresh()
  local walking,next_oldest
  for i=1,256 do
    local wave=waves.register(group(5000+i),1,300-i)
    wave.phase='holding'
    wave.hold_deadline=99999
    wave.steps={{type='stop',ticks=600},walk(-60)}
    waves.advance(wave,0)
    if i==256 then walking=wave end
    if i==255 then next_oldest=wave end
  end
  waves.release(walking,'stale')
  assert(walking.phase=='home')
  waves.register(group(6000),1,400)
  assert(not walking.release_due and next_oldest.release_due=='bound','the bound chose a wave walking home')
  complete(walking.group,'fail',500)
  complete(walking.group,'success',560)
  assert(walking.group.command.type==defines.command.go_to_location and s.released.stale==1 and not s.released.bound)
end
print('PASS the bound skips a wave already walking home')

-- Switches under load (Review Focus 1): the map switched off, reference mode
-- or peaceful mode dissolves every wave in place in that tick; no group stays
-- on stop and no unit is killed.
do
  local options={enabled=true,recruitment='free-units',reference=false}
  for _,case in ipairs{
    {reason='disabled',set=function() options.enabled=false end},
    {reason='reference',set=function() options.reference=true end},
    {reason='peaceful',set=function() surface.peaceful_mode=true end}} do
    local s=fresh()
    options.enabled,options.reference=true,false
    local groups,units={},{}
    for i,phase in ipairs{'holding','dispatched','breach','home','staging'} do
      local u=unit()
      units[i]=u
      groups[i]=group(70+i,{u})
      local wave=waves.register(groups[i],1,0)
      wave.phase=phase
      wave.hold_deadline=phase=='holding' and 3000 or nil
      wave.steps=phase=='holding' and {{type='stop',ticks=600}} or {walk(-60)}
      waves.advance(wave,0)
    end
    complete(groups[2],'fail',100)
    assert(groups[2].command.type==defines.command.stop,'no wave waited for a re-issue')
    assert(waves.switch(options)==true and table_size(s.records)==5,'an enabled map dissolved waves')
    case.set()
    assert(waves.switch(options)==false,case.reason..': the Director still commands waves')
    assert(next(s.records)==nil and s.released[case.reason]==5,case.reason..': not every wave was dissolved')
    for i,g in ipairs(groups) do
      assert(not g.valid and g.destroyed==1 and not g.command,case.reason..': a group stayed')
      assert(units[i].valid,case.reason..': a unit was killed')
    end
  end
end
print('PASS switching the map off, reference mode or peaceful mode dissolves every wave in that tick')

-- Decisions due: a holding wave goes at its hold deadline, also when another is still on
-- its way to it.
do
  fresh()
  order.coming=function() return true end
  local g=group(80)
  local wave=waves.register(g,1,0)
  wave.phase,wave.hold_deadline='holding',1800
  wave.steps={{type='stop',ticks=600},walk(-90)}
  waves.advance(wave,0)
  waves.decide(1740,{})
  assert(wave.phase=='holding' and g.command.type==defines.command.stop)
  waves.decide(1800,{})
  assert(wave.phase=='dispatched' and wave.step==2 and g.command.destination.x==-90,'the hold outlived its deadline')
  local status=waves.status()
  assert(status.commanded==1 and status.holding==0 and status.engaged==0 and status.breaches==0)
end
print('PASS a holding wave goes at its hold deadline')

-- A compound step is one set_command with return_last.
do
  fresh()
  local g=group(90)
  local wave=waves.register(g,1,0)
  wave.steps={{type='compound',commands={walk(-40),{type='attack_area',destination=at(-100),radius=16,distraction='by_enemy'}}}}
  waves.advance(wave,0)
  local c=g.command
  assert(g.orders==1 and c.type==defines.command.compound and c.structure_type==defines.compound_command.return_last)
  assert(#c.commands==2 and c.commands[1].type==defines.command.go_to_location and c.commands[2].type==defines.command.attack_area)
  assert(wave.command_point.x==-100,'a compound order is not named by its last step')
end
print('PASS a compound step is issued as one return_last command')
