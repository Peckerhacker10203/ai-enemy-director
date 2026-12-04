-- Target order estimates (spec 5.2.14 points 1-4): the protection value of
-- each seen turret, the suppression set of a corridor, the pay-off estimate
-- of suppressing it, and the candidate corridors ordered by suppression
-- cost, at most once per 120 ticks per wave.
package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
storage.enemy_director={enabled=true,recruitment='free-units',surface_scope='nauvis',admin_profiles=false,initialized_tick=0}
defines.behavior_result={fail=1,success=2,deleted=3}
defines.group_state={gathering=0,moving=1,finished=4}
defines.compound_command={return_last=2}
f.enemy.name,f.player.name='enemy','player'
f.map.peaceful_mode=false
f.enemy.get_evolution_factor=function() return 0 end
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
script.register_on_object_destroyed=function(object) return object.unique_id end
-- The data stage's prior of the laser turret (turret_priors): 10 laser
-- per beam shot times its damage modifier 2, every 40 ticks.
prototypes.mod_data={['fed-turret-priors']={data={turrets={['laser-turret']={hits={{amount=20,type='laser'}},cooldown=40,
  category='laser'},['partial-turret']={hits={{amount=20,type='laser'}},cooldown=40,uncertain=true}}}},
  ['fed-roles']={data={units={['medium-biter']={role='melee',slots=3}}}}}
-- The player force's research bonuses for turrets and ammunition.
local bonuses={turret={},ammo={}}
f.player.get_turret_attack_modifier=function(name) return bonuses.turret[name] or 0 end
f.player.get_ammo_damage_modifier=function(category) return bonuses.ammo[category] or 0 end

-- A TriggerItem array that deals the damage on impact, as the runtime
-- reports a prototype's actions.
local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
local function ammo(category,amount)
  return {ammo_category={name=category},get_ammo_type=function() return {action=damage(amount,'physical'),range_modifier=1} end}
end
-- Two magazines of the bullet category: the prior takes the first by name.
prototypes.item={['firearm-magazine']=ammo('bullet',5),['piercing-rounds-magazine']=ammo('bullet',8),
  ['flamethrower-ammo']=ammo('flamethrower',3)}
prototypes.get_item_filtered=function() return prototypes.item end
local gun_turret={name='gun-turret',type='ammo-turret',
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1},
  get_max_health=function() return 480 end}
prototypes.entity['gun-turret']=gun_turret
-- A modded turret: no resistances, its own ammunition.
prototypes.entity['plain-turret']={name='plain-turret',type='electric-turret',
  attack_parameters={cooldown=60,damage_modifier=1,ammo_type={action=damage(30,'laser')},range=18,min_range=0,turn_range=1},
  get_max_health=function() return 480 end}
-- A beam turret, whose damage the runtime may not expose, and a fluid
-- turret, whose category's first ammunition is a handheld weapon's.
prototypes.entity['test-beam']={name='test-beam',type='beam',attack_result=damage(20,'laser')}
prototypes.entity['beam-turret']={name='beam-turret',type='electric-turret',
  attack_parameters={cooldown=40,damage_modifier=1,range=18,
    ammo_type={action={{type='direct',action_delivery={{type='beam',beam='test-beam'}}}}}},
  get_max_health=function() return 480 end}
-- A modded turret whose damage lies as deep as the number of nested results.
local function nested(depth)
  local actions=damage(30,'laser')
  for _=1,depth do
    actions={{type='direct',action_delivery={{type='instant',target_effects={{type='nested-result',action=actions}}}}}}
  end
  -- A first hit the walk always reads, so the prior is never empty.
  table.insert(actions[1].action_delivery[1].target_effects,1,{type='damage',damage={amount=20,type='laser'}})
  return actions
end
for name,depth in pairs{['nested-turret']=4,['deep-turret']=5} do
  prototypes.entity[name]={name=name,type='electric-turret',
    attack_parameters={cooldown=60,damage_modifier=1,range=18,ammo_type={action=nested(depth)}},
    get_max_health=function() return 480 end}
end
-- The vanilla laser turret: its beam's damage is in the data-stage prior.
prototypes.entity['laser-turret']={name='laser-turret',type='electric-turret',
  attack_parameters={cooldown=40,damage_modifier=2,range=24,
    ammo_type={action={{type='direct',action_delivery={{type='beam',beam='laser-beam'}}}}}},
  get_max_health=function() return 480 end}
prototypes.entity['flame-turret']={name='flame-turret',type='fluid-turret',
  attack_parameters={cooldown=4,damage_modifier=1,ammo_categories={'flamethrower'},range=18},
  get_max_health=function() return 480 end}

-- A modded turret whose data-stage prior misses part of its damage.
prototypes.entity['partial-turret']={name='partial-turret',type='electric-turret',
  attack_parameters={cooldown=40,damage_modifier=1,range=18},get_max_health=function() return 480 end}

