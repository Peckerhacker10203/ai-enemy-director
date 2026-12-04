local rules=require('compat.rules')
-- The memory profile holds the Director's rules revision, never its package version.
local function package_profile(version,warfare)
  return rules.describe({base='2.0.77',['factorio-enemy-director']=version,bobwarfare=warfare},{})
end
-- Saves of the released 0.7.3 to 0.20 mods use this profile in Lua and in host memory.
rules.REVISION='0.7.3'
assert(package_profile('0.20.20').signature=='p1-8e46460f','the profile hash changed for existing saves')
rules.REVISION='0.30'
local current=package_profile('0.30.20').signature
local existing={signature=current}
local learned={fronts={west={trials=2}}}
storage={fed_generation=9,fed_compatibility=existing,fed_brood_trials=learned}
assert(current~='p1-8e46460f','0.30 reused the 0.20 memory profile')
local plain_mods={base='2.0.77',['factorio-enemy-director']='0.30.20'}
local function hatching_profile(preset)
  return rules.describe(plain_mods,{['fed-native-hatching']={value=preset}})
end
for _,neutral in ipairs{'map-default','medium'} do
  assert(not rules.install(hatching_profile(neutral),true),'default native hatching discarded an existing save memory profile')
  assert(storage.fed_brood_trials==learned and storage.fed_generation==9)
end
assert(hatching_profile('hard').signature~=current,'modified birth intervals reused the original profile')
assert(not rules.install(package_profile('0.30.21'),true),'packaging-only upgrade invalidated existing research')
assert(storage.fed_generation==9 and storage.fed_brood_trials==learned)
assert(rules.memory_sector('nauvis/2,4','west')==rules.memory_sector('nauvis/2,4','west',current))
assert(package_profile('0.30.21','2.1.0').signature~=package_profile('0.30.21','2.1.1').signature)
local active={base='2.0.77',bobwarfare='2.1.0',boblibrary='2.1.0'}
local a=rules.describe(active,{['bobmods-warfare-robotupdate']={value=true}})
local b=rules.describe({boblibrary='2.1.0',bobwarfare='2.1.0',base='2.0.77'},{['bobmods-warfare-robotupdate']={value=true}})
assert(a.signature==b.signature)
local changed=rules.describe(active,{['bobmods-warfare-robotupdate']={value=false}})
assert(changed.signature~=a.signature)
local op={trial={front='example'}}
storage={fed_generation=5,fed_director={credits=91,booked={[42]=60}},
  fed_combat={operations={[42]=op},nests={},missions={},proposed={1}},fed_brood_trials={fronts={}},
  fed_brood={research=9},fed_link={outbox={{sector='old'}},pending={}},fed_compatibility=a}
assert(not rules.install(b))
assert(rules.install(changed))
assert(storage.fed_director.credits==91 and storage.fed_director.booked[42]==60 and storage.fed_brood.research==9)
assert(op.legacy_profile==a.signature and not storage.fed_combat.proposed)
assert(storage.fed_generation==6 and not storage.fed_brood_trials and storage.fed_link.outbox[1].sector=='old')
local one=rules.memory_sector('nauvis/2,4','first'); local two=rules.memory_sector('nauvis/2,4','second')
assert(one~=two and one~=rules.memory_sector('nauvis/2,4','first',a.signature) and #one<=96)

local colony={id=51,origin=3,sector='nauvis/1,1',cost=2,spec={job='lookout'},group={valid=false}}
local plasma='G0L0F0W0|plasma=3'
local radar={name='radar',kind='radar',id=12,seen=23,position={x=55,y=2},front=plasma}
local gone={name='removed-gun',kind='electric-turret',front=plasma}
local book={cards={radar,gone},routes={{shape='old'}},approved={shape='old'},
  industry={checks={{pole=5,struck=20}},effects={{seen=20}},sites={}},
  weak_points={{id='1,1',position={x=1,y=1},span=30,seen=20}},defenses={{id=5,reach=18,seen=20}},
  lost_routes={{heading=30,seen=20}},danger={position={x=2,y=2},seen=20,turret_seen=true,source_class='gun'}}
book.opening={seen=23,facility='old-machine'}
book.repair,book.fire={gun={rate=90,tick=20}},{gun={rate=50,tick=20}}
local told={repair={gun={rate=90,tick=20}},fire={gun={damage=500,ticks=600,tick=20}},deaths={['1,1']={physical=2}}}
storage.fed_waves={records={[7]={id=7,notes=told},[8]={id=8}},groups={}}
storage.fed_combat.origin_reports={{id=1,seen=23}}
storage.fed_combat.bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}
local trip={id=52,spec={kind='scout',payload=gone,front=plasma},sector=colony.sector,cost=1,group={valid=false},
  field_notes={stage='home',cards={{id=21,seen=30,name='radar',kind='radar',front=plasma,risk=0,guns=0,approach_guns=0}},
    approach={shape='old'},defenses={{id=5,reach=18,seen=20}},weak_points={{id='1,1',seen=20}},
    trail={turrets={{id=5,reach=18}},walk={kind='leg',flat=0},revisit={id='1,1'},filed={['1,1']={}},perimeter={steps=1}}}}
