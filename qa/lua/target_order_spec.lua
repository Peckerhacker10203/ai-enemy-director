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
prototypes.mod_data={}

-- A TriggerItem array that deals the damage on impact, as the runtime
-- reports a prototype's actions.
local function damage(amount,kind)
  return {{type='direct',action_delivery={{type='instant',target_effects={{type='damage',damage={amount=amount,type=kind}}}}}}}
end
local function ammo(category,amount)
  return {ammo_category={name=category},get_ammo_type=function() return {action=damage(amount,'physical'),range_modifier=1} end}
end
-- Two magazines of the bullet category: the prior takes the first by name.
prototypes.item={['firearm-magazine']=ammo('bullet',5),['piercing-rounds-magazine']=ammo('bullet',8)}
prototypes.get_item_filtered=function() return prototypes.item end
local gun_turret={name='gun-turret',type='ammo-turret',
  attack_parameters={cooldown=6,damage_modifier=1,ammo_categories={'bullet'},range=18,min_range=0,turn_range=1},
  get_max_health=function() return 480 end}
prototypes.entity['gun-turret']=gun_turret
-- A modded turret: no resistances, its own ammunition.
prototypes.entity['plain-turret']={name='plain-turret',type='electric-turret',
  attack_parameters={cooldown=60,damage_modifier=1,ammo_type={action=damage(30,'laser')},range=18,min_range=0,turn_range=1},
  get_max_health=function() return 480 end}

local visible={}
game.get_entity_by_unit_number=function(id) return visible[id] end

local waves=require('campaign.waves')
local order=require('campaign.target_order')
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
  assert(near(order.exposed_length({gun(1,0,0,10)},path),20),'the walk through one reach is not 20 tiles')
  assert(near(order.exposed_length({gun(1,0,0,10),gun(2,10,0,10)},path),30),'overlapping reaches counted twice')
  assert(order.exposed_length({gun(1,0,40,10)},path)==0,'a reach the walk never enters counted')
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
  assert(e.ttk[950]==math.huge and e.band=='low' and e.win==0 and e.destroyed_value==0,
    'repair at the DPS did not make the time to kill infinite and the band low')
  -- The health as seen while a member sees the turret, else the prototype's.
  book.repair=nil
  visible[950]={valid=true,health=240,position={x=0,y=0}}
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
end
print('PASS the time to kill weighs resistances, repair and the seen health')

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
end
print('PASS win bands at 0.6 and 0.3, the prior replaced by the observed rate')

-- Focus order: shortest time to kill first, ties to the higher protection
-- value, then the lower unit number.
do
  local corridor={path={{x=-100,y=0},{x=-50,y=0},{x=0,y=0}},protection={[973]=4}}
  local set={gun(971,0,0,7.5),gun(972,-30,0,7.5),gun(973,5,0,7.5),gun(974,-5,0,7.5)}
  reset(nil,set)
  visible[972]={valid=true,health=240,position={x=-30,y=0}}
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
  assert(order.corridors(s,wave,219)==list,'the corridors were worked out again within 120 ticks')
  local again=order.corridors(s,wave,220)
  assert(again~=list and #again==4,'the corridors were not worked out again after 120 ticks')
  wave.target={kind='sector',card=objective,goal={x=200,y=0}}
  assert(order.corridors(s,wave,221)~=again,'a new target kept the old corridors')
  wave.target={kind='trail'}
  assert(#order.corridors(s,wave,222)==0,'a target without a goal has corridors')
end
print('PASS the corridors are the approaches and weak points sorted by suppression cost, at most once per 120 ticks')