local visible={}
f.placed=function() return visible end

local waves=require('campaign.waves')
local order=require('campaign.target_order')
local exposure=require('field.walk_exposure')
local engagements=require('field.engagements')
local bases=require('field.bases')
local s=engagements.state()

local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
s.nests[1]={id=home.unit_number,nest=home}
s.index[home.unit_number]=1
bases.migrate(s)
local base=bases.of(s,home)
local book=base.book

local function gun(id,x,y,reach) return {id=id,name='gun-turret',type='ammo-turret',position={x=x,y=y},reach=reach or 18,seen=0} end
local function panel(id,x,y) return {id=id,name='solar-panel',kind='solar-panel',position={x=x,y=y},seen=0,purpose_rank=5} end
-- The vanilla small biter bites for 7 physical every 35 ticks; the small
-- spitter's stream deals its damage modifier, 12 acid, every 100 ticks.
local ATTACKS={['small-biter']={cooldown=35,damage_modifier=1,ammo_type={action=damage(7,'physical')}},
  ['small-spitter']={cooldown=100,damage_modifier=12,
    ammo_type={action={{type='direct',action_delivery={{type='stream',stream='acid-stream-spitter-small'}}}}}}}
local function units(count,name,x,y)
  local list={}
  for i=1,count do
    local u=f.entity('unit',name or 'small-biter',x or -200,y or 0,f.enemy)
    u.prototype.speed=.25
    u.prototype.attack_parameters=ATTACKS[u.name]
    list[i]=u
  end
  return list
