-- Traps (spec 5.2.7, ruling T37-12): a base remembers for good the gaps and breaches
-- in which its waves died, from what survivors report and from waves that did not come
-- back, leads no corridor through one and counts its losses as exposure.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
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
prototypes.mod_data,prototypes.item={},{}
prototypes.get_item_filtered=function() return {} end
prototypes.entity['gun-turret']={name='gun-turret',type='ammo-turret',get_max_health=function() return 480 end,
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1}}

local waves=require('campaign.waves')
local order=require('campaign.target_order')
local orders=require('campaign.wave_orders')
local targets=require('campaign.wave_targets')
local notes=require('campaign.wave_notes')
local traps=require('field.traps')
local trail=require('field.trail')
local breach=require('field.breach')
local bases=require('field.bases')
local contacts=require('field.contact_map')
local deaths=require('campaign.death_memory')
local s=require('field.engagements').state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
local book=base.book

local next_group=900
local function group(x,y,count)
  next_group=next_group+1
  local members={}
  for i=1,count do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.health,u.commandable=300,{}
    u.prototype.speed=.25
    u.prototype.attack_parameters={cooldown=30,damage_modifier=1,ammo_type={action={{type='direct',
      action_delivery={{type='instant',target_effects={{type='damage',damage={amount=60,type='physical'}}}}}}}}}
    members[i]=u
  end
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,force=f.enemy,surface=f.map,position={x=x,y=y},
    command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
  g.set_command=function(c) g.command=c g.log[#g.log+1]=c end
  g.destroy=function() g.valid,g.members=false,{} end
  g.add_member=function(u)
    local old=u.commandable.parent_group
    for i,e in ipairs(old.members) do if e==u then table.remove(old.members,i) break end end
    u.commandable.parent_group=g
    g.members[#g.members+1]=u
  end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function move(g,x,y)
  g.position={x=x,y=y}
  for _,u in ipairs(g.members) do u.position={x=x,y=y} end
end
local function gathered(g,tick)
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return waves.state().records[g.unique_id]
end
local function complete(g,tick)
  local before=#g.log
  g.command,game.tick=nil,tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
  assert(not g.valid or #g.log==before+1,'a completion did not give exactly one order')
end
-- Members die to a turret nobody saw, up to the whole wave.
local function die(g,count,tick)
  for _=1,count do
    local u=g.members[#g.members]
    waves.entity_died{entity=u,tick=tick,damage_type={name='physical'}}
    u.valid=false
    table.remove(g.members)
  end
  if #g.members==0 then g.valid=false end
  waves.poll(tick,{})
end
local function card(x,y,rank)
  local e=f.entity('assembling-machine','assembling-machine-1',x,y,f.player)
  return {id=e.unit_number,name=e.name,kind=e.type,position={x=x,y=y},seen=0,purpose_rank=rank or 3}
end
local function gap(x,y,tick) return {id=x..','..y,position={x=x,y=y},span=30,seen=tick or 0} end
local function hole(x,y,tick) return {position={x=x,y=y},tick=tick or 0,type='wall',near={}} end
local function gun(id,x,y,extra)
  local d={id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=18,seen=0}
  for k,v in pairs(extra or {}) do d[k]=v end
  return d
end
local function reset(cards)
  waves.dissolve_all('disabled')
  for name in pairs(book) do book[name]=nil end
  book.cards,book.defenses,book.deaths=cards or {},{},{}
end
local function at(list)
  local out={}
  for i,row in ipairs(list or {}) do out[i]=string.format('%d,%d:%g',row.position.x,row.position.y,row.lost) end
  return table.concat(out,' ')
end

-- The list: one row within 24 tiles, 32 at most, the oldest dropped first, no decay.
do
  local held={}
  traps.file(held,{x=10,y=0},5,100)
  assert(traps.at(held,{x=34,y=0})==held.traps[1] and not traps.at(held,{x=35,y=0}),'a trap does not reach 24 tiles')
  traps.file(held,{x=30,y=0},7,200)
  assert(at(held.traps)=='10,0:12' and held.traps[1].seen==200,'the second loss is another trap: '..at(held.traps))
  for i=1,31 do traps.file(held,{x=100*i,y=500},1,300+i) end
  assert(#held.traps==32 and held.traps[32].position.x==10)
  traps.file(held,{x=10,y=0},1,400)
  traps.file(held,{x=9000,y=0},1,401)
  assert(#held.traps==32 and traps.at(held,{x=10,y=0}) and not traps.at(held,{x=100,y=500}),'the oldest trap was not dropped first')
  -- A wave that did not come back is no trap yet, nor is the other half of it; a second is.
  held={}
  traps.lose(held,{x=0,y=0},1,5,100)
  traps.lose(held,{x=5,y=0},1,4,110)
  assert(not held.traps and at(held.lost_ways)=='0,0:9','one wave in two halves is '..at(held.traps)..' / '..at(held.lost_ways))
  traps.lose(held,{x=20,y=0},2,6,90000)
  assert(at(held.traps)=='20,0:15' and #held.lost_ways==0,'two lost waves are no trap: '..at(held.traps))
  traps.lose(held,{x=0,y=0},3,2,90100)
  assert(at(held.traps)=='20,0:17' and #held.lost_ways==0,'a wave lost in a trap: '..at(held.traps))
  for i=1,40 do traps.lose(held,{x=100*i,y=500},i,1,90200+i) end
  assert(#held.lost_ways==32 and held.lost_ways[32].position.x==900,'the lost ways have no bound')
  traps.clear(held,{x=3,y=0})
  traps.clear(held,{x=4000,y=510})
  assert(#held.traps==0 and #held.lost_ways==31,'what a wave came back through is still a trap')
  traps.clear({},{x=0,y=0})
end
print('PASS a base holds its 32 newest traps')

-- The wave keeps the gap or breach the base sent it through: on the corridor of its plan,
-- the breach it was called to, or on the walk to a staging point behind it; none while it
-- holds.
do
  local function way(wave) return wave.way and string.format('%d,%d:%g',wave.way.position.x,wave.way.position.y,wave.way.slots) end
  reset{card(200,0)}
  book.weak_points={gap(100,-60),{id='t',position={x=90,y=0},span=0,seen=0}}
  book.breaches={hole(100,7),hole(195,0)}
  local g=group(5,0,8)
  local wave=gathered(g,0)
  assert(wave.staging.x==200 and wave.phase=='staging','without a seen turret the wave walks to its target')
  assert(way(wave)=='195,0:8','the walk to the staging point leads through '..tostring(way(wave)))
  -- Lost while it holds, it proves nothing, nor on a walk that leads through no hole.
  move(g,wave.staging.x,0)
  complete(g,300)
  assert(wave.phase=='holding' and not wave.way)
  die(g,8,400)
  assert(not book.lost_ways,'a wave that held is lost in '..at(book.lost_ways))
  book.breaches={hole(100,7)}
  g=group(5,0,8)
  wave=gathered(g,500)
  assert(wave.phase=='staging' and not wave.way,'a hole beside its walk')
  die(g,8,600)
  assert(not book.lost_ways)
  -- Lost on the way through one, it does.
  book.breaches={hole(100,6)}
  g=group(5,0,8)
  wave=gathered(g,700)
  die(g,8,800)
  assert(at(book.lost_ways)=='100,6:8','the wave is lost in '..at(book.lost_ways))
  -- When the staging point moves before the hole, what was on its way through it is so no
  -- longer.
  book.breaches={hole(195,0)}
  g=group(5,0,8)
  wave=gathered(g,900)
  move(g,wave.staging.x,0)
  complete(g,1200)
  local coming=gathered(group(5,0,8),1210)
  assert(wave.phase=='holding' and coming.staging.x==200 and way(coming)=='195,0:8')
  -- What walks back there as a reserve keeps the way it was sent.
  local back=gathered(group(5,0,8),1210)
  back.phase,back.arrival,back.way='regrouping','reserve',{position={x=300,y=0},slots=8}
  book.defenses={gun(50,200,4)}
  waves.decide(1260,{difficulty='medium'})
  assert(back.staging==coming.staging and way(back)=='300,0:8','the reserve was sent through '..tostring(way(back)))
  assert(coming.phase=='staging' and coming.staging.x<180 and not coming.way,'walking to '..coming.staging.x..' it is through '..tostring(way(coming)))
  -- A hole before which it stages is none it is led through.
  reset{card(200,0)}
  book.defenses={gun(50,200,0)}
  book.weak_points={gap(175,0)}
  g=group(5,0,8)
  wave=gathered(g,0)
  assert(wave.staging.x<175 and not wave.way,'the wave is led through a hole behind its staging point')
  -- Its plan leads it through that.
  move(g,wave.staging.x,0)
  complete(g,300)
  complete(g,3600)
  assert(wave.phase=='dispatched' and way(wave)=='175,0:8','the dispatch leads through '..tostring(way(wave)))
  -- It knows better than its base: it saw the hole closed.
  book.weak_points,book.breaches=nil,{hole(150,0)}
  local points={{x=0,y=0},{x=200,y=0}}
  assert(breach.led(s,wave,points,10).x==150)
  notes.of(wave).closed={['150,0']=5}
  assert(not breach.led(s,wave,points,10),'the wave is led through a hole it saw closed')
  -- A trap is a way in as long as it is known, also when nothing else tells of it.
  traps.file(book,{x=120,y=0},5,10)
  assert(breach.led(s,wave,points,10).x==120,'a way through a trap is none')
  -- Of the holes on several legs the one nearest to the way.
  book.traps,book.breaches=nil,{hole(50,4),hole(100,60)}
  notes.of(wave).closed=nil
  -- Beside its way, farther than the hole is wide and 6 tiles, it is led through none.
  for _,row in ipairs{{hole(50,6),50},{hole(50,7)},{hole(50,-7)},{gap(50,21),50},{gap(50,22)},
    {hole(96,0),96},{hole(97,0)}} do
    book.breaches,book.weak_points=row[1].type and {row[1]},not row[1].type and {row[1]} or nil
    local p=breach.led(s,wave,{{x=0,y=0},{x=100,y=0}},10)
    assert((p and p.x)==row[2],'the way past '..row[1].position.x..','..row[1].position.y..' leads through it or not')
  end
  book.weak_points,book.breaches=nil,{hole(50,4),hole(100,60)}
  assert(breach.led(s,wave,{{x=0,y=0},{x=100,y=0},{x=100,y=200}},10).y==60)
  assert(breach.led(s,wave,{{x=100,y=200},{x=100,y=0},{x=0,y=0}},10).y==60,'the last leg counts more than the nearest hole')
  -- A plan that goes through a hole leads it through that, not through one beside its way.
  reset{card(200,0)}
  book.defenses={gun(50,200,0)}
  book.weak_points={gap(175,20),gap(160,2)}
  g=group(5,0,8)
  wave=gathered(g,0)
  move(g,wave.staging.x,0)
  complete(g,300)
  for _,o in ipairs((order.options(s,wave,300))) do
    if o.corridor and o.corridor.weak_point and o.corridor.weak_point.position.y==20 then orders.hold(wave,orders.take(wave,o)) end
  end
  assert(wave.corridor.weak_point,'the plan through the hole is not offered')
  complete(g,3600)
  assert(wave.phase=='dispatched' and way(wave)=='175,20:8','the plan leads through '..tostring(way(wave)))
  -- What it does not know of, a wave lost beside it made.
  reset{card(200,0)}
  g=group(5,0,8)
  wave=gathered(g,0)
  notes.of(wave).breaches={hole(150,0)}
  assert(not breach.led(s,wave,{{x=0,y=0},{x=200,y=0}},10),'the base knows a hole only its wave knows')
  -- The breach it was called to, its split half with its own slots.
  local entry={id=1,position={x=150,y=40},tick=0,type='wall',near={},turrets={},waves=0,assigned={}}
  breach.state().queue={entry}
  breach.join(wave,entry,10)
  assert(way(wave)=='150,40:8','the called wave keeps '..tostring(way(wave)))
  breach.state().queue={}
  -- A reserve came back from there.
  wave.breach,wave.phase,wave.arrival,wave.staging=nil,'regrouping','reserve',{x=50,y=0}
  wave.steps={{type='go_to',destination={x=50,y=0},radius=8,distraction='none'}}
  wave.dispatch_slots=8
  move(g,50,0)
  complete(g,400)
  assert(wave.reserve and not wave.way,'a reserve is still sent through '..tostring(way(wave)))
end
print('PASS a wave keeps the way its base sent it through')

-- A wave lost for good leaves its way: the second makes the gap a trap.
do
  local function known()
    reset{card(200,0)}
    book.defenses={gun(50,200,0)}
    book.weak_points={gap(175,4)}
  end
  known()
  local function sent(count,tick)
    local g=group(5,0,count)
    local wave=gathered(g,tick)
    move(g,wave.staging.x,0)
    complete(g,tick+300)
    if wave.phase~='dispatched' then complete(g,tick+3700) end
    assert(#wave.track==1 and wave.track[1].x==g.position.x and wave.track[1].y==g.position.y,'its track does not begin where it left')
    assert(wave.way and wave.way.position.y==4,'the wave has no way through its gap')
    return g,wave
  end
  local g=sent(8,0)
  die(g,8,4000)
  assert(not book.traps and at(book.lost_ways)=='175,4:8','the first loss files '..at(book.traps)..' / '..at(book.lost_ways))
  -- Split in two, both halves lost: one wave.
  known()
  game.map_settings.unit_group.max_unit_group_size=5
  local wave
  g,wave=sent(8,5000)
  game.map_settings.unit_group.max_unit_group_size=200
  local other
  for _,w in pairs(waves.state().records) do if w.half_of==wave.id then other=w end end
  assert(other and wave.way.slots==4 and other.way.slots==4 and other.way~=wave.way,'the split half has no way of its own')
  die(g,4,9000)
  die(other.group,4,9100)
  assert(not book.traps and at(book.lost_ways)=='175,4:8','a split wave is two: '..at(book.traps)..' / '..at(book.lost_ways))
  g=sent(6,10000)
  die(g,6,14000)
  assert(at(book.traps)=='175,4:14' and #book.lost_ways==0,'two lost waves: '..at(book.traps))
  -- A third, which nobody saw die, adds its slots; one dissolved on its way home too.
  traps.file(book,{x=175,y=4},3,14200)
  assert(at(book.traps)=='175,4:17')

  -- Sent at the gun with an open hole 20 tiles beside: two such waves are no evidence
  -- against it (review 6).
  reset{card(260,0)}
  book.defenses={gun(50,200,12),gun(51,260,0)}
  for i=1,2 do
    book.breaches={hole(200,-20,10000+5000*i)}
    g=group(5,0,8)
    wave=gathered(g,10000+5000*i)
    move(g,wave.staging.x,wave.staging.y)
    complete(g,10000+5000*i+300)
    if wave.phase~='dispatched' then complete(g,10000+5000*i+3600) end
    assert(wave.phase=='dispatched' and not wave.corridor.weak_point and not wave.way,'the wave was sent through a hole beside its way')
    die(g,8,10000+5000*i+3700)
  end
  assert(not book.traps and not book.lost_ways and #breach.weak_points(book,base.anchor,{x=260,y=0},30000)==1)
end
print('PASS the second wave lost on its way through a gap makes it a trap')

-- Survivors: their wave came in through the hole, lost half its slots and destroyed
-- nothing behind it. The base learns it with the notes, once.
do
  local function came_back(lost,razed,phase,dispatched,beside)
    reset()
    local g=group(500,0,8)
    local wave=waves.register(g,base.id,0)
    wave.phase,wave.dispatch_slots,wave.sent,wave.staging=phase or 'home',dispatched,true,{x=100,y=0}
    wave.steps={{type='stop',ticks=600,distraction='none'}}
    wave.inside={position={x=300,y=0},tick=100,slots=8,razed=razed,beside=beside}
    wave.way={position={x=300,y=0},slots=8}
    die(g,lost,200)
    assert(not book.traps,'the base knows of a trap before its wave is back')
    move(g,20,0)
    notes.deliver(s,wave,300)
    return wave,g
  end
  local wave=came_back(4)
  assert(at(book.traps)=='300,0:4' and book.traps[1].seen==100,'half its slots lost: '..at(book.traps))
  notes.deliver(s,wave,400)
  notes.death(wave,wave.group.members[1],nil,1)
  notes.deliver(s,wave,500)
  assert(at(book.traps)=='300,0:4','the trap was told twice: '..at(book.traps))
  waves.dead(wave,600)
  assert(at(book.traps)=='300,0:4' and not book.lost_ways,'a wave that told of its trap is lost in it as well')
  came_back(3)
  assert(not book.traps,'less than half its slots make a trap')
  came_back(5,nil,nil,12)
  assert(at(book.traps)=='300,0:9','the dispatch slots do not count: '..at(book.traps))
  -- A wave on a march was never sent with a number of slots.
  local marched=came_back(0)
  marched.inside.slots,marched.slots=10,5
  assert(notes.deliver(s,marched,350) and at(book.traps)=='300,0:5','the slots it came in with do not count')
  came_back(4,true)
  assert(not book.traps,'a wave that destroyed a building came out of a trap')
  came_back(4,nil,nil,nil,true)
  assert(not book.traps,'a wave that came in through no hole known made one a trap')
  for _,phase in ipairs{'dispatched','breach'} do
    came_back(4,nil,phase)
    assert(not book.traps,'a wave still fighting told of a trap')
  end
  -- Nothing else is news: the verdict alone is.
  local g
  wave,g=came_back(0)
  wave.slots=3
  assert(notes.deliver(s,wave,350) and at(book.traps)=='300,0:5','a trap alone is no news')
  -- The last of it tells in the tick it is dissolved, and is not lost beside it.
  wave,g=came_back(0,nil,'dispatched')
  wave.slots,game.tick=0.5,400
  local slots_of=waves.slots
  waves.slots=function() return .5 end
  die(g,7,400)
  waves.slots=slots_of
  assert(wave.phase=='released' and #book.traps==1 and not book.lost_ways,'the last survivor told nothing')
end
print('PASS survivors make a hole a trap')

-- A wave that destroyed a building behind the hole and told its base of it from the field
-- is no evidence for a trap, however it ends; and its hole begins anew: no wave lost there
-- before it counts. One whose base heard nothing is lost as any other.
do
  local function fights(tick,razed,tells,beside)
    local g=group(80,0,8)
    local wave=waves.register(g,base.id,tick)
    wave.phase,wave.dispatch_slots,wave.sent,wave.staging='dispatched',8,true,{x=30,y=0}
    wave.steps={{type='stop',ticks=600,distraction='none'}}
    wave.inside,wave.way={position={x=60,y=0},tick=tick,slots=8,razed=razed,beside=beside},{position={x=60,y=0},slots=8}
    if not tells then move(g,5000,0) end
    notes.deliver(s,wave,tick+50)
    die(g,8,tick+90)
  end
  reset()
  book.breaches={hole(60,0)}
  for i=1,2 do fights(1000*i,true,true) end
  assert(not book.traps and #(book.lost_ways or {})==0 and #breach.weak_points(book,base.anchor,{x=120,y=0},3000)==1,
    'a hole its waves destroyed much behind is '..at(book.traps)..' / '..at(book.lost_ways))
  -- One lost before a success and one after it are no two in a row.
  reset()
  fights(1000)
  fights(2000,true,true)
  fights(3000)
  assert(not book.traps and at(book.lost_ways)=='60,0:8','the losses before and after a success: '..at(book.traps))
  fights(4000,true)
  assert(at(book.traps)=='60,0:16','a wave nobody heard of is no loss: '..at(book.traps)..' / '..at(book.lost_ways))
  -- What it destroyed after it came in beside the hole speaks neither for nor against it.
  reset()
  fights(1000)
  fights(2000,true,true,true)
  assert(not book.traps and at(book.lost_ways)=='60,0:8','a wave beside the hole counts for it: '..at(book.traps)..' / '..at(book.lost_ways))
  -- A trap stays for a wave that still fights behind it, and ends once it comes back.
  reset()
  traps.file(book,{x=60,y=0},5,50)
  local g=group(80,0,8)
  local wave=waves.register(g,base.id,100)
  wave.phase,wave.dispatch_slots,wave.sent,wave.steps='breach',8,true,{{type='stop',ticks=600,distraction='none'}}
  wave.inside={position={x=60,y=0},tick=100,slots=8,razed=true}
  assert(notes.deliver(s,wave,200) and #book.traps==1,'a wave behind a trap ended it')
  assert(not notes.deliver(s,wave,215),'the wave tells of it twice')
  wave.phase='home'
  wave.inside.beside=true
  assert(notes.deliver(s,wave,300) and #book.traps==1,'a wave that came in beside the trap ended it')
  wave.inside.beside,wave.inside.told=nil,nil
  assert(notes.deliver(s,wave,315) and #book.traps==0,'the wave came back out of the trap and it stays')
end
print('PASS a wave known to have destroyed something behind a hole is no evidence for a trap')

-- A hole on the walk to its staging point: the wave holds behind the line and is inside as
-- soon as it leaves, not before (review 7). What it destroys then counts for the hole.
do
  local wall={}
  for y=-30,30 do if math.abs(y)>2 then wall[#wall+1]=f.entity('wall','stone-wall',100,y,f.player) end end
  local tick
  local function known(x)
    reset{card(x or 200,0)}
    tick=0
    book.breaches={hole(100,0)}
  end
  local function poll()
    tick=tick+15
    game.tick=tick
    waves.poll(tick,{})
  end
  -- A wave gathers and walks over the places to its staging point, 2 tiles in a slot.
  local function comes(count,...)
    local g=group(5,0,count or 8)
    local wave=gathered(g,tick)
    assert(wave.phase=='staging' and wave.staging.x>100 and wave.way.position.x==100,'the wave stages before the hole')
    local way={...}
    way[#way+1]=wave.staging
    for _,q in ipairs(way) do
      repeat
        local p=g.position
        local d=math.max(1,math.sqrt((p.x-q.x)^2+(p.y-q.y)^2)/2)
        move(g,p.x+(q.x-p.x)/d,p.y+(q.y-p.y)/d)
        poll()
        assert(not wave.inside,'a wave on the walk to its staging point is inside')
      until d==1
    end
    return g,wave
  end
  local function holds(...)
    local g,wave=comes(...)
    complete(g,tick)
    for _=1,4 do poll() end
    assert(wave.phase=='holding' and not wave.inside and not wave.way,'a wave that holds is inside')
    return g,wave
  end
  local function leaves(wave)
    tick=tick+3600
    complete(wave.group,tick)
  end
  local function came_in(wave,slots)
    local way=wave.inside
    return wave.phase=='dispatched' and way and way.position.x==100 and way.position.y==0 and way.slots==slots and not way.beside
  end

  -- One wave dies on its walk through the hole. The next goes through, destroys a building,
  -- fights on with half its slots and comes home. The third dies as the first: no trap.
  local function dies()
    local g=group(5,0,8)
    gathered(g,tick)
    die(g,8,tick)
  end
  known()
  dies()
  assert(at(book.lost_ways)=='100,0:8')
  tick=1000
  local g,wave=holds()
  leaves(wave)
  assert(came_in(wave,8) and not wave.track,'a wave that held behind the hole is not inside')
  waves.hit{entity=f.entity('assembling-machine','assembling-machine-1',205,5,f.player),cause=g.members[1],final_health=0,
    final_damage_amount=50,tick=tick}
  die(g,4,tick)
  assert(wave.phase=='dispatched' and wave.inside.razed,'with half its slots a wave inside is '..wave.phase)
  waves.release(wave,'test')
  move(g,10,0)
  while wave.phase=='home' do
    tick=tick+15
    complete(g,tick)
  end
  assert(wave.phase=='done' and #book.lost_ways==0,'after a success behind the hole: '..at(book.lost_ways))
  book.cards={card(200,0)}
  dies()
  assert(not book.traps and at(book.lost_ways)=='100,0:8','a hole a wave destroyed something behind is a trap: '..at(book.traps))

  -- Its way bends through the hole, more than 64 places before the staging point.
  known(370)
  g,wave=holds(8,{x=60,y=60},{x=98,y=0},{x=102,y=0},{x=140,y=-60})
  assert(#wave.track<=64)
  leaves(wave)
  assert(came_in(wave,8),'a wave that came round to the hole is not inside')

  -- It merges behind the hole, as the larger and as the smaller one.
  for _,counts in ipairs{{6,5},{5,6}} do
    known()
    g,wave=holds(counts[1])
    local other
    g,other=comes(counts[2])
    g.command=nil
    waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
    local whole=counts[1]>counts[2] and wave or other
    assert(whole.phase=='holding' and whole.slots==11,'the waves did not merge')
    leaves(whole)
    assert(came_in(whole,11),'a wave that merged behind the hole is not inside')
  end

  -- Its group is formed anew there.
  known()
  g,wave=holds()
  for _,u in ipairs(g.members) do u.commandable.parent_group=nil end
  g.valid=false
  poll()
  assert(wave.group~=g and wave.slots==8 and wave.phase=='holding','the wave has no new group')
  wave.group.command=nil
  waves.on_command_completed{unit_number=wave.group.unique_id,result=defines.behavior_result.success,tick=tick+3600}
  assert(came_in(wave,8),'a wave formed anew behind the hole is not inside')

  -- Nobody knows of the hole yet when it leaves. Half of it falls back behind the hole, and
  -- leaves again with a wave that came later, once the base knows.
  known()
  g,wave=holds(10)
  book.breaches=nil
  leaves(wave)
  assert(wave.phase=='dispatched' and not wave.inside,'a wave is inside by a hole nobody knows')
  die(g,5,tick)
  for _=1,4 do poll() end
  assert(wave.phase=='regrouping','with half its slots a wave outside is '..wave.phase)
  complete(g,tick)
  book.breaches={hole(100,0)}
  poll()
  assert(wave.phase=='holding' and not wave.inside)
  complete((comes(4)),tick)
  assert(wave.phase=='holding' and wave.slots==9,'the reserve did not merge')
  leaves(wave)
  assert(came_in(wave,9),'a reserve that leaves from behind the hole is not inside')

  -- It splits as it leaves: each half came in there.
  known()
  g,wave=holds()
  game.map_settings.unit_group.max_unit_group_size=5
  leaves(wave)
  game.map_settings.unit_group.max_unit_group_size=200
  local half
  for _,w in pairs(waves.state().records) do half=w.half_of==wave.id and w or half end
  assert(came_in(wave,4) and came_in(half,4) and half.inside~=wave.inside,'half a wave that held behind the hole is not inside')

  -- It leaves for a turret: it stands behind the line, not at it.
  known()
  book.defenses={gun(50,200,10)}
  local turret=f.entity('ammo-turret','gun-turret',200,10,f.player)
  turret.unit_number=50
  g,wave=holds()
  leaves(wave)
  assert(wave.plan=='suppress' and came_in(wave,8),'a wave that leaves from behind the hole for a turret is not inside')

  -- What walks back out of the hole is outside.
  known()
  g,wave=comes()
  for x=200,60,-2 do
    move(g,x,0)
    poll()
  end
  wave.staging={x=60,y=0}
  complete(g,tick)
  leaves(wave)
  for _=1,4 do poll() end
  assert(wave.phase=='dispatched' and not wave.inside and wave.track,'a wave that walked back out of the hole is inside')
  f.bury(turret)
  for _,w in ipairs(wall) do f.bury(w) end

  -- Nothing stands any more where the wave walks past on its way to its staging point: an
  -- outpost of turrets was razed there (review 8). It leaves from before the next one, so it
  -- is outside, falls back with half its slots, and tells of no trap at the razed place.
  local function razed()
    reset{card(300,0)}
    tick=0
    book.breaches={hole(100,0),hole(102,12)}
    for _,b in ipairs(book.breaches) do b.type='ammo-turret' end
  end
  local guns={}
  for i,y in ipairs{-6,0,6} do
    guns[i]=f.entity('ammo-turret','gun-turret',290,y,f.player)
    guns[i].health=400
  end
  for _,size in ipairs{200,6} do
    razed()
    for i,e in ipairs(guns) do book.defenses[i]=gun(e.unit_number,290,e.position.y) end
    g,wave=holds(10)
    assert(wave.staging.x>200 and wave.staging.x<290)
    game.map_settings.unit_group.max_unit_group_size=size
    leaves(wave)
    game.map_settings.unit_group.max_unit_group_size=200
    local count=0
    for _,w in pairs(waves.state().records) do
      count=count+1
      for x=1,3 do
        move(w.group,wave.staging.x+2*x,0)
        poll()
      end
      assert(w.phase=='dispatched' and not w.inside and w.track,'a wave before the next outpost is inside the razed one')
    end
    assert(count==(size==6 and 2 or 1),'the wave went in '..count..' groups')
    die(g,math.ceil(#g.members/2),tick)
    for _=1,4 do poll() end
    assert(wave.phase=='regrouping','with half its slots a wave outside is '..wave.phase)
    waves.release(wave,'test')
    move(g,10,0)
    while wave.phase=='home' do
      tick=tick+15
      complete(g,tick)
    end
    assert(wave.phase=='done' and not book.traps,'a trap at a razed outpost: '..at(book.traps))
  end
  -- What it walks past after it left counts, unless it stages anew behind the razed place.
  for _,anew in ipairs{false,true} do
    razed()
    g=group(5,0,8)
    wave=gathered(g,tick)
    wave.staging={x=60,y=0}
    move(g,60,0)
    complete(g,tick)
    leaves(wave)
    assert(wave.phase=='dispatched' and not wave.inside)
    if anew then wave.phase,wave.arrival,wave.staging='staging','staging',{x=200,y=0} end
    for x=62,200,2 do
      move(g,x,0)
      poll()
    end
    if anew then
      complete(g,tick)
      leaves(wave)
      assert(wave.phase=='dispatched' and not wave.inside,'a wave that staged anew is inside the razed outpost')
    else assert(wave.inside and wave.inside.position.x==100,'a wave that was sent past the razed outpost is outside') end
  end
  -- It went on from there to its next target before its base learned of the razed place.
  razed()
  local learned=book.breaches
  book.breaches=nil
  g=group(5,0,8)
  wave=gathered(g,tick)
  wave.staging={x=60,y=0}
  move(g,60,0)
  complete(g,tick)
  leaves(wave)
  for x=62,200,2 do
    move(g,x,0)
    poll()
  end
  assert(not breach.passed(s,wave,tick,true) and wave.phase=='dispatched')
  book.breaches=learned
  move(g,202,0)
  poll()
  assert(wave.inside and wave.inside.position.x==100,'the way of a wave begins anew with each target')
  for _,e in ipairs(guns) do f.bury(e) end
end
print('PASS a wave that holds behind a hole is inside once it leaves')

-- A trap ends when a wave comes back alive that destroyed something behind it, or when
-- a unit saw the turrets gone that covered it; never with time.
do
  reset()
  traps.file(book,{x=300,y=0},5,50)
  traps.lose(book,{x=600,y=0},1,5,50)
  local g=group(20,0,8)
  local wave=waves.register(g,base.id,0)
  wave.phase,wave.steps='home',{{type='stop',ticks=600,distraction='none'}}
  for _,x in ipairs{300,600} do
    wave.inside={position={x=x,y=10},tick=100,slots=8,razed=true}
    assert(notes.deliver(s,wave,200),'a way that is none is no news')
  end
  assert(#book.traps==0 and #book.lost_ways==0,'the base still holds '..at(book.traps)..' / '..at(book.lost_ways))

  local function left(defenses)
    book.traps=nil
    traps.file(book,{x=300,y=0},5,1000)
    book.defenses=defenses
    trail.open_traps(book)
    return #book.traps==1
  end
  assert(left{} and left{gun(1,400,0,{destroyed=2000})},'a trap ended without its turrets')
  assert(left{gun(1,310,0)} and not left{gun(1,310,0,{destroyed=2000})} and not left{gun(1,310,0,{unconfirmed=2000})},
    'a trap outlives its turret')
  assert(left{gun(1,310,0,{destroyed=2000}),gun(2,290,0)} and not left{gun(1,310,0,{destroyed=2000}),gun(2,400,0)},
    'a trap with a turret left ended, or one covered from afar did not')
  assert(left{gun(1,310,0,{destroyed=900})},'a turret that was gone before it ended the trap')
  assert(left{gun(1,325.9,0)} and not left{gun(1,325.9,0,{destroyed=2000})} and left{gun(1,326.1,0,{destroyed=2000})},
    'a turret within reach and 8 tiles covers the hole')
  -- The marks come home with a wave.
  left{gun(1,310,0)}
  wave.inside,wave.notes=nil,nil
  notes.of(wave).gone={[1]=2500}
  assert(notes.deliver(s,wave,3000) and #book.traps==0,'the wave saw the turret gone and the trap stays')
end
print('PASS a trap ends with its turrets or with a wave that comes back from behind it')

-- A trap is no weak point: no bonus for the sector behind it, no corridor through it, no
-- place to look again and none to call a wave to, until it ends.
do
  local goal=card(200,0)
  reset{goal}
  goal.weak_point=gap(100,5)
  local sector=contacts.sector(goal.position)
  local function score() return targets.candidates(s,base.id,100)[1].score end
  local function corridors()
    local wave={base=base.id,group=group(50,0,8),members={},slots=8,target={kind='sector',card=goal,sector=sector,goal={x=200,y=0}}}
    for _,u in ipairs(wave.group.members) do wave.members[u.unit_number]=true end
    local list={}
    for _,c in ipairs(order.corridors(s,wave,100)) do list[#list+1]=c.weak_point and c.section or c.kind end
    table.sort(list)
    return table.concat(list,' ')
  end
  local function filed(gaps,holes)
    book.weak_points,book.breaches,book.traps=gaps,holes,nil
    local open_score,open_ways=score(),corridors()
    traps.file(book,{x=110,y=5},0,50)
    local shut_score,shut_ways=score(),corridors()
    book.traps=nil
    return open_score..' '..shut_score..' '..open_ways..' / '..shut_ways
  end
  assert(filed({gap(100,5)})=='-2 0 100,5 direct / direct left right',filed({gap(100,5)}))
  assert(filed(nil,{hole(100,5)})=='-2 0 100,5 direct / direct left right',filed(nil,{hole(100,5)}))
  goal.weak_point=nil
  -- A gap its card was not seen through gives a corridor, not a bonus.
  assert(filed({gap(100,5)})=='0 0 100,5 direct / direct left right',filed({gap(100,5)}))
  book.weak_points,book.breaches=nil,nil

  -- The scouts: a new trail looks through a filed gap again, not through a trap, and a
  -- gap filed at one is none.
  local unit=f.entity('unit','small-biter',0,0,f.enemy)
  unit.prototype={vision_distance=40,speed=.3}
  f.map.get_pollution=function(p) return p.x end
  local function revisit()
    book.weak_points={gap(100,5)}
    local op={spec={kind='trail'},scout=unit,nest=home,field_notes={cards={},defenses={}}}
    trail.begin(op,nil,100,nil,book)
    return op.field_notes.trail.revisit
  end
  assert(revisit(),'the trail does not look through its gap')
  traps.file(book,{x=110,y=5},5,50)
  assert(not revisit(),'a scout goes to look through a trap')
  f.map.get_pollution=function() return 0 end

  -- The calls: nobody is called to a trap its own base knows, nor by a base that knows it.
  local function called()
    waves.dissolve_all('disabled')
    local wave=waves.register(group(90,0,4),base.id,0)
    wave.phase,wave.sent,wave.dispatch_slots,wave.steps='dispatched',true,4,{{type='stop',ticks=600,distraction='none'}}
    storage.fed_breaches=nil
    breach.state().queue={{id=1,position={x=100,y=0},tick=0,type='wall',base=77,near={},turrets={},waves=0,assigned={}}}
    local near=breach.open_near(s,base.id,{x=90,y=0},60,{difficulty='medium'})
    return #breach.update(s,60,{difficulty='medium'},function() end),near~=nil
  end
  local n,near=called()
  assert(n==0 and not near,'a wave was called to a trap')
  book.traps=nil
  n,near=called()
  assert(n==1 and near,'the wave was not called to the hole')
  storage.fed_breaches=nil
end
print('PASS a trap is no weak point')

-- A walk that passes a trap carries its losses: the wave stages before it and takes the
-- way round, with no seen turret at all; the sector behind it counts them once; and when
-- every way in is a trap the wave attacks.
do
  local goal=card(200,0)
  reset{goal}
  local function plan(count)
    local wave=gathered(group(5,0,count or 8),0)
    local g=wave.group
    local staging=wave.staging.x
    move(g,wave.staging.x,wave.staging.y)
    complete(g,300)
    return staging,wave
  end
  local staging,wave=plan()
  assert(staging==200,'without a trap it stages at '..staging)
  reset{goal}
  traps.file(book,{x=140,y=0},5,0)
  staging,wave=plan()
  assert(staging==104,'the wave stages at '..staging..', not before the trap')
  local by={}
  for _,c in ipairs(wave.planned.corridors) do by[c.kind]=c end
  assert(by.direct.exposure==5 and by.left.exposure==0 and by.right.exposure==0,'the exposure of the ways')
  assert(wave.corridor.kind=='left' and wave.corridor.estimate.win==1 and wave.corridor.cost==0,'the wave takes '..wave.corridor.kind)
  -- 48 tiles of the walk lie in the trap, at a group pace of .125 per tick; 5 of 8 slots may die.
  local e=by.direct.estimate
  assert(math.abs(e.time_under_fire-384)<1e-6 and e.win==3/8 and e.band=='medium','the walk through the trap: '..e.time_under_fire..' '..e.win)
  assert(trail.exposure({},by.direct.path)==0)
  -- The flank's path leads by where the wave holds: a group that takes over on the way to
  -- the flank goes there first, one past it does not.
  assert(wave.steps[2].type=='compound' and #wave.steps[2].commands==2 and wave.corridor.path[2].x==staging)
  local flank,at_goal=wave.corridor.staging,{x=200,y=0}
  local function left(a,b,way)
    local taken={group={position={x=(a.x+b.x)/2,y=(a.y+b.y)/2}},steps={wave.steps[2]},step=1,staging={x=staging,y=0},corridor=way}
    orders.take_over(taken)
    return #taken.steps[1].commands
  end
  assert(left({x=staging,y=0},flank,wave.corridor)==2 and left(flank,at_goal,wave.corridor)==1,'a group that takes over skips its flank')
  local aside,hole,near={x=100,y=100},{x=200,y=100},{x=112,y=20}
  assert(left(near,near,{staging=aside,path={{x=0,y=0},aside,hole,near}})==1,'a group behind the hole goes back to the flank')
  -- So a trap beside the way from the base to the flank, which the wave does not go, is none
  -- on it.
  traps.file(book,{x=100,y=50},7,10)
  for _,c in ipairs(order.corridors(s,{base=base.id,group=wave.group,members=wave.members,slots=8,target=wave.target},320)) do by[c.kind..'2']=c end
  assert(by.right2 and by.right2.exposure==0 and by.right2.estimate.win==1 and by.direct2.exposure==5,'a trap beside the way bars the flank')
  table.remove(book.traps,1)
  -- More than the wave has: nothing survives, never less.
  traps.file(book,{x=140,y=0},500,10)
  assert(order.refresh(s,wave,by.direct,320).estimate.win==0,'the chance fell below nothing')
  -- The wave that is inside has the trap behind it.
  wave.inside={position={x=140,y=0},tick=10,slots=8}
  assert(order.refresh(s,wave,by.direct,320).estimate.win==1,'a wave inside counts the trap it came through')

  -- The goal close behind the hole: every way ends within 24 tiles of it, and the one
  -- with the fewest steps there is the best.
  reset{goal}
  traps.file(book,{x=180,y=0},5,0)
  staging,wave=plan()
  assert(staging==144 and wave.corridor.kind~='direct','close behind a trap the wave takes '..wave.corridor.kind)
  assert(wave.corridor.exposure==5)
  -- Without a direct way the flank with the fewest steps in it, here the right one.
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(_,p) return math.abs(p.y)>1 and {x=p.x,y=p.y} or nil end
  traps.file(book,{x=195,y=-8},1,10)
  wave=waves.register(group(5,0,8),base.id,0)
  wave.target={kind='sector',card=goal,goal=goal.position}
  for _,y in ipairs{-8,8} do
    book.traps={{position={x=195,y=y},seen=0,lost=5}}
    local c=orders.approach(s,wave)
    assert(c.staging.y*y<0,'the flank through more of the trap: '..c.staging.x..','..c.staging.y)
  end
  f.map.find_non_colliding_position=find
  -- One close to the base holds the wave as far off as it can, before the base.
  for _,row in ipairs{{60,24},{37,1},{30,1}} do
    reset{goal}
    traps.file(book,{x=row[1],y=0},5,0)
    staging=plan()
    assert(staging==row[2],'before a trap at '..row[1]..' the wave stages at '..staging)
  end
  -- A trap at the base itself moves no staging point.
  reset{goal}
  traps.file(book,{x=10,y=0},5,0)
  staging=plan()
  assert(staging==200,'a trap at its nests holds the wave at '..staging)

  -- Every way in a trap.
  reset{goal}
  for _,p in ipairs{{140,0},{179,36},{179,-36},{160,70},{160,-70}} do traps.file(book,{x=p[1],y=p[2]},50,0) end
  staging,wave=plan()
  assert(wave.corridor and wave.phase~='home' and wave.steps[2],'the wave does not attack')

  -- The sector: the losses in the trap or those the base remembers there, whichever are more.
  reset{goal}
  traps.file(book,{x=140,y=0},6,0)
  local target=targets.candidates(s,base.id,0)[1]
  assert(target.score==3 and target.seen_turrets==0,'the sector behind a trap scores '..target.score)
  deaths.record(s,base.id,contacts.sector(goal.position),'physical',10,0)
  target=targets.candidates(s,base.id,0)[1]
  assert(target.score==5 and target.deaths==10,'losses and trap together score '..target.score)

  -- An outpost behind a trap keeps first place only for a wave more than twice as large
  -- as what was lost there, however long ago, and leaves the commit only to such a one.
  local post,other=card(300,0,3),card(0,300,3)
  reset{post,other}
  book.defenses={gun(70,0,340)}
  traps.file(book,{x=280,y=0},4,0)
  for _,tick in ipairs{0,30000} do
    for slots=8,9 do
      assert((targets.candidates(s,base.id,tick,slots)[1].card==post)==(slots==9),slots..' slots at '..tick..': the first target')
    end
  end
  deaths.record(s,base.id,contacts.sector(post.position),'physical',2,30000)
  deaths.record(s,base.id,contacts.sector(other.position),'physical',4,30000)
  local ground=targets.commit(s,base.id,30000)
  assert(ground and ground.outpost==4 and targets.bound(ground,8) and not targets.bound(ground,9),'the commit counts '..tostring(ground and ground.outpost))

  -- A wave outside goes on to nothing behind a trap that it cannot win; its peripheral
  -- strike avoids one too, and so does a plan made before the base knew of it.
  reset()
  local near,far=card(140,40,9),card(140,-40,1)
  book.cards={goal,near,far}
  wave=waves.register(group(140,0,8),base.id,0)
  wave.phase,wave.sent,wave.steps='dispatched',true,{}
  local function rows() return {{target={goal=near.position,card=near}},{target={goal=far.position,card=far}}} end
  assert(order.further(s,wave,rows(),nil,10).target.card==near)
  traps.file(book,{x=140,y=25},50,0)
  assert(order.further(s,wave,rows(),nil,10).target.card==far,'the wave goes on through a trap')
  wave.target={kind='sector',card=goal,goal=goal.position}
  assert(order.peripheral(s,wave,10).target.card==far,'the peripheral strike leads through a trap')
  -- Also when its sector comes first.
  book.traps[1].lost=1
  deaths.record(s,base.id,contacts.sector(far.position),'physical',10,10)
  assert(targets.candidates(s,base.id,10,8)[2].card==near and order.peripheral(s,wave,10).target.card==far,
    'the peripheral strike leads through the trap before the best sector')
  wave.inside={position={x=140,y=25},tick=10,slots=8}
  assert(order.further(s,wave,rows(),true,10).target.card==near,'a wave inside shuns the trap behind it')
  wave.inside=nil
  -- A covered way comes after a free one, whatever covers it; a turret that does not reach
  -- a way leaves it free.
  book.traps=nil
  book.defenses={gun(80,140,65)}
  local refresh=order.refresh
  order.refresh=function(...)
    local way=refresh(...)
    way.estimate.band='high'
    return way
  end
  assert(order.further(s,wave,{rows()[1]},nil,10).target.card==near)
  assert(order.further(s,wave,rows(),nil,10).target.card==far,'the covered way comes first')
  order.refresh=refresh
  book.defenses={gun(80,157.7,57.7)}
  assert(order.further(s,wave,rows(),nil,10).target.card==near,'a turret that reaches no way covers one')
  book.defenses=nil
  local before=order.corridors(s,wave,20)
  assert(order.corridors(s,wave,30)==before)
  traps.file(book,{x=170,y=0},5,40)
  order.renew(s,wave)
  assert(order.corridors(s,wave,50)~=before,'a trap the base learned of changes no plan')
end
print('PASS a way past a trap carries its losses')

-- A trap near the nests, the goal far behind it: the wave goes round the trap, not far
-- round the goal, and its walk has the time it takes (review 6).
do
  local function walks(x,speed)
    local goal=card(x,0)
    reset{goal}
    traps.file(book,{x=60,y=0},8,0)
    local g=group(5,0,8)
    local wave=gathered(g,0)
    for _,u in ipairs(g.members) do u.prototype.speed=speed end
    local straight=x-wave.staging.x
    move(g,wave.staging.x,wave.staging.y)
    complete(g,300)
    if wave.phase~='dispatched' then complete(g,3600) end
    local step=wave.steps[wave.step]
    assert(step.type=='compound' and wave.corridor.kind~='direct' and wave.corridor.trapped==0,x..': the wave goes through the trap')
    g.state=defines.group_state.moving
    local walked,tick,pace,nearest=0,wave.completed,speed/2*15,math.huge
    for _,c in ipairs(step.commands) do
      while (g.position.x-c.destination.x)^2+(g.position.y-c.destination.y)^2>64 do
        local p,q=g.position,c.destination
        local d=math.sqrt((q.x-p.x)^2+(q.y-p.y)^2)
        move(g,p.x+(q.x-p.x)*pace/d,p.y+(q.y-p.y)*pace/d)
        walked,tick=walked+pace,tick+15
        nearest=math.min(nearest,(g.position.x-60)^2+g.position.y^2)
        game.tick=tick
        waves.poll(tick,{})
        assert(wave.phase=='dispatched' and wave.steps[wave.step]==step,
          x..' at '..speed..': after '..walked..' tiles the wave is '..wave.phase..' at '..p.x..','..p.y)
      end
    end
    assert(nearest>=24^2,x..': the wave walks through the trap, '..math.sqrt(nearest)..' tiles from it')
    return walked/straight,wave
  end
  for _,x in ipairs{200,250,300,350} do
    local far,wave=walks(x,.2)
    assert(far<1.6,x..': the way round is '..far..' times the straight one')
    -- It is given up once it stands for longer than its walk may take.
    local step=wave.steps[wave.step]
    local from=wave.completed+wave.patience
    assert((wave.patience>3600)==(x>200) and wave.patience<=18000)
    waves.poll(from-1,{})
    assert(wave.steps[wave.step]==step)
    waves.poll(from,{})
    assert(wave.steps[wave.step]~=step,'a wave that stands still is never stale')
  end
  walks(350,.11)
  -- A short way has the 3,600 ticks.
  reset{card(100,0)}
  local g=group(5,0,8)
  local wave=gathered(g,0)
  move(g,wave.staging.x,0)
  complete(g,300)
  assert(wave.patience==3600)
  -- A flank within 12 tiles of a turret's reach gives way to the next one farther out.
  reset{card(300,0)}
  traps.file(book,{x=60,y=0},8,0)
  local staging=require('campaign.wave_staging')
  local function left(seen) return staging.corridors(s,base.id,{x=300,y=0},'small-biter',seen).left end
  local p=left{}.staging
  local d=math.sqrt((p.x-300)^2+p.y^2)
  local ux,uy=(p.x-300)/d,p.y/d
  local side=ux*uy>0 and 25 or -25
  local x,y=p.x-uy*side,p.y+ux*side
  local q=left{gun(81,x,y)}
  assert(q and (q.staging.x-x)^2+(q.staging.y-y)^2>=30^2 and q.exposure==0,'a turret at the flank leaves none')
end
print('PASS a trap far before the goal makes no attack that cannot arrive')

-- The way home (ruling T37-16): round the traps and the turrets the wave knows of, by one
-- search, else straight.
do
  local staging=require('campaign.wave_staging')
  local around,searches=staging.around,0
  staging.around=function(...)
    searches=searches+1
    return around(...)
  end
  local function out(setup)
    reset()
    searches=0
    local g=group(200,0,8)
    local wave=waves.register(g,base.id,0)
    wave.phase,wave.sent,wave.dispatch_slots='dispatched',true,8
    if setup then setup(wave) end
    game.tick=100
    waves.release(wave,'stale')
    assert(wave.phase=='home')
    return g,wave
  end
  local function exposed(wave)
    local path={wave.group.position}
    for _,step in ipairs(wave.steps) do
      assert(step.type=='go_to' and step.distraction=='none')
      path[#path+1]=step.destination
    end
    return traps.exposure(book,path)+trail.exposure(order.seen(s,wave),path)
  end
  local function trap() traps.file(book,{x=120,y=0},6,0) end
  local function fails(g,tick)
    g.command,game.tick=nil,tick
    waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.fail,tick=tick}
  end
  local g,wave=out()
  assert(#wave.steps==1 and not wave.steps[1].around and wave.left>180,'a free way home is no straight one')
  for _,setup in ipairs{trap,function() book.defenses={gun(60,120,5)} end,
      function(w) notes.of(w).defenses={gun(61,120,5)} end} do
    g,wave=out(setup)
    assert(searches==1 and wave.steps[1].around and not wave.steps[#wave.steps].around and exposed(wave)==0,
      'the wave walks home through what it knows of: '..exposed(wave)..', searches '..searches)
    local length=wave.left
    assert(length>205 and length<400,'the way round is '..length)
    -- Its legs end at home, where the base hears of what the wave saw.
    local p,tile=wave.steps[1].destination,wave.steps[2].destination
    p={x=p.x+6,y=p.y}
    move(g,p.x,p.y)
    complete(g,1500)
    assert(wave.step==2 and math.abs(wave.left-math.sqrt((p.x-tile.x)^2+(p.y-tile.y)^2))<1e-6)
    p=tile
    move(g,p.x,p.y)
    complete(g,3000)
    assert(wave.phase=='done' and not g.valid)
  end
  -- A slow wave walks both sides in several legs, each on its own line.
  g,wave=out(function(w)
    trap()
    for _,u in ipairs(w.group.members) do u.prototype.speed=.05 end
  end)
  assert(#wave.steps>3 and exposed(wave)==0 and wave.left<400,#wave.steps..' legs of '..wave.left..' tiles lead through the trap')
  -- Blocked, it goes straight from where it stands, without another search; then it ends.
  g,wave=out(trap)
  fails(g,200)
  fails(g,260)
  fails(g,320)
  assert(wave.phase=='home' and searches==1 and #wave.steps==1 and not wave.steps[1].around,'blocked on its way round the wave is '..wave.phase)
  fails(g,400)
  fails(g,460)
  fails(g,520)
  assert(wave.phase=='released' and searches==1,'blocked twice the wave is '..wave.phase)
  -- Without getting on, too; a wave that gets on keeps its way.
  g,wave=out(trap)
  move(g,wave.steps[1].destination.x+20,wave.steps[1].destination.y)
  waves.poll(wave.completed+3600,{})
  assert(wave.steps[1].around)
  waves.poll(wave.completed+7200,{})
  assert(wave.phase=='home' and not wave.steps[1].around and searches==1,'a wave that stands still keeps its way round')
  -- No ground for a way round, and none that is better.
  local find=f.map.find_non_colliding_position
  f.map.find_non_colliding_position=function(_,p) return math.abs(p.y)<1 and {x=p.x,y=p.y} or nil end
  g,wave=out(trap)
  assert(searches==1 and #wave.steps==1 and not wave.steps[1].around)
  f.map.find_non_colliding_position=find
  g,wave=out(function() traps.file(book,{x=200,y=0},6,0) end)
  assert(searches==1 and not wave.steps[1].around,'a wave that stands in the trap goes round it')
  staging.around=around
  -- However long the way, 16 stand-offs at most are looked at on one side, the nearest and
  -- the farthest among them (review 7).
  local exposure,looks=traps.exposure,{}
  traps.exposure=function(b,path)
    if #path==3 then looks[#looks+1]=path[2] end
    return exposure(b,path)
  end
  local function stand_offs(x,y)
    reset()
    traps.file(book,{x=x/2,y=y/2},6,0)
    -- Here it stands in a trap: no way home loses nothing.
    traps.file(book,{x=x,y=y},2,0)
    looks={}
    local way=around(base,{x=x,y=y},'small-biter',{})
    -- The chosen flank is looked at once more.
    local left,seen={},{}
    for _,p in ipairs(looks) do
      local key=p.x..','..p.y
      if p.y*x>p.x*y and not seen[key] then left[#left+1]=math.sqrt((p.x-x)^2+(p.y-y)^2) end
      seen[key]=true
    end
    return way,left,#looks
  end
  for _,row in ipairs{{100,12,8,96},{135,16,8,135},{1000,16,8,1000},{4000,16,8,4000}} do
    local way,left,all=stand_offs(row[1],0)
    table.sort(left)
    assert(way and way.exposure==2,row[1]..' tiles: no way round')
    assert(all<=2*row[2]+2 and #left==row[2],row[1]..' tiles: '..#left..' stand-offs on the left, '..all..' in all')
    assert(math.abs(left[1]-row[3])<1e-6 and math.abs(left[#left]-row[4])<1e-6,row[1]..' tiles: stand-offs from '..left[1]..' to '..left[#left])
  end
  traps.exposure=exposure
  -- Of those it takes the one at which the walk loses the fewest slots, traps and turrets
  -- together; fewer tiles in traps count only among equals. Here every way begins in a
  -- small trap, the farther out the fewer tiles, and the farthest meet something worse.
  for _,worse in ipairs{'trap','turrets'} do
    reset()
    local seen={}
    traps.file(book,{x=20,y=0},1,0)
    traps.file(book,{x=200,y=0},5,0)
    for _,side in ipairs{1,-1} do
      if worse=='trap' then traps.file(book,{x=-15.35,y=side*20.4},3,0)
      else
        for i=1,3 do seen[#seen+1]=gun(100+#seen,100-14,side*(173+8)) end
      end
    end
    local straight=staging.exposure(base,{base.anchor,{x=400,y=0}},seen)
    local farthest=staging.exposure(base,{base.anchor,{x=200,y=346},{x=400,y=0}},seen)
    local way=around(base,{x=400,y=0},'small-biter',seen)
    assert(straight==6 and farthest==4 and way.exposure==1,worse..': '..straight..', '..farthest..', '..way.exposure)
  end
end
print('PASS a wave goes home round what it knows of')
