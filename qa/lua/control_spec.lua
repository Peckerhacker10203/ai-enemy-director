-- Run with ordinary Lua from the repository root. Only engine services are simulated.
package.path = 'mod/?.lua;' .. package.path
local handlers, nth, init, configure = {}, {}, nil, nil
commands={add_command=function() end}
defines = {events=setmetatable({}, {__index=function(_, k) return k end}),
  entity_status={working=1},
  command={attack=1,go_to_location=2,wander=3},distraction={none=0}}
script = {on_init=function(f) init=f end, on_configuration_changed=function(f) configure=f end,
  on_event=function(e,f)
    for _,name in ipairs(type(e) == 'table' and e or {e}) do handlers[name]=f end
  end, on_nth_tick=function(n,f) nth[n]=f end}
local iface
remote = {add_interface=function(_,i) iface=i end}
table_size = function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local gui=dofile('qa/lua/gui_fixture.lua')
local buttons=gui(nil,{})
package.preload['mod-gui']=function() return {get_button_flow=function() return buttons end} end
settings={global={}}
data={extend=function(_,entries) for _,v in ipairs(entries) do settings.global[v.name]={value=v.default_value} end end}
dofile('mod/settings.lua')
local enemy = {get_friend=function() return false end,get_cease_fire=function() return false end}
local surface = {name='nauvis',index=1,get_random_chunk=function() end,peaceful_mode=false,
  get_tile=function() return {collides_with=function() return false end} end,
  find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}}}
