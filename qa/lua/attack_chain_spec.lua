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
-- With the tactic model off no plan question holds a wave at its staging
-- point (plan_questions_spec).
storage.fed_link.roles.tactic='off'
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
  ['fed-artillery-spitter-3']={role='artillery',tier=3,chassis='spitter',slots=1},
  ['fed-artillery-spitter-4']={role='artillery',tier=4,chassis='spitter',slots=1},
  ['fed-tank-biter-1']={role='tank',tier=1,chassis='biter',slots=1},
  ['fed-tank-biter-3']={role='tank',tier=3,chassis='biter',slots=10},
  ['fed-tank-biter-4']={role='tank',tier=4,chassis='biter',slots=1}}}}}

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
f.placed=function() return live end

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
-- The stub map's area search shows no placed turret; a scan sees them stand.
local intel=require('field.intelligence')
local wave_scan=intel.wave_scan
intel.wave_scan=function(...)
  local defenses,cards=wave_scan(...)
  for id in pairs(live) do defenses.standing[id]=true end
  return defenses,cards
end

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
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=scripted or false,force=f.enemy,surface=f.map,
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
-- The engine deletes the group; its members live on in none.
local function delete(g)
  for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
  g.valid=false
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
-- The group falls back along y=0 toward lower x until its centre stands at x: a
-- walk ends 8 + 1.4 x sqrt(members) tiles before its destination.
local function reaches(g,x)
  local c=g.command.destination
  return math.abs(x-c.x-8-1.4*math.sqrt(#g.members))<.01 and near(c.y,0)
end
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

-- A chain arrives together (5.6). A world in which both groups walk their own
-- orders at the pace of their real units: the front has made contact when it
-- stands at what it attacks first.
local roles=require('campaign.roles')
local deadlines=require('field.deadlines')
local function squad(x,y,rows)
  local list={}
  for _,row in ipairs(rows) do
    local stats=roles.row(row[1],row[2])
    for _=1,row[3] do
      local u=unit(roles.name(row[1],row[2]),x,y)
      u.prototype.speed,u.prototype.attack_parameters.range=stats.speed,stats.range
      list[#list+1]=u
    end
  end
  return group_of(list,x,y)
end
local function walk(g,p,radius)
  local dx,dy=p.x-g.position.x,p.y-g.position.y
  local d=math.sqrt(dx*dx+dy*dy)
  local m=math.max(0,math.min(deadlines.pace(g.members),d-radius))
  if m>0 then move(g,g.position.x+dx/d*m,g.position.y+dy/d*m) end
  return d-m<=radius+1e-9
end
-- One tick of the group's command. True when it stands at what it attacks.
local function obey(g,tick)
  local c=g.command
  if c.type==C.stop then
    g.waited=(g.waited or 0)+1
    if g.waited>=c.ticks_to_wait then
      g.waited=nil
      complete(g,tick)
    end
    return false
  end
  local compound=c.type==C.compound
  if compound then
    c.at=c.at or 1
    c=c.commands[c.at]
  end
  if c.type~=C.go_to_location then return walk(g,c.target and c.target.position or c.destination,1) end
  if walk(g,c.destination,c.radius) then
    if compound then g.command.at=g.command.at+1 else complete(g,tick) end
  end
  return false
end
-- Runs the chain from the tick to at most 1,200 ticks after the contact.
-- Returns the ticks from the contact until the support group has the goal in
-- range (nil: never), and the tick each group first stood in the turret's
-- reach, or behind the hole.
local function approach(g,support,start,goal,gun,hole)
  local range=math.huge
  for _,u in ipairs(support.members) do range=math.min(range,u.prototype.attack_parameters.range) end
  local contact,in_range,entered=nil,nil,{}
  local function far(group,p) return math.sqrt((group.position.x-p.x)^2+(group.position.y-p.y)^2) end
  for tick=start+1,start+12000 do
    game.tick=tick
    if not contact then
      if obey(g,tick) or math.abs(g.position.x-goal.x)<=1+1e-6 then contact,g.state=tick,G.attacking_target end
    end
    obey(support,tick)
    if gun then
      for name,group in pairs{front=g,support=support} do
        if not entered[name] and far(group,gun.position)<gun.reach then entered[name]=tick end
      end
    end
    if hole then
      for name,group in pairs{front=g,support=support} do
        if not entered[name] and group.position.x>hole then entered[name]=tick end
      end
    end
    if tick%60==0 then field(tick) end
    if not in_range and far(support,goal)<=range+1e-6 then in_range=tick end
    if contact and (in_range or tick>=contact+1200) then break end
  end
  assert(contact,'the front never made contact')
  return in_range and in_range-contact,entered
end
local SQUADS={
  {'small',{{'biter',1,8},{'spitter',1,4}}},
  {'medium',{{'biter',2,8},{'spitter',2,4}}},
  {'tank-1',{{'tank',1,8},{'spitter',1,4}}},
  {'tank-3',{{'tank',3,8},{'spitter',3,4}}},
  {'big',{{'biter',3,8},{'spitter',3,4}}},
  {'big, artillery-3',{{'biter',3,8},{'spitter',3,2},{'artillery',3,2}}},
  {'behemoth',{{'biter',4,8},{'spitter',4,4}}},
  {'tank-4, artillery-4',{{'tank',4,8},{'spitter',4,2},{'artillery',4,2}}},
  {'behemoth, artillery-4',{{'biter',4,8},{'spitter',4,2},{'artillery',4,2}}}}
-- A way of 30, 60 and 120 tiles: to an area without a seen turret, through a
-- hole the front meets its first enemy at, or the one 32 tiles behind it, and
-- to a turret with the reach of a gun or a laser turret.
-- Or from the staging point at 160,0 to a standing gun turret at 190,0. With
-- ground that is how the map finds free ground.
local function departed(way,kind,rows,ground)
  reset()
  f.map.find_non_colliding_position=ground or f.map.find_non_colliding_position
  local x=60+way
  if kind=='staged' then
    book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}},{turret(10,190,0,true)})
    local g=squad(5,0,rows)
    local wave=gathered(g,0)
    arrive(g,10)
    assert(wave.phase=='dispatched' and near(wave.staging.x,160))
    return wave,g,{x=190,y=0},base.book.defenses[1]
  end
  if kind=='area' then
    book({})
    local g=squad(500,0,rows)
    local wave=gathered(g,0)
    local trail=require('campaign.wave_trail')
    local step=trail.step
    trail.step=function() return {target={kind='sector',card={id=9,position={x=500+way,y=0}},goal={x=500+way,y=0}}} end
    complete(g,10)
    trail.step=step
    return wave,g,{x=500+way,y=0}
  end
  local gun=type(kind)=='number' and {id=10,name='gun-turret',type='ammo-turret',position={x=x,y=0},reach=kind,seen=0}
  book({},{gun or nil})
  breach.state().queue[1]={id=1,position={x=x,y=0},tick=0,type='wall',base=base.id,turrets={gun or nil},near={},waves=0,
    assigned={},called=0}
  local g=squad(60,0,rows)
  local wave=gathered(g,10)
  assert(wave.phase=='breach' and (wave.breach.pushed==true)==not gun)
  return wave,g,kind=='push' and {x=x+32,y=0} or {x=x,y=0},gun
