-- New weaker outposts (spec 5.2.8): a current card whose objective lies more
-- than 64 tiles from every other card and defense sighting of its base's
-- book, inside no seen turret's reach, is an outpost. Outposts come before
-- the weakest sector in the default order (5.2.3 step 2); a turret seen
-- covering one later clears the flag.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
storage.fed_host_options={['fed-brain-profile']='off',['fed-brain-images']=false}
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
f.map.entity_prototype_collides=function() return false end

local waves=require('campaign.waves')
local engagements=require('field.engagements')
local bases=require('field.bases')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')
local targets=require('campaign.wave_targets')
local cycle=require('campaign.wave_cycle')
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
local function choose(tick)
  return targets.choose(s,{base=base.id,group={position={x=0,y=0}}},tick,rules())
end

-- The main front: two cards 10 tiles apart in one sector, the weakest
-- sector the base knows (score 0).
local function front() return card(1,100,0),card(2,110,0) end

-- A card 70 tiles from all other knowledge and uncovered is an outpost and
-- outranks the weakest sector, even with a worse score of its own (4 recent
-- deaths: 2 against the front's 0). At 60 tiles it is not one, nor at
-- exactly 64: it must lie more than 64 tiles out. A card the book still
-- holds counts as knowledge after it left the 36,000-tick window.
do
  local a,b=front()
  local out=card(3,100,-70)
  reset({a,b,out})
  deaths.record(s,base.id,contacts.sector(out.position),'physical',4,20)
  assert(targets.outpost(book,out,20),'a card 70 tiles from all other knowledge was no outpost')
  assert(not targets.outpost(book,a,20),'a card of the front was an outpost')
  local target=choose(20)
  assert(target.kind=='sector' and target.card==out,'the outpost did not outrank the weakest sector')
  assert(target.sector==contacts.sector(out.position) and target.goal.x==100 and target.goal.y==-70
    and target.score==2 and target.deaths==4 and target.seen_turrets==0,'the outpost target is incomplete')
  local list=targets.candidates(s,base.id,20)
  assert(#list==2 and list[2].kind=='sector' and list[2].card==a and list[2].score==0,
    'the front was not the next candidate')

  out=card(3,100,-60)
  reset({a,b,out})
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
  local a,b=front()
  local out=card(3,100,-70)
  reset({a,b,out})
  assert(choose(20).card==out)
  book.defenses[1]=gun(12,100,-80,18,30)
  assert(not targets.outpost(book,out,40),'a turret seen covering the outpost did not clear the flag')
  local target=choose(40)
  assert(target.kind=='sector' and target.card==a,'the next wave still went at a covered outpost')
  book.defenses[1]=gun(13,100,-170,120,30)
  assert(not targets.outpost(book,out,40),'a long-reach turret covering the outpost did not clear the flag')
  book.defenses[1].destroyed=35
  assert(targets.outpost(book,out,40),'a turret seen destroyed still covered the outpost')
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

-- Among outposts the sector order holds: the lower score goes first, even
-- against a nearer goal and a lower card id.
do
  local near,far=card(4,0,-100),card(5,0,200)
  reset({near,far})
  deaths.record(s,base.id,contacts.sector(near.position),'physical',2,20)
  assert(targets.outpost(book,near,20) and targets.outpost(book,far,20))
  local list=targets.candidates(s,base.id,20)
  assert(#list==2 and list[1].card==far and list[2].card==near,'the outposts were not in the sector order')
end
print('PASS outposts among themselves follow the sector order')

-- An adopted wave takes the outpost as its target and walks to its staging
-- point in the adoption tick; with no seen turret that is the card itself.
-- An outpost is a sector target taken from the book: when its card leaves
-- the book, the wave turns like any sector target (R90).
do
  local a,b=front()
  local out=card(3,100,-70)
  reset({a,b,out})
  local members={}
  for i=1,3 do
    local u=f.entity('unit','small-biter',5,0,f.enemy)
    u.prototype={vision_distance=30,speed=.2,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    members[i]=u
  end
  local g={unique_id=901,valid=true,is_unit_group=true,is_script_driven=false,force=f.enemy,surface=f.map,
    position={x=5,y=0},command={type=defines.command.attack_area},state=defines.group_state.moving,members=members}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid=false end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  game.tick=20
  waves.on_gathered{group=g,tick=20}
  local wave=waves.state().records[g.unique_id]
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
