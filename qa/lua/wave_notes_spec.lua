-- Wave notes and death memory (spec 5.7.1, 5.2.7): what a wave's members saw
-- and suffered stays in its notes until it comes back; the base remembers
-- deaths per sector with a half-life; a lost wave files only its loss record.
package.path='mod/?.lua;'..package.path
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={name='enemy',index=2,get_friend=function() return false end,get_cease_fire=function() return false end}
local player={name='player',index=1}
game={tick=0,forces={enemy=enemy,player=player,neutral={}}}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}},
  mod_data={['fed-roles']={data={units={['fed-tank-biter-3']={slots=3},['fed-swarm-biter-1']={slots=.5}}}}}}
defines={entity_status={working=1,no_power=2},
  command={attack=1,go_to_location=2,compound=3,group=4,attack_area=5,wander=6,build_base=7,flee=8,stop=9},
  distraction={none=0,by_enemy=1,by_anything=3,by_damage=4},compound_command={return_last=2},
  behavior_result={fail=1,success=2,deleted=3},group_state={moving=1,finished=4}}
settings={global={['fed-difficulty']={value='medium'},['fed-experience']={value=true}}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
storage={}
local world,observer={},nil
local surface={name='nauvis',index=1,count_tiles_filtered=function() return 0 end,peaceful_mode=false,is_chunk_generated=function() return true end,
  get_tile=function() return {collides_with=function() return false end} end}
surface.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
-- Every read lies inside the observing member's own sight: a circle within
-- it, or, for a crowded view, a quadrant box whose results the scan filters
-- back to the circle.
local queries=0
surface.find_entities_filtered=function(q)
  queries=queries+1
  local sight=observer and observer.prototype.vision_distance
  if observer and q.area then
    for _,corner in ipairs(q.area) do
      assert(math.abs(corner[1]-observer.position.x)<=sight and math.abs(corner[2]-observer.position.y)<=sight,
        'the wave queried beyond its observer\'s sight')
    end
  elseif observer then
    assert(q.position and q.radius and math.sqrt(dist(q.position,observer.position))+q.radius<=sight,
      'the wave queried beyond its observer\'s sight')
  end
  local kinds={}
  for _,k in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[k]=true end
  local found={}
  for _,e in ipairs(world) do
    local inside
    if q.area then
      inside=e.position.x>=q.area[1][1] and e.position.x<=q.area[2][1] and e.position.y>=q.area[1][2] and e.position.y<=q.area[2][2]
    else inside=dist(e.position,q.position)<=q.radius^2 end
    if e.valid and (not q.type or kinds[e.type]) and inside then
      found[#found+1]=e
      if #found==q.limit then break end
    end
  end
  return found
end
game.surfaces={nauvis=surface}
local next_id=100
local function entity(kind,x,force,extra)
  next_id=next_id+1
  local e={type=kind,name=kind,surface=surface,force=force,unit_number=next_id,position={x=x,y=0},valid=true,active=true,
    destructible=true,health=300,max_health=300}
  for k,v in pairs(extra or {}) do e[k]=v end
  world[#world+1]=e
  return e
end
local function gun(x) return entity('ammo-turret',x,player,{prototype={is_building=true,attack_parameters={range=9}}}) end
local nest=entity('unit-spawner',0,enemy,{name='biter-spawner',prototype={vision_distance=36}})
local s={nests={{id=nest.unit_number,nest=nest}},index={[nest.unit_number]=1}}
require('field.bases').migrate(s)
storage.fed_combat=s
local bases=require('field.bases')
local base=bases.of(s,nest)
local waves=require('campaign.waves')
local notes=require('campaign.wave_notes')
local deaths=require('campaign.death_memory')
local contacts=require('field.contact_map')

local function member(x,name)
  local u=entity('unit',x,enemy,{name=name or 'small-biter',prototype={vision_distance=28,speed=0.2,collision_box={left_top={x=-0.2,y=-0.2},right_bottom={x=0.2,y=0.2}}},health=15})
  u.commandable={}
  return u
end
local function wave_at(id,x,count)
  local list={}
  for i=1,count or 2 do list[i]=member(x) end
  local g={unique_id=id,valid=true,position={x=x,y=0},surface=surface,state=defines.group_state.moving,members=list}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid=false end
  for _,u in ipairs(list) do u.commandable.parent_group=g end
  local wave=waves.register(g,base.id,0)
  return wave,g,list
end
local function move(g,x)
  g.position={x=x,y=0}
  for _,u in ipairs(g.members) do u.position={x=x,y=0} end
end

-- A member's death by laser stays in the wave's notes, not in the base, until
-- the wave delivers at a member nest's home tile at the end of its walk home.
do
  local wave,g,list=wave_at(1,500)
  local victim=list[2]
  local sector=contacts.sector(victim.position)
  victim.valid=false
  table.remove(g.members,2)
  waves.entity_died{entity=victim,damage_type={name='laser'},tick=10}
  assert(wave.notes.deaths[sector].laser==1,'the death did not reach the wave notes')
  assert(deaths.count(s,base.id,sector,10)==0 and not base.book.deaths,'the base learned a death before delivery')
  observer=list[1]
  assert(notes.deliver(s,wave,20)==false,'a wave 500 tiles out delivered')
  waves.release(wave,'stale')
  -- About 5,000 ticks at group pace: the walk home takes two legs.
  local legs=0
  while g.valid and legs<3 do
    legs=legs+1
    move(g,g.command.destination.x)
    game.tick=game.tick+20
    g.command=nil
    waves.on_command_completed{unit_number=1,result=defines.behavior_result.success,tick=game.tick}
  end
  observer=nil
  assert(not g.valid and legs==2,'the walk home did not end after its two legs')
  game.tick=40
  assert(deaths.count(s,base.id,sector,40)==1 and deaths.by_type(s,base.id,sector,40).laser==1,
    'the delivery at the home tile did not file the death')
  assert(s.nests[1].witnessed==40,'the delivering nest did not witness')
end
print('PASS a member death stays in the wave notes until the wave delivers at home')

-- Death memory: half-life 18,000 ticks; at most 64 sectors, the oldest dropped.
do
  deaths.record(s,base.id,'nauvis/9,9','physical',8,0)
  assert(deaths.count(s,base.id,'nauvis/9,9',0)==8 and deaths.count(s,base.id,'nauvis/9,9',18000)==4)
  assert(deaths.by_type(s,base.id,'nauvis/9,9',18000).physical==4)
  deaths.record(s,base.id,'nauvis/9,9','fire',2,18000)
  assert(deaths.count(s,base.id,'nauvis/9,9',18000)==6 and deaths.by_type(s,base.id,'nauvis/9,9',36000).fire==1)
  base.book.deaths={}
  for i=1,64 do deaths.record(s,base.id,'nauvis/'..i..',0','acid',1,i) end
  assert(table_size(base.book.deaths)==64)
  deaths.record(s,base.id,'nauvis/65,0','acid',1,65)
  assert(table_size(base.book.deaths)==64 and deaths.count(s,base.id,'nauvis/1,0',100)==0 and deaths.count(s,base.id,'nauvis/65,0',65)==1,
    'the 65th sector did not drop the oldest')
  base.book.deaths={}
end
print('PASS death memory halves every 18,000 ticks and keeps the 64 newest sectors')

-- A lost wave adds the slots sent to the sector it was sent to, and nothing
-- else reaches the base.
do
  local wave,g,list=wave_at(2,600,12)
  wave.phase,wave.dispatch_slots,wave.target='dispatched',12,{kind='sector',sector='nauvis/20,0'}
  local cards,defenses=#base.book.cards,#base.book.defenses
  for _,u in ipairs(list) do
    u.valid=false
    waves.entity_died{entity=u,damage_type={name='physical'},tick=50}
  end
  g.members={}
  waves.poll(60,{})
  assert(wave.phase=='dead','the lost wave was not dead')
  assert(deaths.count(s,base.id,'nauvis/20,0',60)==12 and next(deaths.by_type(s,base.id,'nauvis/20,0',60))==nil,
    'the loss record missed its target sector or told how the wave died')
  assert(table_size(base.book.deaths)==1,'a lost wave told the base where it died')
  assert(#base.book.cards==cards and #base.book.defenses==defenses,'a lost wave delivered its notes')
  base.book.deaths={}
end
print('PASS a lost wave files only its dispatch slots in its target sector')

-- T37-3: the losses count for the sector the wave was sent to, not where the units
-- fell; a wave that marches a trail keeps the place. A wave wiped out on its walk
-- to its staging point or while it holds is a loss too, and what it delivered
-- before is not counted again.
do
  local A,B='nauvis/20,0','nauvis/30,0'
  local function fall(wave,list,n,tick)
    for i=1,n do
      local u=table.remove(list)
      u.valid=false
      waves.entity_died{entity=u,damage_type={name='physical'},tick=tick+i}
    end
    waves.poll(tick+20,{})
  end
  -- The sectors of the book that hold losses, with their slots.
  local function filed(tick)
    local out={}
    for sector in pairs(base.book.deaths or {}) do out[#out+1]=sector..'='..math.floor(deaths.count(s,base.id,sector,tick)+.5) end
    table.sort(out)
    base.book.deaths={}
    return table.concat(out,' ')
  end
  local function sent(phase,target,count)
    local wave,g,list=wave_at(20,600,count)
    wave.phase,wave.target=phase,target
    return wave,g,list
  end
  local a,b={kind='sector',sector=A},{kind='sector',sector=B}
  local wave,g,list=sent('dispatched',a,12)
  fall(wave,list,5,100)
  assert(wave.notes.deaths[A].physical==5 and table_size(wave.notes.deaths)==1,'the losses before the target do not count for it')
  move(g,100)
  assert(notes.deliver(s,wave,130) and filed(130)==A..'=5')
  fall(wave,list,7,140)
  assert(wave.phase=='dead' and filed(160)==A..'=7','the losses delivered before counted again')
  -- With every death delivered no loss is left to file.
  wave,g,list=sent('dispatched',a,12)
  notes.file_loss(s,wave,160)
  assert(not next(base.book.deaths),'a loss of no slots takes a row of the death memory')
  for _,phase in ipairs{'staging','holding'} do
    wave,g,list=sent(phase,a,12)
    fall(wave,list,12,200)
    assert(wave.phase=='dead' and filed(220)==A..'=12','a wave lost while '..phase..' left no loss')
  end
  -- It stages for A while its plan strikes B; on its way there it was sent to B.
  wave,g,list=sent('holding',b,4)
  wave.aim=a
  fall(wave,list,2,300)
  wave.phase='dispatched'
  fall(wave,list,2,330)
  assert(filed(350)==B..'=4')
  wave,g,list=sent('holding',b,4)
  wave.aim=a
  fall(wave,list,4,400)
  assert(filed(420)==A..'=4','a wave lost at its staging point for one target counts for another')
  -- A march has no sector: its survivors tell where the units fell, and a march
  -- nobody comes back from tells nothing.
  wave,g,list=sent('dispatched',{kind='trail'},4)
  fall(wave,list,2,500)
  assert(wave.notes.deaths[contacts.sector{x=600,y=0}].physical==2,'a march does not keep the place of its losses')
  fall(wave,list,2,530)
  assert(wave.phase=='dead' and filed(550)=='','a lost march told where it was lost')
  -- A wave ground down to less than a slot, or one that finds no way home, never
  -- comes back either: its dead count as of any lost wave, the living do not. What
  -- it told its base just before counts once, and a map that takes its waves back
  -- tells nothing.
  local function ground_down(x)
    wave,g,list=sent('dispatched',a,4)
    list[1].name='fed-swarm-biter-1'
    move(g,x)
    fall(wave,list,3,600)
    assert(wave.phase=='released' and list[1].valid and not g.valid,'a wave of half a slot goes on')
  end
  game.tick=620
  ground_down(600)
  assert(filed(620)==A..'=3','a wave ground down to half a slot left no loss')
  ground_down(50)
  assert(deaths.by_type(s,base.id,A,620).physical==3,'a small wave beside its base did not tell how it fell')
  assert(filed(615)==A..'=3','the losses a small wave told its base count twice')
  for _,ends in ipairs{'no way home','switched off'} do
    wave,g,list=sent('dispatched',a,12)
    fall(wave,list,5,700)
    if ends=='switched off' then waves.dissolve(wave,'disabled') else
      waves.release(wave,'stale')
      for tick=800,860,60 do
        g.command,game.tick=nil,tick
        waves.on_command_completed{unit_number=20,result=defines.behavior_result.fail,tick=tick}
        g.command,game.tick=nil,tick+59
        if g.valid then waves.on_command_completed{unit_number=20,result=defines.behavior_result.success,tick=tick+60} end
      end
    end
    assert(wave.phase=='released' and not g.valid)
    assert(filed(game.tick)==(ends=='no way home' and A..'=5' or ''),ends..': the loss record is wrong')
  end
end
print('PASS losses count once, for the sector the wave was sent to')

-- A turret the wave saw and then sees gone is marked destroyed in the base
-- book on delivery; a later sighting restores it. Every query stays in sight.
do
  local wave,g,list=wave_at(3,100)
  local turret=gun(110)
  observer=list[1]
  queries=0
  local fresh=notes.observe(s,wave,10)
  assert(queries>0 and #fresh==1 and fresh[1].id==turret.unit_number,'the wave did not note the turret')
  assert(#notes.observe(s,wave,11)==0,'a known turret was new again')
  assert(notes.deliver(s,wave,12),'a wave within the call radius did not deliver')
  local function filed()
    for _,d in ipairs(base.book.defenses) do if d.id==turret.unit_number then return d end end
  end
  assert(filed() and not filed().destroyed)
  turret.valid=false
  notes.observe(s,wave,20)
  assert(wave.notes.defenses[1].destroyed==20,'the missing turret was not marked')
  assert(not filed().destroyed,'the base learned the loss before delivery')
  notes.deliver(s,wave,21)
  assert(filed().destroyed==20 and not filed().unconfirmed,'the delivery did not mark the destroyed turret, or marked it as mined too')
  turret.valid=true
  notes.observe(s,wave,30)
  assert(not wave.notes.defenses[1].destroyed)
  notes.deliver(s,wave,31)
  assert(not filed().destroyed and filed().seen==30,'a later sighting did not restore the turret')
  -- A turret beyond the observer's sight is never marked.
  local far=gun(190)
  move(g,170)
  notes.observe(s,wave,40)
  move(g,100)
  far.valid=false
  notes.observe(s,wave,50)
  for _,d in ipairs(wave.notes.defenses) do
    if d.id==far.unit_number then assert(not d.destroyed,'a turret out of sight was marked destroyed') end
  end
  -- A full (blind) scan cannot show that a turret is gone.
  move(g,300)
  local gone=gun(305)
  notes.observe(s,wave,60)
  gone.valid=false
  local intel=require('field.intelligence')
  local scan=intel.wave_scan
  intel.wave_scan=function() return {blind=true} end
  notes.observe(s,wave,70)
  intel.wave_scan=scan
  for _,d in ipairs(wave.notes.defenses) do
    if d.id==gone.unit_number then assert(not d.destroyed,'a blind scan marked a turret destroyed') end
  end
  observer=nil
end
print('PASS destroyed turrets are marked on delivery and restored by a later sighting, within sight only')

-- Delivery files breaches and the repair evidence a wave carries.
do
  local wave=wave_at(4,50)
  local own=notes.of(wave)
  own.breaches={{position={x=70,y=0},tick=5,type='wall'}}
  own.repair={['gun-turret']={rate=2.5,tick=5}}
  assert(notes.deliver(s,wave,6))
  assert(base.book.breaches[1].type=='wall' and base.book.repair['gun-turret'].rate==2.5)
  assert(#own.breaches==0 and next(own.repair)==nil,'delivered notes were kept for a second filing')
end
print('PASS delivery files breaches and repair evidence')

-- A breach stays known until a unit sees a wall or a gate stand in it again (ruling
-- T37-13): the wave at once, its base with the notes.
do
  local wave,_,list=wave_at(8,60,3)
  local own=notes.of(wave)
  observer=list[1]
  local function row(x,tick) return {position={x=x,y=0},tick=tick,type='wall',near={}} end
  base.book.breaches={row(75,100),row(70,100),row(80,100),row(65,100),row(95,100)}
  own.breaches={row(77,150),row(78,200)}
  local walls={entity('wall',70,player),entity('wall',76,player),entity('gate',80,player),entity('wall',77,player),
    entity('wall',78,player),entity('wall',65,enemy),entity('wall',95,player)}
  notes.observe(s,wave,200)
  assert(#own.breaches==1 and own.breaches[1].position.x==78,'a breach of its own with a wall in it stays, or one of this tick goes')
  assert(table_size(own.closed)==2,'the wave saw '..table_size(own.closed or {})..' breaches of its base closed')
  assert(#base.book.breaches==5,'the base learned of a closed breach before the delivery')
  own.breaches={}
  walls[1].valid=false
  notes.observe(s,wave,300)
  -- A wave that takes over another's units knows what that one saw.
  local host=wave_at(11,60,1)
  notes.of(host).breaches={row(70,250),row(80,150)}
  notes.of(host).closed={['70,0']=90,['75,0']=400}
  own.closed['75,0']=90
  notes.absorb(s,host,wave)
  assert(notes.of(host).closed['75,0']==400 and notes.of(host).closed['70,0']==200,'the merge kept the older look')
  notes.of(host).closed,own.closed['75,0']=nil,nil
  observer=nil
  assert(#notes.of(host).breaches==1 and notes.of(host).breaches[1].tick==250,'the merge kept a closed breach, or lost a newer one')
  move(wave.group,10)
  assert(notes.deliver(s,wave,400),'a closed breach is no news')
  local left={}
  for i,b in ipairs(base.book.breaches) do left[i]=b.position.x end
  assert(table.concat(left,' ')=='75 65 95','the base holds the breaches at '..table.concat(left,' '))
  assert(not own.closed and not notes.deliver(s,wave,500),'the closed breaches were told twice')
  base.book.breaches=nil
  for _,e in ipairs(walls) do e.valid=false end
end
print('PASS a breach with a wall or gate in it again is closed')

-- Observed deaths count slots, the unit of the death memory and of the loss
-- record: a tank of 3 slots counts 3.
do
  local wave,g,list=wave_at(5,700)
  local tank=member(700,'fed-tank-biter-3')
  tank.commandable.parent_group=g
  table.insert(g.members,tank)
  waves.unit_added{group=g,unit=tank,tick=1}
  local sector=contacts.sector(tank.position)
  tank.valid=false
  table.remove(g.members)
  waves.entity_died{entity=tank,damage_type={name='explosion'},tick=2}
  assert(wave.notes.deaths[sector].explosion==3,'a death did not count its slots')
end
print('PASS observed deaths count slots like the loss record')

-- Notes with nothing new deliver nothing: no filing and no witness.
do
  local wave,g,list=wave_at(6,40)
  local turret=gun(50)
  observer=list[1]
  notes.observe(s,wave,100)
  assert(notes.deliver(s,wave,101),'the first delivery failed')
  local intel=require('field.intelligence')
  local file,filed=intel.file_sightings,0
  intel.file_sightings=function(...) filed=filed+1 return file(...) end
  local witnessed=s.nests[1].witnessed
  assert(notes.deliver(s,wave,500)==false and filed==0,'an idle re-delivery filed again')
  assert(s.nests[1].witnessed==witnessed,'an idle re-delivery witnessed the base')
  notes.observe(s,wave,600)
  assert(notes.deliver(s,wave,601) and filed==1,'a refreshed sighting was not delivered')
  intel.file_sightings=file
  turret.valid=false
  observer=nil
end
print('PASS a delivery with nothing new files and witnesses nothing')

-- Confirm on sight (T18 M3): a wave that sees the spot of a card without its
-- building drops the card, its own at once and the base's when it delivers.
do
  local wave,g,list=wave_at(7,400)
  local function plant(x) return entity('assembling-machine',x,player,{prototype={is_building=true},status=1}) end
  local razed,standing,unseen,edge=plant(410),plant(412),plant(460),plant(428)
  local function card(e,seen)
    return {id=e.unit_number,kind=e.type,name=e.name,position={x=e.position.x,y=0},seen=seen,hops=0,trail={},origin=nest.unit_number}
  end
  -- A hit an older save reported has no entity type.
  local reported=card(plant(414),5)
  reported.kind='unknown'
  base.book.cards={card(razed,5),card(standing,5),card(unseen,5),reported,card(edge,5)}
  local function ids(cards)
    local names={[razed.unit_number]='razed',[standing.unit_number]='standing',[unseen.unit_number]='unseen',
      [reported.id]='reported',[edge.unit_number]='edge'}
    local set={}
    for i,c in ipairs(cards) do set[i]=names[c.id] or c.id end
    table.sort(set)
    return table.concat(set,' ')
  end
  observer=list[1]
  notes.observe(s,wave,700)
  assert(ids(wave.notes.cards)=='edge razed reported standing','the wave did not see the plants: '..ids(wave.notes.cards))
  assert(not wave.notes.missing,'a standing building was missing')
  razed.valid,unseen.valid,edge.valid=false,false,false
  for _,e in ipairs(world) do if e.unit_number==reported.id then e.valid=false end end
  notes.observe(s,wave,710)
  assert(ids(wave.notes.cards)=='edge standing','the wave kept a card whose spot it saw empty: '..ids(wave.notes.cards))
  assert(wave.notes.missing[razed.unit_number]==710 and wave.notes.missing[reported.id]==710
    and not wave.notes.missing[unseen.unit_number],'the missing buildings are not in the notes')
  assert(ids(base.book.cards)=='edge razed reported standing unseen','the base learned of the loss before delivery')
  -- The first look dates the loss, and a look at no card of the book forgets none.
  notes.observe(s,wave,720)
  move(g,600)
  notes.observe(s,wave,730)
  assert(wave.notes.missing[razed.unit_number]==710,'the notes lost a missing building')
  -- Another base member saw the spot later than the wave did: that stands.
  for _,c in ipairs(base.book.cards) do if c.id==reported.id then c.seen=715 end end
  assert(notes.deliver(s,wave,740)==false,'a wave out of reach delivered')
  move(g,100)
  wave.notes.cards={}
  assert(notes.deliver(s,wave,750),'a missing building alone is no news')
  assert(ids(base.book.cards)=='edge reported standing unseen','the base kept a razed building: '..ids(base.book.cards))
  assert(not wave.notes.missing and not notes.deliver(s,wave,751),'the loss was delivered twice')
  observer=nil
  -- A saturated view shows fewer buildings than stand there: the spot decides.
  move(g,400)
  -- A new building on the spot of a razed one is not the old one.
  local function crowd() return entity('assembling-machine',401,player,{prototype={is_building=true}}) end
  local replaced=crowd()
  for _=1,60 do crowd() end
  local hidden=crowd()
  base.book.cards={card(hidden,5),card({unit_number=9001,position=replaced.position},5)}
  wave.notes.cards={}
  observer=list[1]
  notes.observe(s,wave,760)
  for _,c in ipairs(wave.notes.cards) do assert(c.id~=hidden.unit_number,'the view is not crowded') end
  assert(not wave.notes.missing[hidden.unit_number],'a crowded view made a standing building missing')
  assert(wave.notes.missing[9001]==760,'a new building passed for the razed one')
  observer=nil
  -- A wave that takes over another's notes drops the cards that one saw gone.
  local other=wave_at(8,400)
  notes.of(wave).missing,notes.of(wave).cards={[1]=90,[2]=95},{{id=3,seen=50,position={x=0,y=0}},{id=4,seen=70,position={x=0,y=0}}}
  notes.of(other).missing={[1]=80,[3]=60,[4]=60}
  notes.of(other).cards={{id=2,seen=95,position={x=0,y=0}},{id=5,seen=50,position={x=0,y=0}}}
  notes.absorb(s,wave,other)
  local kept={}
  for _,c in ipairs(wave.notes.cards) do kept[c.id]=true end
  assert(kept[4] and kept[5] and not kept[2] and not kept[3],'a merge kept a card the other wave saw gone')
  assert(wave.notes.missing[1]==90 and wave.notes.missing[2]==95 and wave.notes.missing[3]==60,'a merge lost a missing building')
  base.book.cards={}
end
print('PASS a wave drops the cards whose spot it sees without their building, the base on delivery')

-- T37-4: a turret of the book whose spot a member sees empty was mined or
-- replaced. The wave leaves it out at once, its base once it is told, as a scout's
-- find; a later sighting restores it.
do
  local order=require('campaign.target_order')
  local targets=require('campaign.wave_targets')
  local wave,g,list=wave_at(30,700)
  local mined,standing,unseen=gun(710),gun(712),gun(760)
  local function sighting(e) return {id=e.unit_number,name=e.name,type=e.type,position={x=e.position.x,y=0},reach=9,seen=5} end
  base.book.defenses={sighting(mined),sighting(standing),sighting(unseen)}
  local function ids(rows)
    local names={[mined.unit_number]='mined',[standing.unit_number]='standing',[unseen.unit_number]='unseen'}
    local out={}
    for i,d in ipairs(rows) do out[i]=names[d.id] end
    table.sort(out)
    return table.concat(out,' ')
  end
  mined.valid,unseen.valid=false,false
  -- A full scan shows no spot empty.
  local intel=require('field.intelligence')
  local scan=intel.wave_scan
  intel.wave_scan=function() return {blind=true} end
  notes.observe(s,wave,790)
  intel.wave_scan=scan
  assert(not wave.notes.gone,'a blind scan saw a spot empty')
  observer=list[1]
  notes.observe(s,wave,800)
  assert(ids(order.seen(s,wave))=='standing unseen' and ids(targets.seen(s,base.id))=='mined standing unseen',
    'the wave counts '..ids(order.seen(s,wave))..', its base '..ids(targets.seen(s,base.id)))
  notes.observe(s,wave,810)
  assert(wave.notes.gone[mined.unit_number]==800,'the first look does not date the loss')
  -- Another unit saw it stand since: that counts for the wave and for its base.
  base.book.defenses[1].seen=805
  assert(ids(order.seen(s,wave))=='mined standing unseen','a newer sighting of the base does not count')
  base.book.defenses[1].seen=5
  wave.notes.sightings_changed=nil
  move(g,100)
  assert(notes.deliver(s,wave,820),'a turret gone alone is no news')
  assert(ids(targets.seen(s,base.id))=='standing unseen' and not wave.notes.gone,'the base kept a mined turret')
  for _,d in ipairs(base.book.defenses) do
    if d.id==mined.unit_number then assert(d.unconfirmed==800 and not d.destroyed,'a mined turret counts as destroyed') end
  end
  assert(not notes.deliver(s,wave,821),'the loss was delivered twice')
  move(g,700)
  notes.observe(s,wave,822)
  assert(not wave.notes.gone,'a spot its base knows to be empty is news')
  mined.valid=true
  notes.observe(s,wave,830)
  move(g,100)
  notes.deliver(s,wave,840)
  assert(ids(targets.seen(s,base.id))=='mined standing unseen','a later sighting did not restore the turret')
  -- Seen again before the base was told of the empty spot.
  wave.notes.defenses,wave.notes.gone={},{[mined.unit_number]=845}
  move(g,700)
  notes.observe(s,wave,850)
  assert(not wave.notes.gone,'a turret seen again is still gone')
  -- A merge keeps the empty spots of both, but not where one saw the turret since.
  local other=wave_at(31,700)
  wave.notes.gone,other.notes={[1]=90,[2]=95,[5]=70},nil
  wave.notes.defenses={{id=3,seen=85,position={x=0,y=0}}}
  notes.of(other).gone={[1]=80,[3]=85,[4]=60,[5]=88}
  notes.of(other).defenses={{id=2,seen=99,position={x=0,y=0}},{id=4,seen=50,position={x=0,y=0}}}
  notes.absorb(s,wave,other)
  local gone=wave.notes.gone
  assert(gone[1]==90 and not gone[2] and gone[3]==85 and gone[4]==60 and gone[5]==88,'the merged notes hold the wrong empty spots')
  observer=nil
  base.book.defenses={}
  for _,e in ipairs{mined,standing} do e.valid=false end
end
print('PASS a turret whose spot a member sees empty leaves the book on delivery')

-- The observed fire rate (T19 c1): the damage per second, before the victims'
-- resistances, that a seen turret of a class deals the wave while it fires.
-- target_order (lane D) reads it as book.fire[class].rate.
do
  local wave,g,list=wave_at(9,800)
  local unit,mate=list[1],list[2]
  local function turret(kind,name,x,cooldown,force)
    return entity(kind,x,force or player,{name=name,prototype={is_building=true,attack_parameters={range=18,cooldown=cooldown}}})
  end
  local function hit(cause,tick,damage,victim)
    notes.hit{entity=victim or unit,cause=cause,tick=tick,original_damage_amount=damage,final_damage_amount=damage/2}
  end
  local left,right=turret('ammo-turret','gun-turret',810,6),turret('ammo-turret','gun-turret',812,6)
  -- Two guns fire 5 raw damage every 6 ticks: 50 per second each, whoever of
  -- the wave is hit. The first hit only starts the clock.
  for tick=1000,1144,6 do
    hit(left,tick,5)
    hit(right,tick,5,mate)
  end
  assert(next(base.book.fire or {})==nil,'the base learned the rate before delivery')
  observer=unit
  move(g,100)
  assert(not notes.deliver(s,wave,1150),'288 turret ticks of fire were filed as a rate')
  -- A pause longer than the cooldown and a second is no fire; a shorter one is.
  move(g,800)
  hit(left,1144+67,5)
  hit(left,1211+6,5)
  move(g,100)
  assert(not notes.deliver(s,wave,1218),'a pause counted as fire')
  move(g,800)
  hit(left,1217+6,5)
  move(g,100)
  assert(notes.deliver(s,wave,1230),'a rate alone is no news')
  local row=base.book.fire.gun
  assert(math.abs(row.rate-50)<1e-9 and row.tick==1223,'the gun rate is '..tostring(row.rate)..' of tick '..tostring(row.tick))
  assert(not notes.deliver(s,wave,1231),'the rate was filed twice')
  -- Splash on many units in one tick counts in full, the first volley not at all.
  local flame=turret('fluid-turret','flamethrower-turret',110,4)
  for tick=2000,2300,60 do
    hit(flame,tick,30)
    hit(flame,tick,30,mate)
  end
  -- A slow weapon fires on through its own cooldown.
  local slow=turret('electric-turret','laser-turret',112,120)
  for tick=2000,2480,120 do hit(slow,tick,40) end
  -- Nothing else is a turret's fire: no cause, a player, a friend, a turret
  -- beyond the victim's sight, a unit of no wave, a member lost since.
  local other=turret('ammo-turret','other-turret',114,6)
  local man=entity('character',105,player)
  local worm=turret('turret','worm',105,6,enemy)
  local far=turret('ammo-turret','far-turret',129,6)
  local stray=member(100)
  local dead=turret('ammo-turret','dead-turret',105,6)
  dead.valid=false
  for tick=2000,2600,6 do
    hit(nil,tick,9)
    hit(man,tick,9)
    hit(worm,tick,9)
    hit(far,tick,9)
    hit(dead,tick,9)
    hit(other,tick,9,stray)
    hit(other,tick,9,nest)
  end
  wave.members[mate.unit_number]=nil
  for tick=2000,2600,6 do hit(other,tick,9,mate) end
  wave.members[mate.unit_number]=true
  assert(notes.deliver(s,wave,2700))
  local classes={}
  for class in pairs(base.book.fire) do classes[#classes+1]=class end
  table.sort(classes)
  assert(table.concat(classes,' ')=='flame gun laser','the base holds rates of '..table.concat(classes,' '))
  assert(math.abs(base.book.fire.flame.rate-60)<1e-9,'the flame rate is '..base.book.fire.flame.rate)
  assert(math.abs(base.book.fire.laser.rate-20)<1e-9,'the laser rate is '..base.book.fire.laser.rate)
  -- The newer rate replaces the older, never the other way round.
  notes.of(wave).fire={gun={damage=100,ticks=300,tick=900},laser={damage=100,ticks=300,tick=2800}}
  assert(notes.deliver(s,wave,2900))
  assert(math.abs(base.book.fire.gun.rate-50)<1e-9 and base.book.fire.laser.rate==20 and base.book.fire.laser.tick==2800)
  -- At a merge the fire of both counts.
  local host=wave_at(10,100)
  notes.of(host).fire={gun={damage=100,ticks=200,tick=3000}}
  notes.of(wave).fire={gun={damage=300,ticks=200,tick=2950},flame={damage=10,ticks=20,tick=2960}}
  notes.absorb(s,host,wave)
  local fire=notes.of(host).fire
  assert(fire.gun.damage==400 and fire.gun.ticks==400 and fire.gun.tick==3000 and fire.flame.ticks==20,'the merge lost fire')
  assert(notes.deliver(s,host,3100) and base.book.fire.gun.rate==60,'the merged rate')
  assert(fire==notes.of(host).fire and not fire.gun and fire.flame.ticks==20,'too little fire was not kept for later')
  -- The notes follow at most 64 turrets at once and forget those that rest.
  local crowd={}
  for i=1,70 do crowd[i]=turret('ammo-turret','gun-turret',110,6) end
  for i=1,70 do hit(crowd[i],4000,5) end
  assert(table_size(wave.notes.firing)==64,'the notes follow '..table_size(wave.notes.firing)..' turrets')
  hit(crowd[70],4067,5)
  assert(table_size(wave.notes.firing)==1 and wave.notes.firing[crowd[70].unit_number],'resting turrets stay in the notes')
  -- A hit on a member of the wave's support group counts for the wave.
  local guard=member(800)
  local support={unique_id=90,valid=true,members={guard}}
  guard.commandable.parent_group=support
  wave.support,wave.members[guard.unit_number]={group=support},true
  storage.fed_waves.groups[90],wave.notes.fire=9,nil
  for tick=5000,5012,6 do hit(left,tick,5,guard) end
  local gun=wave.notes.fire and wave.notes.fire.gun
  assert(gun and gun.damage==10 and gun.ticks==12,'a hit on the support group is no hit on the wave')
  storage.fed_waves.groups[90],wave.support=nil,nil
  base.book.fire=nil
  storage.fed_waves,crowd=nil,storage.fed_waves
  hit(left,5000,5)
  storage.fed_waves=crowd
  observer=nil
end
print('PASS a wave files the observed fire rate of each turret class')