end
for _,row in ipairs(SQUADS) do
  for _,run in ipairs{{30,'staged',60},{30,'area',60},{30,'hole',60},{30,18,60},{30,24,60},{60,'area',60},{60,'hole',60},{60,18,60},
      {60,24,60},{120,'area',120},{120,'hole',120},{120,18,120},{120,24,120},{30,'push',150},{120,'push',150}} do
    local way,kind,most=run[1],run[2],run[3]
    local wave,g,goal,gun=departed(way,kind,row[2])
    assert(wave.support,'no chain')
    local late,entered=approach(g,wave.support.group,10,goal,gun,kind=='push' and 60+way)
    local name=row[1]..', '..way..' tiles, '..kind
    assert(late,name..': the support group never came in range')
    assert(late<=most,name..': the support group came in range '..late..' ticks after the contact')
    if gun or kind=='push' then
      assert(entered.front and (not entered.support or entered.support>=entered.front),name..': the support group went in first')
    end
  end
end
print('PASS a chain arrives together: in range at most 60 ticks after the contact over 30 tiles, 120 over 120')

-- The head start is finite: stops of at most 600 ticks, 2,400 in all, less
-- what the wave waits anyway, before its own steps; a chain no slower than
-- its front has none.
do
  local function heads(wave)
    local list={}
    for _,step in ipairs(wave.steps) do
      if not step.head then break end
      assert(step.type=='stop' and step.distraction=='by_enemy')
      list[#list+1]=step.ticks
    end
    return list
  end
  local slow={{'biter',4,8},{'artillery',4,4}}
  -- (120 - (22 - 2)) / 0.055 - 120 / 0.15 = 1,018.2 ticks.
  local wave,g=departed(120,'area',slow)
  local list=heads(wave)
  assert(#list==2 and list[1]==419 and list[2]==600 and g.command.type==C.stop and g.command.ticks_to_wait==419,'the head start is '..table.concat(list,', '))
  complete(g,429)
  assert(g.command.type==C.stop and g.command.ticks_to_wait==600)
  complete(g,1029)
  assert(g.command.type==C.attack_area,'the front did not leave after its head start')
  list=heads((departed(400,'area',slow)))
  assert(#list==4 and list[4]==600,'the head start is not bounded')
  assert(#heads((departed(120,'area',{{'tank',1,8},{'spitter',1,4}})))==0,'a front that is slower waits')
  -- A chain called again starts again from where both groups stand: the
  -- support group is 20 tiles behind, and 60 ticks of waiting stand ahead.
  wave,g=departed(120,'area',slow)
  move(g,520)
  wave.steps,wave.step={{type='stop',ticks=60},{type='attack_area',destination={x=620,y=0},radius=16,distraction='by_enemy'}},1
  assert(not chain.depart(waves.state(),wave,2000),'the chain split again')
  -- (100 - 20 + 20) / 0.055 - 100 / 0.15 - 60 = 1,091.5 ticks.
  list=heads(wave)
  assert(#list==2 and list[1]+list[2]==1092 and wave.support.from.x==520,'the second head start is '..table.concat(list,', '))
end
-- What the wave waited before it left is none of it; a seen reach lies 2
-- tiles behind where the support group waits; the way goes around corners.
do
  local slow={{'biter',4,8},{'artillery',4,4}}
  local wave=departed(30,'staged',slow)
  assert(wave.steps[1].type=='stop' and wave.step==2 and wave.steps[2].head,'the hold before the dispatch is gone')
  -- To the turret at 190,0: 10 / 0.055 - 30 / 0.15 < 0; to its reach at 172,0:
  -- 10 / 0.055 - 12 / 0.15 = 101.8.
  assert(wave.steps[2].ticks==102 and not wave.steps[3].head,'the head start to a reach is '..wave.steps[2].ticks)
  -- A support group ahead of the front on the way needs less.
  wave=departed(120,'area',slow)
  move(wave.group,520)
  move(wave.support.group,550)
  wave.steps,wave.step={{type='attack_area',destination={x=620,y=0},radius=16,distraction='by_enemy'}},1
  chain.depart(waves.state(),wave,2000)
  -- (100 - 20 - 30) / 0.055 - 100 / 0.15 = 242.4.
  assert(wave.steps[1].head and wave.steps[1].ticks==243,'the head start ignores where the support group stands')
  assert(at(wave.support.group.command,600),'the support group did not turn to the new way at once')
  -- Around a corner: 60 down, then 60 across, through a leg that is walked.
  wave=departed(120,'area',slow)
  move(wave.group,500)
  move(wave.support.group,500)
  wave.steps,wave.step={{type='go_to',destination={x=500,y=60},radius=8,distraction='by_damage'},
    {type='attack_area',destination={x=560,y=60},radius=16,distraction='by_enemy'}},1
  chain.depart(waves.state(),wave,2000)
  assert(wave.steps[1].ticks==419 and at(wave.support.group.command,540,60),'the way cuts the corner')
  -- A support group beside the way walks to it first: past the corner, and
  -- behind where the front leaves.
  for _,row in ipairs{{500,80,291},{485,-20,1473}} do
    move(wave.support.group,row[1],row[2])
    wave.steps,wave.step={wave.steps[#wave.steps-1],wave.steps[#wave.steps]},1
    chain.depart(waves.state(),wave,2000)
    local ticks=0
    for _,head in ipairs(wave.steps) do ticks=ticks+(head.head and head.ticks or 0) end
    assert(ticks==row[3],'the head start from beside the way is '..ticks)
  end
  -- A push goes through the hole, whatever legs its straight walk has.
  wave=departed(60,'push',slow)
  wave.steps,wave.step={{type='go_to',destination={x=90,y=40},radius=8,distraction='by_damage'},
    {type='attack_area',destination={x=120,y=80},radius=16,distraction='by_enemy'}},1
  move(wave.group,121)
  chain.follow(waves.state(),wave,2000)
  assert(at(wave.support.group.command,120,60),'the support group does not go through the hole')
  -- Nobody waits for a support group that is gone.
  wave=departed(120,'area',slow)
  wave.support.group.valid,wave.support.group.position=false,nil
  wave.steps,wave.step={wave.steps[#wave.steps]},1
  chain.depart(waves.state(),wave,2000)
  assert(#wave.steps==1,'the front waits for a support group that is gone')
  -- A wave with nothing to attack has no head start.
  wave=departed(120,'area',slow)
  wave.steps,wave.step={{type='stop',ticks=60}},1
  chain.depart(waves.state(),wave,2000)
  assert(#wave.steps==1)
end
print('PASS the head start is worked out from both paces and the way, and finite')

-- The support group on the way to the first target.
do
  -- It waits 2 tiles before the first reach the front has not entered, in
  -- stops that end when the front enters it, at least 15 and at most 60
  -- ticks.
  local seen={{id=10,name='gun-turret',type='ammo-turret',position={x=150,y=0},reach=18,seen=0},
    {id=11,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0}}
  reset()
  book({},seen)
  breach.state().queue[1]={id=1,position={x=180,y=0},tick=0,type='wall',base=base.id,turrets={seen[2]},near={},waves=0,assigned={},called=0}
  local g=squad(60,0,{{'biter',1,8},{'spitter',1,4}})
  local wave=gathered(g,10)
  local support=wave.support.group
  assert(support.command.type==C.go_to_location and support.command.radius==1 and at(support.command,130)
    and support.command.distraction==D.by_damage,'the support group does not go to the first reach')
  for _,row in ipairs{{60,60},{128,40},{131.95,15}} do
    move(g,row[1])
    if support.command.type==C.go_to_location then arrive(support,100) else complete(support,200) end
    assert(support.command.type==C.stop and support.command.ticks_to_wait==row[2],'at '..row[1]..' the support group waits '..support.command.ticks_to_wait)
  end
  move(g,133)
  complete(support,300)
  assert(at(support.command,160),'the way did not open with the front in the reach')
  move(g,163)
  arrive(support,500)
  assert(at(support.command,169),'the support group does not go to its stand-off before the target')
  -- The running walk stays the same when only the ground it found differs.
  local orders=#support.log
  f.map.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
  chain.follow(waves.state(),wave,600)
  assert(#support.log==orders,'the ground it found gave the same walk again')
  -- Past the target the way is used up: it follows the front.
  f.map.find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end
  wave=departed(60,'area',{{'biter',1,8},{'spitter',1,4}})
  move(wave.group,600)
  chain.follow(waves.state(),wave,600)
  assert(at(wave.support.group.command,589) and wave.support.group.command.radius==8,'past its target the front is not followed')
  -- A reach or a target near where it left: it stays there.
  wave=departed(8,'area',{{'biter',1,8},{'spitter',1,4}})
  assert(at(wave.support.group.command,500),'the support group goes back behind where it left')
  -- A turret of the plan that fell is none of its targets.
  wave=departed(30,'staged',{{'biter',1,8},{'spitter',1,4}})
  live[10]=nil
  chain.follow(waves.state(),wave,600)
  move(wave.group,180)
  chain.follow(waves.state(),wave,700)
  assert(at(wave.support.group.command,189),'a fallen turret ends the way')
end
print('PASS the support group waits before a seen reach until the front enters it, and walks on to its stand-off')

-- The ground there is blocked: the support group waits on ground outside every
-- seen reach the front has not entered, if need be up to 32 tiles back along
-- the way, else where the front stands.
do
  -- A gun turret at 150,0 (reach from 132,0: it waits at 130,0), one at 180,0
  -- (reach from 162,0: at 160,0) and more of them, and where blocked ground
  -- sends it: to ground(p), else p is free.
  local function blocked(ground,more,first)
    reset()
    local seen={{id=10,name='gun-turret',type='ammo-turret',position={x=first or 150,y=0},reach=18,seen=0},
      {id=11,name='gun-turret',type='ammo-turret',position={x=180,y=0},reach=18,seen=0}}
    for _,t in ipairs(more or {}) do seen[#seen+1]=t end
    book({},seen)
    breach.state().queue[1]={id=1,position={x=180,y=0},tick=0,type='wall',base=base.id,turrets={seen[2]},near={},waves=0,assigned={},called=0}
    f.map.find_non_colliding_position=function(_,p,radius)
      assert(radius==8)
      return ground(p)
    end
    local wave=gathered(squad(60,0,{{'biter',1,8},{'spitter',1,4}}),10)
    return wave.support.group,wave.group
  end
  -- Blocked from the given x on to 1.5 tiles inside the reach, where the
  -- nearest free ground is.
  local function border(from,to)
    return function(p) return p.x>from and p.x<to and {x=to,y=0} or {x=p.x,y=p.y} end
  end
  local support,front=blocked(border(126,133.5))
  assert(at(support.command,126),'blocked ground sends the support group to '..support.command.destination.x..' before the front')
  move(front,133)
  arrive(support,300)
  assert(at(support.command,160),'the way did not open with the front in the reach')
  -- No ground at all there is the same.
  support=blocked(function(p) return p.x<=126 and {x=p.x,y=p.y} or nil end)
  assert(at(support.command,126),'without ground before the reach it does not wait farther back')
  -- Ground in another seen reach, though the way never enters that one.
  local beside={id=12,name='gun-turret',type='ammo-turret',position={x=130,y=-25},reach=18,seen=0}
  local function aside(p) return p.x>126 and p.x<134 and {x=130,y=-8} or {x=p.x,y=p.y} end
  support=blocked(aside,{beside})
  assert(at(support.command,126),'it waits in the reach beside the way')
  support=blocked(aside)
  assert(at(support.command,130,-8),'free ground outside every reach was not taken')
  support=blocked(function(p) return p.x==130 and {x=131.5,y=0} or {x=p.x,y=p.y} end)
  assert(at(support.command,131.5),'free ground just outside the reach was not taken')
  -- The reach the front is in is open to it.
  support,front=blocked(function(p) return p.x==160 and {x=159,y=5} or {x=p.x,y=p.y} end)
  move(front,133)
  chain.follow(waves.state(),waves.state().records[front.unique_id],300)
  assert(at(support.command,159,5),'the reach the front has entered is still closed')
  -- 32 tiles back and no farther; never behind where it left.
  support=blocked(border(98,133.5))
  assert(at(support.command,98),'it does not look 32 tiles back')
  support=blocked(border(97,133.5))
  assert(at(support.command,60),'without ground it does not stay with the front')
  local looked={}
  blocked(function(p) looked[#looked+1]=p.x end,nil,88)
  assert(table.concat(looked,' ')=='68 64 60','it looks for ground at '..table.concat(looked,' '))
end
-- On its own orders, with an obstacle from 6 tiles before the border of the
-- reach to 1.5 behind it.
for _,row in ipairs(SQUADS) do
  for _,run in ipairs{{30,18},{60,18},{60,24},{120,18},{120,24}} do
    local way,reach=run[1],run[2]
    local from,to=60+way-reach-6,60+way-reach+1.5
    local wave,g,goal,gun=departed(way,reach,row[2],function(_,p)
      return p.x>from and p.x<to and {x=to,y=0} or {x=p.x,y=p.y}
    end)
    local late,entered=approach(g,wave.support.group,10,goal,gun)
    local name=row[1]..', '..way..' tiles, blocked before a reach of '..reach
    assert(entered.front and (not entered.support or entered.support>=entered.front),name..': the support group went in first')
    assert(late and late<=(way==30 and 60 or 120),name..': the support group came in range '..tostring(late)..' ticks after the contact')
  end
end
print('PASS where the ground before a reach is blocked the support group waits farther back, never inside')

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
  -- A front on its attack that has not come to the reach yet, at 172,0.
  move(g,170)
  g.state=G.attacking_target
  waves.poll(300,{})
  assert(support.command.type~=C.attack,'the support group attacks before the front is in the reach')
  g.state=G.moving
  move(g,180)
  waves.poll(405,{})
  field(420)
  assert(support.command.type==C.go_to_location and at(support.command,179),'the support group overtakes the front on its way')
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

-- So it does when the front razes what its strike left standing (ruling T37-9), with
-- the same distraction.
do
  local wave,g,support=marching()
  prototypes.entity['assembling-machine-1']=prototypes.entity['assembling-machine-1'] or {}
  local e=f.entity('assembling-machine','assembling-machine-1',200,0,f.player)
  base.book.cards[1].id=e.unit_number
  move(g,200)
  g.state=G.attacking_target
  complete(g,400)
  assert(g.command.type==C.attack and g.command.target==e,'the front does not raze its target')
  waves.poll(405,{})
  local c=support.command
  assert(c.type==C.attack and c.target==e and c.distraction==D.by_enemy,'the support group does not raze with the front')
  f.bury(e)
  -- The wave goes on to the next target as a chain, from where its front stands.
  local next_one=f.entity('assembling-machine','assembling-machine-1',240,0,f.player)
  base.book.cards[2]={id=next_one.unit_number,name=next_one.name,kind='assembling-machine',position={x=240,y=0},seen=0,purpose_rank=1}
  base.book.defenses={}
  g.state=G.moving
  game.tick,g.command=500,nil
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=500}
  assert(wave.target.card==base.book.cards[2] and wave.support and wave.support.from.x==200 and wave.support.followed==500
    and support.command.type==C.go_to_location,'the support group does not go on with the front')
  f.bury(next_one)
  base.book.cards={}
  while wave.steps[wave.step].type~='attack_area' do wave.step=wave.step+1 end
  move(g,240)
  complete(g,600)
  assert(wave.phase=='home' and not wave.support)
end
print('PASS the support group razes a building with the front, and goes on with it')

-- The next focused turret: the support group's attack goes over to it.
do
  local wave,g,support=marching(true)
  live[11]={unit_number=11,name='gun-turret',type='ammo-turret',valid=true,position={x=195,y=0},health=480,
    prototype=prototypes.entity['gun-turret']}
  table.insert(wave.steps,wave.step+1,{type='attack',target_id=11,name='gun-turret',position={x=195,y=0},surface='nauvis',
    distraction='none',plan=true})
  move(g,180)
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
  -- The event of a group whose last member died ends the chain and gives no order.
  local id,orders=support.unique_id,#g.log
  support.valid,support.command=false,nil
  assert(waves.on_command_completed{unit_number=id,result=defines.behavior_result.deleted,tick=322})
  assert(not wave.support and wave.slots==8 and #g.log==orders)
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
  local row=notes.of(wave).deaths[wave.target.sector]
  assert(row and row.physical==5,'the support group\'s deaths are not in the wave\'s notes')
  waves.poll(405,{})
  assert(wave.phase=='dispatched' and wave.support,'the wave regrouped with more than half its slots')
  die(support.members[1],410)
  local outcomes=waves.status().cycle.outcomes.regrouped or 0
  waves.poll(420,{})
  flush()
  assert(wave.phase=='regrouping' and not wave.support and not support.valid and #g.members==6,'the chain did not regroup as one wave')
  assert(wave.slots==6 and count(wave.members)==6 and next(waves.state().groups)==nil,'the wave lost units as it regrouped')
  assert(g.command.type==C.go_to_location and reaches(g,160) and g.command.distraction==D.none)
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
-- The filed rate is what the members of both groups did to the turret, from
-- the watch's start on.
do
  local wave,g,support=marching(true)
  move(g,189)
  g.state=G.attacking_target
  waves.poll(330,{})
  assert(support.command.type==C.attack)
  local function bite(u,amount,tick) waves.hit{cause=u,entity=live[10],final_damage_amount=amount,final_health=live[10].health,tick=tick} end
  bite(g.members[1],1000,340)
  waves.poll(345,{})
  for tick=495,645,150 do
    bite(g.members[1],400,tick-5)
    bite(support.members[1],80,tick-5)
    if tick<645 then waves.poll(tick,{}) end
  end
  assert(wave.phase=='dispatched')
  waves.poll(645,{})
  assert(wave.phase=='regrouping' and not wave.support and not support.valid and #g.members==12,'the abort left the support group behind')
  local _,rate=next(notes.of(wave).repair)
  assert(near(rate.rate,2*480/5),'the filed repair rate is '..rate.rate)
end
print('PASS the support group\'s damage counts in the estimate and in the repair rate')

-- The front dies while more than half the slots the wave left with live: the
-- support group is the wave now and goes on with its current step.
do
  local wave,g,support=marching(false,1,11,0)
  move(g,188)
  move(support,177)
  g.state=G.attacking_target
  field(420)
  local registered_as,outcomes=wave.registration,waves.status().cycle.outcomes.regrouped
  die(g.members[1],430)
  waves.poll(435,{})
  assert(wave.group==support and not wave.support and wave.slots==11 and wave.phase=='dispatched','one dead biter turned eleven spitters back')
  assert(waves.state().records[wave.id]==wave and wave.registration~=registered_as and not g.valid)
  assert(support.command.type==C.attack_area and at(support.command,wave.steps[wave.step].destination.x)
    and waves.status().cycle.outcomes.regrouped==outcomes,'the support group did not take the wave\'s step')
  -- Its completions are the wave's now, and its further losses regroup it.
  local step=wave.step
  complete(support,500)
  assert(wave.step==step+1 or wave.phase=='home','the taken step did not go on')
end
-- The turret the front attacked is the support group's focus.
do
  local wave,g,support=marching(true,1,11,0)
  die(g.members[1],430)
  waves.poll(435,{})
  assert(wave.phase=='dispatched' and wave.focus and wave.focus.id==10 and support.command.target==live[10],'the focused turret was dropped')
end
-- The compound dispatch goes on without the walk back to a staging point that
-- lies behind, and the other half of a split wave keeps its own.
for _,behind in ipairs{true,false} do
  reset()
  book({{id=50,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}})
  local g=mixed(5,0,1,11,0)
  local wave=gathered(g,0)
  arrive(g,300)
  local support,compound=wave.support.group,wave.steps[wave.step]
  assert(compound.type=='compound' and #compound.commands==2)
  -- The staging point at 200,60 lies behind the support group, or ahead.
  local corner,goal={x=200,y=60},{x=300,y=60}
  wave.corridor={staging=corner,path={wave.staging,corner,goal}}
  if behind then move(support,220,60) else move(support,200,5) end
  die(g.members[1],430)
  waves.poll(435,{})
  local c=support.command
  assert(c.type==C.compound and #c.commands==(behind and 1 or 2) and c.commands[#c.commands].type==C.attack_area,'the dispatch taken over walks back to the staging point')
  assert(#compound.commands==2 and wave.steps[wave.step].plan,'the shared step was changed')
end
-- Half the slots or less: it falls back. Either way nobody waits for a group
-- that is gone: the head start ends with the front or the support group.
do
  local wave,g,support=marching(false,6,6,0)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.phase=='regrouping' and wave.group==support,'half the slots did not fall back')
  wave,g,support=marching(false,5,7,0)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.phase=='dispatched' and wave.group==support)
  -- Without a staging point it goes home.
  wave=departed(30,'hole',{{'biter',1,4},{'spitter',1,4}})
  for _,u in ipairs{table.unpack(wave.group.members)} do die(u,20) end
  waves.poll(30,{})
  assert(wave.phase=='home','half the slots went on in the breach')
  wave,g=departed(120,'area',{{'biter',4,8},{'artillery',4,4}})
  waves.poll(30,{})
  assert(g.command.type==C.stop and wave.step==1,'the head start ended with both groups there')
  for _,front in ipairs{true,false} do
    wave,g=departed(120,'area',{{'biter',4,front and 1 or 8},{'artillery',4,4}})
    support=wave.support.group
    assert(g.command.type==C.stop)
    local steps=#wave.steps
    for _,u in ipairs{table.unpack(front and g.members or support.members)} do die(u,20) end
    local orders=#wave.group.log
    waves.poll(30,{})
    assert(not wave.support and wave.group==(front and support or g) and wave.group.command.type==C.attack_area,'the head start went on alone')
    assert(wave.step==steps and (front or #g.log==orders+1))
  end
end
-- Half of the slots it was sent with, however few of them were left when it
-- split: 20 went whole because 64 chains were out, a breach called the 12
-- left as a chain, and its front of 5 dies. A wave called from its trail
-- march has no dispatch slots: there the slots at the split count.
for _,slots in ipairs{20,false} do
  local limit=chain.limit
  chain.limit=0
  local wave,g=sent(false,13,7,0)
  chain.limit=limit
  assert(wave.dispatch_slots==20 and not wave.support)
  for _,u in ipairs{table.unpack(g.members,1,8)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.slots==12 and wave.phase=='dispatched')
  wave.dispatch_slots=slots or nil
  breach.state().queue[1]={id=1,position={x=190,y=0},tick=410,type='wall',base=base.id,turrets={},near={},waves=0,assigned={}}
  field(420)
  local support=wave.support and wave.support.group
  assert(wave.phase=='breach' and support and #g.members==5 and #support.members==7,'the breach did not make the 12 a chain')
  for _,u in ipairs{table.unpack(g.members)} do die(u,500) end
  local orders=#support.log
  waves.poll(510,{})
  assert(#support.log==orders+1,'the support group got no order of the wave')
  assert(wave.group==support and wave.slots==7 and wave.phase==(slots and 'regrouping' or 'breach'),
    '7 left of 12 at the split, sent with '..tostring(slots)..', are '..wave.phase)
end
print('PASS when the front dies the support group goes on with the wave\'s step while more than half its slots live')

-- The front dies and at most half the slots live: the support group goes
-- back to the staging point without fighting and holds there as a reserve;
-- the record keeps its id, and nothing of the old front reaches it any more.
do
  local wave,g,support=marching()
  move(g,185)
  move(support,174)
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  local old,front=wave.registration,g.unique_id
  local outcomes=waves.status().cycle.outcomes
  local before=outcomes.regrouped or 0
  waves.poll(405,{})
  assert(waves.state().records[wave.id]==wave and wave.group==support and not wave.support and wave.slots==4,
    'the support group did not take over')
  assert(not g.valid,'the empty front group was left')
  assert(wave.phase=='regrouping' and support.command.type==C.go_to_location and reaches(support,160)
    and support.command.distraction==D.none,'the support group did not regroup')
  outcomes=waves.status().cycle.outcomes
  assert(outcomes.regrouped==before+1 and not outcomes.destroyed,'the dead front was reported as the dead wave')
  -- The old front's late events.
  local orders=#support.log
  support.command=nil
  assert(not waves.on_command_completed{unit_number=front,result=defines.behavior_result.deleted,tick=420})
  support.command=support.log[orders]
  waves.on_destroyed{registration_number=old,useful_id=front}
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

-- Behind the line it does not (ruling T37-11): it goes on with what is left.
do
  local wave,g,support=marching()
  wave.inside={position={x=170,y=0},tick=390}
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  assert(wave.group==support and wave.slots==4 and wave.phase=='dispatched' and support.command.type~=C.go_to_location
    and wave.inside.position.x==170,'the support group inside turned back')
end
print('PASS when the front dies inside the support group goes on')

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
  -- The end of its group ends the record; another chain stays indexed.
  wave,g,support=marching()
  for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
  waves.poll(405,{})
  local other=waves.register(mixed(0,0,2,2),base.id,405)
  other.steps[1]={type='stop',ticks=60}
  chain.split(waves.state(),other,405)
  support.valid=false
  for _,u in pairs(wave.members) do u.valid=false end
  waves.on_destroyed{registration_number=wave.registration}
  waves.poll(420,{})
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

-- The engine deleted the front with its members alive (ruling T37-14): they are the
-- front again in a new group, on the order they had, and the support group stays. With
-- both groups deleted the wave is one group.
do
  for _,both in ipairs{false,true} do
    local wave,g,support=marching()
    local front,x,groups=table.unpack(g.members),g.command.destination.x,#made
    delete(g)
    if both then delete(support) end
    waves.poll(405,{})
    local new=made[#made]
    assert(#made==groups+1 and wave.group==new and new.valid and new.started==1,'the front has no new group')
    assert(wave.phase=='dispatched' and wave.slots==12 and count(wave.members)==12 and new.command.destination.x==x,'the front does not go on')
    if both then assert(not wave.support and #new.members==12 and count(waves.state().groups)==1)
    else assert(wave.support.group==support and #support.members==4 and #new.members==8 and front.commandable.parent_group==new
      and count(waves.state().groups)==2) end
  end
end
print('PASS a front the engine deleted is formed anew, and its support group stays')

-- A wave with a chosen composition records its trial once (5.5.5), however
-- its chain ends: the support group that takes over, or falls back and dies
-- later, carries the composition, and the front alone records nothing.
do
  local composition=require('campaign.composition')
  local record,rows=composition.record,{}
  composition.record=function(_,id,front,mix,result) rows[#rows+1]=table.concat({id,front,mix,result},' ') end
  local function bought(...)
    rows={}
    local wave,g,support=marching(...)
    wave.mix,wave.mix_front='flood','here'
    return wave,g,support
  end
  local failure=base.id..' here flood failure'
  for _,over in ipairs{true,false} do
    local wave,g,support=bought(false,over and 4 or 8,over and 8 or 4,0)
    for _,u in ipairs{table.unpack(g.members)} do die(u,400) end
    waves.poll(405,{})
    assert(wave.group==support and (wave.phase=='regrouping')==not over)
    assert(#rows==(over and 0 or 1),'the dead front recorded '..#rows..' trials')
    for _,u in ipairs{table.unpack(support.members)} do die(u,500) end
    waves.poll(510,{})
    assert(not waves.state().records[wave.id] and #rows==1 and rows[1]==failure,
      'the wave its support group took over recorded '..table.concat(rows,', '))
  end
  composition.record=record
end
print('PASS a wave its support group took over records its composition once')

-- The support group dies or the engine deletes it: the front goes on with its order,
-- and what lives joins it, at the next check or as the engine reports the order failed.
for _,how in ipairs{'dead','deleted','failed'} do
  local wave,g,support=marching()
  local command,id=g.command,support.unique_id
  -- The waves behind it are visited first.
  for _=1,5 do waves.register(mixed(0,0,1,0),base.id,400) end
  waves.state().cursor,waves.state().marked=wave.id,{}
  if how=='dead' then for _,u in ipairs{table.unpack(support.members)} do die(u,400) end
  else delete(support) end
  if how=='failed' then
    assert(waves.on_command_completed{unit_number=id,result=defines.behavior_result.fail,tick=405}==true)
  else waves.poll(405,{}) end
  local slots=how=='dead' and 8 or 12
  assert(not wave.support and next(waves.state().groups)==nil and not support.valid,'the lost support group is still the wave\'s')
  assert(wave.phase=='dispatched' and wave.slots==slots and count(wave.members)==slots and #g.members==slots and g.command==command,
    how..': the front did not go on with what lives')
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
  -- The units of a support group the engine deleted come with the front.
  wave,g,support=marching()
  delete(support)
  waves.release(wave,'stale')
  assert(wave.phase=='home' and #g.members==12 and wave.slots==12)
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
  wave.breach.from,wave.support.from={x=186,y=-60},{x=186,y=-60}
  move(g,186,-20)
  field(540)
  assert(support.command.type==C.go_to_location and at(support.command,186,-20),'the support group does not follow on the way to the breach')
  g.state=G.attacking_distraction
  field(660)
  assert(support.command.type==C.attack_area and at(support.command,186,-31),'the support group does not fight on the way to the breach')
  -- Behind the hole the way goes on to the push point, also at an angle.
  assert(wave.breach.pushed)
  wave.steps[#wave.steps].destination={x=226,y=30}
  wave.steps[#wave.steps+1]={type='attack',target_id=1,distraction='by_enemy',raze=true}
  move(g,226,30)
  field(780)
  assert(at(support.command,217.2,23.4),'the follow point leaves the way through the hole')
  move(g,190,3)
  field(900)
  assert(at(support.command,186,-6),'the follow point does not go back through the hole')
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
  trail.step=function() return {target={kind='sector',card={id=9,position={x=560,y=0}},goal={x=560,y=0}}} end
  arrive(g,100)
  trail.step=step
  assert(g.command.type==C.attack_area and wave.support and #made[1].members==4,'a wave without a base did not attack as a chain')
  move(g,550)
  field(240)
  assert(at(made[1].command,549),'its support group does not follow')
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
