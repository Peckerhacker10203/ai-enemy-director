-- A reconnaissance party witnesses breaches like a wave (spec 5.2.6): a player
-- defense that dies in the sight of a living member is in the trip's notes,
-- and the base learns of it when the scout is back.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local missions=require('field.missions')
local intel=require('field.intelligence')
local bases=require('field.bases')
local bridge=require('inference.map_session')
bridge.record=function() end
intel.eligible=function() return true end
settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=false}}}
local function point(x,y) return {x=x,y=y or 0} end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end

-- A stocked scout on a trip of the kind from the nest at the origin.
local function world(kind,spec)
  local w={f=fixture()}
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  w.f.map.get_pollution=function(p) return math.max(0,p.x+50) end
  w.nest=w.f.entity('unit-spawner','biter-spawner',0,0,w.f.enemy)
  combat.on_spawned{spawner=w.nest}
  w.rules=budget.rules{brain='off',difficulty='hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  w.rules.model_missions=true
  storage.fed_director=budget.new(0,w.rules)
  storage.fed_brood={research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},stock_size=0,local_count={},
    born=0,spent=0,research_spent=0,failed=0}
  local u=w.f.entity('unit','fed-scout-biter-1',3,0,w.f.enemy)
  u.prototype={vision_distance=40,speed=.3}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  storage.fed_brood.stock[u.unit_number]={unit=u,origin=w.nest.unit_number,home=w.nest}
  w.s,w.scout=combat.state(),u
  w.book=bases.book(w.s,w.nest)
  w.gun=function(x,y)
    local e=w.f.entity('ammo-turret','gun-turret',x,y,w.f.player)
    e.prototype={is_building=true,attack_parameters={range=18}}
    return e
  end
  w.leave=function(tick)
    local v={source='intel',kind=kind,nest=w.nest,position=point(0),id=kind..':'..w.nest.unit_number..':t',pursuit=kind..':t',
      label=kind,limit=1}
    for k,x in pairs(spec or {}) do v[k]=x end
    local id=assert(missions.launch(w.s,v,w.rules,tick),'the trip did not launch')
    w.op=w.s.missions[id]
    return w.op
  end
  w.move=function(x,y)
    w.op.group.position,w.scout.position=point(x,y),point(x,y)
  end
  w.die=function(e,tick)
    e.health=0
    missions.defense_died(w.s,{entity=e,tick=tick})
    e.valid=false
  end
  -- The scout stands at the nest at the end of its walk home.
  w.deliver=function(tick)
    w.op.field_notes.stage='home'
    w.op.destination=point(0)
    w.move(0,0)
    missions.update(w.s,tick,w.rules)
    assert(not w.s.missions[w.op.id],'the trip did not end at home')
  end
  return w
end

