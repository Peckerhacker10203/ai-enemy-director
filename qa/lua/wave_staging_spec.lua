-- Staging, hold, dispatch, merge, split and regroup (spec 5.2.4, 5.2.5,
-- 5.2.7, 5.2.9 default), with the Review Focus cases owned here.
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
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={['fed-roles']={data={units={['fed-tank-biter-3']={slots=10},['fed-swarm-biter-1']={slots=0.5}}}}}

local function dist(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
-- Water where the case says; the standable search finds land within 8
-- tiles or nothing.
local water=function() return false end
f.map.entity_prototype_collides=function(_,p) return water(p) end
f.map.find_non_colliding_position=function(_,p,radius)
  if not water(p) then return {x=p.x,y=p.y} end
  for r=1,radius do
    for _,d in ipairs{{r,0},{-r,0},{0,r},{0,-r}} do
      local q={x=p.x+d[1],y=p.y+d[2]}
      if not water(q) then return q end
    end
  end
end

local waves=require('campaign.waves')
local staging=require('campaign.wave_staging')
local orders=require('campaign.wave_orders')
local engagements=require('field.engagements')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local notes=require('campaign.wave_notes')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- Vanilla groups; every command is logged, add_member moves a unit as the
-- engine does, destroy() only unlinks.
local next_group=700
local destroyed=0
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) assert(g.valid,'a command for an invalid group') g.command=c g.log[#g.log+1]=c end
  g.destroy=function()
    for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
    g.valid,g.members=false,{}
    destroyed=destroyed+1
  end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    if old then
      for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function units(x,y,count,name)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x,y,f.enemy)
    u.commandable={}
    u.die=function() error('the Director killed a unit') end
    list[i]=u
  end
  return list
