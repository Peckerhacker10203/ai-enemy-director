-- The four work phases (spec 5.9.1): the Director's 60-tick work spread over
-- the 15-tick slots by the tick alone, the polls that keep every slot, the
-- declared work counts, and the phase profiler, which no decision reads.
-- Only engine services are simulated; control.lua wires the real modules.
package.path='mod/?.lua;'..package.path
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local nth,init,iface,logged,profilers={},nil,nil,{},0
commands={add_command=function() end}
defines={events=setmetatable({},{__index=function(_,k) return k end}),entity_status={working=1},
  command={attack=1,go_to_location=2,wander=3,compound=4,attack_area=5,stop=9},
  distraction={none=0,by_enemy=1,by_damage=3},compound_command={return_last=2},
  behavior_result={fail=1,success=2,deleted=3},
  group_state={gathering=0,moving=1,attacking_distraction=2,attacking_target=3,finished=4}}
script={active_mods={base='2.1.25'},on_init=function(f) init=f end,on_configuration_changed=function() end,
  on_event=function() end,on_nth_tick=function(n,f) nth[n]=f end,
  register_on_object_destroyed=function(object) return object.unique_id end}
remote={add_interface=function(_,i) iface=i end}
package.preload['mod-gui']=function() return {} end
settings={global={}}
data={extend=function(_,rows) for _,row in ipairs(rows) do settings.global[row.name]={value=row.default_value} end end}
dofile('mod/settings.lua')
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}}},mod_data={}}
helpers={table_to_json=function() return '' end,json_to_table=function() end,send_udp=function() end,recv_udp=function() end,
  create_profiler=function()
    profilers=profilers+1
    return {running=true,stop=function() end,tell=function() return 'Duration: '..profilers..'ms' end}
  end}
log=function(line) logged[#logged+1]=line end
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end,
  get_evolution_factor=function() return 0.2 end}
local chunks
local surface={name='nauvis',index=1,peaceful_mode=false,get_tile=function() return {collides_with=function() return false end} end,
  find_non_colliding_position=function(_,p) return {x=p.x,y=p.y} end,find_entities_filtered=function() return {} end,
  get_pollution=function() return 0 end,is_chunk_generated=function() return true end}
