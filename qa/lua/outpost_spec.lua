-- New weaker outposts (spec 5.2.8): the book's cards chained within 32 tiles
-- form one outpost; it is flagged when all its cards lie more than 64 tiles
-- from every card outside it and every defense sighting of its base's book,
-- and none lies inside a seen turret's reach. A current card of a flagged
-- outpost comes before the weakest sector in the default order (5.2.3 step
-- 2) while the deaths in its sector are fewer than half the choosing wave's
-- slots; a turret seen there later clears the flag.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
-- The default order is the subject: with the operation model off no wave
-- question holds a wave at its staging point (wave_questions_spec).
storage.fed_link.roles.operation='off'
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
f.enemy.get_evolution_factor=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
prototypes.mod_data={}
f.map.get_pollution=function() return 0 end
-- Water where the case says; the standable search finds land within its
-- radius or nothing.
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
local engagements=require('field.engagements')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')
local targets=require('campaign.wave_targets')
local cycle=require('campaign.wave_cycle')
local breach=require('field.breach')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
local book=base.book

-- The wave rules the runtime hands the default order (waves.on_gathered).
local function rules()
  local budget=require('campaign.wave_budget')
  return budget.wave_rules(storage.fed_director,budget.rules(require('campaign.map_rules').get()),game.tick)
end
local function card(id,x,y,seen)
  return {id=id,name='assembling-machine-1',kind='assembling-machine',position={x=x,y=y},seen=seen or 10,purpose_rank=1}
end
local function gun(id,x,y,reach,seen)
  return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=reach or 18,seen=seen or 10}
end
local function reset(cards,defenses)
  book.cards,book.defenses,book.deaths,book.weak_points=cards,defenses or {},{},nil
end
-- The target a wave of the given slots (12 by default) chooses at the anchor.
local function choose(tick,slots)
  return targets.choose(s,{base=base.id,slots=slots or 12,group={position={x=0,y=0}}},tick,rules())
end

