-- A save from 0.11.21 loads through the configuration-changed path and keeps
-- playing: an outbound scout with one card, a raid's recall walking home, a
-- booked front and a booked scout, per-nest notebooks and registry entries
-- without use flags. It goes through every migration since, to the wave
-- Director (spec 5.9.7): the recall dissolves in place and leaves the front
-- ledger, the research goes without a refund, the rules revision keeps the
-- cards with their dates, and the stocked brood waits for its base's next wave.
-- Only engine services are simulated.
package.path='mod/?.lua;'..package.path
local canonical=dofile('qa/lua/canonical.lua')
local nth,configure={},nil
script={active_mods={base='2.1.25'},on_event=function() end,on_init=function() end,
  on_configuration_changed=function(f) configure=f end,on_nth_tick=function(n,f) nth[n]=f end}
defines={events=setmetatable({},{__index=function(_,name) return name end}),
  command={attack=1,go_to_location=2,wander=3,stop=4},distraction={none=0,by_enemy=1},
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
dofile('qa/lua/roles_fixture.lua').install(prototypes)
prototypes.entity['fed-runner-biter-3']={speed=.3,collision_mask={layers={player=true}}}
-- role_fairness_spec runs the fairness rule on a built supply graph.
local fielded={['runner-3']=true}
package.loaded['campaign.brood_technology']={allowed=function() return fielded end,kept=function() return fielded end}

local function point(x,y) return {x=x,y=y or 0} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local enemy={name='enemy',index=2,get_friend=function() return false end,get_cease_fire=function() return false end,
  get_evolution_factor=function() return 0 end,technologies={},recipes={}}
local player_force={name='player',index=1}
local entities={}
local surface={name='nauvis',index=1,count_tiles_filtered=function() return 0 end,peaceful_mode=false,no_enemies_mode=false,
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
-- The stocked brood, renamed by the engine: a runner at its nest, one a raid
-- left in the field and one from before 0.7.3, whose record names no home.
local function runner(id,x)
  local u=biter(id,x)
  u.name,u.ai_settings='fed-runner-biter-3',{join_attacks=true,allow_try_return_to_spawner=true}
  u.commandable.command={type=defines.command.stop,distraction=defines.distraction.by_enemy,ticks_to_wait=2147480000+id%8191}
  u.commandable.set_command=function(c) u.commandable.command=c end
  return u
end
local waiting,away,homeless=runner(80,2),runner(81,-90),runner(82,3)
away.commandable.command={type=defines.command.wander}
storage={
  fed_director={credits=5,income_tick=0,grace_until=600,next_wave=1000,booked={[9]=1,[20]=3},pressure_count=0,
    operations=2,spent=4},
  fed_combat={nests={{id=40,nest=west,targets={},notebook=old_book},{id=41,nest=east,targets={},notebook=east_book}},
    index={[40]=1,[41]=2},scan=1,replace=1,offer=1,operations={[20]=raid},missions={[9]=trip},alarms=0},
  fed_brood={research=4,research_tick=0,unlocked={runner=true},active='runner',jobs={},born=3,spent=3,research_spent=12,
    failed=0,stock={[80]={unit=waiting,origin=40,home=west},[81]={unit=away,origin=40,home=west},
      [82]={unit=homeless,origin=41}},stock_size=3,local_count={[40]=2,[41]=1}},
  fed_brood_trials={fronts={},order={}},
  fed_compatibility={signature='p1-00001121'}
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
-- Connections merge by origin, the newest of each kept. The route lessons,
-- supply checks and ore sites of its raids do not come along.
local book=base.book
local function rows(list,field)
  local out={}
  for _,row in ipairs(list or {}) do out[#out+1]=tostring(row[field]) end
  table.sort(out)
  return table.concat(out,',')
end
assert(rows(book.connections,'last')=='1000,900','connections did not merge by origin')
assert(not book.routes and not book.industry,'a lesson of the raids was kept')
for _,c in ipairs(book.cards) do
  assert(c.front==nil and c.seen==(c.id==90 and 1000 or 1050),'a card lost its date or kept its old front')
end
assert(trip.deadline==4200 and trip.base==base.id,'the scout trip did not gain its deadline and base')
assert(trip.field_notes.card==nil and trip.field_notes.cards[1]==carried and #trip.field_notes.defenses==0,
  'the scout lost its card')
assert(not s.operations[20] and not raid_group.valid and state.booked[20]==nil,
  'the 0.11 raid recall did not retire in place')
assert(state.recon_credits==0 and next(state.recon_booked)==nil and storage.fed_brood.scout_jobs,
  'the save did not gain the recon ledger and scout clutches')
assert(state.credits==5 and state.booked[9]==1,'the migration changed credits or the scout booking')

-- The wave Director takes over: its stores stand, the research is gone, the
-- runner in the field walks home, and the base's first clutch is the runners
-- whose records name a home.
assert(next(storage.fed_waves.records)==nil and #storage.fed_breaches.queue==0,'the save did not gain the wave stores')
local brood_state=storage.fed_brood
assert(not (brood_state.research or brood_state.research_spent or brood_state.unlocked or brood_state.active or brood_state.jobs)
  and not storage.fed_brood_trials and type(brood_state.spots)=='table','the 0.11 research or trials stayed')
local waiting={}
for _,record in pairs(brood_state.stock) do
  if record.inherited then waiting[#waiting+1]=record.unit.name..' '..record.origin end
end
assert(table.concat(waiting,',')=='fed-runner-biter-3 40,fed-runner-biter-3 40' and storage.fed_cycle.bases[base.id].clutch,
  'the stocked runners are not the clutch of their base')
assert(away.commandable.command.type==defines.command.go_to_location,'the runner in the field does not walk home')
assert(next(storage.fed_cycle.ended)==nil,'a save without assaults ended one')
-- A second configuration change finds nothing left to do.
local before=canonical(storage)
configure()
assert(canonical(storage)==before,'a second configuration change changed the storage')

local function step(tick)
  game.tick=tick
  nth[15]{tick=tick}
end
-- The first update moves the scout booking to the recon ledger.
step(1215)
assert(state.booked[9]==nil and state.recon_booked[9]==1,'the scout booking stayed in the front ledger')
assert(state.credits==5 and state.recon_credits==0,'moving the booking paid or refunded credits')
assert(s.missions[9],'a migrated trip ended on load')

-- The scout reaches its waypoint and turns home to the nearest member of its base.
scout.position,scout_group.position,scout_group.command=point(48),point(48),nil
step(1230)
assert(trip.field_notes.stage=='home' and trip.nest==east,'the scout did not turn home to the nearest member')
assert(trip.destination.x==13 and trip.destination.y==0,'the scout did not walk to the free tile next to the member')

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
print('PASS a 0.11.21 save migrates its scout, ledger, notebooks and registry, retires its raid and keeps playing')