-- A trail scout sees a gun die: the gun leaves its caution, the breach its
-- notes. The base holds both once the scout is back, not before.
do
  local w=world('trail')
  local gun,beside=w.gun(100,30),w.gun(102,30)
  w.book.defenses={{id=gun.unit_number,name='gun-turret',type='ammo-turret',position=point(100,30),reach=18,seen=100}}
  local op=w.leave(600)
  w.move(80,0)
  missions.update(w.s,615,w.rules)
  equal(#op.field_notes.trail.turrets,2,'turrets the trail knows')
  w.die(gun,620)
  equal(#op.field_notes.trail.turrets,1,'turrets once one died in sight')
  assert(not w.book.breaches and not w.book.defenses[1].destroyed,'the base learned of the breach before the scout was back')
  missions.update(w.s,630,w.rules)
  equal(#op.field_notes.trail.turrets,1,'turrets after the next scan')
  w.deliver(900)
  local b=w.book.breaches[1]
  assert(#w.book.breaches==1 and b.type=='ammo-turret' and b.tick==620 and b.position.x==100 and b.position.y==30,
    'the breach did not reach the base')
  assert(b.near[beside.unit_number] and not b.near[gun.unit_number],'the breach does not name the turret left beside it')
  for _,d in ipairs(w.book.defenses) do
    equal(d.destroyed,d.id==gun.unit_number and 620 or nil,'the mark of turret '..d.id)
  end
end
print('PASS a trail files a turret it saw die as a breach and as destroyed when it is back')

-- Out of sight, a dead carrier, a worm or a friend's wall: no witness. Any
-- living member of the party is one, and walls within 24 tiles are one breach.
do
  local w=world('search',{position=point(200),contact_id=7,seen=0})
  local op=w.leave(600)
  w.move(80,0)
  local function wall(x,y,force) return w.f.entity('wall','stone-wall',x,y,force or w.f.player) end
  w.die(wall(121,0),610)
  assert(not op.field_notes.breaches,'a wall 41 tiles off was seen to die')
  w.die(w.f.entity('turret','small-worm-turret',90,0,w.f.enemy),610)
  w.die(w.f.entity('radar','radar',90,0,w.f.player),610)
  w.die(wall(90,0,game.forces.neutral),610)
  local ally={name='ally'}
  w.f.enemy.get_friend=function(f) return f==ally end
  w.die(wall(90,0,ally),610)
  local truce={name='truce'}
  w.f.enemy.get_cease_fire=function(f) return f==truce end
  w.die(wall(90,0,truce),610)
  local elsewhere=wall(90,0)
  elsewhere.surface={name='other'}
  w.die(elsewhere,610)
  assert(not op.field_notes.breaches,'a loss that is no breach was filed')
  w.die(wall(120,0),620)
  equal(op.field_notes.bearer,w.scout.unit_number,'the bearer of the breach')
  w.die(wall(96,0),630)
  equal(#op.field_notes.breaches,1,'walls 24 tiles apart')
  w.die(wall(95,0),640)
  equal(#op.field_notes.breaches,2,'walls 25 tiles apart')
  equal(op.field_notes.breaches[1].tick,640,'the newest breach')
  -- An escort nearer the line sees for the party.
  local guard=w.f.guard(w.nest,'small-biter')
  op.group.add_member(guard)
  guard.position=point(130)
  w.die(wall(150,0),650)
  equal(#op.field_notes.breaches,3,'breaches with an escort ahead')
  guard.valid=false
  w.die(wall(155,30),660)
  equal(#op.field_notes.breaches,3,'breaches with the escort dead')
  -- The notes and the book hold the 16 newest turret losses; they leave the
  -- three of walls in place.
  for i=1,20 do w.die(w.gun(90,i),700+i) end
  local function held(list)
    equal(#list,19,'breaches')
    equal(list[1].tick,720,'the newest breach')
    equal(list[16].tick,705,'the oldest turret breach')
    for i=17,19 do equal(list[i].type,'wall','breach '..i) end
  end
  held(op.field_notes.breaches)
  w.deliver(900)
  held(w.book.breaches)
  missions.defense_died(nil,{entity=w.gun(0,10),tick=910})
end
-- The notes of turrets lost hold 64, and a dead carrier takes none.
do
  local w=world('trail')
  local op=w.leave(600)
  for i=1,70 do w.die(w.gun(20,10),600+i) end
  assert(#op.field_notes.gone==64 and op.field_notes.gone[1].tick==670 and op.field_notes.gone[64].tick==607,'the notes lost the newest losses')
  op.group.add_member(w.f.guard(w.nest,'small-biter'))
  w.scout.valid=false
  w.die(w.gun(20,10),700)
  equal(op.field_notes.gone[1].tick,670,'the newest loss once the carrier is dead')
end
-- The member nearest the spot is the witness, of two equally near the one
-- with the lower unit number; it names only what it sees there itself.
do
  local w=world('trail')
  local op=w.leave(600)
  w.move(80,0)
  local guard=w.f.guard(w.nest,'small-biter')
  op.group.add_member(guard)
  guard.prototype={vision_distance=40}
  local function near(x,gx)
    guard.position=point(gx)
    local gun,left,right=w.gun(x,0),w.gun(x-2,0),w.gun(x+2,0)
    w.die(gun,610)
    left.valid,right.valid=false,false
    local b=op.field_notes.breaches[1].near
    return (b[left.unit_number] and 'left ' or '')..(b[right.unit_number] and 'right' or '')
  end
  equal(near(119,20),'left ','what the scout 39 tiles off sees')
  equal(near(119,130),'left right','what a guard 11 tiles off sees')
  assert(w.scout.unit_number<guard.unit_number,'the scene needs the scout first')
  equal(near(115,150),'left right','what the scout sees with a guard as near, 35 tiles off')
  op.group.members[1],op.group.members[2]=op.group.members[2],op.group.members[1]
  equal(near(115,150),'left right','what it sees whatever the order of the members')
end
print('PASS only a player defense that dies in a living member\'s sight is a breach, 16 at most')

-- A search held off by a turret that dies in its sight walks on to its goal.
do
  local w=world('search',{position=point(150),contact_id=7,seen=0})
  local gun=w.gun(100,0)
  w.book.defenses={{id=gun.unit_number,name='gun-turret',type='ammo-turret',position=point(100),reach=18,seen=100}}
  local op=w.leave(600)
  assert(op.destination.x<75,'the search does not stand off')
  w.move(65,0)
  missions.update(w.s,615,w.rules)
  assert(op.destination.x<75,'the search walks into the standing turret')
  w.die(gun,620)
  missions.update(w.s,630,w.rules)
  equal(op.destination.x,150,'the goal once the turret died')
end
print('PASS a search walks on once the turret that stopped it died in its sight')

-- A wall that stands in a hole again closes it once a party that saw it is back
-- (ruling T37-13), for a trail and for a party with a goal.
for kind,spec in pairs{trail=false,search={position=point(200),contact_id=7,seen=0}} do
  local w=world(kind,spec or nil)
  local wall=w.f.entity('wall','stone-wall',100,10,w.f.player)
  w.book.breaches={{position=point(100,10),tick=300,type='wall',near={}},{position=point(100,20),tick=200,type='wall',near={}}}
  local op=w.leave(600)
  w.move(50,0)
  missions.update(w.s,615,w.rules)
  assert(not op.field_notes.closed,kind..': a hole out of sight was seen closed')
  w.move(80,0)
  missions.update(w.s,630,w.rules)
  equal(#w.book.breaches,2,kind..': breaches the base knows while the party is out')
  wall.valid=false
  w.deliver(900)
  equal(#w.book.breaches,1,kind..': breaches once the party is back')
  equal(w.book.breaches[1].position.y,20,kind..': the open hole')
end
print('PASS a party that sees a wall in a hole again tells its base')

-- A gap that a scout finds at a trap of its base is no fresh one (ruling T37-12): it
-- shows open from outside, which the base knew.
do
  local w=world('trail')
  require('field.traps').file(w.book,point(100,0),5,10)
  w.leave(600)
  local function gap(x) return {id=x..',0',position=point(x),span=30,seen=700} end
  w.op.field_notes.weak_points={gap(110),gap(150)}
  w.deliver(900)
  equal(#w.book.weak_points,1,'gaps the base files')
  equal(w.book.weak_points[1].position.x,150,'the gap away from the trap')
  equal(#w.book.traps,1,'traps after the scout saw it open')
end
print('PASS a scout files no gap at a trap')

-- One loss that a wave and a scout saw is one breach, and the book leads with
-- the newest, however many a wave brings.
do
  local w=world('trail')
  local list={}
  for i=1,18 do list[i]={position=point(100+i),tick=100+i,type='ammo-turret'} end
  intel.file_breaches(w.book,list)
  assert(#w.book.breaches==16 and w.book.breaches[1].tick==118 and w.book.breaches[16].tick==103,'the book is not newest first')
  intel.file_breaches(w.book,{{position=point(118),tick=118,type='ammo-turret'},{position=point(119),tick=118,type='wall'}})
  local same=0
  for _,b in ipairs(w.book.breaches) do if b.tick==118 then same=same+1 end end
  equal(same,2,'two losses of one tick, one of them reported twice')
  local notes=require('campaign.wave_notes')
  local wave={base=bases.of(w.s,w.nest).id,group={position=point(10)}}
  notes.of(wave).breaches=list
  assert(notes.deliver(w.s,wave,200),'the wave did not deliver')
  equal(#w.book.breaches,17,'breaches after the wave repeated them')
  equal(w.book.breaches[1].tick,118,'the newest breach after the wave')
end
print('PASS the base files each loss once, the newest first')

-- Walls and gates never push a turret breach out of the trip's notes, of a
-- wave's at a merge or of the book, nor turrets one of a wall (T17 M5).
do
  local w=world('trail')
  local notes=require('campaign.wave_notes')
  local function list(kind,from,n)
    local rows={}
    for i=1,n do rows[i]={position=point(30*i,from),tick=from+i,type=kind} end
    return rows
  end
  local function count(rows)
    local walls,turrets=0,0
    for i,b in ipairs(rows) do
      assert(i==1 or rows[i-1].tick>=b.tick,'the breaches are not newest first')
      if b.type=='wall' or b.type=='gate' then walls=walls+1 else turrets=turrets+1 end
    end
    return walls..' walls, '..turrets..' turrets'
  end
  intel.file_breaches(w.book,list('ammo-turret',100,1))
  intel.file_breaches(w.book,list('wall',200,9))
  intel.file_breaches(w.book,list('gate',300,9))
  equal(count(w.book.breaches),'16 walls, 1 turrets','a turret breach under newer walls and gates')
  equal(w.book.breaches[16].tick,203,'the oldest wall breach kept')
  intel.file_breaches(w.book,list('electric-turret',400,20))
  equal(count(w.book.breaches),'16 walls, 16 turrets','walls under newer turrets')
  local op=w.leave(600)
  w.move(80,0)
  w.die(w.gun(90,0),610)
  for i=1,20 do
    w.move(80,30*i)
    w.die(w.f.entity('wall','stone-wall',90,30*i,w.f.player),620+i)
  end
  equal(count(op.field_notes.breaches),'16 walls, 1 turrets','a turret breach under newer walls in the trip')
  local id=bases.of(w.s,w.nest).id
  local a,b={base=id,group={position=point(10)}},{base=id,group={position=point(10)}}
  notes.of(a).breaches,notes.of(b).breaches=list('fluid-turret',100,1),list('wall',200,20)
  notes.absorb(w.s,a,b)
  equal(count(notes.of(a).breaches),'16 walls, 1 turrets','a turret breach under the walls of a merged wave')
end
print('PASS breaches of walls and of turrets are kept under separate caps')
