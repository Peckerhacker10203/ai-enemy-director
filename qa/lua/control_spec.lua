-- Run with ordinary Lua from the repository root. Only engine services are simulated.
package.path = 'mod/?.lua;' .. package.path
local handlers, filters, nth, init, configure = {}, {}, {}, nil, nil
commands={add_command=function() end}
defines = {events=setmetatable({}, {__index=function(_, k) return k end}),
  entity_status={working=1},
  command={attack=1,go_to_location=2,wander=3},distraction={none=0},
  group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}}
script = {on_init=function(f) init=f end, on_configuration_changed=function(f) configure=f end,
  on_event=function(e,f,filter)
    for _,name in ipairs(type(e) == 'table' and e or {e}) do handlers[name],filters[name]=f,filter end
  end, on_nth_tick=function(n,f) nth[n]=f end}
local iface
remote = {add_interface=function(_,i) iface=i end,call=function(_,name) return iface[name]() end}
table_size = function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local gui=dofile('qa/lua/gui_fixture.lua')
local buttons=gui(nil,{})
package.preload['mod-gui']=function() return {get_button_flow=function() return buttons end} end
settings={global={}}
data={extend=function(_,entries) for _,v in ipairs(entries) do settings.global[v.name]={value=v.default_value} end end}
dofile('mod/settings.lua')
local enemy = {get_friend=function() return false end,get_cease_fire=function() return false end}
local surface = {name='nauvis',index=1,count_tiles_filtered=function() return 0 end,get_random_chunk=function() end,peaceful_mode=false,
  get_tile=function() return {collides_with=function() return false end} end,
  find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
local player = {index=1,valid=true,admin=true,force={index=1},gui={screen=gui(nil,{})}}
local mp = false
game={tick=0,forces={enemy=enemy,neutral={}},surfaces={nauvis=surface},map_settings={unit_group={max_unit_group_size=200}},is_multiplayer=function() return mp end,
  connected_players={player},get_player=function(i) return i==1 and player end}
local wire, packets, received = {}, {}, {}
helpers={table_to_json=function(m) packets[#packets+1]=m return tostring(#packets) end,
  json_to_table=function(k) return packets[tonumber(k)] end,
  send_udp=function(p,data,index) assert(p==61344) wire[#wire+1]={packets[tonumber(data)],index} end,
  recv_udp=function(i) received[#received+1]=i end}
local function latest(kind,role)
  for i=#wire,1,-1 do local m=wire[i][1]
    if m.kind==kind and (not role or m.role==role) then return m,wire[i][2] end
  end
end
local function step(t)
  for i=game.tick+1,t do game.tick=i
    if handlers.on_tick then handlers.on_tick{tick=i} end
    for n,f in pairs(nth) do if i%n==0 then f{tick=i} end end
  end
end
local function deliver(m,origin,port)
  handlers.on_udp_packet_received{tick=game.tick,payload=helpers.table_to_json(m),
    player_index=origin or 1,source_port=port or 61344}
end
local function ready(h)
  return {v=1,kind='ready',status='ready',world=h.world,worldId='world-abc',boot=h.boot,session='session-A',
    challenge=h.challenge,roles={tactic='ready',operation='ready',brain='off'},profiles={'default'}}
end
local nonce_seq=0
local function prove(h)
  nonce_seq=nonce_seq+1
  local challenge=string.format('%032x',nonce_seq)
  deliver{v=1,kind='challenge',world=h.world,boot=h.boot,challenge=challenge}
  local echo=latest('hello')
  assert(echo.challenge==challenge and echo.open,'runtime did not confirm host nonce')
  return echo
end
local function load_control()
  for _,name in ipairs{
    'campaign.map_rules', 'campaign.wave_budget', 'campaign.operation_planner',
    'inference.map_session', 'field.contact_map', 'field.recruitment', 'field.squad_orders',
    'field.engagements', 'interface.director_panel', 'interface.support_report'
  } do
    package.loaded[name]=nil
  end
  dofile('mod/control.lua')
end
local function setup()
  storage={}
  game.tick=0
  wire={}
  load_control()
  init()
end
setup()
local notice=assert(player.gui.screen.enemy_director_notice,'first initialization did not show the player notice')
assert(player.opened~=notice, 'automatic notice took keyboard focus')
handlers.on_player_joined_game{player_index=1}
assert(player.gui.screen.enemy_director_notice==notice, 'join duplicated the notice')
local function click(index,element) handlers.on_gui_click{player_index=index,element=element} end
click(1,notice.actions.later)
assert(not player.gui.screen.enemy_director_notice,'player could not defer reading')
handlers.on_player_joined_game{player_index=1}
notice=assert(player.gui.screen.enemy_director_notice,'deferring was recorded as acknowledgment')
click(1,notice.actions.read)
assert(not player.gui.screen.enemy_director_notice,'acknowledgment left the notice open')
configure()
handlers.on_player_joined_game{player_index=1}
assert(not player.gui.screen.enemy_director_notice,'acknowledged notice reappeared after configuration or rejoin')
click(1,buttons.enemy_director_open)
click(1,assert(player.gui.screen.enemy_director_panel.titlebar.enemy_director_read_notice, 'notice link missing from title bar'))
notice=assert(player.gui.screen.enemy_director_notice,'first player could not reopen notice')
click(1,notice.actions.read)
local guest={index=2,valid=true,admin=false,force=player.force,gui={screen=gui(nil,{},2)}}
local original=game.get_player
game.get_player=function(i) return i==2 and guest or original(i) end
handlers.on_player_joined_game{player_index=2}
local guest_notice=assert(guest.gui.screen.enemy_director_notice,'guest failed to receive own notice')
click(1,guest_notice.actions.read)
assert(guest.gui.screen.enemy_director_notice,'host acknowledged notice for guest')
click(2,guest_notice.actions.read)
handlers.on_player_joined_game{player_index=2}
assert(not guest.gui.screen.enemy_director_notice,'acknowledged guest asked again')
handlers.on_player_removed{player_index=2,name=defines.events.on_player_removed}
handlers.on_player_joined_game{player_index=2}
assert(guest.gui.screen.enemy_director_notice,'reused player index inherited old acknowledgment')
game.get_player=original
assert(#wire==0,'models contacted before gameplay')
step(1)
local h, index = latest('hello')
assert(h and index==1,'missing first simulation tick singleplayer handshake')
assert(h.open and h.world=='new' and h.brain=='off' and h.experience==true)
deliver(ready(h),0)
assert(iface.status().status=='waiting','accepted UDP input from wrong instance')
deliver(ready(h),1,61346)
assert(iface.status().status=='waiting','accepted wrong service port')
deliver(ready(h))
assert(iface.status().status=='waiting','unproven host handshake activated map')
h=prove(h)
deliver(ready(h))
assert(iface.status().status=='ready','live role readiness unavailable')
handlers.on_gui_click{player_index=1,element=buttons.enemy_director_open}
local panel=assert(player.gui.screen.enemy_director_panel)
local toggle=assert(panel.live_rules.fields['fed-native-map-pacing'],'native map pacing checkbox missing')
assert(toggle.enabled and not toggle.state)
toggle.state=true
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
assert(iface.status().native_map_pacing,'admin could not enable native map pacing')
player.admin=false
handlers.on_player_demoted{player_index=1}
assert(not toggle.enabled and toggle.tooltip)
toggle.state=false
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
assert(toggle.state and iface.status().native_map_pacing,'non-admin changed native map pacing')
player.admin=true
-- A panel that persisted in a pre-upgrade save has no native pacing control.
toggle.destroy()
handlers.on_player_promoted{player_index=1}
panel=assert(player.gui.screen.enemy_director_panel)
toggle=assert(panel.live_rules.fields['fed-native-map-pacing'])
assert(toggle.enabled and toggle.state,'reopened panel lost current map pacing')
toggle.state=false
handlers.on_gui_checked_state_changed{player_index=1,element=toggle}
assert(panel.host_detail and panel.host_detail.visible,'per-role host status missing')
local picker=assert(panel.live_rules.fields['fed-brain-profile'],'profile selector missing')
assert(picker.enabled and #picker.items>=2,'configured profile not selectable')
handlers.on_gui_click{player_index=1,element=panel.host_test}
assert(latest('hello').probe==true,'admin connectivity test did not request a live probe')
local nest = {unit_number=1,valid=true,name='biter-spawner',type='unit-spawner',active=true,
  surface=surface,position={x=0,y=0},force=enemy}
local function radar(id,x)
  return {unit_number=id,valid=true,type='radar',name='radar',health=250,destructible=true,
    position={x=x,y=0},surface=surface,force={}}
end
local targets={radar(101,21),radar(102,29)}
local units={}
for i=1,12 do units[i]={valid=true,type='unit',name='small-biter',unit_number=i+10,force=enemy,active=true,
  commandable={spawner=nest,set_command=function() end},ai_settings={join_attacks=true},surface=surface,position={x=2,y=0},
  prototype={speed=0.2,vision_distance=30}} end
local cars={}
surface.find_entities_filtered=function(q)
  if q.type=='radar' then return targets elseif q.type=='unit' then return units elseif q.type=='car' then return cars end
  return {}
end
local group
local formed=16
surface.create_unit_group=function()
  formed=formed+1
  group={unique_id=formed,valid=true,is_script_driven=true,members={},surface=surface,force=enemy}
  group.add_member=function(u) u.commandable.parent_group=group group.members[#group.members+1]=u end
  group.set_command=function(c) group.command=c end
  group.destroy=function() group.valid=false end
  group.start_moving=function() end
  return group
end
handlers.on_entity_spawned{tick=1,spawner=nest}
-- Every attack is a commanded wave; an attack on a nest is answered by code at once
-- (spec 5.9.3). A character standing at the nest hits it twice.
local attacker=radar(102,12)
attacker.type,attacker.name='character','character'
local function strike(tick,hp)
  game.tick=tick
  handlers.on_entity_damaged{tick=tick,entity=nest,cause=attacker,final_damage_amount=9,final_health=hp}
end
nest.health=200
-- Defense needs the reserve of Hard and above.
settings.global['fed-difficulty'].value='hard'
handlers.on_runtime_mod_setting_changed{setting='fed-difficulty',player_index=1}
step(600)
local credits=iface.status().credits
strike(601,191) strike(610,182)
step(615)
assert(not group,'a defense was decided outside its phase')
step(630)
assert(group and group.command.target==attacker and #group.members==6 and iface.status().credits==credits-6,
  'the nest was not defended at once, or the defense was not booked')
assert(iface.status().operation_count==1 and not latest('observe','operation'),'a model was asked about the attack')
handlers.on_entity_died{tick=game.tick,entity=units[2]}
-- Every player defense that dies reaches the reconnaissance parties.
do
  local missions=require('field.missions')
  local defense_died,seen=missions.defense_died,{}
  missions.defense_died=function(s,event)
    assert(s==storage.fed_combat)
    seen[event.entity.type]=true
  end
  local passes={}
  for _,row in ipairs(filters.on_entity_died) do passes[row.type]=row.filter=='type' end
  for _,kind in ipairs{'turret','ammo-turret','electric-turret','fluid-turret','wall','gate'} do
    assert(passes[kind],kind..' deaths are filtered out')
    handlers.on_entity_died{tick=game.tick,entity={type=kind,valid=true,force=player.force,surface=surface,position={x=900,y=900}}}
    assert(seen[kind],'the death of a '..kind..' did not reach the parties')
  end
  missions.defense_died=defense_died
end
-- Every hit on a unit reaches the waves' notes.
do
  local wave_notes=require('campaign.wave_notes')
  local hit,seen=wave_notes.hit,nil
  wave_notes.hit=function(event) seen=event end
  local event={tick=game.tick,entity=units[1],final_damage_amount=1,original_damage_amount=2,final_health=9}
  handlers.on_entity_damaged(event)
  assert(seen==event,'a hit on a unit did not reach the waves')
  wave_notes.hit=hit
end
-- A native patrol under turret fire keeps its order, and no model is asked
-- (spec 5.9.3).
do
  local gun={unit_number=301,valid=true,type='ammo-turret',name='gun-turret',surface=surface,force=player.force,health=400,
    destructible=true,position={x=14,y=0},prototype={name='gun-turret',type='ammo-turret',attack_parameters={range=18}}}
  local patrol=units[12]
  local before,own=#wire,patrol.commandable.parent_group
  patrol.commandable.parent_group,patrol.health=nil,9
  surface.entity_prototype_collides=function() return false end
  handlers.on_entity_damaged{tick=game.tick,entity=patrol,cause=gun,final_damage_amount=5,final_health=4}
  step(game.tick+30)
  for i=before+1,#wire do assert(wire[i][1].role~='tactic','a native patrol under fire asked a model') end
  patrol.commandable.parent_group,patrol.health=own,nil
  surface.entity_prototype_collides=nil
end
-- Every hit on anything else reaches the waves' focus watch.
do
  local waves=require('campaign.waves')
  local hit,seen=waves.hit,nil
  waves.hit=function(event) seen=event end
  local event={tick=game.tick,cause=units[1],entity=attacker,final_damage_amount=7,final_health=243}
  handlers.on_entity_damaged(event)
  assert(seen==event,'a hit on a player entity did not reach the focus watch')
  waves.hit=hit
end
assert(iface.status().combat.paid_objective_hits==1,'confirmed paid hit missing from campaign ledger')
assert(iface.status().funnel.paid_objective_hits==1,'confirmed paid hit missing from the funnel')
assert(iface.status().funnel.by_kind.paid_objective_hits.defend==1,'a defense hit did not count as defend')
attacker.valid=false
step(780)
local ep=assert(latest('episode'),'missing observed group outcome')
assert(ep.parent=='root' and ep.world=='world-abc' and ep.outcome=='success' and ep.summary:find('7'))
local mission=assert(storage.fed_campaign_orders[1])
assert(mission.source=='local' and mission.selected=='defend:1:102' and mission.group==tostring(group.unique_id))
assert(mission.recruits>0 and mission.finished==ep.tick and mission.outcome=='success' and ep.mission=='defend')
assert(ep.summary:find('1 observed recruit deaths') and ep.summary:find('no confirmed kill'),'unsupported combat outcome')
assert(ep.summary:find('character'),'missing defended attacker evidence')
local checkpoint=ep.checkpoint
deliver{v=1,kind='ack',world=ep.world,session=ep.session,id=ep.id,checkpoint=ep.checkpoint}
picker.selected_index=2
handlers.on_gui_selection_state_changed{player_index=1,element=picker}
assert(settings.global['fed-brain-profile'].value=='default','GUI failed to select host profile')
handlers.on_runtime_mod_setting_changed{setting='fed-brain-profile'}
step(781)
local reopened=latest('hello')
assert(reopened.brain=='default' and reopened.checkpoint==checkpoint)
deliver(ready(h))
assert(iface.status().status=='waiting','stale handshake survived settings change')
local second=ready(prove(reopened))
second.session='session-B'
deliver(second)
assert(iface.status().status=='ready')
-- Existing group orders and episode lineage survive a save reload. Old
-- choices and role confirmations cannot reactivate the previous session.
load_control()
step(782)
local reloaded=latest('hello')
assert(reloaded.open and reloaded.boot~=reopened.boot and reloaded.checkpoint==checkpoint)
deliver(second)
assert(iface.status().status=='waiting')
game.simulation={}
local prior=#wire
step(1035)
assert(#wire==prior,'menu simulation contacted service')
game.simulation=nil
mp=true
setup()
step(1)
local mh,mi=latest('hello')
assert(mh and mi==0,'multiplayer did not address server exclusively')
settings.global['fed-reference-mode'].value=true
setup()
step(90)
assert(not latest('hello') and iface.status().status=='reference')
settings.global['fed-map-enabled'].value=false
setup()
step(90)
assert(not latest('hello') and iface.status().status=='disabled')

mp=false
settings.global['fed-map-enabled'].value=true
settings.global['fed-reference-mode'].value=false
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
print('PASS normal mod lifecycle, operational defense, memory and host addressing')

-- Follow a scout through the actual callbacks, including the combat damage callback,
-- with no optional strategy endpoint.
settings.global['fed-brain-profile'].value='off'
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
setup()
step(1)
deliver(ready(prove(latest('hello'))))
handlers.on_entity_spawned{tick=1,spawner=nest}
-- The empty scout stock keeps the clutch price in reserve (ruling R64); the scout pays the credit above it.
storage.fed_director.recon_credits=3
step(630)
assert(storage.fed_campaign_orders[1].selected:find('^scout:') and not latest('observe','operation'),
  'no scout left on its own, or a model was asked for it')
local trip=assert(storage.fed_combat.missions[group.unique_id])
local field=trip.destination
local miner=radar(401,field.x)
miner.name,miner.type,miner.position='electric-mining-drill','mining-drill',{x=field.x,y=field.y}
miner.status=defines.entity_status.working
local scan=surface.find_entities_filtered
surface.find_entities_filtered=function(q)
  if type(q.type)=='table' and q.position and q.position.x==field.x and q.position.y==field.y then
    for _,kind in ipairs(q.type) do if kind=='mining-drill' then return {miner} end end
  end
  return scan(q)
end
trip.scout.position={x=field.x,y=field.y}
handlers.on_entity_damaged{cause=trip.scout,entity=miner,tick=645,final_damage_amount=2,final_health=248}
step(660)
local book=require('field.bases').book(storage.fed_combat,storage.fed_combat.nests[1].nest)
assert(#book.cards==0 and not storage.fed_combat.nests[1].contacts,'scout report delivered without returning')
trip.scout.position={x=0,y=0}
step(675)
assert(#book.cards==1 and book.cards[1].id==401)
assert(iface.status().active_fronts==0 and iface.status().units_committed==0,'a scout was booked as a front')
assert(storage.fed_director.recon_credits==2 and iface.status().funnel.recon_launched==1,'the scout did not pay a recon credit')
local status=iface.status()
assert(status.recon_credits==2 and status.recon_cap>0 and status.recon_limit>0 and status.active_recon==0
  and type(status.scent_origins)=='number','the status lacks the reconnaissance ledger')
assert(latest('episode').outcome=='success')
assert(iface.status().recent_decisions and #iface.status().recent_decisions>0,'no action history for support')
print('PASS paid scout through the normal planner, physical homecoming and support history')

-- Without a host the colonies do the same (spec 5.9.3): a scout leaves and an attack on a
-- nest is answered.
do
  local saved=settings.global['fed-difficulty'].value
  settings.global['fed-difficulty'].value='hard'
  for _,u in ipairs(units) do u.commandable.parent_group=nil end
  group=nil
  setup()
  step(1)
  handlers.on_entity_spawned{tick=1,spawner=nest}
  storage.fed_director.recon_credits=3
  step(630)
  assert(iface.status().status=='waiting','the scene has a host')
  assert(group and storage.fed_combat.missions[group.unique_id].spec.kind=='scout' and iface.status().active_recon==1,
    'no scout left without a host')
  local scout=group
  attacker.valid=true
  strike(631,191) strike(640,182)
  step(690)
  assert(group~=scout and group.command.target==attacker and iface.status().operation_count==1,
    'no defense left without a host')
  attacker.valid=false
  settings.global['fed-difficulty'].value=saved
end
print('PASS without a host a scout leaves and an attacked nest is defended')

-- A front the ledger refuses to book after its launch keeps running: the
-- refusal is counted by the front's class, and a booked front is not.
do
  local planner,budget,session=require('campaign.operation_planner'),require('campaign.wave_budget'),require('inference.map_session')
  local launch,book,booked=planner.launch,budget.book,session.booked
  local accept=false
  planner.launch=function() return 'front:refused',3,'front' end
  budget.book=function() return accept end
  session.booked=function() end
  step(game.tick+60)
  local funnel=iface.status().funnel
  assert(funnel.bookings_refused==1 and funnel.by_kind.bookings_refused.front==1,'a refused front booking was not counted')
  accept=true
  step(game.tick+60)
  assert(iface.status().funnel.bookings_refused==1,'a booked front was counted as refused')
  planner.launch,budget.book,session.booked=launch,book,booked
end
print('PASS a front booking refused after launch is counted by its class')

-- A base id is never issued twice, also when reference mode began a new registry:
-- other stores keep the ids.
do
  setup()
  handlers.on_entity_spawned{tick=1,spawner=nest}
  local bases=require('field.bases')
  local first=bases.of(storage.fed_combat,nest).id
  for _,on in ipairs{true,false} do
    settings.global['fed-reference-mode'].value=on
    handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  end
  handlers.on_entity_spawned{tick=1,spawner=nest}
  assert(bases.of(storage.fed_combat,nest).id>first,'the id of a base was issued again')
end
print('PASS a base id is issued once')

-- Commanded waves through the real event wiring: the wave layer answers a
-- wave's completion before the party retry, and reference mode (in the
-- setting event) or peaceful mode (at the next 15-tick slot) dissolves every
-- wave in place.
do
  local waves=require('campaign.waves')
  prototypes.mod_data={}
  script.register_on_object_destroyed=function(object) return object.unique_id end
  defines.behavior_result={fail=1,success=2,deleted=3}
  setup()
  local function wave(id)
    local g={unique_id=id,valid=true,members={units[1]},position={x=0,y=0}}
    g.set_command=function(c) g.command=c end
    g.destroy=function() g.valid,g.command=false,nil end
    local w=waves.register(g,nil,game.tick)
    w.steps={{type='go_to',destination={x=-40,y=0},radius=8,distraction='none'},
      {type='go_to',destination={x=-90,y=0},radius=8,distraction='none'}}
    waves.advance(w,game.tick)
    return w,g
  end
  local w,g=wave(901)
  g.command=nil
  handlers.on_ai_command_completed{unit_number=901,result=defines.behavior_result.success,tick=game.tick,was_distracted=false}
  assert(w.step==2 and g.command.destination.x==-90,'a wave completion was not answered in its event')
  assert(iface.status().waves.commanded==1,'the status lacks the commanded waves')
  settings.global['fed-reference-mode'].value=true
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  assert(not g.valid and iface.status().waves.released.reference==1,'reference mode left a wave commanded')
  settings.global['fed-reference-mode'].value=false
  handlers.on_runtime_mod_setting_changed{setting='fed-reference-mode',player_index=1}
  w,g=wave(902)
  surface.peaceful_mode=true
  step(game.tick+15-game.tick%15)
  assert(not g.valid and iface.status().waves.released.peaceful==1,'peaceful mode left a wave commanded')
  surface.peaceful_mode=false
end
print('PASS commanded waves are answered in their completion event and dissolved by reference or peaceful mode')

-- The budget's pause reaches the Director clutches through the real 15-tick
-- wiring: in every phase 0 the cycle knows whether the budget holds to defense
-- (the grace period).
do
  setup()
  local cycle=require('campaign.wave_cycle')
  local update,paused=cycle.update,{}
  cycle.update=function(s,tick,rules)
    paused[#paused+1]=tick..' '..tostring(rules.defense_only)
    return update(s,tick,rules)
  end
  assert(storage.fed_director.grace_until>120)
  step(75)
  step(120)
  storage.fed_director.grace_until=game.tick
  step(180)
  cycle.update=update
  local got=table.concat(paused,', ')
  assert(got=='60 true, 120 true, 180 false','the cycle ran at '..got)
end
print('PASS the budget pause reaches the clutches through the real wiring')

-- The bank earns the same with the host on, off, or with a base waiting for it
-- (ruling T37-8), here at a nest in the factory's pollution.
do
  local ground=require('field.open_ground')
  local pollution,leaves=surface.get_pollution,ground.leaves
  surface.get_pollution,ground.leaves=function() return 100 end,function() return true end
  local function earned(case)
    setup()
    require('campaign.wave_budget').cap=function() return 100000 end
    local director=storage.fed_director
    director.credits,director.grace_until=0,100000
    handlers.on_entity_spawned{tick=0,spawner=nest}
    step(1)
    local host=case=='host' and ready(prove(latest('hello')))
    if case=='waiting' then
      local base=require('field.bases').of(storage.fed_combat,nest)
      storage.fed_cycle={bases={[base.id]={waits=0,owed={buyer=1,from={x=0,y=0},last=0,tick=0}}},bought=0,alone=0,ended={},outcomes={}}
    end
    for tick=300,18300,300 do
      if host then
        deliver(host)
        host.world=host.worldId
      end
      step(tick)
    end
    assert((storage.fed_link.roles~=nil)==(case=='host'),'the host is not as the case wants it')
    return director.credits
  end
  local off=earned('off')
  assert(off>0,'the bank earned nothing without a host')
  for _,case in ipairs{'host','waiting'} do
    local got=earned(case)
    assert(got==off,string.format('%s: the bank earned %d instead of %d',case,got,off))
  end
  surface.get_pollution,ground.leaves=pollution,leaves
end
print('PASS the bank earns the same with the host on, off and with a base waiting')

-- The pause after a heavy attack (5.2.11) through the real damage event: the
-- buildings hit by the units of a wave that the Director bought, its support
-- group included, hold the budget to defense until the rest is over. A native
-- unit starts no pause, however hard it hits, with bought units in its wave or
-- without, and neither do hits that are no attack: a defender on the attacker at
-- its nest, and a wave on a unit, a character or its own side.
do
  local waves=require('campaign.waves')
  local budget=require('campaign.wave_budget')
  local map_rules=require('campaign.map_rules')
  setup()
  storage.fed_director.grace_until=0
  local function group_of(id,unit)
    local g={unique_id=id,valid=true,members={unit},position={x=20,y=0},surface=surface,force=enemy,state=3}
    g.set_command=function(c) g.command=c end
    g.destroy=function() g.valid,g.command=false,nil end
    unit.commandable.parent_group=g
    return g
  end
  local w=waves.register(group_of(905,units[1]),nil,0)
  storage.fed_waves.groups[906]=w.id
  group_of(906,units[2])
  w.members[units[2].unit_number]=true
  local function paused(tick) return budget.wave_rules(storage.fed_director,budget.rules(map_rules.get()),tick).defense_only end
  local function building(kind,force)
    return {unit_number=991,valid=true,type=kind,name=kind,health=0,max_health=300,destructible=true,position={x=22,y=0},
      surface=surface,force=force or player.force}
  end
  -- Three hits more than a second apart, the last one lethal.
  local function strikes(cause,target,from)
    for i=0,2 do
      handlers.on_entity_damaged{tick=from+100*i,entity=target,cause=cause,final_damage_amount=5,
        original_damage_amount=5,final_health=i==2 and 0 or 250}
    end
    return paused(from+201)
  end
  assert(not strikes(units[1],building('wall'),1000),'a wave of native units started the pause')
  -- The Director bought all but one unit of the wave, and the defenders.
  local native={unit_number=992,valid=true,type='unit',name='small-biter',position={x=20,y=0},surface=surface,force=enemy,
    commandable={parent_group=w.group}}
  w.members[992]=true
  w.group.members[2]=native
  local brood=storage.fed_brood
  storage.fed_brood={stock={}}
  for i=1,4 do storage.fed_brood.stock[units[i].unit_number]={unit=units[i],origin=nest.unit_number} end
  assert(not strikes(native,building('wall'),1500),'a native unit beside bought ones started the pause')
  assert(not strikes(units[1],building('character'),2000),'a wave started the pause on a character')
  assert(not strikes(units[1],building('turret',enemy),3000),'a wave started the pause on its own side')
  assert(not strikes(units[3],building('wall'),4000),'a unit of no wave started the pause')
  assert(not strikes(nil,building('wall'),5000),'a hit without a cause started the pause')
  assert(strikes(units[1],building('wall'),6000),'a bought unit of a wave started no pause')
  local rest=180+budget.rules(map_rules.get()).recovery_ticks
  assert(storage.fed_director.peak_tick==6200 and paused(6200+rest-1) and not paused(6200+rest),'the pause did not end with its rest')
  assert(strikes(units[2],building('mining-drill'),20000),'a bought unit of a support group started no pause')
  -- A defender hits the attacker at its nest it was sent at.
  local s,attacker=storage.fed_combat or require('field.engagements').state(),building('character')
  local guard=units[4]
  local g=group_of(907,guard)
  g.is_script_driven=true
  s.operations[907]={id=907,group=g,kind='defend',nest=nest,target_id=attacker.unit_number,objective_id=attacker.unit_number,
    recruits={[guard.unit_number]=true},hits=0,damage=0,model=true}
  g.command={type=defines.command.attack,target=attacker}
  assert(not strikes(guard,attacker,40000) and s.operations[907].hits==3,'a nest defense started the pause')
  s.operations[907]=nil
  storage.fed_brood=brood
  for i=1,4 do units[i].commandable.parent_group=nil end
  waves.dissolve_all('disabled')
end
print('PASS hits of bought units in a wave pause the budget, those of native units and nest defenders do not')

-- The front watch looks at the commanded waves and their support groups as at every
-- other party, 16 waves at a time: each has its turn well within the 1,800 ticks a
-- contact lasts, also with the 256 waves there may be.
do
  local waves,watch=require('campaign.waves'),require('interface.front_watch')
  local poll,decide,field,look=waves.poll,waves.decide,waves.field,watch.tick
  setup()
  waves.poll=function() return 0,0 end
  waves.decide,waves.field=function() end,function() return {breach=0,follow=0} end
  local calls={}
  watch.tick=function(tick,groups,enabled)
    local seen={}
    for _,g in ipairs(groups) do seen[#seen+1]=g.unique_id end
    calls[#calls+1]={tick=tick,seen=seen,enabled=enabled}
  end
  local records=waves.state().records
  for id=1300,1301 do records[id]={id=id,group={unique_id=id}} end
  records[1300].support={id=1400,group={unique_id=1400}}
  step(15)
  assert(table.concat(calls[1].seen,' ')=='1300 1400 1301' and calls[1].enabled,
    'the front watch saw '..table.concat(calls[1].seen,' '))
  for id=1001,1254 do records[id]={id=id,group={unique_id=id}} end
  calls={}
  step(1800)
  local last,longest={},0
  for _,call in ipairs(calls) do
    assert(#call.seen<=17,#call.seen..' groups of waves in one look')
    for _,id in ipairs(call.seen) do
      longest=math.max(longest,call.tick-(last[id] or 15))
      last[id]=call.tick
    end
  end
  for id in pairs(records) do assert(last[id],'the front watch never saw wave '..id) end
  assert(last[1400] and longest<=960,'a wave was out of sight for '..longest..' ticks')
  waves.poll,waves.decide,waves.field,watch.tick=poll,decide,field,look
  storage.fed_waves=nil
end
print('PASS the front watch looks at every commanded wave in turns')

-- A breach reaches the wave layer through the real wiring (5.2.6): the death
-- event takes player turrets, walls and gates, a turret a wave member kills
-- is queued, and the field work of the next phase 3 gives the witness its move.
do
  local waves=require('campaign.waves')
  defines.command.attack_area=5
  setup()
  local types={}
  for _,row in ipairs(filters.on_entity_died) do types[row.type]=true end
  for _,kind in ipairs{'unit','unit-spawner','turret','ammo-turret','electric-turret','fluid-turret','wall','gate'} do
    assert(types[kind],'the death event does not take '..kind)
  end
  local g={unique_id=904,valid=true,members={units[1]},position={x=2,y=0},surface=surface,force=enemy,state=1}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid,g.command=false,nil end
  units[1].commandable.parent_group=g
  local w=waves.register(g,nil,0)
  w.phase,w.sent,w.dispatch_slots='dispatched',true,1
  w.steps={{type='attack_area',destination={x=20,y=0},radius=16,distraction='by_enemy'}}
  waves.advance(w,0)
  local gun={unit_number=990,valid=true,type='ammo-turret',name='gun-turret',position={x=20,y=0},surface=surface,force=player.force}
  handlers.on_entity_died{tick=game.tick,entity=gun,cause=units[1]}
  step(44)
  assert(w.phase=='dispatched','the breach was called outside phase 3')
  step(45)
  assert(w.phase=='breach' and g.command.type==defines.command.attack_area and g.command.destination.x==52,
    'the witness did not take its breach move through the real wiring')
  units[1].commandable.parent_group=nil
  waves.dissolve_all('disabled')
end
print('PASS a breach reaches the wave layer through the real wiring')

-- A configuration change retires 0.20 raids, savings and lead counts through
-- the real wiring, before anything else reads them.
do
  setup()
  local raid={unique_id=950,valid=true,is_script_driven=true,members={}}
  raid.destroy=function() raid.valid=false end
  local s=require('field.engagements').state()
  s.operations[950]={id=950,group=raid,kind='objective',recruits={}}
  storage.fed_director.booked[950]=6
  storage.fed_link.savings={points=9}
  storage.fed_funnel={leads_offered=2}
  configure()
  assert(not raid.valid and not s.operations[950] and not storage.fed_director.booked[950]
    and storage.fed_link.savings==nil and storage.fed_funnel.leads_offered==nil,'the configuration change kept a 0.20 raid')
end
print('PASS the configuration change retires 0.20 raids, savings and lead counts')