prototypes={entity={radar={}}}
storage.fed_colonies={sites={},claims={},protected={},missions={[51]=colony}}
storage.fed_combat.missions[52]=trip
op.battle={last_effect={kind='line'},field_effects={line={direct=true}},source_class='gun',turret_seen=true}
assert(rules.install(a))
assert(#book.cards==1 and radar.id==12 and radar.seen==23 and radar.position.x==55 and not radar.front,
  'dated radar stays but its removed plasma cover must be scouted again')
assert(not book.routes and not book.approved and not book.industry and not trip.field_notes.approach)
assert(not book.weak_points and #book.defenses==0 and #book.lost_routes==1,
  'a weapons change kept reach-based weak points or defense sightings, or dropped lost routes')
assert(not book.repair and not book.fire and not next(told.repair) and not told.fire and told.deaths['1,1'].physical==2,
  'a weapons change kept the rates of the old turrets, or a wave forgot its dead')
assert(book.danger and not book.danger.turret_seen and not book.danger.source_class,'a weapons change kept a shooter identity')
assert(not book.opening and not storage.fed_combat.origin_reports)
local carried=trip.field_notes.cards
assert(#carried==1 and carried[1].id==21 and not carried[1].front and not carried[1].risk and not carried[1].guns
  and not trip.spec.payload and trip.spec.front=='unknown',
  'a returning scout or a relay cannot republish the old weapon layout')
local way=trip.field_notes.trail
assert(#trip.field_notes.defenses==0 and not trip.field_notes.weak_points and #way.turrets==0 and way.reopened
  and not way.revisit and not way.filed and not way.perimeter and way.walk.kind=='leg',
  'a trail under way kept what it judged by the old reaches, or lost the leg it walks')
assert(colony.legacy_profile==changed.signature and trip.legacy_profile==changed.signature,'all active missions retain their own ruleset')
assert(not op.battle.source_class and not op.battle.turret_seen)
local notes={}
package.loaded['inference.map_session']={cancel=function() end,record=function(...) notes[#notes+1]={...} end}
require('field.missions').suspend(storage.fed_combat,50)
require('campaign.colonies').update(50,{})
assert(#notes==2 and notes[1][6]==changed.signature and notes[2][6]==changed.signature,'retiring missions report to their original rule profiles')

local surface={name='nauvis'}
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={};game={forces={enemy=enemy,neutral={}}};script.active_mods['space-age']='2.0.77'
op.model=true;op.nest={name='biter-spawner',valid=true,force=enemy,surface=surface,position={x=0,y=0}}
local unit={valid=true,health=10,force=enemy,surface=surface,position={x=1,y=0},prototype={vision_distance=30}}
local gun={name='railgun-turret',type='ammo-turret',valid=true,destructible=true,health=25,
  force=player,surface=surface,position={x=3,y=0}}
local battle=require('field.battle')
battle.damage(op,{entity=unit,cause=gun,tick=51})
assert(op.battle.source_class=='railgun' and not storage.fed_brood_observations,
  'a defense saved with a trial does not fight on, or fills the retired trial memory')

-- The traps of a base are places, not rates (ruling T37-12): another mod or setting
-- leaves them, other turrets end them.
do
  local function turrets(list)
    prototypes={entity={},get_entity_filtered=function(filters)
      assert(#filters==5 and filters[1].filter=='type','the search reads more than turrets')
      local found={}
      for name,row in pairs(list) do
        found[name]={name=name,type='ammo-turret',attack_parameters={range=row[1],cooldown=row[2],damage_modifier=row[3]},
          get_max_health=function() return row[4] end}
        prototypes.entity[name]=found[name]
      end
      return found
    end}
    return rules.turrets()
  end
  package.loaded['compat.weapons'],package.loaded['compat.rules']=nil,nil
  local function fresh(list)
    package.loaded['compat.weapons'],package.loaded['compat.rules']=nil,nil
    rules=require('compat.rules')
    return turrets(list)
  end
  local gun={18,6,1,400}
  local same=fresh{a=gun,b={25,40,2,1000}}
  assert(same==fresh{b={25,40,2,1000},a=gun},'the turrets read otherwise in another order')
  for i=1,4 do
    local other={18,6,1,400}
    other[i]=other[i]+1
    assert(fresh{a=other,b={25,40,2,1000}}~=same,'a turret changed in value '..i..' reads the same')
  end
  assert(fresh{a=gun}~=same,'a turret less reads the same')
  local function installed(prior,next_turrets)
    local held={cards={},defenses={},traps={{position={x=1,y=1},seen=1,lost=5}},lost_ways={{position={x=90,y=1},wave=1,seen=1,lost=5}}}
    storage={fed_compatibility={signature='old',turrets=prior},fed_combat={bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=held}}}}
    assert(rules.install({signature='new',turrets=next_turrets},true))
    return held
  end
  local held=installed('x','x')
  assert(#held.traps==1 and #held.lost_ways==1,'another mod ended the traps')
  held=installed('x','y')
  assert(not held.traps and not held.lost_ways,'other turrets left the traps')
  assert(not installed(nil,'y').traps,'traps of unknown turrets stay')
end
print('PASS other turrets end the traps of a base, another mod does not')