local player = {index=1,valid=true,admin=true,force={index=1},gui={screen=gui(nil,{})}}
local mp = false
game={tick=0,forces={enemy=enemy,neutral={}},surfaces={nauvis=surface},is_multiplayer=function() return mp end,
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
local function choose(req,id)
  return {v=1,kind='choice',world=req.world,session=req.session,request=req.request,role=req.role,
    generation=req.generation,group=req.group,option=id}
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
surface.create_unit_group=function()
  group={unique_id=17,valid=true,is_script_driven=true,members={},surface=surface,force=enemy}
  group.add_member=function(u) u.commandable.parent_group=group group.members[#group.members+1]=u end
  group.set_command=function(c) group.command=c end
  group.destroy=function() group.valid=false end
  group.start_moving=function() end
  return group
end
handlers.on_entity_spawned{tick=1,spawner=nest}
step(600)
local req=assert(latest('observe','operation'),'normal wave never requested operational model')
assert(req.world=='world-abc' and req.expires>game.tick and not group and iface.status().credits==12)
local function find(req,fragment)
  for _,v in ipairs(req.options) do if v.id:find(fragment,1,true) then return v.id end end
  error('missing candidate '..fragment)
end
local selected=find(req,'102')
deliver(choose(req,'invalid'))
step(615)
assert(not group,'unknown choice recruited units')
deliver(choose(req,selected))
step(630)
assert(group and group.command.target==targets[2] and iface.status().credits==6,'d1 target/booking ignored')
deliver(choose(req,selected))
assert(iface.status().operation_count==1)
local car=radar(103,15)
car.type='car'
car.get_driver=function() return true end
cars={car}
step(645)
car.position={x=13,y=0}
step(660)
local tactic=assert(latest('observe','tactic'))
local intercept=find(tactic,'intercept')
car.position={x=19,y=0}
deliver(choose(tactic,intercept))
step(675)
assert(group.command.target==targets[2],'accepted escaping car')
car.position={x=14,y=0}
step(690)
local current=assert(latest('observe','tactic'))
assert(current.request~=tactic.request and find(current,'intercept'))
deliver(choose(current,find(current,'intercept')))
car.position={x=12,y=0}
step(705)
assert(group.command.target==car,'Laya choice did not change the actual group command')
car.position={x=18,y=0}
step(720)
assert(group.command.target==targets[2],'escaped contact was not released immediately')
handlers.on_entity_died{tick=game.tick,entity=units[2]}
handlers.on_entity_damaged{tick=game.tick,cause=units[1],entity=targets[2],final_damage_amount=7,final_health=243}
assert(iface.status().combat.paid_objective_hits==1,'confirmed paid hit missing from campaign ledger')
assert(iface.status().funnel.paid_objective_hits==1,'confirmed paid hit missing from the funnel')
assert(iface.status().funnel.by_kind.paid_objective_hits.objective==1,'a nest-visible raid hit did not count as objective')
targets[2].valid=false
step(750)
local ep=assert(latest('episode'),'missing observed group outcome')
assert(ep.parent=='root' and ep.world=='world-abc' and ep.outcome=='partial' and ep.summary:find('7'))
local mission=assert(storage.fed_campaign_orders[1])
assert(mission.order==req.request and mission.selected==selected and mission.group==tostring(group.unique_id))
assert(mission.recruits>0 and mission.finished==ep.tick and mission.outcome=='partial' and ep.mission=='raid')
assert(ep.summary:find('1 observed recruit deaths') and ep.summary:find('no confirmed kill'),'unsupported combat outcome')
assert(ep.summary:find('radar') and ep.summary:find('Interceptions 1'), 'missing objective and executed tactical evidence')
local checkpoint=ep.checkpoint
deliver{v=1,kind='ack',world=ep.world,session=ep.session,id=ep.id,checkpoint=ep.checkpoint}
picker.selected_index=2
handlers.on_gui_selection_state_changed{player_index=1,element=picker}
assert(settings.global['fed-brain-profile'].value=='default','GUI failed to select host profile')
handlers.on_runtime_mod_setting_changed{setting='fed-brain-profile'}
step(751)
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
step(752)
local reloaded=latest('hello')
assert(reloaded.open and reloaded.boot~=reopened.boot and reloaded.checkpoint==checkpoint)
deliver(second)
assert(iface.status().status=='waiting')
game.simulation={}
local prior=#wire
step(1005)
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
settings.global['fed-brain-images'].value=true
targets[2].valid=true
cars={}
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
setup()
step(1)
deliver(ready(prove(latest('hello'))))
handlers.on_entity_spawned{tick=1,spawner=nest}
step(600)
local plan=assert(latest('observe','plan'),'configured strategist never requested')
assert(plan.expires-plan.tick>=1800,'slow strategy endpoint has no time budget')
local focus
for _,candidate in ipairs(plan.options) do
  if candidate.id:match('^focus:') then focus=candidate.id break end
end
assert(focus,'no observed target offered to strategist')
assert(plan.grid and plan.grid[3]:find('T') and plan.grid[1]=='?????')
-- Accept a plan after Liquid already received its ordinary two-target menu.
local function reset_strategy()
  targets[1].valid,targets[2].valid=true,true
  for _,u in ipairs(units) do u.commandable.parent_group=nil end
  group=nil
  setup()
  step(1)
  deliver(ready(prove(latest('hello'))))
  handlers.on_entity_spawned{tick=1,spawner=nest}
  step(600)
  return assert(latest('observe','plan'))
end
do
  step(645)
  local old=latest('observe','operation')
  deliver(choose(old,find(old,'101')))
  deliver(choose(plan,'focus:102'))
  step(660)
  assert(not group,'superseded opposing raid left while the selected focus was legal')
  step(720)
  local restricted=latest('observe','operation')
  assert(find(restricted,'102') and find(restricted,'wait'))
  for _,v in ipairs(restricted.options) do assert(not v.id:match('^raid:%d+:101$'),'opposing raid survived focus') end
  targets[2].valid=false
  deliver(ready(latest('hello')))
  step(960)
  assert(find(latest('observe','operation'),'101'),'focus on a destroyed target blocked a different real target')
  plan=reset_strategy()
  deliver(choose(plan,'focus:102'))
  step(615)
  for tick=675,1515,60 do deliver(ready(latest('hello')));step(tick) end
  assert(find(latest('observe','operation'),'101'),'expired focus still constrained operations')
  plan=reset_strategy()
end
targets[2].valid=false
deliver(choose(plan,'reserve'))
step(615)
local strategic=assert(latest('observe','operation'))
for _,v in ipairs(strategic.options) do assert(not v.id:find('102',1,true),'destroyed target passed to d1 after strategic delay') end
targets[2].valid=true
assert(strategic.state:find('reserve',1,true),'strategic intent missing from this wave decision')
storage.fed_director.credits=0
deliver(choose(strategic,find(strategic,'101')))
step(630)
assert(not group and iface.status().operation_count==0,'stale budget accepted')
assert(storage.fed_link.plan.reserve_floor==6 and storage.fed_link.plan.enforced_until==1215)
storage.fed_director.credits=8
step(660)
local follow=latest('observe','operation')
assert(follow.request~=strategic.request)
deliver(choose(follow,find(follow,'101')))
step(675)
assert(group and iface.status().credits==6 and #group.members==2,'paid group broke the reserve floor')
group.valid=false
step(690)
local failed=assert(latest('episode'))
assert(failed.outcome=='failure' and failed.summary:find('0 observed objective hits'))
-- Nightmare may spend a short leg on a second visible radar. Removing the
-- rule or ending the leg immediately removes it from the current action mask.
local op={model=true,kind='objective',objective=targets[1],objective_id=101,origin=nest.position,
  destination=targets[1].position,started=600,retry_intercept=0,samples={}}
local orders=require('field.squad_orders')
local rules=require('campaign.wave_budget').rules{difficulty='nightmare',feints=true}
local possible=orders.candidates(op,units[1],690,rules)
assert(find({options=possible},'feint/102'))
op.phase,op.since='feint',690
local expired=orders.candidates(op,units[1],795,rules)
for _,v in ipairs(expired) do assert(v.phase~='feint','bounded feint did not end') end
op.phase,op.feint_done='objective',false
rules.feint=false
for _,v in ipairs(orders.candidates(op,units[1],810,rules)) do assert(v.phase~='feint') end
print('PASS normal mod lifecycle, operational recruitment, tactical revalidation, memory and host addressing')

-- Follow a Liquid-selected scout through the actual callbacks, including
-- the combat damage callback, with no optional strategy endpoint.
settings.global['fed-brain-profile'].value='off'
for _,u in ipairs(units) do u.commandable.parent_group=nil end
group=nil
setup()
step(1)
deliver(ready(prove(latest('hello'))))
handlers.on_entity_spawned{tick=1,spawner=nest}
-- The empty scout stock keeps the clutch price in reserve (ruling R64); the scout pays the credit above it.
storage.fed_director.recon_credits=3
step(600)
local survey=latest('observe','operation')
deliver(choose(survey,find(survey,'scout:')))
step(615)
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
handlers.on_entity_damaged{cause=trip.scout,entity=miner,tick=615,final_damage_amount=2,final_health=248}
step(630)
local book=require('field.bases').book(storage.fed_combat,storage.fed_combat.nests[1].nest)
assert(#book.cards==0 and not storage.fed_combat.nests[1].contacts,'scout report delivered without returning')
trip.scout.position={x=0,y=0}
step(645)
assert(#book.cards==1 and book.cards[1].id==401)
assert(iface.status().active_fronts==0 and iface.status().units_committed==0,'a scout was booked as a front')
assert(storage.fed_director.recon_credits==2 and iface.status().funnel.recon_launched==1,'the scout did not pay a recon credit')
local status=iface.status()
assert(status.recon_credits==2 and status.recon_cap>0 and status.recon_limit>0 and status.active_recon==0
  and type(status.scent_origins)=='number','the status lacks the reconnaissance ledger')
assert(latest('episode').outcome=='success')
assert(iface.status().recent_decisions and #iface.status().recent_decisions>0,'no action history for support')
print('PASS paid scout through the normal planner, physical homecoming and support history')

-- A front the ledger refuses to book after its launch keeps running: the
-- refusal is counted by the front's class, and a booked front is not.
do
  local planner,budget,session=require('campaign.operation_planner'),require('campaign.wave_budget'),require('inference.map_session')
  local plan,book,booked=planner.model_operation,budget.book,session.booked
  local accept=false
  planner.model_operation=function() return 'front:refused',3,'front' end
  budget.book=function() return accept end
  session.booked=function() end
  step(game.tick+15-game.tick%15)
  local funnel=iface.status().funnel
  assert(funnel.bookings_refused==1 and funnel.by_kind.bookings_refused.front==1,'a refused front booking was not counted')
  accept=true
  step(game.tick+15)
  assert(iface.status().funnel.bookings_refused==1,'a booked front was counted as refused')
  planner.model_operation,budget.book,session.booked=plan,book,booked
end
print('PASS a front booking refused after launch is counted by its class')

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
    local g={unique_id=id,valid=true,members={units[1]}}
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

-- The budget's pause reaches the wave layer through the real 15-tick wiring:
-- a lone Director clutch past its hold deadline holds while the budget holds
-- to defense (the grace period) and goes at the first minute after it.
do
  local waves=require('campaign.waves')
  defines.command.stop=9
  defines.group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}
  setup()
  local g={unique_id=903,valid=true,members={units[1]},position={x=2,y=0},surface=surface,force=enemy,
    state=1}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid,g.command=false,nil end
  local w=waves.register(g,nil,0)
  w.phase,w.hold_deadline,w.clutch='holding',0,0
  w.steps={{type='stop',ticks=600,distraction='none'},{type='go_to',destination={x=-90,y=0},radius=8,distraction='none'}}
  waves.advance(w,0)
  assert(storage.fed_director.grace_until>120)
  step(120)
  assert(w.phase=='holding' and g.command.type==defines.command.stop,'a lone clutch went alone in the grace period')
  storage.fed_director.grace_until=game.tick
  step(180)
  assert(w.phase=='dispatched' and g.command.destination.x==-90 and iface.status().waves.cycle.alone==1,
    'the lone clutch did not go after the pause')
  waves.dissolve_all('disabled')
end
print('PASS the budget pause holds a lone clutch through the real wiring')
