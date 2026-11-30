-- A save from 0.11.21 loads through the configuration-changed path and keeps
-- playing: an outbound scout with one card, a recall walking home, a booked
-- front and a booked scout, per-nest notebooks and registry entries without
-- use flags. Only engine services are simulated.
package.path='mod/?.lua;'..package.path
local nth,configure={},nil
script={active_mods={base='2.1.25'},on_event=function() end,on_init=function() end,
  on_configuration_changed=function(f) configure=f end,on_nth_tick=function(n,f) nth[n]=f end}
defines={events=setmetatable({},{__index=function(_,name) return name end}),
  command={attack=1,go_to_location=2,wander=3},distraction={none=0,by_enemy=1},
  group_state={moving=1,finished=4},entity_status={working=1},
  behavior_result={success=1,fail=2,deleted=3}}
remote={add_interface=function() end}
commands={add_command=function() end}
package.preload['mod-gui']=function() return {} end
settings={global={},startup={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}},['biter-spawner']={},
  ['assembling-machine-1']={}}}

local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={name='enemy',index=2,get_friend=function() return false end,get_cease_fire=function() return false end,
  get_evolution_factor=function() return 0 end,technologies={},recipes={}}
local player_force={name='player',index=1}
local entities={}
local surface={name='nauvis',index=1,peaceful_mode=false,no_enemies_mode=false,
  is_chunk_generated=function() return true end,get_random_chunk=function() end,get_pollution=function() return 0 end,
  get_tile=function() return {collides_with=function() return false end} end,
  entity_prototype_collides=function() return false end,
  -- The free tile next to a spawner lies three tiles east of its centre.
  find_non_colliding_position=function(_,p) return point(p.x+3,p.y) end}
