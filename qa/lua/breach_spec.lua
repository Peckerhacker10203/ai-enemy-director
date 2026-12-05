-- Breach exploitation (spec 5.2.6): a player defense that dies where a wave
-- saw it is a breach; the witness's base calls nearby commanded waves
-- through a bounded queue; they widen the hole at the neighbouring seen
-- turrets and push through it; survivors file it as a weak point; a breach
-- in reach is step 1 of the default order (5.2.3).
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={},startup={['fed-role-units']={value='on'}}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',initialized_tick=0}
storage.fed_host_options={}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.enemy.get_evolution_factor=function() return 0 end
f.map.peaceful_mode=false
f.map.get_pollution=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={['fed-roles']={data={units={['fed-tank-biter-3']={slots=10}}}}}

local waves=require('campaign.waves')
local breach=require('field.breach')
local targets=require('campaign.wave_targets')
local notes=require('campaign.wave_notes')
local engagements=require('field.engagements')
local bases=require('field.bases')
local funnel=require('field.funnel')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',-200,0,f.enemy)
home.prototype.spawn_cooldown={min=360,max=150}
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)

-- What the members see when a wave looks again: the turrets named gone are
-- no longer there. A scan marks them destroyed as wave_notes does.
local gone={}
notes.observe=function(_,wave,tick)
  local own=notes.of(wave)
  own.scanned=tick
  for _,d in ipairs(own.defenses) do
    if gone[d.id] and not d.destroyed then d.destroyed=tick end
  end
  return {}
end

local next_group=700
local function group_of(members,x,y)
  next_group=next_group+1
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members,log={}}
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
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function units(x,y,count,name)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x,y,f.enemy)
    u.commandable={}
    list[i]=u
  end
  return list
end
local function vanilla(x,y,count,name) return group_of(units(x,y,count,name),x,y) end
-- A commanded wave out at a target, attacking where it stands.
local function wave_at(x,y,count,base_id,o)
  o=o or {}
  local g=vanilla(x,y,count,o.name)
  local w=waves.register(g,base_id,o.tick or 0)
  w.phase,w.sent=o.phase or 'dispatched',o.phase==nil or nil
  w.dispatch_slots=o.dispatch_slots or (w.phase=='dispatched' and w.slots or nil)
  w.staging,w.target=o.staging,o.target
  w.steps,w.step={{type='attack_area',destination={x=x,y=y},radius=16,distraction='by_enemy'}},1
  waves.advance(w,o.tick or 0)
  return w,g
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
local function move(g,x,y)
  g.position={x=x,y=y}
  for _,u in ipairs(g.members) do u.position={x=x,y=y} end
end
local function sighting(e,seen) return {id=e.unit_number,name=e.name,type=e.type,position={x=e.position.x,y=e.position.y},reach=18,seen=seen or 0} end
local function turret(x,y,kind) return f.entity(kind or 'ammo-turret','gun-turret',x,y,f.player) end
-- The wave's notes hold the turrets as its members saw them.
local function saw(wave,list)
  for _,e in ipairs(list) do table.insert(notes.of(wave).defenses,sighting(e)) end
end
local function kill(e,tick,cause)
  game.tick=tick
  local queued=#breach.state().queue
  waves.entity_died{entity=e,cause=cause,tick=tick}
  e.valid=false
  return #breach.state().queue>queued and breach.state().queue[#breach.state().queue] or nil
end
local function sector_score(sector,tick)
  for _,t in ipairs(targets.candidates(s,base.id,tick)) do
    if t.sector==sector then return t.score end
  end
end
local function rules(difficulty) return {difficulty=difficulty or 'medium'} end
local function difficulty(name) settings.global['fed-difficulty'].value=name end
local function attack(g,radius,distraction,x,y)
  local c=g.command
  return c.type==defines.command.attack_area and c.radius==radius and c.distraction==defines.distraction[distraction]
    and (not x or (math.abs(c.destination.x-x)<1e-6 and math.abs(c.destination.y-y)<1e-6))
end
local function reset()
  waves.dissolve_all('disabled')
  storage.fed_breaches,storage.fed_cycle=nil,nil
  gone={}
  difficulty('medium')
  base.book.cards,base.book.defenses,base.book.deaths,base.book.breaches,base.book.weak_points={},{},{},nil,nil
end