end
local function vanilla(x,y,count,name) return group_of(units(x,y,count,name),x,y) end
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
  local was_valid=g.valid
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result[result or 'success'],tick=tick}
  -- Binding rule: one next order in the same event, or the group unlinked.
  assert(not was_valid or not g.valid or (#g.log==before+1 and g.command),'a completion did not give exactly one order')
end
-- The group walked its order: it stands at the destination and reports.
local function arrive(g,tick)
  local c=g.command
  if c.type==defines.command.compound then c=c.commands[#c.commands] end
  if c.destination then move(g,c.destination) end
  complete(g,tick)
end
local function card(id,x,y,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 0,purpose_rank=1}
end
local function gun(id,x,y,reach) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=reach or 18,seen=0} end
local function book(cards,defenses)
  base.book.cards,base.book.defenses,base.book.deaths,base.book.weak_points=cards,defenses or {},{},nil
end
local function difficulty(name) settings.global['fed-difficulty'].value=name end
local function reset()
  waves.dissolve_all('disabled')
  water=function() return false end
  difficulty('medium')
  game.map_settings.unit_group.max_unit_group_size=200
end
local function rules() return require('campaign.wave_budget').rules(require('campaign.map_rules').get()) end
local function never_on_water(g)
  for _,c in ipairs(g.log) do
    for _,x in ipairs(c.commands or {c}) do
      if x.destination then assert(not water(x.destination),'a wave was ordered onto water') end
    end
  end
end

-- Target size and hold deadline (5.2.4); the hold strategy is long on both
-- engines.
do
  local medium,nightmare={difficulty='medium'},{difficulty='nightmare'}
  assert(waves.target_slots(medium,0)==12 and waves.target_slots(medium,1)==48)
  game.map_settings.unit_group.max_unit_group_size=50
  assert(waves.target_slots(nightmare,1)==50,'the target size ignored max_unit_group_size')
  game.map_settings.unit_group.max_unit_group_size=200
  assert(waves.target_slots(nightmare,1)==80)
  for name,ticks in pairs{easy=1800,medium=3600,hard=5400,nightmare=7200} do
    assert(waves.hold_deadline({difficulty=name},100)==100+ticks,name..' hold deadline')
  end
end
print('PASS target size and hold deadline by difficulty')

-- Staging lies outside reach + 12 of every seen turret, nearest the goal.
-- Flanks are rotated 60 degrees around the goal and exist only on standable
-- ground and when less exposed than the direct approach.
do
  local seen={gun(1,180,0),gun(2,100,0)}
  local p=staging.point(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(p and math.abs(p.x-150)<1e-6 and p.y==0,'the staging point is not the nearest clear point to the goal')
  for _,t in ipairs(seen) do assert(dist(p,t.position)>=t.reach+12-1e-6,'the staging point lies inside reach + 12') end
  local c=staging.corridors(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(c.direct.exposure==2 and c.left and c.right and c.left.exposure==1 and c.right.exposure==1,'flanks missing')
  assert(math.abs(c.left.staging.x-175)<1e-6 and math.abs(c.left.staging.y+50*math.sin(math.rad(60)))<1e-6)
  water=function(q) return dist(q,c.left.staging)<12 end
  local wet=staging.corridors(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(wet.direct and not wet.left and wet.right,'a flank on water was kept')
  water=function() return false end
  -- Ground in an ungenerated chunk is no staging point: the search steps
  -- back along the line, past both turrets' reach + 12, into the generated chunk.
  f.map.is_chunk_generated=function(c) return not (c.x==4 and c.y==0) end
  local back=staging.point(s,base.id,{x=200,y=0},'small-biter',seen)
  assert(back and back.x==70 and back.y==0,'a staging point in an ungenerated chunk')
  f.map.is_chunk_generated=function() return true end
  -- Without the turret on the direct line the flanks are no less exposed.
  local plain=staging.corridors(s,base.id,{x=200,y=0},'small-biter',{seen[1]})
  assert(plain.direct and not plain.left and not plain.right,'a flank as exposed as direct was kept')
end
print('PASS staging outside reach + 12; flanks only on standable ground and less exposed')

-- A wave walks to its staging point, holds there below target size with a
-- stop of 600 ticks renewed in every completion until its deadline, then
-- goes with its default plan (5.2.14): the seen turret covers the goal, so
-- the wave walks to the staging point (by_damage, 8), kills the turret
-- (attack, distraction none), then attacks the goal (attack_area, 16,
-- by_enemy).
do
  reset()
  book({card(31,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.phase=='staging' and g.command.type==defines.command.go_to_location and g.command.destination.x==150)
  arrive(g,300)
  -- It fights back only: by_enemy its members leave for a turret they see 30
  -- tiles off, the distance a wave may hold at (engine-calls, holds).
  assert(wave.phase=='holding' and g.command.type==defines.command.stop and g.command.ticks_to_wait==600
    and g.command.distraction==defines.distraction.by_damage)
  for tick=900,3500,600 do
    complete(g,tick)
    assert(wave.phase=='holding' and g.command.type==defines.command.stop and g.command.ticks_to_wait<=600,'the hold was not renewed')
  end
  complete(g,3600)
  local walk=g.command
  assert(wave.phase=='dispatched' and wave.dispatch_slots==3,'the wave did not go at its deadline with what it has')
  assert(walk.type==defines.command.go_to_location and walk.destination.x==150 and walk.radius==8
    and walk.distraction==defines.distraction.by_damage)
  local kill,strike=wave.steps[wave.step+1],wave.steps[wave.step+2]
  assert(kill.type=='attack' and kill.target_id==1 and kill.distraction=='none','the covering turret is not attacked first')
  assert(strike.type=='attack_area' and strike.destination.x==200 and strike.radius==16 and strike.distraction=='by_enemy')
  -- A wave that reaches its staging point after its deadline goes at once.
  local late=vanilla(5,0,3)
  local tardy=gathered(late,0)
  arrive(late,3700)
  assert(tardy.phase=='dispatched' and late.command.type==defines.command.go_to_location,'a wave past its deadline held')
  -- The poll's decision at the deadline goes the same way.
  local h=vanilla(5,0,3)
  local held=gathered(h,0)
  arrive(h,300)
  waves.decide(3540,rules())
  assert(held.phase=='holding')
  waves.decide(3600,rules())
  assert(held.phase=='dispatched' and h.command.type==defines.command.go_to_location,'decide did not send the wave at its deadline')
end
print('PASS a wave holds at staging until its deadline and goes with its default plan')

-- A walk is cut into legs the wave walks in at most 3,000 ticks at its
-- group pace, so no order outlives the 3,600-tick stale window.
do
  reset()
  book({card(32,900,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  local pace=0.2*0.5
  assert(#wave.steps==3,'a 900-tile walk was not cut into three legs')
  local from=g.position
  for i,step in ipairs(wave.steps) do
    assert(dist(from,step.destination)/pace<=3000+1e-6,'a leg takes longer than 3,000 ticks')
    from=step.destination
    if i<#wave.steps then arrive(g,i*3000) end
  end
  assert(wave.phase=='staging' and g.command.destination.x==900)
end
print('PASS every walk is cut into legs of at most 3,000 ticks')

-- A unit of another mod that cannot move makes its group's walk one leg.
do
  reset()
  book({card(32,900,0)})
  local g=vanilla(5,0,3)
  local u=g.members[2]
  u.prototype=setmetatable({speed=0},{__index=u.prototype})
  debug.sethook(function() error('the walk of a group that cannot move is cut without end') end,'',1e7)
  local wave=gathered(g,0)
  debug.sethook()
  assert(wave.phase=='staging' and #wave.steps==1)
end
print('PASS a group that cannot move gets one leg')

-- Two waves of one base for the same sector: the smaller merges into the
-- larger at the staging point by unit number; the donor is unlinked, never
-- killed; the merged wave keeps the earlier deadline. The merged wave at
-- target size goes at once.
do
  reset()
  book({card(33,200,0)})
  local big=vanilla(5,0,5)
  local host=gathered(big,1000)
  arrive(big,1100)
  assert(host.phase=='holding')
  local small=vanilla(5,0,3)
  local donor=gathered(small,0)
  assert(donor.staging.x==host.staging.x and donor.target==host.target,'the second wave did not share the staging point')
  local moved_units={}
  for _,u in ipairs(small.members) do moved_units[#moved_units+1]=u.unit_number end
  local before=destroyed
  arrive(small,1200)
  assert(not small.valid and destroyed==before+1 and not waves.state().records[donor.id] and donor.phase=='merged',
    'the donor was not unlinked')
  assert(host.slots==8 and #big.members==8,'the host did not take the donor units')
  for i=1,3 do
    assert(big.members[5+i].unit_number==moved_units[i],'the units did not move by unit number')
    assert(host.members[moved_units[i]]==big.members[5+i],'the host does not track a unit it took')
  end
  assert(host.hold_from==0 and host.hold_deadline==3600,'the merged wave did not keep the earlier deadline')
  assert(host.phase=='holding' and big.command.type==defines.command.stop)
  -- A larger arrival takes the holding wave in.
  local third=vanilla(5,0,9)
  local larger=gathered(third,1300)
  arrive(third,1400)
  assert(not big.valid and larger.slots==17 and larger.phase=='dispatched' and third.command.type==defines.command.compound,
    'the larger arrival did not take the holder in and go at target size')
end
print('PASS the smaller wave merges into the larger at staging and keeps the earlier deadline')

-- A wave above 150 slots splits into two groups with the same target; the
-- second's first step follows 60 ticks later.
do
  reset()
  book({card(34,200,0)})
  local g=vanilla(5,0,16,'fed-tank-biter-3')
  local wave=gathered(g,0)
  arrive(g,100)
  local second
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
    local w=waves.state().records[id]
    if w~=wave then second=w end
  end
  assert(wave.phase=='dispatched' and second and second.target==wave.target,'the 160-slot wave did not split')
  assert(second.aim==wave.target,'the second group does not know the target the wave came for')
  assert(wave.slots==80 and second.slots==80 and wave.dispatch_slots==80 and second.dispatch_slots==80)
  assert(second.mix=='nests' and second.mix==wave.mix,'the second group does not carry the mix of the wave')
  assert(g.command.type==defines.command.compound)
  local c=second.group.command
  assert(c.type==defines.command.stop and c.ticks_to_wait==60,'the second group did not wait 60 ticks')
  second.group.command=nil
  game.tick=160
  waves.on_command_completed{unit_number=second.id,result=defines.behavior_result.success,tick=160}
  assert(second.group.command.type==defines.command.compound)
end
print('PASS a wave above 150 slots splits; the second group follows 60 ticks later')

-- Merges and clutches may bring small units together: more units than
-- max_unit_group_size split as well, whatever their slots.
do
  for count,split in pairs{[200]=false,[202]=true} do
    reset()
    book({card(34,200,0)})
    local g=vanilla(5,0,count,'fed-swarm-biter-1')
    local wave=gathered(g,0)
    arrive(g,100)
    assert(wave.phase=='dispatched' and table_size(waves.state().records)==(split and 2 or 1),count..' units of half a slot')
    assert(#g.members==(split and 101 or 200),'the wave leaves with '..#g.members..' of '..count..' units')
  end
end
print('PASS a wave of more units than max_unit_group_size splits')

-- A wave that learns at its staging point of a standing turret whose reach
-- covers the point stages again by the same rule, without fighting, at most
-- twice per target; then it goes (ruling N-3). Its hold is not renewed.
do
  local function staged(count)
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    local g=vanilla(5,0,count or 3)
    local wave=gathered(g,0)
    arrive(g,100)
    assert(wave.phase=='holding' and wave.staging.x==150)
    return wave,g
  end
  -- The new staging point is the nearest to the goal 30 tiles from both guns.
  local function moved(wave,g,x,what)
    local c=g.command
    assert(wave.phase=='staging' and wave.staging.x==x and c.type==defines.command.go_to_location
      and c.distraction==defines.distraction.none,what..': the wave did not stage again')
  end
  local function learn(id,x) base.book.defenses[#base.book.defenses+1]=gun(id,x,10) end
  local wave,g=staged()
  learn(2,123)
  waves.decide(160,rules())
  assert(wave.phase=='holding','a turret that does not reach the staging point moved the wave')
  base.book.defenses[2]=nil
  learn(2,150)
  base.book.defenses[2].destroyed=150
  waves.decide(220,rules())
  assert(wave.phase=='holding','a turret that fell moved the wave')
  -- From its base's book, at the minute.
  base.book.defenses[2].destroyed=nil
  local before=#g.log
  waves.decide(280,rules())
  moved(wave,g,121,'book')
  assert(#g.log==before+1,'staging again gave more than one order')
  arrive(g,400)
  assert(wave.phase=='holding' and wave.hold_deadline==3600 and g.command.type==defines.command.stop,'the wave does not hold again')
  -- As its hold is renewed, in that completion.
  learn(3,121)
  complete(g,1000)
  moved(wave,g,92,'completion')
  arrive(g,1100)
  assert(wave.phase=='holding')
  -- The third time it goes with what it has.
  learn(4,92)
  complete(g,1700)
  assert(wave.phase=='dispatched' and wave.dispatch_slots==3,'the wave staged a third time for its target')
  -- What its own members see counts as well, as it arrives there.
  wave,g=staged()
  local front=f.entity('ammo-turret','gun-turret',180,0,f.player)
  front.prototype={is_building=true,attack_parameters={range=18}}
  base.book.defenses[1]=gun(front.unit_number,180,0)
  local tower=f.entity('ammo-turret','gun-turret',150,10,f.player)
  tower.prototype={is_building=true,attack_parameters={range=18}}
  waves.poll(150,{})
  assert(#notes.of(wave).defenses>0,'the wave does not see the turret')
  complete(g,700)
  assert(wave.phase=='staging' and wave.staging.x<130,'a turret its members saw did not move the wave')
  front.valid,tower.valid=false,false
  -- Another target counts anew.
  wave,g=staged()
  learn(2,150)
  waves.decide(160,rules())
  arrive(g,300)
  learn(3,121)
  waves.decide(360,rules())
  base.book.cards={card(39,0,200)}
  arrive(g,500)
  assert(wave.target.card.id==39 and wave.staging.y==200)
  arrive(g,700)
  base.book.defenses[4]=gun(4,10,200)
  waves.decide(780,rules())
  assert(wave.phase=='staging' and wave.staging.y<200,'the wave did not stage again for its new target')
  -- Past its deadline a wave goes; it does not move first.
  wave,g=staged()
  learn(2,150)
  complete(g,3600)
  assert(wave.phase=='dispatched','a wave at its deadline staged again')
  -- No ground for another staging point: the wave goes.
  wave,g=staged()
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='dispatched' and wave.target.card.id==38,'a wave without another staging point stays under fire')
  -- Ground only at the next candidate: the wave goes there, with no claim on
  -- its turns for the target it left.
  wave,g=staged()
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return (p.y>-40 or p.x>50) and dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.target.card.id==37 and wave.staging.y==-200 and wave.restaged==0,
    'the wave did not turn to the target it can stage for')
  -- A reserve moves as a reserve: it holds to its own deadline, then walks home.
  wave,g=staged()
  wave.reserve,wave.hold_from,wave.target_slots=true,2000,nil
  orders.hold(wave,{})
  learn(2,150)
  waves.decide(2060,rules())
  moved(wave,g,121,'reserve')
  arrive(g,2200)
  assert(wave.phase=='holding' and wave.reserve and not wave.target_slots and wave.hold_from==2000 and wave.hold_deadline==5600,
    'the reserve lost its hold')
  learn(3,121)
  waves.decide(2280,rules())
  arrive(g,2400)
  learn(4,92)
  waves.decide(2460,rules())
  assert(wave.phase=='home','the reserve did not go home')
  -- A wave on its way to the point comes to the new one, and the two merge.
  local lg
  wave,g=staged()
  lg=vanilla(5,0,2)
  local late=gathered(lg,150)
  assert(late.staging.x==150 and late.phase=='staging')
  learn(2,150)
  waves.decide(160,rules())
  moved(wave,g,121,'first')
  assert(late.staging.x==121 and late.phase=='staging' and lg.command.destination.x==121
    and lg.command.distraction==defines.distraction.by_damage,'the wave on its way was not sent to the new point')
  arrive(g,300)
  arrive(lg,400)
  assert(late.phase=='merged' and wave.slots==5 and wave.phase=='holding','the two did not merge at the new point')
  -- One on its way to another point keeps it, and a reserve on its way back
  -- comes without fighting.
  local from={x=160,y=0}
  wave,g=staged()
  lg=vanilla(5,0,2)
  late=gathered(lg,150)
  late.staging=from
  local orders_before=#lg.log
  learn(2,150)
  waves.decide(160,rules())
  assert(late.staging==from and #lg.log==orders_before,'a wave on its way to another point was sent elsewhere')
  wave,g=staged()
  lg=vanilla(5,0,2)
  late=gathered(lg,150)
  late.phase,late.arrival='regrouping','reserve'
  learn(2,150)
  waves.decide(160,rules())
  assert(late.staging.x==121 and late.phase=='regrouping' and late.arrival=='reserve'
    and lg.command.distraction==defines.distraction.none,'the reserve on its way back fights on the way to the new point')
end
print('PASS a wave under a turret it learned of stages again, at most twice, then goes')

-- The walk to a staging point the wave was moved to fails for good (ruling
-- N-3): it keeps what it has. It takes its decision where it stands and moves no
-- more for its target: it holds to its deadline, past it or in reach of a turret
-- it goes. The same for a wave that was on its way and sent to the new point, and
-- for one that found ground only at another target. A walk that fails on an
-- earlier leg goes on with the next one.
do
  local function learn(id,x) base.book.defenses[#base.book.defenses+1]=gun(id,x,10) end
  -- Three failures of the wave's walk with its group at x; returns the tick.
  local function lost(g,x,tick)
    move(g,{x=x,y=0})
    for i=1,3 do
      complete(g,tick,'fail')
      tick=tick+60
      if i<3 then
        complete(g,tick)
        assert(g.command.type~=defines.command.stop,'the failed order was not given again')
        tick=tick+60
      end
    end
    return tick
  end
  local function moving()
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    local g=vanilla(5,0,3)
    local wave=gathered(g,0)
    arrive(g,100)
    learn(2,150)
    waves.decide(160,rules())
    assert(wave.phase=='staging' and wave.staging.x==121)
    return wave,g
  end
  local function holds(wave,g,x,what)
    assert(wave.phase=='holding' and wave.staging.x==x and g.command.type==defines.command.stop,
      what..': the wave does not hold where it stands: '..wave.phase)
  end
  local wave,g=moving()
  local tick=lost(g,128,200)
  holds(wave,g,128,'in the open')
  assert(wave.target.card.id==38 and wave.hold_deadline==3600)
  complete(g,tick)
  waves.decide(tick+60,rules())
  holds(wave,g,128,'renewed')
  complete(g,3600)
  assert(wave.phase=='dispatched','the wave did not go at its deadline')
  -- From then on it is as any wave: its attack done, or failed for good, it goes
  -- home.
  wave.step=#wave.steps
  waves.advance(wave,3700)
  complete(g,4000)
  assert(wave.phase=='home','the wave did not go home after its attack: '..wave.phase)
  wave,g=moving()
  lost(g,128,200)
  complete(g,3600)
  wave.step=#wave.steps
  waves.advance(wave,3700)
  lost(g,200,4000)
  assert(wave.phase=='home','the wave did not go home after its failed attack: '..wave.phase)
  -- A turret that reaches it there: it has no point to move to.
  wave,g=moving()
  tick=lost(g,128,200)
  learn(3,128)
  complete(g,tick)
  assert(wave.phase=='dispatched','the wave moved again')
  wave,g=moving()
  lost(g,145,200)
  assert(wave.phase=='dispatched','the wave holds in reach of the turret it left')
  wave,g=moving()
  lost(g,128,3500)
  assert(wave.phase=='dispatched','the wave holds past its deadline')
  -- The failed leg is not the last.
  wave,g=moving()
  table.insert(wave.steps,1,{type='go_to',destination={x=140,y=0},radius=8,distraction='none'})
  waves.advance(wave,170)
  lost(g,145,200)
  assert(wave.phase=='staging' and g.command.destination.x==wave.steps[2].destination.x,'the wave gave up on its way')
  -- A reserve holds as a reserve.
  wave,g=moving()
  wave.reserve,wave.target_slots=true,nil
  lost(g,128,200)
  holds(wave,g,128,'reserve')
  assert(wave.reserve and not wave.target_slots)
  waves.decide(3660,rules())
  assert(wave.phase=='home','the reserve did not go home at its deadline')
  -- Sent to the new point on the way; on the way to its own it goes home.
  for _,sent in ipairs{true,false} do
    reset()
    book({card(38,200,0)},{gun(1,180,0)})
    g=vanilla(5,0,3)
    wave=gathered(g,0)
    arrive(g,100)
    local lg=vanilla(5,0,2)
    local late=gathered(lg,150)
    if sent then
      learn(2,150)
      waves.decide(160,rules())
    end
    lost(lg,60,200)
    if sent then holds(late,lg,60,'sent on its way') else assert(late.phase=='home') end
  end
  -- Ground only at another target.
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  g=vanilla(5,0,3)
  wave=gathered(g,0)
  arrive(g,100)
  learn(2,150)
  base.book.cards[2]=card(37,0,-200)
  water=function(p) return (p.y>-40 or p.x>50) and dist(p,{x=150,y=0})>2 end
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.target.card.id==37)
  water=function() return false end
  lost(g,100,200)
  holds(wave,g,100,'turned')
end
print('PASS a wave that does not reach the point it was moved to holds where it stands, or goes')

-- A wave comes to its staging point from a march on the turret's side, and the
-- engine ends its walk short of it. Where it stands in reach of a turret it
-- falls back to the point without fighting, its centre all the way.
do
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  move(g,{x=165,y=0})
  complete(g,100)
  local c=g.command
  assert(wave.phase=='staging' and wave.staging.x==150 and c.distraction==defines.distraction.none and c.destination.x<150,
    'the wave holds in reach of the turret')
  arrive(g,200)
  assert(wave.phase=='holding' and wave.staging.x==150 and wave.hold_deadline==3600)
  -- Outside the reach it stays where its walk ended.
  g=vanilla(5,0,3)
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  wave=gathered(g,0)
  move(g,{x=161,y=0})
  complete(g,100)
  assert(wave.phase=='holding','a wave out of reach fell back')
  -- A turret that reaches the point moves it, though it stands short of the point
  -- and out of reach.
  move(g,{x=130,y=0})
  base.book.defenses[2]=gun(2,150,17)
  waves.decide(160,rules())
  assert(wave.phase=='staging' and wave.staging.x<150,'the wave holds on at a point under a turret')
end
print('PASS a wave that stands in reach of a turret before its staging point falls back to it')

-- A turret learned of on the way: the wave moves as it arrives, and so does a
-- reserve that falls back.
for _,reserve in ipairs{false,true} do
  reset()
  book({card(38,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  if reserve then
    arrive(g,100)
    complete(g,3600)
    assert(wave.phase=='dispatched')
    orders.regroup(wave)
    waves.advance(wave,3700)
  end
  base.book.defenses[2]=gun(2,150,10)
  arrive(g,reserve and 3800 or 200)
  assert(wave.phase=='staging' and wave.staging.x==121 and (wave.reserve or false)==reserve,'the wave holds under the turret it learned of')
end
print('PASS a wave moves off as it arrives under a turret, a reserve too')

-- Regroup: half the dispatch slots lost within 1,200 ticks of the first
-- casualty sends the wave back to its staging point without fighting; it
-- holds there as a reserve and, with nobody holding there by its deadline,
-- walks home and delivers. Not in a breach push, not after 1,200 ticks.
do
  local function dispatched(count)
    reset()
    book({card(35,200,0)},{gun(1,180,0)})
    local g=vanilla(5,0,count)
    local wave=gathered(g,0)
    arrive(g,100)
    complete(g,3600)
    assert(wave.phase=='dispatched')
    move(g,{x=190,y=0})
    return wave,g
  end
  local function kill(wave,g,n,tick)
    for _=1,n do
      local u=table.remove(g.members)
      u.valid=false
      waves.entity_died{entity=u,damage_type={name='bullet'},tick=tick}
      u.commandable.parent_group=nil
    end
  end
  local wave,g=dispatched(6)
  kill(wave,g,1,4000)
  kill(wave,g,2,5100)
  waves.poll(5115,{})
  local c=g.command
  -- Three members stop 8 + 1.4 x sqrt(3) tiles before the destination.
  assert(wave.phase=='regrouping' and c.type==defines.command.go_to_location and c.distraction==defines.distraction.none
    and math.abs(c.destination.x-(150-8-1.4*math.sqrt(3)))<.01,'the wave did not regroup at its staging point')
  arrive(g,5400)
  assert(wave.phase=='holding' and wave.reserve and g.command.type==defines.command.stop,'the reserve did not hold')
  local own=notes.of(wave)
  waves.decide(5400+3600,rules())
  assert(wave.phase=='home' and g.command.type==defines.command.go_to_location and wave.dispatch_slots==6,
    'the reserve did not walk home')
  arrive(g,9500)
  assert(not g.valid,"the reserve did not end at home")
  assert(require('campaign.death_memory').count(s,base.id,contacts.sector({x=200,y=0}),9500)>0,'the reserve did not deliver')
  -- Too slow, or pushing a breach: no regroup.
  wave,g=dispatched(6)
  kill(wave,g,1,4000)
  kill(wave,g,2,5300)
  waves.poll(5310,{})
  assert(wave.phase=='dispatched','a loss after 1,200 ticks regrouped')
  wave,g=dispatched(6)
  kill(wave,g,1,4000)
  wave.phase='breach'
  kill(wave,g,2,4100)
  waves.poll(4105,{})
  assert(wave.phase=='breach','a breach push regrouped')
end
print('PASS heavy losses regroup the wave at staging as a reserve, which walks home at its deadline')

-- A wave falls back until its centre stands at the point, on a walk in legs too:
-- 700 tiles at 300 tiles a leg are three legs, and the last goes on past the
-- point by what the engine leaves out.
do
  reset()
  local wave=waves.register(vanilla(800,0,4),base.id,0)
  local steps=require('campaign.wave_orders').withdraw(wave,{x=100,y=0})
  assert(#steps==3 and math.abs(steps[3].destination.x-(100-8-1.4*2))<.01,'the last leg stops short of the point')
  for i,step in ipairs(steps) do
    assert(step.distraction=='none' and (i==3 or step.destination.x>300),'leg '..i..' is none of a fall back')
  end
end
print('PASS a wave falls back until its centre stands at the point')

-- Merge partner vanishes (Review Focus 2): the host turns invalid after 3 of
-- 7 units moved, so the donor keeps the other 4 and gets its next step; the
-- donor turns invalid mid-merge, so the host keeps what it took. A removed
-- member recounts the slots; an engine deleted completion re-issues our step
-- after the 60-tick wait; a command the engine put in place of ours is
-- replaced by ours in the same event.
do
  reset()
  book({card(36,200,0)})
  local hg=vanilla(5,0,8)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,7)
  local donor=gathered(dg,50)
  local add,moves=hg.add_member,0
  hg.add_member=function(u)
    add(u)
    moves=moves+1
    if moves==3 then hg.valid=false end
  end
  arrive(dg,200)
  assert(moves==3 and #dg.members==4 and donor.slots==4 and waves.state().records[donor.id],'the donor lost its other units')
  assert(not waves.state().records[host.id],'the invalid host kept its record')
  assert(dg.command.type==defines.command.stop and donor.phase=='holding','the donor got no next step')
  -- The donor turns invalid mid-merge.
  local bg=vanilla(5,0,9)
  local big=gathered(bg,60)
  moves=0
  local add2=bg.add_member
  bg.add_member=function(u)
    add2(u)
    moves=moves+1
    if moves==2 then dg.valid=false end
  end
  arrive(bg,300)
  assert(moves==2 and big.slots==11 and not waves.state().records[donor.id],'the host did not keep what it took')
  assert(bg.command.type==defines.command.stop and big.phase=='holding')
  -- A member leaves: the slots are recounted.
  local leaver=table.remove(bg.members)
  waves.unit_removed{group=bg,unit=leaver,tick=310}
  waves.poll(315,{})
  assert(big.slots==10,'a removed member was not recounted')
  -- An engine deleted completion re-issues the hold after the wait.
  complete(bg,400,'deleted')
  assert(bg.command.type==defines.command.stop and bg.command.ticks_to_wait<=60)
  complete(bg,460)
  assert(bg.command.type==defines.command.stop and bg.command.ticks_to_wait==600 and big.phase=='holding',
    'the deleted order was not re-issued')
  -- The engine replaced our order: the completion arrives while its command
  -- stands, and the wave takes its own order back in the same event.
  local orders_before=#bg.log
  bg.command={type=defines.command.wander}
  game.tick=500
  assert(waves.on_command_completed{unit_number=bg.unique_id,result=defines.behavior_result.deleted,tick=500})
  assert(#bg.log==orders_before+1 and bg.command.type==defines.command.stop,'the engine order was not replaced')
  -- Our own replaced order reports while our next one stands: ignored.
  assert(waves.on_command_completed{unit_number=bg.unique_id,result=defines.behavior_result.deleted,tick=501}==false)
end
print('PASS a merge partner vanishing leaves each wave what it holds; engine-replaced orders come back')

-- A holding wave whose group the engine deleted keeps its record until the next
-- check, which forms the group anew. Until then no other wave merges with it, before and after
-- on_object_destroyed, and the minute gives it no order past its deadline.
do
  for _,told in ipairs{false,true} do
    reset()
    book({card(39,200,0)})
    local lg=vanilla(5,0,3)
    local lost=gathered(lg,0)
    arrive(lg,100)
    local ng=vanilla(5,0,5)
    local wave=gathered(ng,110)
    assert(wave.staging.x==lost.staging.x and lost.phase=='holding')
    for _,u in ipairs(lg.members) do u.commandable.parent_group=nil end
    lg.valid=false
    if told then waves.on_destroyed{registration_number=lost.registration} end
    arrive(ng,200)
    assert(wave.phase=='holding' and wave.slots==5 and wave.hold_from==110 and lost.phase~='merged',
      'a wave merged with one whose group is gone')
    waves.decide(lost.hold_deadline,rules())
    assert(waves.state().records[lost.id]==lost and lost.phase=='holding','the minute sent a wave whose group is gone')
    waves.poll(lost.hold_deadline+15,{})
    assert(lost.group~=lg and lost.group.valid and lost.slots==3 and lost.phase=='holding','the check did not form the group anew')
    assert(lost.group.command.type==defines.command.stop and waves.state().records[wave.id]==wave)
  end
end
print('PASS no wave merges with one whose group is gone, and the minute gives that one no order')

-- Island goal (Review Focus 3): no standable staging point on any corridor:
-- the wave is released home (or dissolved without a base) and never ordered
-- onto water.
do
  reset()
  book({card(37,300,0)})
  water=function(p) return p.x>40 end
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.phase=='home' and waves.state().released.no_staging==1,'the island goal was not released')
  never_on_water(g)
  water=function() return false end
end
print('PASS an island goal releases the wave, never onto water')

-- A wave whose base fell has no line to stage on and attacks what it came for with
-- what it has: as it arrives at its staging point, as it finds its target on a trail
-- march, and at its deadline when its plan waits to merge.
for _,case in ipairs{'staging','march','merging'} do
  reset()
  waves.state().looked=nil
  book(case=='march' and {} or {card(37,200,0)})
  local trail=require('campaign.wave_trail')
  local begin,step=trail.begin,trail.step
  trail.begin=function(_,wave) wave.march={} return {position={x=30,y=0}} end
  trail.step=function() return {target={kind='trail',card=card(37,200,0),sector=contacts.sector{x=200,y=0},goal={x=200,y=0}}} end
  local g=vanilla(5,0,case=='merging' and 5 or 30)
  local wave=gathered(g,0)
  local function falls()
    bases.remove(s,home.unit_number)
    home.valid=false
  end
  if case~='merging' then falls() end
  arrive(g,900)
  if case=='merging' then
    -- It has learned of a turret since it planned.
    wave.merging,wave.planned=true,nil
    falls()
    waves.decide(wave.hold_deadline,rules())
  end
  local c=g.command
  assert(wave.phase=='dispatched' and wave.target.card.id==37 and c.type==defines.command.attack_area and c.destination.x==200
    and c.distraction==defines.distraction.by_enemy,case..': the wave of a fallen base does not attack')
  trail.begin,trail.step=begin,step
  -- Razed, it has no home to walk to.
  arrive(g,5000)
  assert(not g.valid and waves.state().released.home_unreachable,case)
  home.valid=true
  bases.migrate(s)
  base=bases.of(s,home)
end
-- While its base stands it walks home when no corridor is left.
do
  reset()
  book({card(37,200,0)})
  local decisions=require('campaign.wave_decisions')
  local at_staging,released=decisions.at_staging,waves.state().released.no_staging or 0
  decisions.at_staging=function() return {} end
  local g=vanilla(5,0,30)
  local wave=gathered(g,0)
  arrive(g,900)
  assert(wave.phase=='home' and waves.state().released.no_staging==released+1,'a wave without a corridor attacks while its base stands')
  decisions.at_staging=at_staging
end
print('PASS a wave whose base fell attacks its target')

-- Difficulty lowered while holding (Review Focus 1): Hard to Easy at tick
-- 2,000 for a wave adopted at 0: the new deadline 1,800 has passed, so the
-- wave goes at once, and its target size is Easy's.
do
  reset()
  difficulty('hard')
  book({card(38,200,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  assert(wave.target_slots==16 and wave.hold_deadline==5400)
  difficulty('easy')
  waves.decide(2000,rules())
  assert(wave.target_slots==8 and wave.hold_deadline==1800 and wave.phase=='dispatched',
    'a lowered difficulty did not send the wave past its new deadline')
  assert(g.command.type==defines.command.compound)
end
print('PASS a lowered difficulty recomputes size and deadline and sends a wave past its new deadline')

-- A trail wave whose card a poll visit delivered mid-leg goes at the base's
-- now witnessed target (T8 M1); a stale verdict on a marching wave scans
-- once (M2).
do
  reset()
  book({})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  assert(wave.march,'the wave did not march')
  local own=notes.of(wave)
  own.cards={card(39,60,0,10)}
  notes.deliver(s,wave,20)
  assert(#own.cards==0 and base.book.cards[1].id==39,'the delivery did not reach the book')
  arrive(g,100)
  assert(wave.march==nil and wave.phase=='staging' and wave.target.card.id==39,'the delivered card was not the target')
  -- M2: one scan per visit.
  reset()
  book({})
  local h=vanilla(5,0,3)
  local marcher=gathered(h,0)
  local intel=require('field.intelligence')
  local scan,scans=intel.wave_scan,0
  intel.wave_scan=function(...) scans=scans+1 return scan(...) end
  h.command=nil
  h.state=defines.group_state.finished
  waves.state().cursor=0
  waves.poll(15,{})
  intel.wave_scan=scan
  assert(marcher.stale==1 and scans==1,'a stale marching wave scanned '..scans..' times')
end
print('PASS a delivered card still becomes the marching wave\'s target; a stale march scans once')

-- A wave falling under 1 slot inside the call radius delivers before it
-- dissolves.
do
  reset()
  book({})
  local g=vanilla(5,0,1,'fed-swarm-biter-1')
  local wave=gathered(g,0)
  notes.of(wave).cards={card(40,70,0,5)}
  waves.state().marked[wave.id]=true
  waves.poll(15,{})
  assert(not g.valid and waves.state().released.small==1,'the wave under 1 slot did not dissolve')
  local found=false
  for _,c in ipairs(base.book.cards) do found=found or c.id==40 end
  assert(found,'the dissolving wave did not deliver first')
end
print('PASS a wave under 1 slot delivers inside the call radius before it dissolves')

-- Lane E's composition outcome (T23 c1): the front a clutch's mix was
-- chosen for (mix_front) goes with the mix to the host of a merge. Of a
-- split only the wave itself keeps it, so one purchase records one outcome;
-- the second group carries the mix alone.
do
  reset()
  book({card(35,200,0)})
  local big=vanilla(5,0,5)
  local host=gathered(big,1000)
  arrive(big,1100)
  local small=vanilla(5,0,3)
  local clutch=gathered(small,0)
  clutch.clutch,clutch.mix,clutch.mix_front={bought=0},'flood','front-a'
  arrive(small,1200)
  assert(host.mix=='flood' and host.mix_front=='front-a','the host did not take the clutch\'s front with its mix')
  -- The host merges into a larger arrival: the front goes on with its mix, and
  -- the purchase records its one trial when that wave dies.
  local composition=require('campaign.composition')
  local record,trials=composition.record,{}
  composition.record=function(_,_,front,mix,trial) trials[#trials+1]=front..'/'..mix..'/'..trial end
  local third=vanilla(5,0,9)
  local larger=gathered(third,1300)
  larger.mix='nests'
  arrive(third,1400)
  assert(waves.state().records[larger.id] and not waves.state().records[host.id] and larger.mix=='flood' and larger.mix_front=='front-a',
    'a wave that merged as a donor lost the front of its purchase')
  waves.dead(larger,1500)
  assert(table.concat(trials,' ')=='front-a/flood/failure','the purchase did not record one trial: '..table.concat(trials,' '))
  -- Both carry a front: the host keeps its own, whichever of them is the
  -- clutch, and the donor's purchase ends without a trial.
  for _,bought in ipairs{'host','donor','neither'} do
    reset()
    book({card(35,200,0)})
    trials={}
    local ag,bg=vanilla(5,0,5),vanilla(5,0,3)
    local a=gathered(ag,1000)
    arrive(ag,1100)
    local b=gathered(bg,1100)
    a.mix,a.mix_front,b.mix,b.mix_front='flood','front-a','siege','front-b'
    if bought=='host' then a.clutch={bought=0} elseif bought=='donor' then b.clutch={bought=0} end
    arrive(bg,1200)
    assert(waves.state().records[a.id] and not waves.state().records[b.id] and a.mix=='flood' and a.mix_front=='front-a' and not a.clutch,
      'the host did not keep its own front; the clutch: '..bought)
    waves.dead(a,1300)
    assert(table.concat(trials,' ')=='front-a/flood/failure','two fronts recorded: '..table.concat(trials,' '))
  end
  composition.record=record
  reset()
  book({card(36,200,0)})
  local g=vanilla(5,0,16,'fed-tank-biter-3')
  local wave=gathered(g,0)
  wave.mix,wave.mix_front='flood','front-b'
  arrive(g,100)
  local second
  for _,id in ipairs(require('field.ordered').keys(waves.state().records)) do
    if waves.state().records[id]~=wave then second=waves.state().records[id] end
  end
  assert(second and wave.mix_front=='front-b' and second.mix_front==nil,'a split does not keep the front on the wave alone')
  assert(wave.mix=='flood' and second.mix=='flood','a half of the split lost the mix')
end
print('PASS the front of a clutch\'s mix goes to a merge\'s host and stays with one half of a split')

-- T23 c2: a wave that ends without coming home still reports its outcome to
-- the cycle: dissolved under one slot it was destroyed, with its home out of
-- reach or its units in other groups it is done, and a switch of the map rules ends it
-- without a verdict.
do
  local function outcomes() return waves.status().cycle.outcomes end
  reset()
  book({})
  local before=outcomes()
  local g=vanilla(5,0,1,'fed-swarm-biter-1')
  local wave=gathered(g,0)
  waves.state().marked[wave.id]=true
  waves.poll(15,{})
  assert((outcomes().destroyed or 0)==(before.destroyed or 0)+1,'a wave dissolved under one slot reported no loss')
  before=outcomes()
  local h=vanilla(5,0,3)
  local lost=gathered(h,0)
  waves.dissolve(lost,'home_unreachable')
  assert((outcomes().done or 0)==(before.done or 0)+1,'a wave dissolved short of home reported no end')
  before=outcomes()
  local other=vanilla(5,0,1)
  local function scattered(k)
    for _,u in ipairs(k.members) do u.commandable.parent_group=other end
    k.valid=false
  end
  local k=vanilla(5,0,3)
  local gone_wave=gathered(k,0)
  scattered(k)
  waves.poll(30,{})
  assert(not waves.state().records[gone_wave.id] and (outcomes().done or 0)==(before.done or 0)+1,
    'a wave whose units went to another group reported no end')
  -- The same when on_object_destroyed comes before a check visits the wave.
  before=outcomes()
  k=vanilla(5,0,3)
  gone_wave=gathered(k,40)
  scattered(k)
  waves.on_destroyed{registration_number=gone_wave.registration}
  waves.poll(45,{})
  assert(not waves.state().records[gone_wave.id] and (outcomes().done or 0)==(before.done or 0)+1,
    'a wave reported gone before its check reported no end')
  before=outcomes()
  gathered(vanilla(5,0,3),0)
  waves.dissolve_all('disabled')
  assert((outcomes().dissolved or 0)==(before.dissolved or 0)+1,'a switched-off wave reported no outcome')
end
print('PASS a wave that ends away from home reports its outcome to the cycle')

-- Fix round 1 (I1): the first clear point lies in a lake with land behind
-- it on the line: the search steps back in 8-tile steps and stages there.
-- A top candidate on a true island gives way to the next; three
-- unstageable candidates release the wave, within a bounded number of
-- position searches.
do
  reset()
  local searches=0
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(...) searches=searches+1 return find(...) end
  book({card(41,200,0)},{gun(1,180,0)})
  water=function(p) return p.x>=138 and p.x<=160 and math.abs(p.y)<=60 end
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  -- The first step back, 142, finds the shore at 137.
  assert(wave.phase=='staging' and wave.staging.x==137 and wave.staging.y==0,'the lake did not move the staging point back')
  never_on_water(g)
  -- The steps never pass the base.
  water=function(p) return p.x>=-12 end
  assert(staging.point(s,base.id,{x=40,y=0},'small-biter',{})==nil,'the search stepped past the base')
  reset()
  -- The best card stands on an island; the second is reachable.
  local island=card(42,0,-300)
  island.purpose_rank=5
  book({island,card(43,200,0)})
  water=function(p) return p.y<-150 end
  g=vanilla(5,0,3)
  wave=gathered(g,0)
  assert(wave.phase=='staging' and wave.target.card.id==43,'the wave did not stage for the next candidate')
  never_on_water(g)
  reset()
  -- Three islands: released after at most three corridor searches, even
  -- with a reachable fourth candidate.
  book({card(44,0,-300,0),card(45,-300,0,0),card(46,0,300,0),card(51,100,0,0)})
  for i=1,3 do base.book.cards[i].purpose_rank=3 end
  water=function(p) return math.abs(p.x)>150 or math.abs(p.y)>150 end
  g=vanilla(5,0,3)
  searches=0
  local released=waves.state().released.no_staging or 0
  wave=gathered(g,0)
  assert(wave.phase=='home' and waves.state().released.no_staging==released+1,'three unstageable candidates were not released')
  -- Three corridor searches, then the home tile of the walk home.
  assert(searches>0 and searches<=3*staging.searches+1,'adoption made '..searches..' position searches')
  never_on_water(g)
  f.map.find_non_colliding_position=find
end
print('PASS a lake steps the staging point back; an island target gives way to the next candidate, at most three')

-- Fix round 1 (I2): a wave fighting at its goal is not stale; without a
-- completed order for 18,000 ticks it is, whatever its state.
do
  reset()
  book({card(47,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  complete(g,3600)
  assert(wave.phase=='dispatched')
  g.state=defines.group_state.attacking_target
  for tick=3615,3600+5000,15 do waves.poll(tick,{}) end
  assert(wave.phase=='dispatched' and wave.stale==0,'a fighting wave was sent home')
  g.state=defines.group_state.attacking_distraction
  for tick=8615,3600+17985,15 do waves.poll(tick,{}) end
  assert(wave.phase=='dispatched' and wave.stale==0,'a wave under distraction was sent home')
  waves.poll(3600+18000,{})
  -- The next step of its plan: the attack on the goal (the turret's attack
  -- is skipped, since this world holds no turret entity).
  assert(wave.stale==1 and wave.phase=='dispatched' and g.command.type==defines.command.attack_area,
    '18,000 ticks without a completion did not give the next step')
end
print('PASS a fighting wave is not stale until 18,000 ticks without a completed order')

-- Ruling T9-I2b: inside one attack_area the group passes through moving
-- between targets. A poll visit that sees the fight refreshes the quiet
-- clock, so a wave alternating attacking and moving for 6,000 ticks without
-- a completion stays; 3,600 ticks after the last seen fight it is stale.
do
  reset()
  book({card(53,200,0)},{gun(1,180,0)})
  local g=vanilla(5,0,3)
  local wave=gathered(g,0)
  arrive(g,100)
  complete(g,3600)
  assert(wave.phase=='dispatched')
  for tick=3615,3600+6000,15 do
    g.state=math.floor(tick/600)%2==0 and defines.group_state.attacking_target or defines.group_state.moving
    waves.poll(tick,{})
  end
  assert(wave.phase=='dispatched' and wave.stale==0,'a wave between the targets of its fight was sent home')
  g.state=defines.group_state.moving
  for tick=9615,9600+3585,15 do waves.poll(tick,{}) end
  assert(wave.stale==0,'a wave went stale before 3,600 ticks after its last seen fight')
  waves.poll(9600+3600,{})
  assert(wave.stale==1 and g.command.type==defines.command.attack_area,
    '3,600 ticks after the last seen fight the wave was not stale')
end
print('PASS a seen fight refreshes the quiet clock; 3,600 ticks after the last one the wave is stale')

-- An attacking group reads moving for 2 ticks of every 30. With eight waves
-- every wave is visited in each second slot, so each visit of a wave may meet
-- these ticks: the slots between show the fight.
do
  reset()
  book({card(47,200,0)},{})
  local list={}
  for i=1,8 do
    local g=vanilla(5,0,3)
    list[i]=waves.register(g,base.id,0)
    list[i].phase='dispatched'
    list[i].steps={{type='attack_area',destination={x=200,y=0},radius=16,distraction='by_enemy'}}
    waves.advance(list[i],0)
  end
  for tick=15,7200,15 do
    for _,wave in ipairs(list) do
      wave.group.state=tick%30==0 and defines.group_state.moving or defines.group_state.attacking_target
      waves.hit{cause=wave.group.members[1],entity={valid=true,unit_number=1,type='wall',prototype={}},final_damage_amount=1,
        final_health=8000-tick,tick=tick}
    end
    game.tick=tick
    waves.poll(tick,{})
  end
  for i,wave in ipairs(list) do assert(wave.stale==0 and wave.phase=='dispatched','fighting wave '..i..' of eight was found stale') end
end
print('PASS a fight that every visit meets in its gap does not go stale')

-- Fix round 1 (M1): a wave that took a casualty on its trail march and then
-- staged regroups when half its dispatch slots die within 1,200 ticks of the
-- first casualty of its real dispatch.
do
  reset()
  book({})
  local g=vanilla(5,0,6)
  local wave=gathered(g,0)
  assert(wave.march)
  local u=table.remove(g.members)
  u.valid=false
  waves.entity_died{entity=u,damage_type={name='bullet'},tick=50}
  u.commandable.parent_group=nil
  waves.poll(60,{})
  base.book.cards={card(48,200,0,40)}
  base.book.defenses={gun(1,180,0)}
  arrive(g,100)
  assert(wave.phase=='staging' and wave.first_casualty==nil,'staging kept the march casualty')
  arrive(g,200)
  complete(g,3600)
  assert(wave.phase=='dispatched' and wave.dispatch_slots==5)
  move(g,{x=190,y=0})
  for i,tick in ipairs{5000,5100,5200} do
    local v=table.remove(g.members)
    v.valid=false
    waves.entity_died{entity=v,damage_type={name='bullet'},tick=tick}
    v.commandable.parent_group=nil
  end
  waves.poll(5205,{})
  assert(wave.phase=='regrouping','the re-dispatched wave did not regroup')
  -- A casualty left from an earlier dispatch (a reserve that took a new
  -- wave in carries one) does not count for the next dispatch.
  reset()
  book({card(52,200,0)},{gun(1,180,0)})
  local h=vanilla(5,0,6)
  local again=gathered(h,0)
  arrive(h,100)
  again.first_casualty=1
  complete(h,3600)
  assert(again.phase=='dispatched' and again.first_casualty==nil,'the dispatch kept an old casualty')
  move(h,{x=190,y=0})
  for _,tick in ipairs{5000,5100,5200} do
    local v=table.remove(h.members)
    v.valid=false
    waves.entity_died{entity=v,damage_type={name='bullet'},tick=tick}
    v.commandable.parent_group=nil
  end
  waves.poll(5205,{})
  assert(again.phase=='regrouping','a dispatch after an old casualty did not regroup')
end
print('PASS the first casualty counts from the wave\'s own dispatch')

-- Fix round 1 (M2, M3): a merged donor's notes go to the host, which
-- delivers the donor's card later; holders 40 tiles apart do not merge.
do
  reset()
  book({card(49,200,0)})
  local hg=vanilla(5,0,5)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,3)
  local donor=gathered(dg,10)
  notes.of(donor).cards={card(50,220,30,5)}
  notes.of(donor).deaths={['nauvis/6,0']={bullet=2}}
  notes.of(host).deaths={['nauvis/6,0']={bullet=1}}
  arrive(dg,200)
  assert(not dg.valid and host.slots==8,'the donor did not merge')
  local carried=false
  for _,c in ipairs(notes.of(host).cards) do carried=carried or c.id==50 end
  assert(carried,'the donor card did not reach the host notes')
  assert(notes.of(host).deaths['nauvis/6,0'].bullet==3,'the donor deaths were not summed')
  move(hg,{x=5,y=0})
  assert(notes.deliver(s,host,300))
  local filed=false
  for _,c in ipairs(base.book.cards) do filed=filed or c.id==50 end
  assert(filed,'the host did not deliver the donor card')
  -- A second wave staged 40 tiles away holds on its own.
  local og=vanilla(5,0,3)
  local other=gathered(og,400)
  other.staging={x=host.staging.x,y=host.staging.y+40}
  other.steps={{type='go_to',destination=other.staging,radius=8,distraction='by_damage'}}
  waves.advance(other,400)
  arrive(og,500)
  assert(og.valid and other.phase=='holding' and host.slots==8,'holders 40 tiles apart merged')
end
print('PASS a merged donor\'s notes reach the base through the host; distant holders do not merge')

-- T9 re-review N2, N3: a merge keeps a destroyed mark unless a later
-- sighting saw the turret standing after the destruction, whichever wave
-- held which; above 24 cards the host keeps the best-ranked, as a trip does.
do
  reset()
  book({card(54,200,0)})
  local hg=vanilla(5,0,5)
  local host=gathered(hg,0)
  arrive(hg,100)
  local dg=vanilla(5,0,3)
  local donor=gathered(dg,10)
  local function turret(id,seen,destroyed)
    local d=gun(id,150,id)
    d.seen,d.destroyed=seen,destroyed
    return d
  end
  -- 7: the host saw it later, the donor saw it destroyed after that.
  -- 8: both saw it at the same tick, the donor saw it destroyed after.
  -- 9: the host saw it standing after the donor saw it destroyed.
  -- 10: the donor saw it later, the host saw it destroyed after that.
  notes.of(host).defenses={turret(7,500),turret(8,500),turret(9,700),turret(10,400,900)}
  notes.of(donor).defenses={turret(7,400,600),turret(8,500,600),turret(9,400,600),turret(10,600)}
  local mine,theirs={},{}
  for i=1,20 do mine[i]=card(1000+i,250,i,1000) end
  for i=1,10 do
    theirs[i]=card(2000+i,250,-i,100)
    theirs[i].purpose_rank=5
  end
  notes.of(host).cards,notes.of(donor).cards=mine,theirs
  arrive(dg,200)
  assert(not dg.valid and waves.state().records[host.id] and not waves.state().records[donor.id],'the donor did not merge')
  local marks={}
  for _,d in ipairs(notes.of(host).defenses) do marks[d.id]=d.destroyed or false end
  assert(marks[7]==600 and marks[8]==600,'the donor\'s destroyed mark was lost')
  assert(marks[9]==false,'a later sighting of the standing turret was overruled')
  assert(marks[10]==900,'the host\'s destroyed mark was lost to an earlier sighting')
  local kept=0
  for _,c in ipairs(notes.of(host).cards) do if c.id>2000 then kept=kept+1 end end
  assert(#notes.of(host).cards==24 and kept==10,'the merge kept the newest cards, not the best-ranked: '..kept)
end
print('PASS a merge keeps destroyed marks unless seen standing later, and the best-ranked cards')

-- T9 re-review N1: when the host turns invalid mid-merge, the donor keeps
-- its own units and its own notes; it takes nothing from the host's.
do
  reset()
  book({card(55,200,0)})
  local hg=vanilla(5,0,8)
  local host=gathered(hg,0)
  arrive(hg,100)
  notes.of(host).cards={card(56,220,30,5)}
  local dg=vanilla(5,0,7)
  local donor=gathered(dg,50)
  local add,moves=hg.add_member,0
  hg.add_member=function(u)
    add(u)
    moves=moves+1
    if moves==3 then hg.valid=false end
  end
  arrive(dg,200)
  assert(waves.state().records[donor.id] and not waves.state().records[host.id])
  for _,c in ipairs(notes.of(donor).cards) do assert(c.id~=56,'the donor took the invalid host\'s notes') end
end
print('PASS a donor whose host turned invalid mid-merge takes none of the host\'s notes')