function surface.find_entities_filtered(q)
  local kinds
  if q.type then
    kinds={}
    for _,k in ipairs(type(q.type)=='table' and q.type or {q.type}) do kinds[k]=true end
  end
  local result={}
  for _,e in ipairs(entities) do
    if e.valid and (not kinds or kinds[e.type]) and (not q.force or e.force==q.force or e.force.name==q.force)
        and (not q.position or dist(e.position,q.position)<=(q.radius or 0)^2) then
      result[#result+1]=e
      if q.limit and #result>=q.limit then break end
    end
  end
  return result
end
function surface.count_entities_filtered(q) return #surface.find_entities_filtered(q) end
game={tick=0,forces={enemy=enemy,player=player_force,neutral={}},surfaces={nauvis=surface},connected_players={},
  is_multiplayer=function() return false end}

local function nest(id,x)
  local n={name='biter-spawner',type='unit-spawner',unit_number=id,surface=surface,valid=true,active=true,
    force=enemy,position=point(x),prototype={vision_distance=36},health=350,max_health=350}
  entities[#entities+1]=n
  return n
end
-- A dead unit fails every read but its validity, as a LuaEntity does.
local function kill(u)
  for k in pairs(u) do u[k]=nil end
  setmetatable(u,{__index=function(_,k)
    if k=='valid' then return false end
    error('read '..tostring(k)..' of a dead unit')
  end})
end
local function group_of(id,members,position)
  local g={valid=true,unique_id=id,is_script_driven=true,members=members,position=position,
    state=defines.group_state.moving,surface=surface,force=enemy}
  function g.set_command(cmd) g.command=cmd end
  function g.start_moving() end
  function g.destroy() g.valid=false end
  function g.add_member(u) g.members[#g.members+1]=u u.commandable.parent_group=g end
  for _,u in ipairs(members) do u.commandable.parent_group=g end
  return g
end
local function biter(id,x)
  local u={type='unit',name='small-biter',unit_number=id,surface=surface,force=enemy,position=point(x),
    valid=true,active=true,health=15,max_health=15,prototype={vision_distance=30,speed=.2},commandable={}}
  entities[#entities+1]=u
  return u
end
local function machine(id,x,y)
  local e={type='assembling-machine',name='assembling-machine-1',unit_number=id,
    surface=surface,force=player_force,position=point(x,y),valid=true,active=true,destructible=true,
    health=300,max_health=300,status=defines.entity_status.working,prototype={is_building=true}}
  entities[#entities+1]=e
  return e
end

-- Two nests 10 tiles apart: one base after the migration.
local west,east=nest(40,0),nest(41,10)
-- The scout will see one machine from its waypoint. It carries a card of
-- another one it saw on the way, out of sight from the waypoint.
machine(90,52,6)
local target=machine(91,80,40)
local function card(id,x,y,seen,kind)
  return {id=id,kind=kind or 'assembling-machine',name='assembling-machine-1',position=point(x,y),origin=40,seen=seen,
    hops=0,trail={40},productive=true,health=300,max_health=300,force_index=1,purpose_rank=3,purpose='production',
    front='open'}
end

local TICK=1200
local scout=biter(60,40)
local scout_group=group_of(9,{scout},point(40))
local carried=card(92,20,25,1100)
scout_group.command={type=defines.command.go_to_location,destination=point(48),radius=2,distraction=defines.distraction.none}
local trip={id=9,group=scout_group,scout=scout,nest=west,cost=1,sector='0,0',origin=west.position,started=600,
  recruits={[60]=true},deaths=0,destination=point(48),command_point=point(48),
  spec={source='intel',kind='scout',id='scout:40:east',nest=west,position=point(48),limit=1},
  field_notes={stage='out',visits={},pollution=0,card=carried,bearer=60}}

-- A recall from 0.11: the group walks to the spawner centre, its first scout
-- has died and the last walk home completed successfully.
local first,second,third=biter(70,30),biter(71,30),biter(72,31)
local raid_group=group_of(20,{second,third},point(30))
raid_group.command={type=defines.command.go_to_location,destination=point(0),radius=3,distraction=defines.distraction.none}
kill(first)
local raid={id=20,group=raid_group,scout=first,nest=west,origin=west.position,destination=target.position,
  objective=target,objective_id=91,kind='objective',objective_name='assembling-machine-1',started=700,generation=2,
  samples={},retry_intercept=0,model=true,cost=3,sector='2,1',damage=0,hits=0,nest_hit=false,
  recruits={[70]=true,[71]=true,[72]=true},deaths=1,phase='retreat',choice_id='retreat',since=1100,
  command_point=point(0),home_completed=true,battle={repairs=0,recall=true,return_by=1900}}

local old_book={cards={card(90,52,6,1000),card(95,30,0,900,'ammo-turret')},visits={},radars={},alarms={},
  routes={{target=91,side='west',seen=900,failures=0}},connections={{origin=40,last=800}},
  industry={checks={{pole=5,struck=800}},effects={},sites={{pole=6,seen=700}}}}
local east_book={cards={card(96,70,0,1050)},visits={},radars={},alarms={},
  routes={{target=91,side='west',seen=1000,failures=0},{target=91,side='east',seen=950,failures=0}},
  connections={{origin=40,last=1000},{origin=41,last=900}},
  industry={checks={{pole=5,struck=1000}},effects={{seen=900}},sites={{pole=7,seen=950}}}}
storage={
  fed_director={credits=5,income_tick=0,grace_until=600,next_wave=1000,booked={[9]=1,[20]=3},pressure_count=0,
    operations=2,spent=4},
  fed_combat={nests={{id=40,nest=west,targets={},notebook=old_book},{id=41,nest=east,targets={},notebook=east_book}},
    index={[40]=1,[41]=2},scan=1,replace=1,offer=1,operations={[20]=raid},missions={[9]=trip},alarms=0},
  fed_brood={research=4,research_tick=0,unlocked={},jobs={},stock={},stock_size=0,local_count={},born=0,spent=0,
    research_spent=0,failed=0},
  -- The same mods and settings as before the update: the compatibility profile stands.
  fed_compatibility=require('compat.rules').describe(script.active_mods,settings.startup)
}
game.tick=TICK
dofile('mod/control.lua')
configure()

local s,state=storage.fed_combat,storage.fed_director
local bases=require('field.bases')
local base=assert(bases.of(s,west),'the migration formed no base')
assert(bases.of(s,east)==base and #base.members==2,'neighbouring nests did not form one base')
for _,e in ipairs(s.nests) do assert(e.used==nil and e.queue=='fresh' and e.notebook==nil,'a registry entry kept its 0.11 shape') end
local ids={}
for _,c in ipairs(base.book.cards) do ids[c.id]=true end
assert(ids[90] and ids[96] and not ids[95],'per-nest notebooks did not merge into the base without defense cards')
-- Approach routes merge by target and side, connections by origin and survey
-- lists by their keys; the newest row of each identity is kept.
local book=base.book
local function rows(list,field)
  local out={}
  for _,row in ipairs(list or {}) do out[#out+1]=tostring(row[field]) end
  table.sort(out)
  return table.concat(out,',')
end
local west_route
for _,row in ipairs(book.routes or {}) do if row.side=='west' then west_route=row end end
assert(#book.routes==2 and west_route.seen==1000,'approach routes did not merge by target and side')
assert(rows(book.connections,'last')=='1000,900','connections did not merge by origin')
assert(#book.industry.checks==1 and book.industry.checks[1].struck==1000,'survey checks did not merge by pole')
assert(rows(book.industry.sites,'pole')=='6,7' and #book.industry.effects==1,'survey sites and effects did not merge')
assert(trip.deadline==4200 and trip.base==base.id,'the scout trip did not gain its deadline and base')
assert(trip.field_notes.card==nil and trip.field_notes.cards[1]==carried and #trip.field_notes.defenses==0,
  'the scout lost its card')
assert(raid.home_tile==west.position and raid.walk_completed and raid.home_completed==nil,
  'the recall did not keep the point it walks to')
assert(state.recon_credits==0 and next(state.recon_booked)==nil and storage.fed_brood.scout_jobs,
  'the save did not gain the recon ledger and scout clutches')
assert(state.credits==5 and state.booked[9]==1 and state.booked[20]==3,'the migration changed credits or bookings')

local function step(tick)
  game.tick=tick
  nth[15]{tick=tick}
end
-- The first update moves the scout booking to the recon ledger. The front
-- stays booked at the size of its living party.
step(1215)
assert(state.booked[9]==nil and state.recon_booked[9]==1,'the scout booking stayed in the front ledger')
assert(state.booked[20]==2,'the recall lost its front booking')
assert(state.credits==5 and state.recon_credits==0,'moving the booking paid or refunded credits')
assert(s.missions[9] and s.operations[20],'a migrated trip or recall ended on load')

-- The scout reaches its waypoint and turns home to the nearest member of its base.
scout.position,scout_group.position,scout_group.command=point(48),point(48),nil
step(1230)
assert(trip.field_notes.stage=='home' and trip.nest==east,'the scout did not turn home to the nearest member')
assert(trip.destination.x==13 and trip.destination.y==0,'the scout did not walk to the free tile next to the member')

-- The recall ends cleanly at the spawner it walked to. Its survivors stand
-- up to 11 tiles from the centre: the walk home completed in 0.11, which
-- widens the arrival radius.
second.position,third.position=point(11),point(9,2)
raid_group.position,raid_group.command,raid_group.state=point(9),nil,defines.group_state.finished
step(1245)
step(1260)
assert(not s.operations[20],'the migrated recall did not end at home')
assert(raid.battle.finished=='survivors returned','the recall did not count its survivors home')
assert(state.booked[20]==nil,'the ended recall kept its front booking')

-- The scout delivers the card it carried from 0.11 and what it saw at its
-- waypoint at the member it walked to.
scout.position,scout_group.position=point(13),point(13)
step(1275)
assert(not s.missions[9],'the scout did not finish at home')
assert(state.recon_booked[9]==nil,'the returned scout kept its recon booking')
local filed={}
for _,c in ipairs(base.book.cards) do filed[c.id]=c end
assert(filed[92]==carried and carried.delivered==1275,'the scout did not deliver its 0.11 card to the base')
assert(filed[90].seen==1230 and filed[90].delivered==1275,'the waypoint sighting did not replace the 0.11 notebook card')
assert(storage.fed_funnel.by_kind.recon_returned.scout==1,'the returned scout was not counted')
assert(state.credits==5 and state.recon_credits==0,'the trip paid or refunded credits')
print('PASS a 0.11.21 save migrates its scout, recall, ledger, notebooks and registry and keeps playing')