-- A vanilla group of small biters (one slot each) at the position.
local next_group=900
local function vanilla(x,y,count)
  next_group=next_group+1
  local members={}
  for i=1,count do
    local u=f.entity('unit','small-biter',x,y,f.enemy)
    u.prototype={vision_distance=30,speed=.2,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    members[i]=u
  end
  local g=f.group{unique_id=next_group,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=x,y=y},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid=false end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function gathered(g,tick)
  game.tick=tick
  waves.on_gathered{group=g,tick=tick}
  return waves.state().records[g.unique_id]
end
-- The group walked its leg: it stands at the destination and reports success.
local function arrive(g,tick)
  local p=g.command.destination or g.command.commands[1].destination
  g.position={x=p.x,y=p.y}
  for _,u in ipairs(g.members) do u.position={x=p.x,y=p.y} end
  g.command=nil
  game.tick=tick
  waves.on_command_completed{unit_number=g.unique_id,result=defines.behavior_result.success,tick=tick}
  assert(g.command or not g.valid,'a completion left the wave without an order')
end

-- The main front: two cards 10 tiles apart in one sector and a gun turret
-- seen beside them, which keeps them from being an outpost; the weakest
-- sector the base knows (the turret's reach misses the approach: score 0).
local function front() return card(1,100,0),card(2,110,0),gun(10,105,20) end

-- A card 70 tiles from all other knowledge and uncovered is an outpost and
-- outranks the weakest sector, which the sector order alone would put
-- first (the same score, a nearer goal). At 60 tiles it is not one, nor at
-- exactly 64: it must lie more than 64 tiles out. A card the book still
-- holds counts as knowledge after it left the 36,000-tick window.
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  assert(targets.outpost(book,out,20),'a card 70 tiles from all other knowledge was no outpost')
  assert(not targets.outpost(book,a,20),'a card of the front was an outpost')
  local target=choose(20)
  assert(target.kind=='sector' and target.card==out,'the outpost did not outrank the weakest sector')
  assert(target.sector==contacts.sector(out.position) and target.goal.x==100 and target.goal.y==-70
    and target.score==0 and target.deaths==0 and target.seen_turrets==0,'the outpost target is incomplete')
  local list=targets.candidates(s,base.id,20,12)
  assert(#list==2 and list[2].kind=='sector' and list[2].card==a and list[2].score==0,
    'the front was not the next candidate')
  -- Without a choosing wave the order is that of the sectors alone.
  assert(targets.candidates(s,base.id,20)[1].card==a,'the sector order put the outpost first')

  out=card(3,100,-60)
  reset({a,b,out},{t})
  assert(not targets.outpost(book,out,20),'a card 60 tiles from the front was an outpost')
  target=choose(20)
  assert(target.kind=='sector' and target.card==a,'a card 60 tiles from the front outranked it')
  out.position.y=-64
  assert(not targets.outpost(book,out,20),'a card exactly 64 tiles from the front was an outpost')
  out.position.y=-64.01
  assert(targets.outpost(book,out,20),'a card just beyond 64 tiles was no outpost')

  out.position.y=-60
  a.seen,b.seen=-40000,-40000
  assert(not targets.outpost(book,out,20),'a card the book holds stopped counting once it was old')
end
print('PASS a card more than 64 tiles from all other cards and uncovered is an outpost and outranks the weakest sector')

-- An outpost of several buildings: cards chained within 32 tiles, one after
-- another, form one outpost, and only knowledge outside it counts. Three
-- cards within 20 tiles of each other, nothing else within 64, are an
-- outpost; another card 50 tiles away keeps them from being one. A defense
-- sighting within 64 tiles of any of its cards, or a turret covering any of
-- them, clears the whole outpost.
do
  local a,b,t=front()
  local c1,c2,c3=card(3,100,-70),card(4,115,-75),card(5,105,-88)
  reset({a,b,c1,c2,c3},{t})
  for _,c in ipairs{c1,c2,c3} do
    assert(targets.outpost(book,c,20),'a building of a three-building outpost was not flagged')
  end
  assert(choose(20).card==c1,'the three-building outpost did not outrank the weakest sector')
  reset({a,b,c1,c2,c3,card(6,100,-140)},{t})
  for _,c in ipairs{c1,c2,c3} do
    assert(not targets.outpost(book,c,20),'an outpost with another card 50 tiles away was flagged')
  end
  assert(choose(20).card==a)
  -- A sighting 62 tiles from c3 and 80 from c1 clears c1 too.
  reset({a,b,c1,c2,c3},{t,gun(11,105,-150)})
  assert(not targets.outpost(book,c1,20),'a sighting near one building did not clear the whole outpost')
  -- A long-reach turret covering c3 but not c1 clears c1 too.
  reset({a,b,c1,c2,c3},{t,gun(12,105,-190,103)})
  assert(not targets.outpost(book,c1,20),'a turret covering one building did not clear the whole outpost')

  -- The chain runs on: 25 + 25 tiles in a line is one outpost.
  local e1,e2,e3=card(7,0,-200),card(8,0,-225),card(9,0,-250)
  reset({e1,e2,e3})
  assert(targets.outpost(book,e1,20),'a chain of cards was not one outpost')
  -- Exactly 32 tiles still chains; just beyond, the other card is outside
  -- knowledge within 64 tiles.
  reset({e1,card(8,0,-232)})
  assert(targets.outpost(book,e1,20),'two cards exactly 32 tiles apart were not one outpost')
  reset({e1,card(8,0,-232.01)})
  assert(not targets.outpost(book,e1,20),'two cards just over 32 tiles apart were one outpost')
end
print('PASS cards chained within 32 tiles are one outpost, measured against the knowledge outside it')

-- Defense sightings count as knowledge too, destroyed ones included: 60
-- tiles from a seen gun turret is no outpost, 70 tiles is.
do
  local out=card(3,0,-200)
  reset({out},{gun(11,0,-140)})
  assert(not targets.outpost(book,out,20),'a card 60 tiles from a defense sighting was an outpost')
  book.defenses[1].destroyed=15
  assert(not targets.outpost(book,out,20),'a destroyed defense sighting stopped counting as knowledge')
  reset({out},{gun(11,0,-136)})
  assert(not targets.outpost(book,out,20),'a card exactly 64 tiles from a defense sighting was an outpost')
  reset({out},{gun(11,0,-130)})
  assert(targets.outpost(book,out,20),'a card 70 tiles from the only defense sighting was no outpost')
end
print('PASS defense sightings within 64 tiles, destroyed ones included, keep a card from being an outpost')

-- A turret later seen covering the outpost clears the flag, and the next
-- wave goes at the weakest sector again. A long-reach turret seen beyond 64
-- tiles covers it as well, until it is seen destroyed.
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  assert(choose(20).card==out)
  book.defenses[2]=gun(12,100,-80,18,30)
  assert(not targets.outpost(book,out,40),'a turret seen covering the outpost did not clear the flag')
  local target=choose(40)
  assert(target.kind=='sector' and target.card==a,'the next wave still went at a covered outpost')
  book.defenses[2]=gun(13,100,-170,120,30)
  assert(not targets.outpost(book,out,40),'a long-reach turret covering the outpost did not clear the flag')
  assert(choose(40).card==a)
  book.defenses[2].destroyed=35
  assert(targets.outpost(book,out,40),'a turret seen destroyed still covered the outpost')
  assert(choose(40).card==out,'the next wave did not go at the outpost once its covering turret was seen destroyed')
end
print('PASS a turret seen covering an outpost clears the flag')

-- Only a current card is a new outpost: one seen more than 36,000 ticks ago
-- is not.
do
  local out=card(3,0,-200,10)
  reset({out})
  assert(targets.outpost(book,out,36010),'a card seen 36,000 ticks ago was no outpost')
  assert(not targets.outpost(book,out,36011),'a card seen more than 36,000 ticks ago was an outpost')
end
print('PASS only a current card is an outpost')

-- An outpost keeps first place only while the deaths in its sector are
-- fewer than half the slots of the wave choosing: 4 deaths keep it first
-- for 12 or 9 slots, not for 8, when it ranks as a sector (score 2 against
-- the front's 0).
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  deaths.record(s,base.id,contacts.sector(out.position),'physical',4,20)
  local target=choose(20,12)
  assert(target.card==out and target.score==2 and target.deaths==4,'a few deaths cost the outpost its place')
  assert(choose(20,9).card==out,'deaths below half the slots cost the outpost its place')
  assert(choose(20,8).card==a,'deaths at half the slots kept the outpost first')
  local list=targets.candidates(s,base.id,20,8)
  assert(#list==2 and list[1].card==a and list[2].card==out,'the outpost did not rank as a sector')
end
print('PASS an outpost keeps first place only while its deaths are fewer than half the choosing wave\'s slots')

-- Among outposts the sector order holds: the lower score goes first, even
-- against a nearer goal and a lower card id.
do
  local near,far=card(4,0,-100),card(5,0,200)
  reset({near,far})
  deaths.record(s,base.id,contacts.sector(near.position),'physical',2,20)
  assert(targets.outpost(book,near,20) and targets.outpost(book,far,20))
  local list=targets.candidates(s,base.id,20,12)
  assert(#list==2 and list[1].card==far and list[2].card==near,'the outposts were not in the sector order')
end
print('PASS outposts among themselves follow the sector order')

-- Step 1 before step 2: an open breach entry in reach beats a flagged
-- outpost; a Director clutch, which joins no breach, gets the outpost.
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  breach.state().queue[1]={id=1,position={x=-20,y=0},tick=20,type='ammo-turret',wave=0,base=base.id,turrets={},near={},
    waves=0,assigned={}}
  local probe={base=base.id,slots=12,group={position={x=0,y=0}}}
  local target=targets.choose(s,probe,20,rules())
  assert(target.kind=='breach' and target.entry==1,'a flagged outpost beat a breach in reach')
  probe.clutch=20
  assert(targets.choose(s,probe,20,rules()).card==out,'a Director clutch did not get the outpost')
  storage.fed_breaches=nil
end
print('PASS a breach in reach beats an outpost; a clutch gets the outpost')

-- An adopted wave takes the outpost as its target and walks to its staging
-- point in the adoption tick; with no seen turret that is the card itself.
-- An outpost is a sector target taken from the book: when its card leaves
-- the book, the wave turns like any sector target (R90).
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  local g=vanilla(5,0,3)
  local wave=gathered(g,20)
  local c=g.command
  assert(wave and wave.phase=='staging' and wave.target.kind=='sector' and wave.target.card==out,
    'the adopted wave did not stage for the outpost')
  assert(c.type==defines.command.go_to_location and c.destination.x==100 and c.destination.y==-70,
    'the first order is not the walk to the outpost\'s staging point')
  book.cards={a,b}
  assert(cycle.retarget(s,wave,30)=='turned' and wave.target.card==a,'a wave kept an outpost its card left')
  waves.dissolve_all('disabled')
end
print('PASS an adopted wave stages for the outpost in the adoption tick')

-- After a wave is wiped at the outpost, its loss counts its 12 dispatch
-- slots as deaths there, and the next wave of 12 slots chooses by the
-- sector ranking: the front.
do
  local a,b,t=front()
  local out=card(3,100,-70)
  reset({a,b,out},{t})
  local g=vanilla(5,0,12)
  local wave=gathered(g,100)
  assert(wave.target.card==out)
  arrive(g,200)
  assert(wave.phase=='dispatched' and wave.dispatch_slots==12,'the wave of target size did not go from its staging point')
  for _,u in ipairs(g.members) do waves.entity_died{entity=u,tick=300,damage_type={name='physical'}} end
  waves.poll(315,{})
  assert(wave.phase=='dead','the wiped wave was not dead')
  assert(deaths.count(s,base.id,contacts.sector(out.position),400)>=6,'the loss was not filed at the outpost')
  local later=gathered(vanilla(5,0,12),400)
  assert(later.target.card==a,'the next wave went back to the outpost its base lost a wave at')
  waves.dissolve_all('disabled')
end
print('PASS after a wave is wiped at the outpost the next wave chooses by the sector ranking')

-- A wave on the pollution trail whose base learns of an outpost turns to it
-- while the deaths there are fewer than half its slots (1 death, 3 slots),
-- else to the weakest sector (2 deaths).
do
  for _,case in ipairs{{dead=1,card=3},{dead=2,card=1}} do
    reset({})
    local g=vanilla(5,0,3)
    local wave=gathered(g,500)
    assert(wave.march,'a wave without cards did not march')
    local a,b,t=front()
    local out=card(3,100,-70,500)
    a.seen,b.seen=500,500
    reset({a,b,out},{t})
    deaths.record(s,base.id,contacts.sector(out.position),'physical',case.dead,600)
    arrive(g,600)
    assert(wave.march==nil and wave.phase=='staging' and wave.target.card.id==case.card,
      'the marching wave did not turn by the default order for its slots ('..case.dead..' deaths)')
    waves.dissolve_all('disabled')
  end
end
print('PASS a marching wave turns to an outpost by the default order for its slots')

-- A wave whose first target has no staging point tries the next candidates
-- in the default order for its slots: the best outpost stands on an island,
-- the other outpost (1 death, 3 slots) comes next; with 2 deaths the front
-- does.
do
  for _,case in ipairs{{dead=1,card=4},{dead=2,card=1}} do
    local a,b,t=front()
    local island=card(3,0,-300)
    island.purpose_rank=5
    local other=card(4,200,-100)
    reset({a,b,island,other},{t})
    deaths.record(s,base.id,contacts.sector(other.position),'physical',case.dead,700)
    water=function(p) return p.y<-150 end
    local wave=gathered(vanilla(5,0,3),700)
    assert(wave.phase=='staging' and wave.target.card.id==case.card,
      'the wave did not stage for the next candidate in its default order ('..case.dead..' deaths)')
    water=function() return false end
    waves.dissolve_all('disabled')
  end
end
print('PASS a target without a staging point gives way to the next candidate in the wave\'s default order')
