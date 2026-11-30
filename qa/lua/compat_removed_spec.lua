-- The Director reads only vanilla weapons. A loaded combat mod still changes
-- the memory profile, but it no longer names a weapon class, opens a gate or
-- adds a report line.
local weapons=require('compat.weapons')
local rules=require('compat.rules')
local contacts=require('field.contact_map')
local own={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
game={forces={enemy=own,player=player,neutral={}}}
local combat_mods={base='2.1.25',['space-age']='2.1.25',bobwarfare='2.1.0',RampantArsenalFork='1.1.1',
  ['combat-mechanics-overhaul']='0.7.2',bobvehicleequipment='2.1.1'}
script.active_mods=combat_mods

assert(weapons.mobile_enabled==nil and weapons.active==nil,'the combat-mod gates are still exported')
assert(weapons.summary().integrations==nil,'the weapon summary still reports combat-mod integrations')

-- Rampant Arsenal names its turrets after the arsenal table with a
-- "-rampant-arsenal" suffix; Bob's turrets carry a tier.
local function device(name,kind,range)
  return weapons.profile({name=name,type=kind,attack_parameters={range=range,min_range=2,turn_range=1/3}})
end
local rocket=device('rocket-ammo-turret-rampant-arsenal','ammo-turret',28)
assert(rocket.class=='ammo-emplacement' and not rocket.known and rocket.effect=='unknown',
  'an arsenal turret got a named class instead of the generic class of its entity type')
assert(rocket.offensive and rocket.range==28 and rocket.min_range==2 and rocket.turn_range==1/3,
  'the generic reading of attack parameters was lost')
assert(device('bob-plasma-turret-1','electric-turret',50).class=='electric-emplacement','a Bob turret kept its named class')
assert(device('bob-sniper-turret-2','ammo-turret',35).class=='ammo-emplacement','a Bob turret kept its named class')
assert(weapons.profile({name='bob-reinforced-wall',type='wall'}).known==false,'a Bob wall is still a known device')
local gun=device('gun-turret','ammo-turret',18)
assert(gun.class=='gun' and gun.known and gun.standard and gun.effect=='magazine','the vanilla gun class is gone')
assert(device('railgun-turret','ammo-turret',40).class=='railgun' and device('tesla-turret','electric-turret',30).class=='tesla',
  'the Space Age classes are gone')
script.active_mods={base='2.1.25'}
assert(device('railgun-turret','ammo-turret',40).class=='ammo-emplacement','a railgun class without Space Age')
script.active_mods=combat_mods
local placed={name='gun-turret',type='ammo-turret',position={x=0,y=0},direction=0,
  prototype={name='gun-turret',type='ammo-turret',attack_parameters={range=18}}}
assert(not weapons.covers(placed,{x=0,y=-20}),'a normal gun reaches beyond its range')
placed.quality={range_multiplier=1.3}
assert(weapons.covers(placed,{x=0,y=-20}),'the quality range multiplier was lost')
print('PASS only vanilla weapon classes, with the generic reading')

-- The profile signature still isolates memory across any mod change.
assert(rules.REVISION=='0.30','the rules revision was not raised for Phase 2')
local vanilla={base='2.1.25',['factorio-enemy-director']='0.30.21'}
local plain=rules.describe(vanilla,{})
assert(plain.integrations==nil and plain.partners==nil,'the profile still lists combat-mod partners')
local mods={base='2.1.25',['factorio-enemy-director']='0.30.21',bobwarfare='3.0.3'}
local with=rules.describe(mods,{})
mods.bobwarfare='3.0.4'
local updated=rules.describe(mods,{})
assert(with.signature~=plain.signature and updated.signature~=with.signature,'a mod change kept the memory profile')
assert(rules.describe({['factorio-enemy-director']='0.30.20',base='2.1.25'},{}).signature==plain.signature,
  'a packaging-only upgrade changed the memory profile')

-- A save from 0.20 forgets its trials and weapon knowledge once, and keeps
-- its witnessed cards with their dates.
for _,stored in ipairs{'0.20','0.7.3'} do
  rules.REVISION=stored
  local old=rules.describe(vanilla,{})
  rules.REVISION='0.30'
  local card={id=12,name='radar',kind='radar',seen=23,delivered=40,position={x=55,y=2},front='G1L0F0W0',risk=2,guns=1}
  local book={cards={card},defenses={{id=5,reach=18,seen=20}},weak_points={{id='1,1',seen=20}},
    returning_hits={{id=7,seen=21,profile=old.signature}},routes={{shape='old'}},approved={shape='old'},
    lost_routes={{heading=30,seen=20}},danger={seen=20,turret_seen=true,source_class='gun'}}
  local trial={}
  local op={trial=trial,battle={blocked_hit={tick=15},field_effects={line={direct=true}},source_class='gun'}}
  prototypes={entity={radar={}}}
  storage={fed_generation=4,fed_compatibility=old,fed_brood_trials={fronts={west={trials=2}}},fed_brood_observations={},
    fed_turret_fire={active={},claims={}},fed_combat={operations={[42]=op},missions={},nests={},
    bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}}}
  local current=rules.describe(vanilla,{})
  assert(current.signature~=old.signature,'revision '..stored..' and 0.30 share a memory profile')
  assert(rules.install(current,true),'a save of revision '..stored..' kept its old rules')
  assert(storage.fed_generation==5 and not storage.fed_brood_trials and not storage.fed_brood_observations
    and not storage.fed_turret_fire,'revision '..stored..': trials or turret memory survived')
  assert(trial.uncertain and not op.battle.blocked_hit and not op.battle.field_effects and not op.battle.source_class,
    'revision '..stored..': a running trial kept its weapon evidence')
  assert(not book.weak_points and #book.defenses==0 and not book.returning_hits and not book.routes and not book.approved
    and not book.danger.turret_seen and #book.lost_routes==1,'revision '..stored..': weapon knowledge survived')
  assert(#book.cards==1 and book.cards[1]==card and card.seen==23 and card.delivered==40 and card.position.x==55
    and not card.front and not card.risk and not card.guns,'revision '..stored..': a card or its date was lost')
  assert(not rules.install(rules.describe(vanilla,{}),true) and storage.fed_generation==5,'the 0.30 reset ran twice')
end
storage={}
print('PASS a pre-0.30 save forgets trials and weapon knowledge once and keeps dated cards')

-- With combat mods loaded, every former gate takes its vanilla branch.
assert(contacts.blocking_wall==nil and require('field.battle').wall_hit==nil,'the wall-blocking evidence survived')
local battle=require('field.battle')
local function report(source_class)
  return battle.condition({group={valid=true,members={}},cost=0,battle={last_hurt=100,source_class=source_class,
    source_name='turret',damage_kind='physical'}},150)
end
assert(not report('gun'):find('Impact:',1,true),'a combat mod added the impact line to a gun report')
assert(report('railgun'):find('Impact: physical; witness saw turret (railgun).',1,true),'the railgun impact line is gone')
local surface={}
local tank={valid=true,destructible=true,health=100,unit_number=31,type='car',name='tank',force=player,surface=surface,
  position={x=20,y=0},get_driver=function() end}
local queried={}
surface.find_entities_filtered=function(f) queried[#queried+1]=f.type return {tank} end
local scout={valid=true,position={x=0,y=0},surface=surface,force=own,prototype={vision_distance=30,speed=0.3}}
local op={samples={},origin={x=0,y=0},destination={x=40,y=0}}
contacts.vehicles(op,scout,10,600)
tank.position={x=18,y=0}
assert(#contacts.vehicles(op,scout,20,600)==0 and queried[1]=='car','an empty vehicle became an intercept option')
local nest={position={x=0,y=0},surface=surface,force=own}
local readings={}
require('field.local_experience').observe({routes={},alarms={},connections={}},readings,nest,30)
assert(next(readings.cars)==nil and queried[#queried]=='car','a nest watched an empty vehicle')
local tactics=require('campaign.brood_manoeuvres')
assert(not tactics.evidenced('breach-reserve',{blocked=true}) and tactics.evidenced('breach-reserve',{repair=true}),
  'a blocked-shot effect still evidences the breach reserve')
assert(not tactics.distinct_defense('G1L0F0W0|plasma=1') and tactics.distinct_defense('G1L0F0W0|railgun=1'),
  'a combat-mod class still counts as a distinct defense')
print('PASS combat mods no longer change a gate, report or vehicle watch')
