local rules=require('compat.rules')
-- A save made by the released 0.7.3 mod already uses this profile in Lua and in host memory.
local function package_profile(version,partner)
  return rules.describe({base='2.0.77',['factorio-enemy-director']=version,bobwarfare=partner},{})
end
local old_signature='p1-8e46460f'
local existing={signature=old_signature}
local learned={fronts={west={trials=2}}}
storage={fed_generation=9,fed_compatibility=existing,fed_brood_trials=learned}
assert(package_profile('0.7.3').signature==old_signature)
local mods_without_partners={base='2.0.77',['factorio-enemy-director']='0.10.20'}
local function hatching_profile(preset)
  return rules.describe(mods_without_partners,{['fed-native-hatching']={value=preset}})
end
for _,neutral in ipairs{'map-default','medium'} do
  assert(not rules.install(hatching_profile(neutral),true),'default native hatching discarded an existing save memory profile')
  assert(storage.fed_brood_trials==learned and storage.fed_generation==9)
end
assert(hatching_profile('hard').signature~=old_signature,'modified birth intervals reused the original profile')
assert(not rules.install(package_profile('0.7.4'),true),'packaging-only upgrade invalidated existing research')
assert(storage.fed_generation==9 and storage.fed_brood_trials==learned)
assert(rules.memory_sector('nauvis/2,4','west')==rules.memory_sector('nauvis/2,4','west',old_signature))
assert(package_profile('0.7.4','2.1.0').signature~=package_profile('0.7.4','2.1.1').signature)
local active={base='2.0.77',bobwarfare='2.1.0',boblibrary='2.1.0'}
local a=rules.describe(active,{['bobmods-warfare-robotupdate']={value=true}})
local b=rules.describe({boblibrary='2.1.0',bobwarfare='2.1.0',base='2.0.77'},{['bobmods-warfare-robotupdate']={value=true}})
assert(a.signature==b.signature and a.integrations.bobwarfare=='2.1.0')
assert(not a.integrations.boblibrary and not a.integrations['alien-module'])
local changed=rules.describe(active,{['bobmods-warfare-robotupdate']={value=false}})
assert(changed.signature~=a.signature)
local trial={}; local op={trial=trial}
storage={fed_generation=5,fed_director={credits=91,booked={[42]=60}},
  fed_combat={operations={[42]=op},nests={},missions={},proposed={1}},fed_brood_trials={fronts={}},
  fed_brood={research=9},fed_link={outbox={{sector='old'}},pending={}},fed_compatibility=a}