-- Recognition: a gun turret a wave member kills is a breach, even beyond
-- every member's sight. The record holds the position, tick, type and
-- witness; the witness's notes mark the turret destroyed and file the
-- breach; the entry tells the witness's seen turrets within 24 tiles of it.
do
  reset()
  local w=wave_at(-30,0,5,base.id)
  local t,n1,n2,far=turret(10,0),turret(10,8),turret(10,-15),turret(10,40)
  saw(w,{t,n1,n2,far})
  local entry=assert(kill(t,100,w.group.members[1]),'a turret killed by a wave member is no breach')
  assert(entry.position.x==10 and entry.position.y==0 and entry.tick==100 and entry.type=='ammo-turret' and entry.wave==w.id)
  assert(#entry.turrets==2 and entry.turrets[1].id==n1.unit_number and entry.turrets[2].id==n2.unit_number,
    'the entry does not tell the witness\'s seen turrets around the breach')
  local own=notes.of(w)
  for _,d in ipairs(own.defenses) do
    assert((d.id==t.unit_number)==(d.destroyed==100),'the witness did not mark the dead turret destroyed')
  end
  assert(#own.breaches==1 and own.breaches[1].position.x==10 and own.breaches[1].tick==100,'the witness did not note the breach')
end
print('PASS a turret a wave member kills is a breach the witness notes')

-- A turret a player kills with no wave member seeing it is none, even with
-- a member just beyond its sight (32 tiles) or a unit of no wave beside it.
-- A wall a member watches die is one; so is every player turret type and a
-- gate. An enemy worm is no player defense.
do
  reset()
  local v=wave_at(100,134,3,nil)
  local character=f.entity('character','character',90,100,f.player)
  local stray=units(100,101,1)[1]
  assert(not breach.record{entity=turret(100,100),cause=character,tick=10},'a turret no wave member saw became a breach')
  assert(stray and kill(turret(100,99),20,character)==nil,'a unit of no wave witnessed a breach')
  local wall=f.entity('wall','stone-wall',100,120,f.player)
  local entry=assert(breach.record{entity=wall,tick=30},'a wall a member watched die is no breach')
  assert(entry.type=='wall' and entry.wave==v.id)
  for i,kind in ipairs{'turret','electric-turret','fluid-turret','gate'} do
    storage.fed_breaches=nil
    assert(breach.record{entity=f.entity(kind,kind,100+i,120,f.player),tick=40},kind..' is no breach')
  end
  assert(not breach.record{entity=f.entity('turret','small-worm-turret',100,120,f.enemy),tick=50,cause=v.group.members[1]},
    'an enemy worm became a breach')
end
print('PASS only what a living wave member saw counts, for turrets, walls and gates of a player')

-- The call reaches commanded waves within 96 / 128 / 160 / 192 tiles by
-- difficulty. A called wave learns only the breach point and the witness's
-- seen turrets around it: not the witness's farther sightings, nor its cards.
do
  for name,radius in pairs{easy=96,medium=128,hard=160,nightmare=192} do
    reset()
    difficulty(name)
    local w=wave_at(0,0,5,base.id)
    local t,n1,far=turret(10,0),turret(10,8),turret(10,40)
    saw(w,{t,n1,far})
    notes.of(w).cards={{id=9,name='assembling-machine-1',position={x=30,y=0},seen=0,purpose_rank=1}}
    local inside=wave_at(10+radius-4,0,3,base.id)
    local outside=wave_at(10,radius+4,3,base.id)
    kill(t,100,w.group.members[1])
    inside.dispatch_slots=9
    waves.field(120,rules(name))
    assert(inside.phase=='breach' and inside.redirected==120,name..': a wave within the call radius was not called')
    assert(inside.dispatch_slots==9,name..': a call dispatched a wave already sent again')
    assert(outside.phase=='dispatched' and not outside.breach,name..': a wave beyond the call radius was called')
    local own=notes.of(inside)
    assert(#own.defenses==1 and own.defenses[1].id==n1.unit_number and #own.cards==0,
      name..': the called wave learned more than the point and the seen turrets around it')
    assert(inside.breach.point.x==10 and inside.breach.point.y==0)
  end
  -- A sighting keeps its quality on the way to the called wave.
  reset()
  local teller=wave_at(0,0,5,base.id)
  local dead,fine=turret(10,0),turret(10,8)
  saw(teller,{dead,fine})
  notes.of(teller).defenses[2].quality='legendary'
  local told=wave_at(-20,0,3,base.id)
  kill(dead,100,teller.group.members[1])
  waves.field(120,rules())
  assert(notes.of(told).defenses[1].quality=='legendary','the called wave lost the quality of a seen turret')
  -- A turret the called wave already saw destroyed stays destroyed for it
  -- unless the witness saw it standing later.
  reset()
  local w=wave_at(0,0,5,base.id)
  local t,n1,n2=turret(10,0),turret(10,8),turret(10,-15)
  saw(w,{t,n1,n2})
  local a=wave_at(-20,0,3,base.id)
  table.insert(notes.of(a).defenses,{id=n1.unit_number,name='gun-turret',type='ammo-turret',position={x=10,y=8},reach=18,seen=0,destroyed=50})
  table.insert(notes.of(a).defenses,{id=n2.unit_number,name='gun-turret',type='ammo-turret',position={x=10,y=-15},reach=18,seen=0,destroyed=50})
  notes.of(w).defenses[2].seen,notes.of(w).defenses[3].seen=30,60
  kill(t,100,w.group.members[1])
  waves.field(120,rules())
  local marks={}
  for _,d in ipairs(notes.of(a).defenses) do marks[d.id]=d.destroyed or false end
  assert(marks[n1.unit_number]==50,'a called wave forgot a turret it saw destroyed after the witness saw it')
  assert(marks[n2.unit_number]==false,'a called wave kept a turret destroyed that the witness saw standing later')
end
print('PASS the call reaches waves within the call radius and tells only the point and the seen turrets')

-- The queue holds at most 16 entries and processes one per 60 ticks; a base
-- calls at most once per 600 ticks.
do
  reset()
  for i=1,17 do
    local w=wave_at(i*100,500,2,1000+i)
    kill(turret(i*100+5,500),0,w.group.members[1])
  end
  assert(#breach.state().queue==16,'the breach queue holds '..#breach.state().queue..' entries')
  reset()
  local a=wave_at(0,0,3,base.id)
  local b=wave_at(0,300,3,base.id+1)
  local first=kill(turret(5,0),0,a.group.members[1])
  local second=kill(turret(5,300),0,b.group.members[1])
  assert(first and second)
  breach.update(s,60,rules())
  assert(first.called==60 and not second.called,'the first entry was not processed first')
  breach.update(s,90,rules())
  assert(not second.called,'two entries were processed within 60 ticks')
  breach.update(s,120,rules())
  assert(second.called==120,'the next entry waited more than 60 ticks')
  assert(not kill(turret(6,0),599,a.group.members[1]),'a base called twice within 600 ticks')
  assert(kill(turret(7,0),600,a.group.members[1]),'a base did not call again after 600 ticks')
  -- The call of a base that calls no more is forgotten then.
  local called=breach.state().called
  assert(called[base.id]==600 and not called[base.id+1],'the calls of 600 ticks ago are still held')
  breach.update(s,1199,rules())
  assert(called[base.id]==600,'a call was forgotten before its 600 ticks')
  breach.update(s,1200,rules())
  assert(not next(called),'the call of a base that calls no more is held for good')
end
print('PASS the queue holds 16 entries, processes one per 60 ticks, and a base calls once per 600 ticks')

-- A wave is redirected at most once per 1,800 ticks, and an entry calls all of them
-- (ruling WS-1), the nearest first.
do
  reset()
  local w1=wave_at(0,0,3,base.id)
  local w2=wave_at(0,400,3,base.id+1)
  local w3=wave_at(0,800,3,base.id+2)
  local a=wave_at(0,200,3,base.id+3)
  kill(turret(5,100),0,w1.group.members[1])
  kill(turret(5,300),0,w2.group.members[1])
  kill(turret(5,250),1800,w3.group.members[1])
  waves.field(60,rules())
  assert(a.redirected==60,'the nearby wave was not called')
  waves.field(120,rules())
  assert(a.redirected==60,'a wave was redirected twice within 1,800 ticks')
  waves.field(1860,rules())
  assert(a.redirected==1860,'a wave was not called again after 1,800 ticks')
  reset()
  local w=wave_at(0,0,3,base.id)
  local list={}
  for i=1,6 do list[i]=wave_at(-20*i,0,2,base.id) end
  kill(turret(5,0),0,w.group.members[1])
  local rows=breach.update(s,60,rules())
  for i=1,#rows do assert(rows[i].wave==(i==1 and w or list[i-1]),'the nearest wave is not called first') end
  for _,row in ipairs(breach.calls(s,75,rules())) do rows[#rows+1]=row end
  for i=1,6 do assert(rows[i+1].wave==list[i] and list[i].breach,'wave '..i..' was not called to the hole') end
end
print('PASS a wave is redirected once per 1,800 ticks and an entry calls all in reach, nearest first')

-- The call gives its orders in portions, 4 waves in a slot of 15 ticks, the nearest
-- first: the rest wait in the save. One that died, took another order or left the call
-- radius meanwhile falls out without taking a place. The next entry waits until all have
-- theirs, and a hole that closes ends the call.
do
  local w,list
  local function call(n)
    reset()
    w,list=wave_at(0,0,3,base.id),{}
    for i=1,n do list[i]=wave_at(-5*i,0,2,base.id) end
    assert(kill(turret(5,0),0,w.group.members[1]))
    waves.field(60,rules())
  end
  local function count()
    local n=0
    for _,wave in ipairs(list) do n=n+(wave.redirected and 1 or 0) end
    return n
  end
  call(14)
  assert(w.breach and count()==4 and list[4].redirected==60 and #breach.state().calls.waves==10,count()..' waves got their order in the first slot')
  -- A load between the slots changes nothing.
  local saved=breach.state().calls
  breach.state().calls={entry=saved.entry,waves={table.unpack(saved.waves)}}
  local other=wave_at(0,1000,3,base.id+1)
  assert(kill(turret(5,1000),61,other.group.members[1]))
  waves.dissolve(list[5],'disabled')
  list[6].release_due='bound'
  move(list[7].group,0,400)
  list[8].inside={position={x=5,y=0},tick=70,slots=2}
  waves.call(75,rules())
  assert(count()==8 and list[12].redirected==75,'the next slot did not give the next four their orders')
  waves.field(120,rules())
  assert(count()==10 and list[14].redirected==120 and not other.redirected and not breach.state().calls,'the rest has no orders')
  for i=5,8 do assert(not list[i].redirected,'wave '..i..' was called') end
  waves.call(135,rules())
  assert(count()==10 and not other.redirected)
  waves.field(180,rules())
  assert(other.redirected==180,'the next entry was not processed')
  -- A hole that is closed calls no more, nor one that is too old.
  call(6)
  base.book.defenses={{id=999,name='gun-turret',type='ammo-turret',position={x=5,y=1},reach=1,seen=70}}
  waves.call(75,rules())
  assert(count()==4 and not breach.state().calls,'a closed hole calls on')
  for _,step in ipairs{'call','field'} do
    call(6)
    waves[step](3600,rules())
    assert(count()==4 and not breach.state().calls,'an old hole calls on')
  end
  storage.fed_breaches=nil
  waves.call(4000,rules())
  assert(not storage.fed_breaches,'a slot without a call writes to the save')
end
print('PASS a call gives its orders in portions, the nearest waves first')

-- A Director clutch, a wave walking home, a wave due for release and one whose
-- group is gone are not called. An entry whose spot the witness's base book
-- shows rebuilt calls nobody.
do
  reset()
  local w=wave_at(0,0,3,base.id)
  local clutch=wave_at(-10,0,2,base.id,{phase='holding'})
  clutch.clutch={bought=0}
  local homing=wave_at(-16,0,2,base.id,{phase='home'})
  local due=wave_at(-18,0,2,base.id)
  due.release_due='bound'
  local lost=wave_at(-20,0,2,base.id)
  lost.group.valid=false
  kill(turret(5,0),0,w.group.members[1])
  waves.field(60,rules())
  for _,other in ipairs{clutch,homing,due,lost} do assert(not other.breach,other.phase..' wave was called') end
  reset()
  local v=wave_at(0,0,3,base.id)
  local near=wave_at(-10,0,2,base.id)
  kill(turret(5,0),0,v.group.members[1])
  base.book.defenses={{id=79,name='gun-turret',type='ammo-turret',position={x=6,y=1},reach=18,seen=30}}
  waves.field(60,rules())
  assert(not v.breach and not near.breach,'an entry the base saw rebuilt called waves')
end
print('PASS clutches and waves that go home, are due for release or lost their group are not called; a rebuilt breach calls nobody')

-- T17 M7: a Director clutch called to the staging point of a wave the breach
-- takes goes to the breach with it, as that wave's part:
-- it does not count as a clutch going alone, and the wave's dispatch starts
-- the base's next cycle once. A clutch with another staging point or on its way
-- back to its nests, the
-- clutch the wave itself bought, one whose wave left the staging point
-- before, and one whose group is gone stay as they are.
do
  -- Each composition chosen is one started cycle (wave_cycle).
  local composition,started=require('campaign.composition'),0
  local choose=composition.choose
  composition.choose=function(...) started=started+1 return choose(...) end
  local budget=require('campaign.wave_budget')
  storage.fed_director=budget.new(0)
  local function scene(o)
    reset()
    started=0
    local witness=wave_at(0,0,3,nil)
    local w=wave_at(-60,0,5,base.id,{phase='staging',staging={x=-40,y=0},tick=0})
    w.sent=o.sent
    if o.out then w.phase='dispatched' end
    local clutch,g=wave_at(-190,0,4,base.id,{phase=o.phase or 'staging',staging=o.staging or {x=-40,y=0},tick=0})
    clutch.clutch,clutch.target={bought=0,buyer=o.buyer and w.id or 0},w.target
    storage.fed_cycle={bases={[base.id]={wave=clutch.id}},bought=0,alone=0,ended={},outcomes={}}
    local entry=kill(turret(5,0),0,witness.group.members[1])
    if o.gone then g.valid=false end
    waves.field(60,budget.rules{difficulty='medium'})
    assert(w.phase=='breach' and w.breach.entry==entry.id,'the wave was not called')
    return clutch,g,entry
  end
  for _,o in ipairs{{},{phase='holding'},{sent=true}} do
    local clutch,g,entry=scene(o)
    assert(clutch.phase=='breach' and clutch.breach and clutch.breach.entry==entry.id and clutch.sent and clutch.dispatch_slots==4,
      'the clutch was left behind')
    -- No turret is seen at the breach: the clutch pushes 32 tiles through it.
    assert(attack(g,16,'by_enemy',37,0),'the clutch has no breach order')
    assert(clutch.clutch==nil and storage.fed_cycle.alone==0,'the clutch went as a clutch alone')
    assert(started==(o.sent and 0 or 1),'the base started '..started..' cycles')
  end
  for _,o in ipairs{{staging={x=-100,y=0}},{phase='home'},{buyer=true},{out=true},{gone=true}} do
    local clutch=scene(o)
    assert(clutch.phase==(o.phase or 'staging') and not clutch.breach and clutch.clutch,'a clutch that does not wait for the wave went with it')
  end
  composition.choose,storage.fed_director=choose,nil
end
print('PASS a clutch waiting for a wave the breach takes goes there with it')

-- Widen and push: one called wave per neighbouring seen turret, nearest the
-- breach first, gets attack_area at it (radius 12, by_damage); the waves beyond
-- them go through. A wave
-- attacks each turret it still sees standing within 24 tiles once, then it
-- pushes: attack_area (16, by_enemy) at its goal behind the
-- line, else at the nearest card of its notes behind it, else 32 tiles
-- inward along its approach. After the push it walks home.
do
  reset()
  local w=wave_at(0,0,5,base.id)
  local t,n1,n2=turret(10,0),turret(10,8),turret(10,-15)
  saw(w,{t,n1,n2})
  local a,ag=wave_at(-30,0,3,base.id,{target={kind='sector',goal={x=60,y=0}}})
  local b,bg=wave_at(-50,0,3,base.id,{target={kind='sector',goal={x=-100,y=0}}})
  local c,cg=wave_at(-70,0,3,base.id)
  notes.of(c).cards={{id=5,position={x=40,y=6},seen=0},{id=4,position={x=25,y=3},seen=0},{id=3,position={x=-5,y=0},seen=0}}
  kill(t,100,w.group.members[1])
  waves.field(120,rules())
  assert(attack(ag,12,'by_damage',10,8),'the nearest wave did not widen at the nearest neighbouring turret')
  assert(attack(bg,12,'by_damage',10,-15),'the next wave did not widen at the next neighbouring turret')
  assert(c.phase=='breach' and attack(cg,16,'by_enemy',25,3),'a wave beyond the neighbouring turrets did not go through')
  -- A still sees the second turret standing: it widens there too.
  gone[n1.unit_number]=true
  complete(ag,400)
  assert(a.phase=='breach' and attack(ag,12,'by_damage',10,-15),'a wave left a standing turret within 24 tiles')
  gone[n2.unit_number]=true
  complete(ag,700)
  assert(attack(ag,16,'by_enemy',60,0),'the wave did not push to its goal behind the line')
  complete(bg,710)
  assert(attack(bg,16,'by_enemy',42,0),'a wave without a card behind the line did not push 32 tiles inward')
  complete(ag,900)
  assert(a.phase~='breach' and not a.breach,'the wave did not end its breach after the push')
  -- Each turret is attacked once: then the wave goes through, whatever still stands.
  gone={}
  storage.fed_breaches=nil
  local d,dg=wave_at(-30,40,3,base.id)
  local u,m=turret(10,40),turret(10,45)
  saw(w,{u,m})
  w.redirected=nil
  kill(u,4000,w.group.members[1])
  waves.field(4060,rules())
  assert(attack(dg,12,'by_damage',10,45))
  complete(dg,4300)
  assert(d.phase=='breach' and d.breach.pushed and attack(dg,16,'by_enemy',42,40),'a wave held at an open hole')
  -- A wave the call finds on the breach has no approach: it pushes there.
  reset()
  local x=wave_at(0,0,3,base.id)
  local on,og=wave_at(5.5,0,2,base.id)
  kill(turret(5,0),5000,x.group.members[1])
  waves.field(5060,rules())
  assert(attack(og,16,'by_enemy',5,0),'a wave without an approach did not push at the breach')
end
print('PASS called waves widen at the neighbouring turrets, then push behind the line or 32 tiles inward')

-- T37-3: what a wave loses on the orders of a breach, and on its way back from
-- there, counts for the breach's sector, not for the target it had; once it pushes
-- at that target it counts for it again, and so it does for a wave back at its
-- staging point.
do
  local contacts=require('field.contact_map')
  local hole,far=contacts.sector{x=10,y=0},contacts.sector{x=-100,y=0}
  local function called(goal)
    reset()
    local w=wave_at(0,0,5,base.id)
    local t,n=turret(10,0),turret(10,8)
    saw(w,{t,n})
    local a,ag=wave_at(-30,0,8,base.id,{target={kind='sector',sector=goal.sector,goal=goal},staging={x=-60,y=0}})
    kill(t,100,w.group.members[1])
    waves.field(120,rules())
    assert(a.phase=='breach')
    return a,ag,n
  end
  local function lose(wave,g,tick)
    local u=g.members[1]
    local rows=notes.of(wave).deaths
    local old={}
    for sector,row in pairs(rows) do old[sector]=row.physical end
    waves.entity_died{entity=u,damage_type={name='physical'},tick=tick}
    table.remove(g.members,1)
    for sector,row in pairs(rows) do
      if row.physical~=old[sector] then return sector end
    end
  end
  local a,g,n=called{x=-100,y=0,sector=far}
  assert(lose(a,g,130)==hole,'a loss on a widen order does not count for the breach')
  gone[n.unit_number]=true
  complete(g,200)
  assert(a.breach.pushed and lose(a,g,210)==hole,'a loss on a push past the breach does not count for it')
  complete(g,300)
  assert(a.phase=='home' and lose(a,g,310)==hole,'a loss on the way back from the breach does not count for it')
  waves.entity_died{entity=g.members[1],damage_type={name='physical'},tick=320}
  for i=2,#g.members do waves.entity_died{entity=g.members[i],damage_type={name='physical'},tick=320} end
  g.members={}
  waves.poll(330,rules())
  local deaths=require('campaign.death_memory')
  assert(a.phase=='dead' and deaths.count(s,base.id,hole,330)==8 and deaths.count(s,base.id,far,330)==0,
    'a wave lost at a breach is a loss of the target it had')
  a,g,n=called{x=60,y=0,sector='goal'}
  gone[n.unit_number]=true
  complete(g,200)
  assert(a.breach.pushed and g.command.destination.x==60 and lose(a,g,210)=='goal','a loss on the push at its own goal does not count for it')
end
print('PASS the losses of a called wave count for the breach it went to')

-- The witness attacks the target it was sent at, so it pushes there wherever that
-- lies from the breach, and what it loses on its breach orders counts for that
-- target: it was called nowhere. One that marches without a target pushes as a called
-- wave does, and its losses count where they fall.
do
  local goal={kind='sector',sector='goal',goal={x=5,y=2}}
  local function witness(o)
    reset()
    local w,g=wave_at(0,0,5,base.id,o)
    local t,n=turret(10,0),turret(10,8)
    saw(w,{t,n})
    notes.of(w).cards={{id=5,position={x=40,y=6},seen=0}}
    kill(t,100,g.members[1])
    return w,g,n
  end
  local function lose(w,g)
    waves.entity_died{entity=table.remove(g.members),damage_type={name='physical'},tick=130}
    return next(notes.of(w).deaths)
  end
  -- One that stands at the breach has no approach, and its goal all the same. That
  -- one was called to a breach before.
  for _,x in ipairs{-20,10} do
    local w,g=witness{target=goal,staging={x=x,y=0}}
    w.breach_sector=x==10 and 'called' or nil
    waves.field(120,rules())
    assert(attack(g,16,'by_enemy',5,2),'a witness from '..x..' does not push at its own goal')
    assert(lose(w,g)=='goal','a loss on the push does not count for the target')
  end
  local w,g,n=witness{target=goal,staging={x=-20,y=0},dispatch_slots=12}
  waves.field(120,rules())
  assert(attack(g,12,'by_damage',10,8) and lose(w,g)=='goal','a loss of the witness as it widens does not count for its target')
  gone[n.unit_number]=true
  complete(g,400)
  assert(attack(g,16,'by_enemy',5,2),'a witness that widened does not push at its own goal')
  -- Outside it goes for the next turret at the hole first. One that is inside
  -- widens no more (ruling T37-11).
  for _,inside in ipairs{false,true} do
    w,g=witness{target=goal,staging={x=-20,y=0},dispatch_slots=12}
    saw(w,{turret(10,-15)})
    waves.field(120,rules())
    w.inside=inside and {position={x=10,y=0},tick=300,slots=5} or nil
    complete(g,400)
    if inside then assert(attack(g,16,'by_enemy',5,2) and w.breach.pushed,'a wave that is inside widens on')
    else assert(attack(g,12,'by_damage',10,-15),'a wave outside left a turret at the hole') end
  end
  w,g=witness{target={kind='trail'},staging={x=-20,y=0}}
  waves.field(120,rules())
  assert(attack(g,16,'by_enemy',40,6),'a witness without a target does not push at the card behind the breach')
  assert(lose(w,g)==require('field.contact_map').sector{x=0,y=0},'a loss of a wave without a target does not count where it fell')
end
print('PASS a witness pushes at its own target, and its losses count for that')

-- A called wave that the straight way to its goal would lead past the hole goes to the
-- hole first and strikes from there. One that comes straight through the hole, stands at it
-- or pushes inward along its approach has one order.
do
  local function called(x,y,goal)
    reset()
    local w=wave_at(0,0,5,base.id)
    local t,beside=turret(10,0),turret(10,10)
    saw(w,{t,beside})
    local a=wave_at(-10,0,3,base.id)
    local b,bg=wave_at(x,y,3,base.id,{target=goal and {kind='sector',sector='nauvis/1,0',goal=goal}})
    kill(t,100,w.group.members[1])
    waves.field(120,rules())
    return b,bg,a
  end
  local function walks_through(g) local c=g.command return c.type==defines.command.go_to_location and c.destination.x==10 and c.destination.y==0
    and c.distraction==defines.distraction.by_damage end
  for _,goal in ipairs{{x=60,y=0},{x=60,y=20}} do
    local b,bg,a=called(-40,60,goal)
    assert(a.breach and b.phase=='breach' and b.breach.pushed and walks_through(bg),'a called wave does not go to the hole first')
    move(bg,10,0)
    complete(bg,700)
    assert(attack(bg,16,'by_enemy',goal.x,goal.y),'it does not go on from the hole')
  end
  local _,bg=called(-40,3,{x=60,y=-3})
  assert(attack(bg,16,'by_enemy',60,-3),'a wave whose way leads through the hole stops at it')
  _,bg=called(-4,18,{x=60,y=0})
  assert(attack(bg,16,'by_enemy',60,0),'a wave at the hole walks back into it')
  _,bg=called(-40,60)
  assert(bg.command.type==defines.command.attack_area and bg.command.radius==16,'a push inward stops at the hole')
end
-- One that widened first stands at the hole when it goes through. One far off by then
-- goes to the hole, but not from inside.
do
  for _,where in ipairs{'near','far','inside'} do
    reset()
    local w=wave_at(0,0,5,base.id)
    local t,beside=turret(10,0),turret(10,10)
    saw(w,{t,beside})
    local a,ag=wave_at(-20,0,3,base.id,{target={kind='sector',sector='nauvis/1,0',goal={x=60,y=0}}})
    kill(t,100,w.group.members[1])
    waves.field(120,rules())
    assert(attack(ag,12,'by_damage',10,10))
    gone[beside.unit_number]=true
    move(ag,10,where=='near' and 10 or 60)
    a.inside=where=='inside' and {position={x=10,y=0},tick=200,slots=3} or nil
    complete(ag,300)
    assert(a.breach.pushed and (where=='far' and ag.command.type==defines.command.go_to_location
      or where~='far' and attack(ag,16,'by_enemy',60,0)),where..': a wave that widened went another way')
  end
end
print('PASS a called wave goes through the hole and not past it')

-- A wave that was sent and stands before an open hole, of its own making or one its base
-- knows, goes on through that: a call to a hole farther off does not reach it. One closer by
-- does, and so does any while its hole is closed, a trap or out of its sight, and while it
-- has not left yet.
do
  local function called(o)
    reset()
    local w=wave_at(0,0,5,base.id,{tick=2000})
    local other,og=wave_at(8,o.y or 92,5,not o.baseless and base.id or nil,{phase=o.phase,staging=o.phase and {x=8,y=92},
      target={kind='sector',sector='nauvis/1,2',goal={x=60,y=92}},
      tick=2000})
    if o.phase=='breach' then other.sent,other.breach,other.steps[1].strike=true,{point={x=10,y=90},from={x=0,y=90},done={},near={},pushed=true},true end
    local hole={position={x=10,y=90},tick=1900,type='ammo-turret',near={}}
    if o.known then base.book.breaches={hole} else notes.of(other).breaches={hole} end
    if o.setup then o.setup(other,hole) end
    kill(turret(10,o.at or 0),2000,w.group.members[1])
    waves.field(2040,rules())
    assert(w.phase=='breach','the witness took no move')
    return other.redirected==2040
  end
  assert(not called{},'a wave was called away from the hole it opened')
  assert(not called{baseless=true},'a wave without a base was called away from its hole')
  assert(not called{known=true},'a wave was called away from a hole its base knows')
  assert(not called{phase='breach'},'a wave at its breach was called to another')
  assert(called{at=70},'a hole beside its own does not reach the wave')
  assert(called{y=116},'a wave 26 tiles from its hole is not called')
  assert(called{phase='holding'},'a wave that holds near a hole is not called')
  assert(called{known=true,setup=function() base.book.defenses={{id=999,name='gun-turret',type='ammo-turret',position={x=10,y=91},reach=18,seen=1950}} end},
    'a closed hole keeps the wave')
  assert(called{known=true,setup=function(other) notes.of(other).closed={['10,90']=1950} end},'a hole it saw closed keeps the wave')
  for _,known in ipairs{true,false} do
    assert(called{known=known,setup=function() base.book.traps={{position={x=10,y=90},tick=1000}} end},'a trap keeps the wave')
    base.book.traps=nil
  end
end
print('PASS a wave before an open hole is not called to another')

-- A wave whose march ended at a turret of the line has no goal there once that fell, and a
-- wave that went on to a turret has none either: its push leads 32 tiles inward. A
-- building is one.
do
  for _,o in ipairs{{target={kind='trail',goal={x=10,y=0},sector='x'},x=42,y=0},
      {target={kind='further',card={id=3,name='gun-turret',position={x=10,y=0},reach=18,seen=0},goal={x=10,y=0},sector='x'},x=42,y=0},
      {target={kind='trail',card={id=3,position={x=20,y=5},seen=0},goal={x=20,y=5},sector='x'},x=20,y=5}} do
    reset()
    local w,g=wave_at(0,0,8,base.id,{target=o.target,staging={x=-30,y=0}})
    assert(kill(turret(10,0),100,g.members[1]))
    waves.field(120,rules())
    assert(w.breach.pushed and attack(g,16,'by_enemy',o.x,o.y),'the push leads to '..g.command.destination.x..','..g.command.destination.y)
  end
end
print('PASS the turret a wave came for is no goal behind the line')

-- A wave that was sent and finds nothing more to attack does not go home from an open hole
-- within 24 tiles: it goes in through it once, 32 tiles. So does one that got no move
-- because its base had just called. Not a wave that is inside, that has just pushed, that
-- stands farther off, or before a trap.
do
  local function done(o)
    reset()
    waves.state().looked=nil
    local w,g=wave_at(0,0,8,not o.baseless and base.id or nil,{target={kind='trail',goal={x=10,y=0},sector='x'},staging={x=-30,y=0}})
    if not o.called then breach.state().called[base.id],w.called=90,90 end
    if o.called or not o.known then kill(turret(10,0),100,g.members[1]) end
    if o.known then base.book.breaches={{position={x=10,y=0},tick=100,type='ammo-turret',near={}}} end
    -- One farther off, which the wave knows as well.
    if o.second then table.insert(notes.of(w).breaches,{position={x=10,y=20},tick=100,type='ammo-turret',near={}}) end
    base.book.traps=o.trap and {{position={x=10,y=0},tick=90,lost=4}}
    w.inside=o.inside and {position={x=10,y=0},tick=100,slots=8} or nil
    waves.field(120,rules())
    assert((w.phase=='breach')==(o.called or false))
    move(g,o.x or 8,0)
    complete(g,300)
    return w,g
  end
  for _,o in ipairs{{},{known=true},{baseless=true},{x=-13},{second=true}} do
    local w,g=done(o)
    assert(w.phase=='breach' and w.breach.pushed and attack(g,16,'by_enemy',42,0),'a wave went home from its own hole')
    move(g,30,0)
    w.inside=nil
    complete(g,400)
    if o.baseless then assert(not waves.state().records[w.id] or w.phase=='home')
    else assert(w.phase=='home','a wave goes in again and again') end
  end
  for why,o in pairs{inside={inside=true},called={called=true},far={x=-15},trap={trap=true}} do
    local w=done(o)
    assert(w.phase=='home','a wave goes in: '..why)
  end
  base.book.traps=nil
end
print('PASS a wave goes in through its own hole before it goes home')

-- T17 M8: a widening wave takes first the neighbouring turret whose walk
-- from where it stands lies least inside the reach of the other turrets it
-- has seen standing; nearest the breach only breaks ties. The turret at
-- 10,10 is nearer the breach, but the walk there passes the turret the wave
-- saw at -12,20, beyond the breach's 24 tiles; the walk to 10,-20 passes
-- none.
do
  reset()
  local w=wave_at(0,0,5,base.id)
  local t,near,far,aside=turret(10,0),turret(10,10),turret(10,-20),turret(-12,20)
  saw(w,{t,near,far})
  local a,ag=wave_at(-40,0,3,base.id)
  saw(a,{aside})
  kill(t,100,w.group.members[1])
  waves.field(120,rules())
  assert(attack(ag,12,'by_damage',10,-20),'the wave did not widen first where its walk is least exposed')
  complete(ag,400)
  assert(attack(ag,12,'by_damage',10,10),'the wave did not widen at the other turret next')
end
print('PASS a widening wave takes the neighbouring turret its walk reaches through the least seen reach first')

-- The witness's move: push with at least half its dispatch slots and 2 slots per seen
-- turret around the hole, else widen toward the side with fewer seen turrets among the
-- sides that have any (facing along its approach, map y south). Code decides it, with a
-- host or without: the witness takes it as its entry is processed and asks no model.
do
  reset()
  local w,wg=wave_at(0,0,3,base.id,{dispatch_slots=6,staging={x=-20,y=0}})
  local t,right,left1,left2=turret(10,0),turret(10,8),turret(10,-15),turret(12,-20)
  saw(w,{t,right,left1,left2})
  local entry=kill(t,100,w.group.members[1])
  w.slots,w.dispatch_slots=6,12
  assert(breach.move(w,entry)=='push','a wave with half its dispatch slots and 2 per turret did not push')
  w.slots,w.dispatch_slots=5,5
  assert(breach.move(w,entry)=='right','a wave with less than 2 slots per turret pushed between them')
  w.slots,w.dispatch_slots=6,13
  assert(breach.move(w,entry)=='right','the wave did not widen toward the side with fewer seen turrets')
  assert(breach.move(w,{position=entry.position,turrets={entry.turrets[3]}})=='left'
    and breach.move(w,{position=entry.position,turrets={entry.turrets[1]}})=='right',
    'a wave widened toward a side without a seen turret')
  assert(breach.move(w,{position=entry.position,turrets={}})=='push','a wave widened with no seen turret around')
  assert(breach.move(w,{position=entry.position,turrets={entry.turrets[1],entry.turrets[2]}})=='left',
    'a tie between the sides did not widen to the left')
  waves.field(120,rules())
  assert(w.phase=='breach' and attack(wg,12,'by_damage',10,8),'the witness did not take its move')
end
do
  local roles,session,request=storage.fed_link.roles,require('inference.map_session'),nil
  request,session.request=session.request,function() error('a witness was asked its move') end
  storage.fed_link.roles={operation='ready',tactic='ready'}
  for _,row in ipairs{{12,12,'push'},{12,40,'left'}} do
    reset()
    local w,wg=wave_at(0,0,row[1],base.id,{dispatch_slots=row[2],staging={x=-20,y=0}})
    local right,left=turret(10,8),turret(10,-15)
    saw(w,{right,left})
    kill(f.entity('wall','stone-wall',10,0,f.player),100,w.group.members[1])
    waves.field(120,rules())
    assert(w.phase=='breach' and (w.breach.pushed==true)==(row[3]=='push') and (row[3]=='push' or attack(wg,12,'by_damage',10,-15)),
      'a witness of '..row[1]..' slots waited for a model')
  end
  session.request,storage.fed_link.roles=request,roles
end
print('PASS the witness decides its move at once: push with half its dispatch slots, else widen toward fewer seen turrets')

-- While the Director commands no wave, a dying defense is never looked at.
do
  reset()
  local queries=0
  local find=f.map.find_entities_filtered
  f.map.find_entities_filtered=function(q) queries=queries+1 return find(q) end
  assert(not breach.record{entity=turret(0,0),tick=10} and queries==0,'a death was searched with no wave commanded')
  f.map.find_entities_filtered=find
end
print('PASS no search while no wave is commanded')

-- The call radius comes from the wave rules for the default order as for the
-- call, whatever the runtime setting says.
do
  reset()
  local w=wave_at(0,0,3,base.id)
  local far=wave_at(-150,0,2,base.id)
  kill(turret(5,0),20,w.group.members[1])
  difficulty('nightmare')
  local probe={base=base.id,group={position={x=-150,y=0}}}
  assert(targets.choose(s,probe,30,rules('medium')).kind~='breach','the default order took the call radius from the setting')
  waves.field(60,rules('medium'))
  assert(not far.breach,'the call reached beyond the rules\' call radius')
  assert(targets.choose(s,probe,30,rules('nightmare')).kind=='breach')
end
print('PASS one call radius from the wave rules')

-- A wave chewing through a wall line files one breach for it, so the book
-- keeps an earlier turret breach.
do
  reset()
  local w=wave_at(-200,0,3,base.id)
  kill(turret(-100,10),1000,w.group.members[1])
  assert(notes.deliver(s,w,1000))
  for i=1,20 do kill(f.entity('wall','stone-wall',-150+i,50,f.player),1000+i,w.group.members[1]) end
  assert(notes.deliver(s,w,1100))
  local kept=false
  for _,b in ipairs(base.book.breaches) do
    if b.type=='ammo-turret' and b.position.x==-100 then kept=true end
  end
  assert(kept,'wall segments evicted the turret breach from the book')
end
print('PASS wall segments keep turret breaches')

-- A wave that is far from home for long keeps the 16 newest turret breaches
-- and the 16 newest of walls and gates, not every one.
do
  reset()
  local w=wave_at(-200,0,3,base.id)
  for i=1,20 do
    kill(turret(i*10,0),1000+i,w.group.members[1])
    kill(f.entity('wall','stone-wall',i*30,500,f.player),1000+i,w.group.members[1])
  end
  local turrets,walls=0,0
  for _,b in ipairs(notes.of(w).breaches) do
    if b.type=='wall' then walls=walls+1 else turrets=turrets+1 end
    assert(b.tick>1004,'an old breach pushed out a newer one')
  end
  assert(turrets==16 and walls==16,'the notes hold '..turrets..' turret and '..walls..' wall breaches')
end
print('PASS a wave notes at most 16 breaches of each kind between two deliveries')

-- A turret that stood beside the dead wall when it fell does not close the
-- breach when it is seen again; a turret that was not there does.
do
  reset()
  local v=wave_at(-120,0,3,base.id)
  local beside=turret(-100,2)
  kill(f.entity('wall','stone-wall',-100,0,f.player),2000,v.group.members[1])
  assert(notes.deliver(s,v,2000))
  base.book.cards={{id=31,name='assembling-machine-1',position={x=0,y=0},seen=2000,purpose_rank=1}}
  local sector=require('field.contact_map').sector({x=0,y=0})
  base.book.defenses={{id=beside.unit_number,name='gun-turret',type='ammo-turret',position={x=-100,y=2},reach=1,seen=2500}}
  assert(sector_score(sector,3000)==-2,'a turret that stood beside the wall closed the breach')
  base.book.defenses[2]={id=999,name='gun-turret',type='ammo-turret',position={x=-99,y=2},reach=1,seen=2500}
  assert(sector_score(sector,3000)==0,'a turret standing at the breach again did not close it')
  -- A turret beyond the witness's sight when the wall fell was not seen
  -- standing there: seen later, it closes the breach.
  reset()
  local u=wave_at(-130,0,3,base.id)
  local unseen=turret(-98,2)
  kill(f.entity('wall','stone-wall',-100,0,f.player),2000,u.group.members[1])
  assert(notes.deliver(s,u,2000))
  base.book.cards={{id=31,name='assembling-machine-1',position={x=0,y=0},seen=2000,purpose_rank=1}}
  base.book.defenses={{id=unseen.unit_number,name='gun-turret',type='ammo-turret',position={x=-98,y=2},reach=1,seen=2500}}
  assert(sector_score(sector,3000)==0,'a turret the witness could not see counted as standing at the breach')
end
print('PASS only a turret new at the breach spot closes it')

-- Memory: a breach the survivors deliver counts as a weak point for 36,000
-- ticks (the sector behind it scores 2 less), or until a unit sees a turret
-- standing at the breach spot again.
do
  reset()
  local w=wave_at(-200,0,3,base.id)
  w.group.position={x=-200,y=0}
  local t=turret(-100,10)
  kill(t,1000,w.group.members[1])
  assert(notes.deliver(s,w,1000) and base.book.breaches[1].position.x==-100 and base.book.breaches[1].tick==1000,
    'survivors did not file the breach')
  base.book.cards={{id=31,name='assembling-machine-1',position={x=0,y=0},seen=1000,purpose_rank=1}}
  local sector=require('field.contact_map').sector({x=0,y=0})
  assert(sector_score(sector,1000)==-2,'a delivered breach did not count as a weak point')
  base.book.cards[1].seen=30000
  assert(sector_score(sector,36999)==-2,'a breach was forgotten before 36,000 ticks')
  assert(sector_score(sector,37000)==0,'a breach counted as a weak point past 36,000 ticks')
  base.book.cards[1].seen=1000
  base.book.defenses={{id=77,name='gun-turret',type='ammo-turret',position={x=-99,y=12},reach=1,seen=999}}
  assert(sector_score(sector,2000)==-2,'a turret seen before the breach closed it')
  base.book.defenses[1].seen=1500
  assert(sector_score(sector,2000)==0,'a turret seen standing at the breach again did not close it')
  base.book.defenses[1].destroyed=1600
  assert(sector_score(sector,2000)==-2)
end
print('PASS a delivered breach is a weak point for 36,000 ticks or until a turret stands there again')

-- Step 1 of the default order: a wave adopted within the call radius of an
-- open queue entry joins the breach at once, as a dispatch. An entry beyond the
-- call radius and one whose spot the base's book shows rebuilt do not take it.
do
  reset()
  base.book.cards={{id=60,name='assembling-machine-1',position={x=200,y=0},seen=0,purpose_rank=1}}
  local w=wave_at(-150,0,5,base.id)
  local t,n1=turret(-140,0),turret(-140,8)
  saw(w,{t,n1})
  local entry=kill(t,100,w.group.members[1])
  local dispatched=storage.fed_funnel and storage.fed_funnel.waves_dispatched or 0
  local g=vanilla(-195,0,3)
  game.tick=200
  waves.on_gathered{group=g,tick=200}
  local joined=waves.state().records[g.unique_id]
  assert(joined.target.kind=='breach' and joined.target.entry==entry.id and joined.phase=='breach',
    'a wave adopted in reach of a breach did not join it')
  assert(attack(g,12,'by_damage',-140,8) and joined.sent and joined.dispatch_slots==3,
    'the joining wave did not widen as a dispatch')
  assert(storage.fed_funnel.waves_dispatched==dispatched+1)
  local probe={base=base.id,group={position={x=-190,y=0}}}
  assert(targets.choose(s,probe,300,rules()).kind=='breach')
  probe.group.position={x=-140+129,y=0}
  assert(targets.choose(s,probe,300,rules()).kind=='sector','a breach beyond the call radius was in reach')
  probe.group.position={x=-190,y=0}
  assert(targets.choose(s,probe,3699,rules()).kind=='breach' and targets.choose(s,probe,3700,rules()).kind=='sector',
    'a breach entry stayed open past 3,600 ticks')
  base.book.defenses={{id=78,name='gun-turret',type='ammo-turret',position={x=-141,y=1},reach=18,seen=150}}
  assert(targets.choose(s,probe,300,rules()).kind=='sector','a breach the base saw rebuilt was in reach')
  base.book.defenses[1].unconfirmed=200
  assert(targets.choose(s,probe,300,rules()).kind=='breach','a turret a scout found gone kept the breach closed')
  base.book.defenses={}
end
print('PASS a breach in reach is step 1 of the default order')

-- A wave called while it holds at its staging point leaves with the breach
-- as its dispatch; above 150 slots it splits and both halves go to the
-- breach.
do
  reset()
  local w=wave_at(0,0,5,base.id)
  local t,n1=turret(10,0),turret(10,8)
  saw(w,{t,n1})
  local h,hg=wave_at(-60,0,16,base.id,{phase='holding',name='fed-tank-biter-3',staging={x=-60,y=0}})
  assert(h.slots==160 and not h.sent)
  kill(t,100,w.group.members[1])
  waves.field(120,rules())
  assert(h.phase=='breach' and h.sent and h.dispatch_slots==80 and attack(hg,12,'by_damage',10,8),
    'a holding wave did not leave for the breach as its dispatch')
  local second
  for _,other in pairs(waves.state().records) do if other.half_of==h.id then second=other end end
  assert(second and second.phase=='breach' and second.breach and second.breach.point.x==10 and second.breach.done[n1.unit_number]
    and second.breach.done~=h.breach.done,'the split half did not share the breach')
  assert(second.breach_sector==require('field.contact_map').sector{x=10,y=0} and second.breach_sector==h.breach_sector,'the losses of the split half count elsewhere')
  assert(second.group.command.type==defines.command.stop and second.steps[2].type=='attack_area')
  for key,value in pairs(h.breach) do
    assert(type(value)=='table' or second.breach[key]==value,'the split half lost the breach field '..key)
  end
  local held={entry=3,point={x=1,y=2},from={x=3,y=4},done={[7]=true},pushed=true,own=true}
  local copied=breach.copy(held)
  for key,value in pairs(held) do
    if type(value)=='table' then
      assert(type(copied[key])=='table','the breach copy lost '..key)
      assert(copied[key]~=value,'the breach copy shared '..key)
    else
      assert(copied[key]==value,'the breach copy lost '..key)
    end
  end
  assert(copied.point.x==1 and copied.from.y==4 and copied.done[7])
  -- The half walks its breach order through: its next order follows from
  -- what it sees, in the completion event.
  local sg=second.group
  local set=sg.set_command
  sg.log,sg.set_command={},function(c) set(c) sg.log[#sg.log+1]=c end
  complete(sg,180)
  assert(attack(sg,12,'by_damage',10,8))
  gone[n1.unit_number]=true
  complete(sg,400)
  assert(second.phase=='breach' and attack(sg,16,'by_enemy'),'the split half did not push once the turret fell')
end
print('PASS a holding wave called to a breach leaves as its dispatch, split halves included')
