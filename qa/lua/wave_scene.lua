-- Two bases play the wave Director through mod/control.lua: native groups are
-- adopted, hold, merge and leave as chains, the field models answer in time and
-- too late, a wave breaks a line and calls another, composed clutches hatch, a
-- clutch's hits start the pause, a base whose every target is a killing ground
-- commits its wave, and a scout looks where a wave was lost. Units walk and
-- fight in a small engine that decides nothing at random. checkpoints holds
-- the whole saved state every 600 ticks and reached what the run came to, so
-- replicas can be compared. Expects module_dir and qa_dir; loads(tick) is how
-- often this machine loads the game anew at the tick, as a client that joins does.
package.path=module_dir..'/?.lua;'..package.path
local f=dofile(qa_dir..'/front_fixture.lua')()
local canonical=dofile(qa_dir..'/canonical.lua')
local ordered=dofile(module_dir..'/field/ordered.lua')
local C,D=defines.command,defines.distraction
defines.events=setmetatable({},{__index=function(_,name) return name end})
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
remote={add_interface=function() end}
commands={add_command=function() end}
package.preload['mod-gui']=function() return {} end
settings={global={},startup={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile(module_dir..'/settings.lua')
helpers.send_udp,helpers.recv_udp=function() end,function() end
game.connected_players={}
game.get_player=function() end
game.is_multiplayer=function() return true end
f.enemy.name,f.enemy.index,f.player.name='enemy',2,'player'
f.enemy.get_evolution_factor=function() return 0.3 end
f.map.peaceful_mode,f.map.no_enemies_mode=false,false
f.map.get_pollution=function() return 0 end

-- Prototypes: the role units, the units of the native groups and one turret.
local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
dofile(qa_dir..'/roles_fixture.lua').install(prototypes)
prototypes.item={['firearm-magazine']={ammo_category={name='bullet'},
  get_ammo_type=function() return {action=damage(5,'physical'),range_modifier=1} end}}
prototypes.get_item_filtered=function() return prototypes.item end
prototypes.get_entity_filtered=function() return {} end
local BOX={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}
local function unit_prototype(name)
  if not prototypes.entity[name] then
    local ranged=name:find('spitter',1,true)
    prototypes.entity[name]={name=name,speed=ranged and .15 or name:find('scout',1,true) and .3 or .2,
      vision_distance=name:find('scout',1,true) and 40 or 30,collision_mask={layers={player=true}},collision_box=BOX,
      attack_parameters=ranged and {cooldown=100,damage_modifier=12,range=13}
        or {cooldown=35,damage_modifier=1,range=1,ammo_type={action=damage(7,'physical')}}}
  end
  return prototypes.entity[name]
end
prototypes.entity['small-biter']=nil
for _,name in ipairs{'small-biter','small-spitter'} do unit_prototype(name) end
for name in pairs(prototypes.mod_data['fed-roles'].data.units) do unit_prototype(name) end
prototypes.entity['assembling-machine-1']={name='assembling-machine-1'}
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 400 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}
-- role_fairness_spec runs the fairness rule on a built supply graph.
local fielded={['swarm-1']=true,['runner-1']=true,['tank-1']=true,['artillery-1']=true}
package.loaded['campaign.brood_technology']={allowed=function() return fielded end,kept=function() return fielded end}

-- The machine loads the mod: the handlers of control.lua, with no module
-- loaded before. A machine that joins or reloads does so in mid game.
local handlers,nth,configure
local function load_mod()
  for name in pairs(package.loaded) do
    if name~='campaign.brood_technology' and (name:find('^%l+%.[%l_]+$')) then package.loaded[name]=nil end
  end
  handlers,nth={},{}
  script={active_mods={base='2.1.25'},on_init=function(h) configure=h end,on_configuration_changed=function() end,
    on_event=function(e,h) for _,name in ipairs(type(e)=='table' and e or {e}) do handlers[name]=h end end,
    on_nth_tick=function(n,h) nth[n]=h end,register_on_object_destroyed=function(object) return object.unique_id end}
  dofile(module_dir..'/control.lua')
end
-- The saved state as a load builds it: new tables, filled in another order.
local function copy(v,made)
  if type(v)~='table' or v.valid~=nil or v.create_unit_group then return v end
  if made[v] then return made[v] end
  local t,keys={},{}
  made[v]=t
  for key in pairs(v) do keys[#keys+1]=key end
  table.sort(keys,function(a,b)
    if type(a)~=type(b) then return type(a)<type(b) end
    return a>b
  end)
  for _,key in ipairs(keys) do t[key]=copy(v[key],made) end
  return t
end

local function at(x,y) return {x=x,y=y or 0} end
local function gap(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function raise(name,event)
  event.tick,event.name=game.tick,name
  handlers[name](event)
end

-- Groups: the members stand where the group stands.
local groups,next_group,destroyed={},100,{}
local function leave(u)
  local old=u.commandable.parent_group
  u.commandable.parent_group=nil
  if not (old and old.valid) then return end
  for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
  raise('on_unit_removed_from_group',{group=old,unit=u})
end
local function disband(g)
  g.valid,g.members=false,{}
  raise('on_object_destroyed',{registration_number=g.log.id})
end
local function group_at(x,y,scripted)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=scripted or false,force=f.enemy,
    surface=f.map,position=at(x,y),state=defines.group_state.gathering,members={},log={id=next_group}}
  function g.set_command(c)
    assert(g.valid,'a command for an invalid group')
    g.command,g.log.part,g.log.since,g.state=c,1,game.tick,defines.group_state.moving
  end
  function g.start_moving() end
  function g.add_member(u)
    leave(u)
    u.commandable.parent_group,u.commandable.command=g,nil
    g.members[#g.members+1]=u
    raise('on_unit_added_to_group',{group=g,unit=u})
  end
  function g.destroy()
    for _,u in ipairs(g.members) do
      u.commandable.parent_group=nil
      u.commandable.command={type=C.wander,radius=10,distraction=D.by_enemy}
    end
    g.valid,g.members=false,{}
    destroyed[#destroyed+1]=g.log.id
  end
  groups[#groups+1]=g
  return g
end
f.map.create_unit_group=function(q) return group_at(q.position.x,q.position.y,true) end
local units={}
local function unit(name,x,y,home)
  local u=f.entity('unit',name,x,y,f.enemy)
  u.prototype,u.health,u.max_health=unit_prototype(name),name:find('tank',1,true) and 120 or 40,120
  u.ai_settings={join_attacks=true,allow_try_return_to_spawner=true}
  u.commandable={spawner=home}
  function u.commandable.set_command(c) u.commandable.command,u.since=c,game.tick end
  function u.commandable.set_distraction_command(c) u.commandable.distraction_command=c end
  function u.destroy() u.valid=false end
  units[#units+1]=u
  return u
end
f.map.create_entity=function(q) return unit(q.name,q.position.x,q.position.y) end

-- The player's side: turrets that shoot one unit in reach per slot, and the
-- factories they guard.
local turrets={}
local function build(kind,name,x,y,health)
  local e=f.entity(kind,name,x,y,f.player)
  e.health,e.max_health,e.status,e.prototype=health,health,defines.entity_status.working,prototypes.entity[name]
  e.prototype.is_building=true
  return e
end
local function gun(x,y)
  local e=build('ammo-turret','gun-turret',x,y,400)
  turrets[#turrets+1]=e
  return e
end

local function die(u,cause)
  local g=u.commandable.parent_group
  raise('on_entity_died',{entity=u,cause=cause,damage_type={name='physical'},force=f.player})
  if g and g.valid then
    for i,e in ipairs(g.members) do if e==u then table.remove(g.members,i) break end end
  end
  u.valid=false
  if g and g.valid and #g.members==0 then disband(g) end
end
local function shoot()
  for _,e in ipairs(turrets) do
    local victim
    for _,u in ipairs(units) do
      if e.valid and u.valid and gap(u.position,e.position)<=18 and (not victim or gap(u.position,e.position)<gap(victim.position,e.position)) then
        victim=u
      end
    end
    if victim then
      victim.health=victim.health-30
      raise('on_entity_damaged',{entity=victim,cause=e,original_damage_amount=30,final_damage_amount=30,final_health=victim.health,force=f.player,
        damage_type={name='physical'}})
      if victim.health<=0 then die(victim,e) end
    end
  end
end

-- A group at its attack: every member in range of the nearest turret or factory
-- hits it. Nothing left to hit within the radius completes the attack.
local built={}
local function strike(g,target)
  local hit=0
  for _,u in ipairs(g.members) do
    if gap(u.position,target.position)<=math.max(4,u.prototype.attack_parameters.range) then hit=hit+4 end
  end
  if hit==0 then return end
  g.state=defines.group_state.attacking_target
  local cause=g.members[1]
  target.health=target.health-hit
  raise('on_entity_damaged',{entity=target,cause=cause,original_damage_amount=hit,final_damage_amount=hit,final_health=target.health,force=f.enemy,
    damage_type={name='physical'}})
  if target.health<=0 and target.valid then
    raise('on_entity_died',{entity=target,cause=cause,damage_type={name='physical'},force=f.enemy})
    target.valid=false
  end
end
local function nearest(p,radius)
  local best
  for _,e in ipairs(built) do
    if e.valid and gap(e.position,p)<=radius and (not best or gap(e.position,p)<gap(best.position,p)) then best=e end
  end
  return best
end
local function walk(g,to,reach)
  local left=gap(g.position,to)
  if left<=reach then return true end
  local pace=math.huge
  for _,u in ipairs(g.members) do pace=math.min(pace,u.prototype.speed) end
  local share=math.min(1,15*pace/left)
  g.position=at(g.position.x+(to.x-g.position.x)*share,g.position.y+(to.y-g.position.y)*share)
  for _,u in ipairs(g.members) do u.position=at(g.position.x,g.position.y) end
  return gap(g.position,to)<=reach
end
-- One slot of a command; true once it is done.
local function run(g,c)
  if c.type==C.stop then return game.tick-g.log.since>=(c.ticks_to_wait or math.huge) end
  if c.type==C.wander then return false end
  if c.type==C.compound then
    local part=c.commands[g.log.part]
    if not part then return true end
    if run(g,part) then g.log.part=g.log.part+1 end
    return not c.commands[g.log.part]
  end
  if c.type==C.attack then
    if not c.target.valid then return true end
    if walk(g,c.target.position,2) then strike(g,c.target) end
    return false
  end
  if c.type==C.attack_area then
    local target=nearest(g.position,c.radius+2) or nearest(c.destination,c.radius)
    if not target then return walk(g,c.destination,2) end
    if walk(g,target.position,2) then strike(g,target) end
    return false
  end
  return walk(g,c.destination,math.max(1,math.min(c.radius or 1,2)))
end
local function move()
  for i=1,#groups do
    local g=groups[i]
    if g.valid and g.command and #g.members>0 and run(g,g.command) and g.valid then
      g.command=nil
      g.state=defines.group_state.finished
      raise('on_ai_command_completed',{unit_number=g.unique_id,result=defines.behavior_result.success,was_distracted=false})
    end
  end
  for _,u in ipairs(units) do
    local c=u.valid and not u.commandable.parent_group and u.commandable.command
    if c and c.type==C.go_to_location then
      local left=gap(u.position,c.destination)
      local share=left>0 and math.min(1,15*u.prototype.speed/left) or 1
      u.position=at(u.position.x+(c.destination.x-u.position.x)*share,u.position.y+(c.destination.y-u.position.y)*share)
      if share==1 then
        u.commandable.command=nil
        raise('on_ai_command_completed',{unit_number=u.unit_number,result=defines.behavior_result.success,was_distracted=false})
      end
    end
  end
end

-- The host answers every question with the first of its picks on offer, or the
-- last option. delay is the time it takes: longer than the question's window it
-- answers too late.
local picks={mix={'siege','flood'},breach={'widen','push'},front={'^probe','^scout'},plan={'suppress'}}
local delay=30
local asked,replies=0,{}
local function pick(kind,options)
  for _,pattern in ipairs(picks[kind] or {}) do
    for _,o in ipairs(options) do if o.id:find(pattern) then return o.id end end
  end
  return options[#options].id
end
local function host()
  for i=asked+1,#f.packets do
    local p=f.packets[i]
    -- A menu too long for a packet is drawn up again: only the sent one counts.
    if p.kind=='observe' and not replies[p.request] then
      replies[p.request]={due=game.tick+delay,kind=p.group:match('^%l+'),packet={v=1,kind='choice',world=p.world,session=p.session,
        role=p.role,group=p.group,request=p.request,generation=p.generation,tick=p.tick,expires=p.expires,medianMs=800},of=p}
    end
  end
  asked=#f.packets
  for _,request in ipairs(ordered.keys(replies)) do
    local r=replies[request]
    if r.due and game.tick>=r.due then
      r.due,r.packet.option=nil,pick(r.kind,r.of.options)
      raise('on_udp_packet_received',{payload=helpers.table_to_json(r.packet),source_port=10,player_index=0})
    end
  end
end

-- What the run came to.
reached={}
checkpoints={}
local function watch()
  for _,wave in pairs(storage.fed_waves.records) do
    reached[wave.phase]=true
    if wave.support then reached.chain=true end
    if wave.half_of then reached.split=true end
    if wave.clutch then reached.clutch=true end
    if wave.phase=='holding' and wave.hold_deadline and game.tick<wave.hold_deadline then
      local grounds=storage.fed_questions and storage.fed_questions.grounds
      if grounds and grounds.of[wave.base] then reached.commit=true end
    end
  end
  if next(storage.fed_breaches.called) then reached.called=true end
  if storage.fed_director.peak_tick then reached.pause=true end
  for _,trip in pairs(storage.fed_combat.missions or {}) do reached['trip '..trip.spec.kind]=true end
end
local function play(to)
  while game.tick<to do
    game.tick=game.tick+15
    -- The engine reports a destroyed group after the tick that destroyed it.
    for i=1,#destroyed do raise('on_object_destroyed',{registration_number=destroyed[i]}) end
    destroyed={}
    move()
    shoot()
    host()
    nth[15]{tick=game.tick}
    watch()
    if game.tick%600==0 then checkpoints[#checkpoints+1]=game.tick..' '..canonical(storage) end
    for _=1,loads(game.tick) do
      storage=copy(storage,{})
      load_mod()
    end
  end
end
local function gather(x,y,melee,ranged)
  local g=group_at(x,y)
  for i=1,melee+ranged do
    local u=unit(i<=melee and 'small-biter' or 'small-spitter',x,y)
    u.commandable.parent_group=g
    g.members[i]=u
  end
  g.state=defines.group_state.moving
  raise('on_unit_group_finished_gathering',{group=g})
  return g
end

-- The map: two bases, and to the east of the first a factory behind a line of
-- three turrets, to the north one behind a single turret. The second base knows
-- a factory of its own.
local function nest(x,y)
  local n=f.entity('unit-spawner','biter-spawner',x,y,f.enemy)
  n.prototype.result_units={{unit='small-biter',spawn_points={{evolution_factor=0,weight=1}}}}
  n.prototype.spawn_cooldown={min=360,max=150}
  return n
end
local west,side,south=nest(0,0),nest(10,4),nest(0,600)
local east=build('assembling-machine','assembling-machine-1',250,0,300)
local north=build('assembling-machine','assembling-machine-1',0,-230,300)
local far=build('assembling-machine','assembling-machine-1',200,600,300)
local guns={gun(236,-14),gun(234,0),gun(236,14),gun(0,-216),gun(190,594),gun(190,606)}
for _,e in ipairs{east,north,far,guns[1],guns[2],guns[3],guns[4],guns[5],guns[6]} do built[#built+1]=e end

load_mod()
configure()
storage.fed_link.roles={operation='ready',tactic='ready',brain='off'}
storage.fed_link.session,storage.fed_link.world,storage.fed_link.host_port,storage.fed_link.status='s','w',10,'ready'
for _,n in ipairs{west,side,south} do
  for i=1,8 do raise('on_entity_spawned',{spawner=n,entity=unit('small-biter',n.position.x+2,n.position.y-i,n)}) end
end
local bases=require('field.bases')
local function card(e)
  return {id=e.unit_number,kind=e.type,name=e.name,position=at(e.position.x,e.position.y),origin=west.unit_number,seen=0,delivered=0,
    hops=0,trail={west.unit_number},productive=true,health=300,max_health=300,force_index=1,purpose='production',purpose_rank=3}
end
local function sighting(e) return {id=e.unit_number,name=e.name,type=e.type,position=at(e.position.x,e.position.y),reach=18,seen=0} end
local home=bases.book(storage.fed_combat,west)
local other=bases.book(storage.fed_combat,south)
home.cards,home.defenses={card(east),card(north)},{sighting(guns[1]),sighting(guns[2]),sighting(guns[3]),sighting(guns[4])}
other.cards,other.defenses={card(far)},{sighting(guns[5]),sighting(guns[6])}
storage.fed_director.credits,storage.fed_director.maturity,storage.fed_director.grace_until=40,100,0

play(600)
gather(3,3,8,4)
play(900)
gather(-3,3,8,4)
gather(2,602,3,0)
play(2400)
gather(3,3,12,0)
play(4600)
gather(2,602,12,0)
play(9000)
delay=400
gather(3,3,18,8)
gather(2,602,8,0)
play(9300)
gather(-3,3,12,0)
play(12000)
gather(2,602,155,0)
play(14400)

local questions,counts=require('campaign.wave_decisions').status(),require('field.funnel').status()
for _,how in ipairs{'answered','late'} do
  for kind,n in pairs(questions[how]) do
    if n>0 then reached[kind..' '..how]=true end
  end
end
reached.merged=counts.waves_merged>0
reached['clutch wave']=counts.clutch_waves>0
reached['probe home']=(counts.by_kind.recon_returned or {}).probe~=nil