end
local function wave_of(members,target)
  local tracked={}
  for _,u in ipairs(members) do tracked[u.unit_number]=true end
  return {base=base.id,group={valid=true,members=members,position={x=members[1].position.x,y=members[1].position.y}},
    members=tracked,target=target,slots=#members}
end
local function ids(list)
  local out={}
  for i,t in ipairs(list) do out[i]=t.id end
  return table.concat(out,',')
end
local function near(a,b) return math.abs(a-b)<1e-9 end
local function reset(cards,defenses)
  book.cards,book.defenses,book.repair,book.fire,book.breaches,book.weak_points=cards or {},defenses or {},nil,nil,nil,nil
  gun_turret.resistances=nil
  visible={}
end

-- Point 1: a seen turret is worth the purpose ranks of the witnessed
-- targets in its reach, the objective twice; once a corridor no seen turret
-- covers exists, every turret is worth 0.
do
  local a,b=gun(901,0,0),gun(902,40,0)
  local cards={panel(1,5,0),panel(2,0,5),panel(3,-5,0),panel(4,0,-5),panel(5,10,0),panel(6,0,10),
    panel(7,40,5),panel(8,35,0),panel(9,45,0),panel(10,40,-5),panel(11,0,-18.5)}
  local covered={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local values=order.protection({a,b},cards,{covered},cards[1])
  assert(values[901]==35 and values[902]==20,'protection is not the panels in reach with the objective twice: '..
    tostring(values[901])..' '..tostring(values[902]))
  local open={path={{x=-100,y=100},{x=-50,y=100},{x=-40,y=100}}}
  values=order.protection({a,b},cards,{covered,open},cards[1])
  assert(values[901]==0 and values[902]==0,'an uncovered corridor left a turret a protection value')
end
print('PASS a seen turret is worth the targets in its reach, the objective twice, and nothing once a corridor is uncovered')

-- Point 2: a wall line of six turrets; the corridor through its weaker
-- section is covered by two of them, and only those two are the
-- suppression set. The greedy takes the turret covering the most samples
-- first, ties to the higher protection value, then the lower unit number.
do
  local line={}
  for i,y in ipairs{-50,-30,-10,10,30,50} do line[i]=gun(10+i,0,y) end
  local corridor={path={{x=-100,y=0},{x=-60,y=0},{x=60,y=0}}}
  assert(ids(order.suppression_set(line,corridor))=='13,14','the suppression set is not the two turrets covering the corridor')
  corridor.protection={[14]=5}
  assert(ids(order.suppression_set(line,corridor))=='14,13','a tie did not go to the higher protection value')
  local off={path={{x=-100,y=2},{x=-60,y=2},{x=60,y=2}},protection={[13]=9}}
  assert(ids(order.suppression_set(line,off))=='14,13','the turret covering more samples did not come first')
  -- A turret that covers only the edge of the objective area (radius 8).
  local edge=gun(17,60,30,23)
  assert(ids(order.suppression_set({edge},corridor))=='17','a turret covering the objective area is not in the set')
  local outside={path={{x=-100,y=200},{x=-60,y=200},{x=60,y=200}}}
  assert(#order.suppression_set(line,outside)==0,'an uncovered corridor has a suppression set')
end
print('PASS the suppression set is the turrets covering the corridor, never the line')

-- M8 interface: the length of a walk inside seen reach, overlaps once.
do
  local path={{x=-50,y=0},{x=50,y=0}}
  assert(near(exposure.length({gun(1,0,0,10)},path),20),'the walk through one reach is not 20 tiles')
  assert(near(exposure.length({gun(1,0,0,10),gun(2,10,0,10)},path),30),'overlapping reaches counted twice')
  assert(exposure.length({gun(1,0,40,10)},path)==0,'a reach the walk never enters counted')
  local bent={{x=0,y=0},{x=0,y=0},{x=20,y=0},{x=20,y=40}}
  assert(near(exposure.entry(gun(1,20,30,10),bent),40),'the reach does not begin 40 tiles along the bent walk')
  assert(exposure.entry(gun(1,0,0,10),bent)==0,'a walk that starts in a reach enters it later')
  assert(exposure.entry(gun(1,60,0,10),bent)==nil,'a walk enters a reach it never comes to')
end
print('PASS the walk inside seen reach is measured once per tile')

-- Point 4: wave damage per second after the turret's resistances,
-- (damage - decrease) x (1 - percent); time to kill = health / (DPS -
-- repair), the repair rate from the base's repair evidence; repair at or
-- above the DPS means an infinite time to kill and a low band.
do
  reset()
  local t=gun(950,0,0,7.5)
  gun_turret.resistances={physical={decrease=3,percent=0.125}}
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local wave=wave_of(units(8))
  local e=order.estimate(s,wave,corridor,{t},0)
  -- 8 small biters: (7 - 3) x 0.875 per bite every 35 ticks = 48 per second.
  assert(e.ttk[950]==600,'the time to kill ignores the resistances: '..tostring(e.ttk[950]))
  book.repair={gun={rate=18,tick=0}}
  e=order.estimate(s,wave,corridor,{t},0)
  assert(e.ttk[950]==960,'the time to kill ignores the repair rate: '..tostring(e.ttk[950]))
  book.repair={gun={rate=48,tick=0}}
  e=order.estimate(s,wave,corridor,{t},0)
  assert(e.ttk[950]==nil and e.killable==false and e.time_under_fire==nil and e.damage_taken==nil
    and e.band=='low' and e.win==0 and e.destroyed_value==0,'repair at the DPS did not leave the turret unkillable')
  -- The rate the wave's own notes filed counts before its base has it; of
  -- two rates for a class the higher one does.
  book.repair=nil
  wave.notes={defenses={},repair={gun={rate=18,tick=0}}}
  assert(order.estimate(s,wave,corridor,{t},0).ttk[950]==960,'the time to kill ignores the wave\'s own repair rate')
  book.repair={gun={rate=8,tick=5}}
  assert(order.estimate(s,wave,corridor,{t},0).ttk[950]==960,'a lower rate of the book replaced the wave\'s own')
  book.repair={gun={rate=28,tick=0}}
  assert(order.estimate(s,wave,corridor,{t},0).ttk[950]==1440,'a lower rate of the wave replaced the book\'s')
  -- A rate nobody observed for 36,000 ticks has expired (ruling T37-5).
  assert(order.estimate(s,wave,corridor,{t},36000).ttk[950]==1440,'a rate expired too early')
  assert(order.estimate(s,wave,corridor,{t},36001).ttk[950]==600,'an old repair rate still counts')
  wave.notes.repair.gun.tick=1
  assert(order.estimate(s,wave,corridor,{t},36001).ttk[950]==960,'an old rate of the book hid the newer one of the wave')
  local laser=gun(951,-30,0,7.5)
  laser.name,laser.type='laser-turret','electric-turret'
  local class=require('compat.weapons').profile(prototypes.entity['laser-turret'],laser.name,laser.type).class
  wave.notes={defenses={t,laser},repair={[class]={rate=1e4,tick=0}}}
  assert(order.weakest(s,wave,36000).id==950 and order.weakest(s,wave,36001).id==951,'the weakest turret ignores the age of a repair rate')
  wave.notes=nil
  -- The health as seen while a member sees the turret, else the prototype's.
  book.repair=nil
  visible[950]={unit_number=950,name='gun-turret',valid=true,health=240,position={x=0,y=0}}
  e=order.estimate(s,wave,corridor,{t},0)
  assert(e.ttk[950]==600,'a turret no member sees took its health as seen')
  local close=wave_of(units(8,'small-biter',-20,0))
  e=order.estimate(s,close,corridor,{t},0)
  -- A decrease above the bite leaves no damage, never a negative one: 10
  -- spitters alone kill the turret in 480 / 72 s, the 8 biters add nothing.
  gun_turret.resistances={physical={decrease=10,percent=0}}
  local mixed=units(8)
  for _,u in ipairs(units(10,'small-spitter')) do mixed[#mixed+1]=u end
  assert(order.estimate(s,wave_of(mixed),corridor,{t},0).ttk[950]==400,'a bite below the decrease took damage away')
  gun_turret.resistances={physical={decrease=3,percent=0.125}}
  assert(e.ttk[950]==300,'a turret a member sees did not take its health as seen: '..tostring(e.ttk[950]))
  -- The maximum is the one of the quality the turret was seen with; a
  -- quality whose mod is gone counts as normal.
  local normal=gun_turret.get_max_health
  prototypes.quality={normal={name='normal'},legendary={name='legendary'}}
  gun_turret.get_max_health=function(quality) return quality and quality.name=='legendary' and 1200 or 480 end
  local far=wave_of(units(8))
  t.quality='legendary'
  assert(order.estimate(s,far,corridor,{t},0).ttk[950]==1500,'a legendary turret took the health of normal quality')
  visible={}
  assert(order.estimate(s,wave_of(units(8,'small-biter',-20,0)),corridor,{t},0).ttk[950]==1500,
    'a turret no longer at its spot has no health')
  t.quality='normal'
  assert(order.estimate(s,far,corridor,{t},0).ttk[950]==600)
  t.quality='gone'
  assert(order.estimate(s,far,corridor,{t},0).ttk[950]==600,'a removed quality did not count as normal')
  gun_turret.get_max_health=normal
end
print('PASS the time to kill weighs resistances, repair and the seen health')

-- A peripheral strike goes at a card near a lure only when the wave beats no
-- other candidate.
do
  local t=gun(955,-100,0,7.5)
  local guarded,decoy=panel(2,-100,0),panel(3,-200,200)
  guarded.guns,decoy.guns=1,0
  reset({panel(1,0,0),guarded,decoy},{t})
  book.lures={{position={x=-200,y=190},seen=0}}
  local wave=wave_of(units(60),{kind='sector',card=book.cards[1],goal={x=0,y=0}})
  local strike=order.peripheral(s,wave,0)
  assert(strike.target.card.id==2,'the wave struck a lured card')
  book.fire={gun={rate=1e6,tick=0}}
  strike=order.peripheral(s,wave,0)
  assert(strike.target.card.id==3,'the wave with nothing else left struck no lured card')
  book.lures=nil
end
print('PASS a peripheral strike takes a lured card only when it beats no other')

-- Win bands: 10 small biters (100 health, 1 slot each) walk 7.5 tiles in
-- reach (60 ticks at pace 0.125) and kill the turret in 240 ticks, under
-- fire for 5 seconds. The prior is the first bullet magazine by name: 5
-- per shot every 6 ticks, 50 per second, 250 damage, 2 dead, win 0.8. The
-- base's observed rate for the class replaces it.
do
  local t=gun(960,0,0,7.5)
  reset({panel(1,0,0),panel(2,100,100)},{t})
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local wave=wave_of(units(10),{kind='sector',card=book.cards[1],goal={x=0,y=0}})
  local e=order.estimate(s,wave,corridor,{t},0)
  assert(e.ttk[960]==240 and e.time_under_fire==300,'the time under fire is not the walk in reach plus the time to kill')
  assert(e.damage_taken==250 and near(e.win,.8) and e.band=='high','the prior is not the first magazine of the category')
  assert(e.focus[1]==960 and e.destroyed_value==10,'the objective in the area is not the destroyed value')
  for _,row in ipairs{{80,.6,'high'},{100,.5,'medium'},{140,.3,'medium'},{160,.2,'low'}} do
    book.fire={gun={rate=row[1],tick=0}}
    e=order.estimate(s,wave,corridor,{t},0)
    assert(near(e.win,row[2]) and e.band==row[3],'observed rate '..row[1]..' gave win '..e.win..' '..e.band)
  end
  assert(e.destroyed_value==0,'a low band expects to raze something')
  -- An old fire rate gives way to the prior.
  e=order.estimate(s,wave,corridor,{t},36000)
  assert(near(e.win,.2),'a fire rate expired too early')
  e=order.estimate(s,wave,corridor,{t},36001)
  assert(near(e.win,.8),'an old fire rate still counts')
  -- Members that resist the turrets' damage type hold out longer: halved
  -- physical damage doubles their effective health, 400 damage kills 2.
  book.fire={gun={rate=80,tick=0}}
  for _,u in ipairs(wave.group.members) do u.prototype.resistances={physical={decrease=0,percent=0.5}} end
  e=order.estimate(s,wave,corridor,{t},0)
  assert(near(e.win,.8),'resisting members did not raise their effective health: '..e.win)
  -- The weakest absorb first: two members of 300 health outlast 400 damage
  -- that kills four of 100.
  for i,u in ipairs(wave.group.members) do
    u.prototype.resistances=nil
    u.health=i<=2 and 300 or 100
  end
  e=order.estimate(s,wave,corridor,{t},0)
  assert(near(e.win,.6),'the strongest members absorbed the damage first: '..e.win)
  for _,u in ipairs(wave.group.members) do u.health=100 end
  -- Of two that last as long the lower unit number falls first, in whatever order they came.
  local lower,higher=units(1)[1],units(1,'medium-biter')[1]
  assert(lower.unit_number<higher.unit_number and lower.health==higher.health)
  for _,list in ipairs{{lower,higher},{higher,lower}} do
    book.fire={gun={rate=0,tick=0}}
    wave=wave_of(list)
    book.fire.gun.rate=150/(order.estimate(s,wave,corridor,{t},0).time_under_fire/60)
    local win=order.estimate(s,wave,corridor,{t},0).win
    assert(near(win,3/4),'the higher unit number falls first: '..win)
  end
end
print('PASS win bands at 0.6 and 0.3, the prior replaced by the observed rate')

-- Focus order: shortest time to kill first, ties to the higher protection
-- value, then the lower unit number.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}},protection={[973]=4}}
  local set={gun(971,0,0,7.5),gun(972,-30,0,7.5),gun(973,5,0,7.5),gun(974,-5,0,7.5)}
  reset(nil,set)
  visible[972]={unit_number=972,name='gun-turret',valid=true,health=240,position={x=-30,y=0}}
  local wave=wave_of(units(10,'small-biter',-40,0))
  local e=order.estimate(s,wave,corridor,set,0)
  assert(table.concat(e.focus,',')=='972,973,971,974','the focus order is wrong: '..table.concat(e.focus,','))
  -- Each fires while the walk is in its reach (60, 120, 20, 100 ticks) and
  -- until it dies in focus order (600, 120, 360, 840): 2,220 ticks at 50
  -- per second. A turret covering the corridor outside the set fires until
  -- the set is dead.
  assert(near(e.damage_taken,1850),'a set turret fired after its death: '..e.damage_taken)
  e=order.estimate(s,wave,corridor,{set[1],set[2],set[3]},0)
  assert(near(e.damage_taken,1650),'a covering turret outside the set stopped firing: '..e.damage_taken)
end
print('PASS the focus order is the shortest time to kill, then protection, then unit number')

-- Unknown attacker (Review Focus 4): a unit the role table does not know
-- deals its prototype's attack damage per cooldown; one without an attack
-- deals nothing; a turret prototype without resistances resists nothing.
do
  reset()
  local t={id=980,name='plain-turret',type='electric-turret',position={x=0,y=0},reach=7.5,seen=0}
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local members=units(1,'armoured-biter')
  members[1].prototype.attack_parameters={cooldown=30,damage_modifier=2,ammo_type={action=damage(10,'physical')}}
  local idle=units(1,'odd-biter')
  members[2]=idle[1]
  local e=order.estimate(s,wave_of(members),corridor,{t},0)
  -- 10 x 2 per hit every 30 ticks = 40 per second against 480 health.
  assert(e.ttk[980]==720,'the unknown attacker did not count its prototype damage: '..tostring(e.ttk[980]))
  -- A spitter's stream: its damage modifier as acid, 12 every 100 ticks,
  -- 7.2 per second; ten of them kill the turret in 480 / 72 s.
  e=order.estimate(s,wave_of(units(10,'small-spitter')),corridor,{t},0)
  assert(e.ttk[980]==400,'a spitter did not deal its damage modifier: '..tostring(e.ttk[980]))
  -- A sighting of a turret whose mod was removed: no prototype, no error.
  local gone={id=981,name='removed-turret',type='ammo-turret',position={x=0,y=0},reach=7.5,seen=0}
  reset(nil,{gone})
  e=order.estimate(s,wave_of(units(10)),corridor,{gone},0)
  assert(e.ttk[981]==0 and e.damage_taken==0 and e.band=='high','a sighting without a prototype counted')
end
print('PASS an unknown attacker counts its prototype damage and a turret without resistances resists nothing')

-- Point 2 corridors: direct, left, right and the filed weak points leading
-- to the target, each with its suppression set and estimate, sorted by
-- suppression cost (ties to direct, left, right, then the weak points);
-- worked out at most once per 120 ticks per wave and target.
do
  local objective={id=1,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}
  local a,b=gun(991,190,0),gun(992,150,0)
  reset({objective},{a,b})
  -- A breach far from the walk leads nowhere near the target.
  book.breaches={{position={x=130,y=20},tick=0,type='wall'},{position={x=100,y=200},tick=0,type='wall'}}
  local target={kind='sector',card=objective,goal={x=200,y=0}}
  local wave=wave_of(units(10,'small-biter',50,0),target)
  local list=order.corridors(s,wave,100)
  local kinds={}
  for i,c in ipairs(list) do
    kinds[#kinds+1]=c.kind
    assert(c.cost==c.estimate.time_under_fire,'the cost is not the time under fire')
    if i>1 then assert(list[i-1].cost<=c.cost,'the corridors are not sorted by suppression cost') end
  end
  assert(table.concat(kinds,',')=='left,right,weak,direct','the corridors are '..table.concat(kinds,','))
  local direct,weak=list[4],list[3]
  assert(ids(list[1].set)=='991','the flank set is not the one turret covering it')
  assert(#direct.set==2,'the direct set is not the two turrets covering it')
  assert(direct.protection[991]==6 and direct.protection[992]==0,'the objective is not worth twice its rank')
  assert(weak.weak_point.position.x==130 and weak.weak_point.radius==10 and weak.staging==direct.staging,
    'the weak point corridor does not pass the breach from the nearest staging point')
  -- The plan stands while the seen turrets stay the same; a newly seen
  -- turret re-plans, at most once per 120 ticks; another target at once.
  assert(order.corridors(s,wave,500)==list,'the corridors were worked out again with the same seen turrets')
  book.defenses[#book.defenses+1]=gun(993,-300,-300)
  local again=order.corridors(s,wave,510)
  assert(again~=list and #again==4,'a newly seen turret did not re-plan')
  book.defenses[#book.defenses+1]=gun(994,-300,300)
  assert(order.corridors(s,wave,629)==again,'a second new turret re-planned within 120 ticks')
  local third=order.corridors(s,wave,630)
  assert(third~=again,'a second new turret did not re-plan after 120 ticks')
  wave.target={kind='sector',card=objective,goal={x=200,y=0}}
  assert(order.corridors(s,wave,631)~=third,'a new target kept the old corridors')
  -- A breach the wave saw closed is no way in, before its base knows.
  local function weak(tick)
    for _,c in ipairs(order.corridors(s,wave,tick)) do if c.kind=='weak' then return true end end
  end
  assert(weak(640),'no corridor through the breach')
  wave.notes={closed={['130,20']=635}}
  order.renew(s,wave)
  assert(not weak(641),'a corridor leads through a breach that the wave saw closed')
  book.breaches[1].tick,wave.planned=640,nil
  assert(weak(642),'a breach made anew is closed as before')
  wave.target={kind='trail'}
  assert(#order.corridors(s,wave,643)==0,'a target without a goal has corridors')
end
print('PASS the corridors are the approaches and weak points sorted by suppression cost, re-planned on a new turret at most once per 120 ticks')

-- Fix round 1, I1: an unkillable turret leaves no infinite number in the
-- plan: the corridors through it say killable=false, carry no cost and
-- come after the killable ones; nothing non-finite reaches storage, with
-- repair at or above the DPS or no DPS at all.
local function finite(value,path,seen)
  seen=seen or {}
  if type(value)=='number' then
    assert(value==value and value~=math.huge and value~=-math.huge,'a non-finite number at '..path)
  elseif type(value)=='table' and not seen[value] then
    seen[value]=true
    for k,v in pairs(value) do finite(v,path..'.'..tostring(k),seen) end
  end
end
do
  local objective={id=1,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3}
  local a,b=gun(991,190,0),{id=992,name='plain-turret',type='electric-turret',position={x=150,y=0},reach=18,seen=0}
  reset({objective},{a,b})
  -- The laser-like turret on the direct way out-repairs the wave.
  book.repair={['electric-emplacement']={rate=1000,tick=0}}
  local wave=wave_of(units(10,'small-biter',50,0),{kind='sector',card=objective,goal={x=200,y=0}})
  local list=order.corridors(s,wave,100)
  local kinds={}
  for i,c in ipairs(list) do kinds[i]=c.kind..(c.estimate.killable and '' or '!') end
  assert(table.concat(kinds,',')=='left,right,direct!','the unkillable corridor is not last: '..table.concat(kinds,','))
  assert(list[3].cost==nil and list[3].estimate.ttk[992]==nil,'an unkillable corridor has a cost')
  finite(wave.planned,'planned')
  -- No DPS at all: members without an attack.
  book.repair=nil
  local idle=wave_of(units(10,'odd-biter',50,0),{kind='sector',card=objective,goal={x=200,y=0}})
  list=order.corridors(s,idle,100)
  assert(#list==3 and not list[1].estimate.killable,'a wave without damage can kill a turret')
  finite(idle.planned,'planned')
end
print('PASS an unkillable turret leaves no infinite number in the plan')

-- Fix round 1, I2 and M7: every filed weak point within 24 tiles of the walk
-- that no seen turret covers is a corridor, the card's own first, then the
-- scout-filed gaps, then the breaches; one per section, at most 4.
do
  local objective={id=1,name='assembling-machine-1',kind='assembling-machine',position={x=200,y=0},seen=0,purpose_rank=3,
    weak_point={position={x=130,y=20}}}
  local a,b=gun(991,190,0),gun(992,150,0)
  reset({objective},{a,b})
  book.weak_points={{id='130,20',position={x=130,y=20},span=30,seen=0},
    {id='110,-15',position={x=110,y=-15},span=30,seen=0},
    {id='100,-200',position={x=100,y=-200},span=30,seen=0},
    {id='150,22',position={x=150,y=22},span=30,seen=0}}
  book.breaches={{position={x=130,y=20},tick=0,type='wall'},{position={x=60,y=10},tick=0,type='wall'},
    {position={x=70,y=10},tick=0,type='wall'},{position={x=80,y=10},tick=0,type='wall'}}
  local wave=wave_of(units(10,'small-biter',50,0),{kind='sector',card=objective,goal={x=200,y=0}})
  local sections={}
  for _,c in ipairs(order.corridors(s,wave,100)) do
    if c.kind=='weak' then
      assert(not sections[c.section],'two corridors through section '..c.section)
      sections[c.section]=true
    end
  end
  local found={}
  for key in pairs(sections) do found[#found+1]=key end
  table.sort(found)
  assert(table.concat(found,';')=='110,-15;130,20;60,10;70,10','the weak corridors are '..table.concat(found,';'))
end
print('PASS every uncovered filed weak point near the walk is a corridor, one per section, at most four')

-- Fix round 1, M1: a turret whose damage prior is unknown (a beam, a fluid
-- turret's handheld first ammunition, or a data-stage prior that misses part
-- of the damage) never raises the win chance:
-- while it fires on the wave without an observed rate, the win is 0.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  for _,row in ipairs{{'beam-turret','electric-emplacement'},{'flame-turret','fluid-emplacement'},
      {'partial-turret','electric-emplacement'}} do
    local t={id=995,name=row[1],type=prototypes.entity[row[1]].type,position={x=0,y=0},reach=7.5,seen=0}
    reset(nil,{t})
    local wave=wave_of(units(10))
    local e=order.estimate(s,wave,corridor,{t},0)
    assert(e.prior_known==false and e.win==0 and e.band=='low',row[1]..' with an unknown prior raised the win chance')
    book.fire={[row[2]]={rate=50,tick=0}}
    e=order.estimate(s,wave,corridor,{t},0)
    assert(e.prior_known==true and near(e.win,.8),row[1]..' with an observed rate was not estimated: '..e.win)
  end
end
print('PASS an unknown damage prior never raises the win chance')

-- T20-F c3: the runtime walk reads 4 nested levels. Damage below them is
-- missed, so that prior is unknown and never raises the win chance.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local function estimate(name)
    local t={id=995,name=name,type='electric-turret',position={x=0,y=0},reach=7.5,seen=0}
    reset(nil,{t})
    return order.estimate(s,wave_of(units(10)),corridor,{t},0)
  end
  local e=estimate('nested-turret')
  assert(e.prior_known==true and e.win>0,'a prior 4 levels deep is unknown')
  e=estimate('deep-turret')
  assert(e.prior_known==false and e.win==0 and e.band=='low','a prior the walk cut counts as known')
end
print('PASS a turret whose damage lies deeper than the walk reads has an unknown prior')

-- Fix round 1, M2: coverage has trail's boundary: a target just inside the
-- reach by less than its slack is not covered.
do
  local edge=panel(1,math.sqrt(18*18-5e-7),0)
  assert(order.protection({gun(1,0,0,18)},{edge},{},nil)[1]==0,'a target on the reach edge counted as covered')
  -- A walk without a length is the place itself, a leg without one none of its own.
  local trail=require('field.trail')
  local p,q={x=0,y=0},{x=100,y=0}
  for x,reached in pairs{[17]=true,[19]=false} do
    assert((#trail.near_walk({gun(1,-x,0,18)},{p,p},0)==1)==reached and (#trail.near_walk({gun(1,-x,0,18)},{p,p,q},0)==1)==reached,
      'a gun '..x..' tiles from where the walk stands')
  end
end
print('PASS coverage keeps the boundary of trail.in_reach')

-- Ruling T19-priors: a laser turret's damage comes from the data-stage
-- prior table, known, times the strongest hostile force's turret and ammo
-- damage bonus. 10 small biters walk 7.5 tiles in its reach (60 ticks) and
-- kill it in 240 ticks: 5 s under its 20 laser every 40 ticks, 150
-- damage, 1 dead, win 0.9; with +50 % laser ammo damage and +1/3 turret
-- attack the bonus is 2, 300 damage, 3 dead, win 0.7.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local t={id=996,name='laser-turret',type='electric-turret',position={x=0,y=0},reach=7.5,seen=0}
  reset(nil,{t})
  local wave=wave_of(units(10))
  local e=order.estimate(s,wave,corridor,{t},0)
  assert(e.prior_known==true and e.damage_taken==150 and near(e.win,.9),
    'the laser turret did not take its data-stage prior: '..tostring(e.damage_taken)..' '..tostring(e.win))
  bonuses.ammo.laser,bonuses.turret['laser-turret']=0.5,1/3
  -- A second hostile force without research: the strongest bonus counts.
  game.forces.rival={get_turret_attack_modifier=function() return 0 end,get_ammo_damage_modifier=function() return 0 end}
  e=order.estimate(s,wave,corridor,{t},0)
  assert(near(e.damage_taken,300) and near(e.win,.7),'the hostile bonus did not scale the prior: '..e.damage_taken)
  game.forces.rival=nil
  bonuses.ammo.laser,bonuses.turret['laser-turret']=nil,nil
end
print('PASS a laser turret takes its data-stage prior times the hostile damage bonus')

-- The engine scales an ammo turret's magazine the same way. A gun turret
-- deals 5 every 6 ticks: 250 damage in those 5 s, 2 of 10 dead; with +50 %
-- bullet damage and +25 % turret attack 468.75, 4 dead.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local t=gun(996,0,0,7.5)
  reset(nil,{t})
  local wave=wave_of(units(10))
  local e=order.estimate(s,wave,corridor,{t},0)
  assert(e.damage_taken==250 and near(e.win,.8),'the gun turret deals '..e.damage_taken..' without research')
  bonuses.ammo.bullet,bonuses.turret['gun-turret']=0.5,0.25
  e=order.estimate(s,wave,corridor,{t},0)
  assert(e.prior_known and near(e.damage_taken,468.75) and near(e.win,.6),
    'the hostile bonus did not scale the magazine: '..e.damage_taken..' '..e.win)
  bonuses.ammo.bullet,bonuses.turret['gun-turret']=nil,nil
end
print('PASS a gun turret takes its magazine times the hostile damage bonus')

-- T19 re-review N1: a turret with an unknown prior that never fires on the
-- corridor (its reach is far from the walk and the samples) leaves the
-- estimate known.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local t=gun(997,0,0,7.5)
  local far={id=998,name='beam-turret',type='electric-turret',position={x=0,y=100},reach=7.5,seen=0}
  reset(nil,{t,far})
  local e=order.estimate(s,wave_of(units(10)),corridor,{t},0)
  assert(e.prior_known==true and near(e.win,.8),'an unknown turret that never fires zeroed the win chance')
end
print('PASS an unknown turret off the corridor leaves the estimate known')

-- T19 re-review: a member that cannot move (speed 0) leaves no infinite or
-- undefined number: a wave that cannot walk the corridor in reach cannot
-- win it; with no walk in reach the walk takes no time.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}}}
  local t=gun(999,0,0,7.5)
  reset(nil,{t})
  local members=units(10)
  members[1].prototype.speed=0
  local wave=wave_of(members)
  local e=order.estimate(s,wave,corridor,{t},0)
  finite(e,'estimate')
  assert(e.killable==false and e.win==0 and e.band=='low','a wave that cannot move won a corridor in reach')
  local outside={path={{x=-100,y=0},{x=-50,y=0},{x=-30,y=0}}}
  e=order.estimate(s,wave,outside,{},0)
  finite(e,'estimate')
  assert(e.killable and e.time_under_fire==0,'a walk outside every reach took time')
end
print('PASS a member that cannot move leaves no infinite number in the estimate')

-- Point 6, witness rule: the turrets a wave counts are its base book's,
-- less those its own notes saw destroyed, plus those only its notes hold;
-- a turret the book knows, even destroyed, never comes back from the
-- notes.
do
  local a,b,c=gun(1001,0,0),gun(1002,10,0),gun(1003,20,0)
  b.destroyed=5
  reset(nil,{a,b,c})
  local wave=wave_of(units(1))
  wave.notes={defenses={{id=1003,name='gun-turret',type='ammo-turret',position={x=20,y=0},reach=18,seen=0,destroyed=9},
    {id=1002,name='gun-turret',type='ammo-turret',position={x=10,y=0},reach=18,seen=20},
    gun(1004,30,0)}}
  assert(ids(order.seen(s,wave))=='1001,1004','the wave counts '..ids(order.seen(s,wave)))
  -- A turret whose spot a scout saw empty does not stand, unless the wave saw
  -- it standing after that.
  a.unconfirmed=30
  table.insert(wave.notes.defenses,gun(1001,0,0))
  wave.notes.defenses[4].seen=30
  assert(ids(order.seen(s,wave))=='1004','a turret a scout found gone stands: '..ids(order.seen(s,wave)))
  wave.notes.defenses[4].seen=31
  assert(ids(order.seen(s,wave))=='1004,1001','a turret the wave saw after a scout missed it does not stand')
  a.destroyed=32
  assert(ids(order.seen(s,wave))=='1004','a turret the base knows destroyed came back from the notes')
end
print('PASS a wave counts the book\'s turrets with what its own notes saw')