assert(not rules.install(b))
assert(rules.install(changed))
assert(storage.fed_director.credits==91 and storage.fed_director.booked[42]==60 and storage.fed_brood.research==9)
assert(trial.uncertain and op.legacy_profile==a.signature and not storage.fed_combat.proposed)
assert(storage.fed_generation==6 and not storage.fed_brood_trials and storage.fed_link.outbox[1].sector=='old')
local one=rules.memory_sector('nauvis/2,4','first'); local two=rules.memory_sector('nauvis/2,4','second')
assert(one~=two and one~=rules.memory_sector('nauvis/2,4','first',a.signature) and #one<=96)

local colony={id=51,origin=3,sector='nauvis/1,1',cost=2,spec={job='lookout'},group={valid=false}}
local plasma='G0L0F0W0|plasma=3'
local radar={name='radar',kind='radar',id=12,seen=23,position={x=55,y=2},front=plasma}
local gone={name='removed-gun',kind='electric-turret',front=plasma}
local book={cards={radar,gone},routes={{shape='old'}},approved={shape='old'},
  weak_points={{id='1,1',position={x=1,y=1},span=30,seen=20}},defenses={{id=5,reach=18,seen=20}},
  lost_routes={{heading=30,seen=20}},danger={position={x=2,y=2},seen=20,turret_seen=true,source_class='gun'}}
book.opening={seen=23,facility='old-machine'}
storage.fed_combat.origin_reports={{id=1,seen=23}}
storage.fed_combat.bases={{id=1,anchor={x=0,y=0},surface=1,members={},book=book}}
local trip={id=52,spec={kind='scout',payload=gone,front=plasma},sector=colony.sector,cost=1,group={valid=false},
  field_notes={stage='home',cards={{id=21,seen=30,name='radar',kind='radar',front=plasma,risk=0,guns=0,approach_guns=0}},
    approach={shape='old'}}}
prototypes={entity={radar={}}}
storage.fed_colonies={sites={},claims={},protected={},missions={[51]=colony}}
storage.fed_combat.missions[52]=trip
op.battle={last_effect={kind='line'},field_effects={line={direct=true}},blocked_hit={tick=15}}
op.battle.opening_hit={seen=23}
trial.effects={line=true}
assert(rules.install(a))
assert(#book.cards==1 and radar.id==12 and radar.seen==23 and radar.position.x==55 and not radar.front,
  'dated radar stays but its removed plasma cover must be scouted again')
assert(not book.routes and not book.approved and not trip.field_notes.approach)
assert(not book.weak_points and #book.defenses==0 and #book.lost_routes==1,
  'a weapons change kept reach-based weak points or defense sightings, or dropped lost routes')
assert(book.danger and not book.danger.turret_seen and not book.danger.source_class,'a weapons change kept a shooter identity')
assert(not book.opening and not op.battle.opening_hit and not storage.fed_combat.origin_reports)
local carried=trip.field_notes.cards
assert(#carried==1 and carried[1].id==21 and not carried[1].front and not carried[1].risk and not carried[1].guns
  and not trip.spec.payload and trip.spec.front=='unknown',
  'a returning scout or a relay cannot republish the old weapon layout')
assert(colony.legacy_profile==changed.signature and trip.legacy_profile==changed.signature,'all active missions retain their own ruleset')
assert(not op.battle.field_effects and not op.battle.last_effect and not op.battle.blocked_hit and not trial.effects)
local notes={}
package.loaded['inference.map_session']={cancel=function() end,record=function(...) notes[#notes+1]={...} end}
require('field.missions').suspend(storage.fed_combat,50)
require('campaign.colonies').update(50,{})
assert(#notes==2 and notes[1][6]==changed.signature and notes[2][6]==changed.signature,'retiring missions report to their original rule profiles')

local surface={name='nauvis'}
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={};game={forces={enemy=enemy,neutral={}}};script.active_mods.bobwarfare='2.1.0'
op.model=true;op.nest={name='biter-spawner',valid=true,force=enemy,surface=surface,position={x=0,y=0}}
trial.front,trial.sector='example','nauvis/1,1'
local unit={valid=true,health=10,force=enemy,surface=surface,position={x=1,y=0},prototype={vision_distance=30}}
local gun={name='bob-plasma-turret-1',type='electric-turret',valid=true,destructible=true,health=25,
  force=player,surface=surface,position={x=3,y=0}}
local battle=require('field.battle')
battle.damage(op,{entity=unit,cause=gun,tick=51})
op.battle.field_effects={area={bearer=unit,direct=false,seen=51}}
battle.deliver_effects(op,52)
assert(not storage.fed_brood_observations,'fresh or returning evidence from a pre-migration cohort cannot repopulate current memory')

local function verification(base,warfare)
  script.active_mods={base=base,bobwarfare=warfare}
  prototypes={}
  return require('compat.weapons').summary().integrations.bobwarfare.verified_version
end
assert(verification('2.0.77','2.1.0'),'tested 2.0 combination')
assert(verification('2.1.25','3.0.3'),'tested 2.1 combination')
assert(not verification('2.1.25','2.1.0'),'version tested on 2.0 only')
assert(not verification('2.1.25','3.1.0'),'unverified update')
assert(not verification('2.2.0','3.0.3'),'unverified game series')