surface.get_random_chunk=function() if chunks then chunks[#chunks+1]=game.tick end end

-- Control is loaded into fresh modules; a save's storage may stay.
local function load_control()
  for name in pairs(package.loaded) do
    if name:find('^campaign%.') or name:find('^field%.') or name:find('^interface%.') or name:find('^inference%.')
        or name:find('^compat%.') then package.loaded[name]=nil end
  end
  dofile('mod/control.lua')
end
local function boot(reference)
  settings.global['fed-reference-mode']={value=reference or false}
  storage,chunks={},nil
  game={tick=0,forces={enemy=enemy,neutral={is_chunk_visible=function() return false end}},surfaces={nauvis=surface},connected_players={},
    map_settings={unit_group={max_unit_group_size=200,min_group_radius=5,max_group_radius=30}},
    get_player=function() end,is_multiplayer=function() return false end}
  load_control()
  init()
  if not reference then storage.fed_link.roles={tactic='ready',operation='ready'} end
end
local function run(to)
  for tick=game.tick+1,to do
    game.tick=tick
    if tick%15==0 then nth[15]{tick=tick} end
  end
end
-- Records the ticks at which the module's function is called.
local function record(calls,label,module,name)
  local own=require(module)
  local real=own[name]
  calls[label]={}
  own[name]=function(...)
    calls[label][#calls[label]+1]=game.tick
    return real(...)
  end
end
local function at(phase)
  local ticks={}
  for tick=15,240,15 do
    if phase==nil or math.floor(tick/15)%4==phase then ticks[#ticks+1]=tick end
  end
  return table.concat(ticks,' ')
end
local function nest(id,x)
  return {unit_number=id,valid=true,name='biter-spawner',type='unit-spawner',active=true,health=350,max_health=350,
    surface=surface,position={x=x,y=0},force=enemy}
end
local function wave(id,x)
  local waves=require('campaign.waves')
  local g={unique_id=id,valid=true,position={x=x,y=0},surface=surface,force=enemy,state=defines.group_state.moving}
  local u={unit_number=id*10,valid=true,type='unit',name='small-biter',position={x=x,y=0},surface=surface,force=enemy,health=15,
    prototype={speed=0.2,vision_distance=30},commandable={parent_group=g}}
  g.members={u}
  g.set_command=function(c) g.command=c end
  g.destroy=function() g.valid,g.command=false,nil end
  local w=waves.register(g,nil,game.tick)
  w.steps={{type='go_to',destination={x=x-400,y=0},radius=8,distraction='none'}}
  waves.advance(w,game.tick)
  return w,g
end

do
  local work=require('campaign.work_phases')
  storage=nil
  for tick=0,239 do
    assert(work.phase(tick)==math.floor(tick/15)%4,'the phase of tick '..tick..' is '..tostring(work.phase(tick)))
  end
  print('PASS the phase depends only on the tick')
end

do
  local work=require('campaign.work_phases')
  storage={}
  local keys={'nests_observed','waves_polled','breach_entries','follow_steps'}
  local function is(a,b,c,d)
    local status=work.status()
    assert(table_size(status)==4,'the work status holds other counts')
    for i,n in ipairs{a,b,c,d} do assert(status[keys[i]]==n,keys[i]..' is '..tostring(status[keys[i]])..', not '..n) end
  end
  is(0,0,0,0)
  assert(next(storage)==nil,'reading the counts wrote to the save')
  work.count('nests_observed',8) work.count('nests_observed',3)
  work.count('waves_polled',4) work.count('breach_entries',1) work.count('follow_steps',0)
  is(11,4,1,0)
  assert(not pcall(work.count,'anything',1),'an undeclared count was stored')
  for _=1,1000 do work.count('follow_steps',2) end
  is(11,4,1,2000)
  work.status().waves_polled=99
  is(11,4,1,2000)
  print('PASS the declared work counts add up, and the store holds nothing else')
end

-- Every periodic system over 240 ticks, through the real wiring.
do
  boot()
  local calls={}
  for label,row in pairs{poll={'campaign.waves','poll'},switch={'campaign.waves','switch'},decide={'campaign.waves','decide'},
      field={'campaign.waves','field'},call={'campaign.waves','call'},brood={'campaign.brood','update'},cycle={'campaign.wave_cycle','update'},
      watch={'interface.front_watch','tick'},
      engagements={'field.engagements','update'},missions={'field.missions','update'},
      colonies={'campaign.colonies','update'},planner={'campaign.operation_planner','launch'},
      industry={'field.origin_reports','inspect'}} do record(calls,label,row[1],row[2]) end
  local order={}
  for _,row in ipairs{{'campaign.waves','poll','poll'},{'campaign.waves','decide','decide'},{'campaign.waves','field','field'},
      {'campaign.brood','update','brood'},{'campaign.wave_cycle','update','cycle'}} do
    local own=require(row[1])
    local real=own[row[2]]
    own[row[2]]=function(...) order[#order+1]=row[3] return real(...) end
  end
  local s=require('field.engagements').state()
  require('field.engagements').on_spawned{spawner=nest(1,0),tick=0}
  s.watch_nests={[1]=0}
  -- The map's own pacing settings are followed while they are lent or given back.
  storage.fed_native_map_pacing=true
  require('campaign.native_economy').sync=function() end
  record(calls,'pacing','campaign.native_economy','sync')
  chunks={}
  run(240)
  local function ran(label,phase)
    local got=table.concat(calls[label],' ')
    assert(got==at(phase),label..' ran at '..got..', not at '..at(phase))
  end
  ran('brood',0) ran('cycle',0) ran('pacing',0)
  ran('watch',1) ran('industry',1)
  assert(table.concat(chunks,' ')==at(1),'the look for unknown nests ran at '..table.concat(chunks,' '))
  ran('decide',2) ran('planner',2)
  ran('field',3)
  assert(table.concat(calls.call,' ')==table.concat({15,30,60,75,90,120,135,150,180,195,210,240},' '),'the calls of a breach ran at '..table.concat(calls.call,' '))
  for _,label in ipairs{'switch','poll','engagements','missions','colonies'} do ran(label) end
  -- In one slot the poll comes before the work that reads the waves, and the
  -- brood's eggs hatch before the clutches form their waves.
  local sequence=table.concat(order,' ',1,8)
  assert(sequence=='poll poll decide poll field poll brood cycle','the order of the first four slots is '..sequence)
  print('PASS over 240 ticks each phase works on its own slots, and the polls on every slot')
end

-- Reference play: no wave, no reconnaissance, one defense decision per cycle.
do
  boot(true)
  local calls={}
  record(calls,'watch','interface.front_watch','tick')
  record(calls,'offer','campaign.wave_budget','offer')
  record(calls,'poll','campaign.waves','poll')
  storage.fed_link.roles={tactic='ready',operation='ready'}
  run(240)
  assert(table.concat(calls.watch,' ')==at(1),'the front watch of reference play ran at '..table.concat(calls.watch,' '))
  assert(table.concat(calls.offer,' ')==at(2),'the defenses of reference play were decided at '..table.concat(calls.offer,' '))
  assert(#calls.poll==0,'reference play polled waves')
  print('PASS reference play watches in phase 1 and decides its defenses in phase 2')
end

-- Nests: eight of the registry every slot, so 96 are each looked at within
-- 180 ticks; in phase 1 the watched fronts too, at most 32 at a time, and the
-- fronts left out come next: shed by count, never by time.
do
  boot()
  local s=require('field.engagements').state()
  local combat,intel=require('field.engagements'),require('field.intelligence')
  for i=1,96 do combat.on_spawned{spawner=nest(i,i*200),tick=0} end
  assert(#s.nests==96,'the registry holds '..#s.nests..' nests')
  local looks
  intel.observe=function(_,n) looks[#looks+1]=n.unit_number end
  local seen=0
  local function slot()
    looks={}
    run(game.tick+15)
    seen=seen+#looks
    assert(iface.status().work.nests_observed==seen,'the nests observed were not counted')
    return looks
  end
  local met={}
  for tick=15,180,15 do
    local list=slot()
    assert(#list==8,#list..' quiet nests were looked at in the slot of tick '..tick)
    for _,id in ipairs(list) do met[id]=true end
  end
  assert(table_size(met)==96,'a quiet nest waited longer than 180 ticks')
  -- Twenty fronts are all looked at in every phase 1, by unit number.
  s.watch_nests={}
  for id=1,20 do s.watch_nests[id]=game.tick end
  for _=1,2 do
    local list=slot()
    assert(#list==28,#list..' looks with 20 fronts')
    for i=1,20 do assert(list[i]==i,'the fronts were not looked at by unit number') end
    for _=1,3 do assert(#slot()==8,'a front was looked at outside phase 1') end
  end
  -- Eighty fronts: 32 per phase 1, each once within three cycles.
  local front={}
  for id=1,80 do s.watch_nests[id]=game.tick end
  for _=1,3 do
    local list=slot()
    assert(#list==40,#list..' looks with 80 fronts')
    for i=1,32 do front[list[i]]=true end
    for _=1,3 do assert(#slot()==8) end
  end
  assert(table_size(front)==80,'only '..table_size(front)..' of 80 fronts were looked at within three cycles')
  -- A front not confirmed for 600 ticks is watched no more, also when shed.
  run(game.tick+660)
  assert(next(s.watch_nests)==nil,'an old front stayed watched')
  print('PASS nests are observed by count: eight per slot, and at most 32 watched fronts in phase 1')
end

-- A front that stays is looked at within its fair turn, ceil(n / 32) cycles,
-- while another front comes and goes (the lowest or the highest unit number),
-- and also when the save is loaded in every cycle.
for _,row in ipairs{{from=2,to=65,guest=1},{from=1,to=64,guest=65},{from=1,to=64,guest=65,load=true}} do
  boot()
  for i=1,96 do require('field.engagements').on_spawned{spawner=nest(i,i*200),tick=0} end
  local looks
  -- The brood buys and hatches nothing here: only the looks are watched.
  local function listen()
    require('field.intelligence').observe=function(_,n) looks[#looks+1]=n.unit_number end
    require('campaign.brood').update=function() end
  end
  listen()
  local last={}
  for cycle=1,80 do
    if row.load then load_control() listen() end
    local fronts={}
    for id=row.from,row.to do fronts[id]=game.tick end
    if cycle%2==1 then fronts[row.guest]=game.tick end
    storage.fed_combat.watch_nests=fronts
    looks={}
    run(game.tick+15)
    assert(#looks==40,#looks..' looks in cycle '..cycle)
    for i=1,32 do last[looks[i]]=cycle end
    for id=row.from,row.to do
      local gap=cycle-(last[id] or 0)
      assert(gap<3,'front '..id..' waits for its look since '..gap..' cycles, while front '..row.guest..' comes and goes')
    end
    run(game.tick+45)
  end
end
do
  local work=require('campaign.work_phases')
  local ids,cursor,share={},0,nil
  for i=1,64 do ids[i]=i*10 end
  for cycle=1,4 do
    share,cursor=work.share(ids,32,cursor)
    for i=1,32 do
      assert(share[i]==((cycle-1)%2*32+i)*10,'the turn of cycle '..cycle..' does not go on after the last one')
    end
  end
end
print('PASS a front waits no longer than its turn while others come and go')

-- The field work of phase 3 returns its counts, and control records them.
do
  boot()
  local waves,breach=require('campaign.waves'),require('field.breach')
  local function field(tick)
    local done=waves.field(tick,{difficulty='medium'})
    return done.breach..' '..done.follow
  end
  assert(field(45)=='0 0','work was counted without any')
  -- An entry too old to call anyone is still one entry processed; a queue
  -- takes one entry per 60 ticks.
  local st=breach.state()
  for i=1,2 do
    st.queue[i]={id=i,position={x=0,y=0},tick=60,type='stone-wall',wave=0,turrets={},near={},waves=0,assigned={}}
  end
  assert(field(105)=='1 0' and st.queue[1].called==105,'a processed breach entry was not counted')
  assert(field(150)=='0 0','an entry was counted within 60 ticks of the last')
  assert(field(165)=='1 0' and field(225)=='0 0','the second entry was not counted once')
  -- Chains step 120 ticks after their last step.
  for i=1,3 do
    local w=wave(i,i*50)
    w.support={followed=i==3 and 200 or 100,failed=285,id=100+i,group={valid=true,unique_id=100+i,members={}}}
  end
  assert(field(285)=='0 2','the follow steps were not counted')
  assert(field(345)=='0 1')
  assert(storage.fed_work==nil,'the wave layer counts for itself')
  for _,w in pairs(storage.fed_waves.records) do w.support=nil end
  waves.poll=function() return 5,0 end
  waves.field=function() return {breach=1,follow=3} end
  run(60)
  local work=iface.status().work
  assert(work.waves_polled==20 and work.breach_entries==1 and work.follow_steps==3,
    string.format('four slots counted %d polled, %d entries, %d steps',work.waves_polled,work.breach_entries,work.follow_steps))
  print('PASS phase 3 counts its breach entries and follow steps, and every slot its polled waves')
end

-- While a chain's front attacks its focused turret the poll gives the support
-- group its follow step in every slot; those count as the steps of phase 3 do.
do
  boot()
  local waves,chain=require('campaign.waves'),require('campaign.wave_chain')
  local w,g=wave(1,50)
  local _,behind=wave(2,40)
  waves.state().records[2]=nil
  waves.state().groups[2]=1
  w.members[20]=true
  w.support={id=2,group=behind,followed=0,failed=1000000,issued=behind.command.type}
  w.focus={id=7,name='gun-turret',position={x=60,y=0},surface=1,tick=0}
  -- A focused wave without a support group takes no follow step.
  local alone,single=wave(3,60)
  alone.focus={id=7,name='gun-turret',position={x=60,y=0},surface=1,tick=0}
  single.state=defines.group_state.attacking_target
  local turret={health=100000}
  require('field.seen_turret').find=function(id) return id==7 and turret or nil end
  chain.fires=function() return false end
  local steps=0
  local follow=chain.follow
  chain.follow=function(...) steps=steps+1 return follow(...) end
  local function over(ticks,polled)
    local before,given=iface.status().work,steps
    for _=15,ticks,15 do
      turret.health=turret.health-1
      run(game.tick+15)
    end
    local after=iface.status().work
    assert(after.waves_polled-before.waves_polled==polled,'the polled waves are not '..polled)
    assert(after.follow_steps-before.follow_steps==steps-given,
      string.format('%d follow steps were given, %d counted',steps-given,after.follow_steps-before.follow_steps))
    return steps-given
  end
  g.state=defines.group_state.attacking_target
  assert(over(480,64)==32,'a focused chain did not follow in every slot')
  g.state=defines.group_state.moving
  -- Phase 3 finds it due first at 645, then every 120 ticks.
  assert(over(480,64)==3,'a marching chain did not follow every 120 ticks')
  -- A focused turret that is gone ends the attack, with no follow step.
  alone.focus.id=8
  assert(over(15,2)==0 and not waves.state().records[3],'the wave without a turret went on')
  print('PASS the follow steps of the focus watch are counted with those of phase 3')
end

-- The status shows the questions, and the waves in a fight by the state of
-- their groups.
do
  boot()
  local questions=assert(iface.status().questions,'the status lacks the questions')
  assert(questions.asked.wave==0 and questions.defaulted.wave==0 and questions.latency)
  require('inference.map_session').tally('wave','asked')
  assert(iface.status().questions.asked.wave==1,'the status does not show the asked questions')
  local state=defines.group_state
  local function engaged() return iface.status().waves.engaged end
  local list={}
  for i,s in ipairs{state.attacking_target,state.attacking_distraction,state.moving,state.finished,state.gathering} do
    local w,g=wave(i,i*50)
    w.phase,g.state='dispatched',s
    list[i]=w
  end
  assert(engaged()==2,engaged()..' of 2 fighting waves are engaged')
  -- A front that walks while its support group fires is in the fight.
  list[3].support={id=103,group={valid=true,state=state.attacking_target}}
  assert(engaged()==3,'a wave whose support group fights is not engaged')
  list[3].support.group={valid=false}
  list[2].group.valid=false
  assert(engaged()==1,'a group that is gone fights on')
  -- A holding wave and a wave at a breach keep their own column.
  list[1].phase='holding'
  local status=iface.status().waves
  assert(status.engaged==0 and status.holding==1 and status.commanded==5)
  list[1].phase='breach'
  status=iface.status().waves
  assert(status.engaged==0 and status.breaches==1)
  print('PASS the status shows the questions and the engaged waves')
end

-- A stable text of a table: functions and stubs by type, keys in order.
local function text(v,seen)
  if type(v)~='table' then return type(v)=='function' and 'function' or type(v)..':'..tostring(v) end
  seen=seen or {}
  if seen[v] then return '*' end
  seen[v]=true
  local keys={}
  for k in pairs(v) do keys[#keys+1]=k end
  table.sort(keys,function(a,b)
    if type(a)~=type(b) then return type(a)<type(b) end
    return a<b
  end)
  local out={}
  for _,k in ipairs(keys) do out[#out+1]=tostring(k)..'='..text(v[k],seen) end
  seen[v]=nil
  return '{'..table.concat(out,',')..'}'
end
-- One game: nests, watched fronts, waves that hold, go and fight, and a
-- breach called while they do. Returns the save without the profiler's flag.
local function game_of(before)
  boot()
  local combat=require('field.engagements')
  for i=1,12 do combat.on_spawned{spawner=nest(i,i*200),tick=0} end
  combat.state().watch_nests={[3]=0,[7]=0}
  storage.fed_director.grace_until=0
  for i=1,6 do
    local w,g=wave(i,i*20)
    if i<=3 then
      w.phase,w.hold_deadline,w.hold_from='holding',60*i,nil
      w.steps={{type='stop',ticks=600,distraction='none'},{type='go_to',destination={x=-90,y=0},radius=8,distraction='none'}}
      require('campaign.waves').advance(w,0)
    else w.phase,w.sent,w.dispatch_slots,g.state='dispatched',true,1,defines.group_state.attacking_target end
    -- The breach does not call this one.
    if i==4 then w.redirected=0 end
  end
  require('field.breach').state().queue[1]={id=1,position={x=100,y=0},tick=0,type='stone-wall',wave=6,turrets={},near={},assigned={}}
  for tick=15,600,15 do
    if before then before(tick) end
    run(tick)
  end
  local flag=storage.fed_work.profiling
  storage.fed_work.profiling=nil
  return text(storage),flag
end

do
  logged={}
  local plain,off=game_of()
  assert(off==nil and #logged==0 and profilers==0,'the phases were measured unasked')
  assert(plain:find('phase=string:breach',1,true) and plain:find('phase=string:dispatched',1,true),
    'the game decided nothing: no wave went to the breach or left its staging point')
  local measured,on=game_of(function(tick) if tick==15 then iface.profile_phases(true) end end)
  assert(on==true and measured==plain,'the profiler changed a decision')
  assert(#logged==40 and profilers==40,#logged..' of 40 slots were logged')
  for i,line in ipairs(logged) do
    local tick=i*15
    assert(type(line)=='table' and line[1]=='' and line[3]==math.floor(tick/15)%4 and line[5]==tick and line[#line].tell,
      'the log line of tick '..tick..' lacks its phase, its tick or its time')
  end
  -- Switched on and off in the middle: only those slots are logged.
  logged={}
  local part,last=game_of(function(tick)
    if tick==300 then iface.profile_phases(true) elseif tick==360 then iface.profile_phases(false) end
  end)
  assert(last==nil and part==plain and #logged==4,#logged..' of 4 slots were logged between on and off')
  print('PASS the phase profiler logs one line per slot while on, and changes no decision')
end

-- A save loaded in the middle of a cycle goes on where it was: the phase
-- comes from the tick, and nothing lives outside the save.
do
  local whole=game_of()
  for _,stop in ipairs{60,75,90,105} do
    local loaded=game_of(function(tick) if tick==stop then load_control() end end)
    assert(loaded==whole,'a save loaded before tick '..stop..' went another way')
  end
  logged={}
  game_of(function(tick)
    if tick==15 then iface.profile_phases(true) elseif tick==75 then load_control() end
  end)
  assert(#logged==40,'the profiler flag was lost with the load')
  print('PASS a save loaded in the middle of a cycle goes on')
end
