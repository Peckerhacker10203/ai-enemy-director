-- The colony keeps a minimum scout stock from recon credits, whether or not past
-- experience is used. Liquid may breed scouts up to six; that option needs neither
-- a free front nor a recon slot and never takes the reconnaissance place.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local brood=require('campaign.brood')
local units=require('campaign.brood_units')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')
local groups=require('field.recruitment')
local kinds=require('campaign.mission_kinds')

local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end
local function size(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local function counted(key) local f=storage.fed_funnel return f and f[key] or 0 end

-- Nests stand 100 tiles apart on the x axis. A hatchery is crowded while its ground is.
local function world(difficulty,experience,nests,economy)
  local f=fixture()
  f.enemy.index=2
  f.enemy.get_evolution_factor=function() return 0 end
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  settings={global={['fed-experience']={value=experience}}}
  local w={f=f,crowded={},nests={}}
  -- Ground near a crowded nest (hatch spots lie in its spawning area) is full.
  f.map.find_non_colliding_position=function(_,p)
    for x in pairs(w.crowded) do if math.abs(p.x-x)<=10 then return end end
    return {x=p.x+3,y=p.y}
  end
  f.map.create_entity=function(q)
    local u=f.entity('unit',q.name,q.position.x,q.position.y,q.force)
    -- The scout prototype carries join_attacks=false (ruling R20); hatching sets no AI setting.
    u.ai_settings={join_attacks=not units.is_scout(q.name),allow_try_return_to_spawner=true}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    u.destroy=function() u.valid=false end
    return u
  end
  for i=1,nests or 1 do
    w.nests[i]=f.entity('unit-spawner','biter-spawner',(i-1)*100,0,f.enemy)
    combat.on_spawned{spawner=w.nests[i]}
  end
  w.options={brain='off',difficulty=difficulty,experience=experience,
    economy=economy or {start_credits=40,credit_cap=40,recruit_max=6}}
  w.rules=budget.rules(w.options)
  w.rules.model_missions=true
  w.account=budget.new(0,w.rules)
  storage.fed_director=w.account
  w.s=combat.state()
  -- In play the budget advances every 15 ticks. Here recon credits are set by
  -- hand, so each step starts the income period at its own tick.
  function w.step(tick,nest)
    game.tick=tick
    w.account.income_tick=tick
    brood.update(tick,w.rules,nest or w.nests[1])
  end
  return w
end

do
  for _,row in ipairs{{'easy',1},{'medium',2},{'hard',2},{'nightmare',3}} do
    equal(budget.rules{difficulty=row[1]}.scout_minimum,row[2],row[1]..' scout minimum')
  end
end
print('PASS scout minimum per difficulty')

-- Medium with no scouts and two recon credits starts one clutch and charges two.
do
  local w=world('medium',true,2)
  local nest,id=w.nests[1],w.nests[1].unit_number
  w.account.recon_credits=2
  w.step(60)
  local s=storage.fed_brood
  local job=s.scout_jobs[id]
  assert(job and job.remaining==2 and job.due==660,'Medium with no scouts and 2 recon credits did not start one clutch')
  equal(w.account.recon_credits,0,'the clutch did not charge 2 recon credits')
  equal(w.account.credits,40,'the clutch touched the main bank')
  equal(brood.status(nil,nil,60,true).queued,2,'the queued scouts are missing from the brood status')
  w.account.recon_credits=4
  w.step(120,w.nests[2])
  assert(size(s.scout_jobs)==1 and w.account.recon_credits==4,'queued scouts did not count toward the stock')
  w.step(660)
  local scouts=brood.scouts(nest)
  assert(#scouts==2 and scouts[1].unit_number<scouts[2].unit_number,'the clutch did not hatch two scouts in unit order')
  for _,u in ipairs(scouts) do
    assert(u.name=='fed-scout-biter-1','a hatched animal is no scout of the evolution')
    assert(units.standby(u,u.commandable.command),'a hatched scout does not wait at its nest')
  end
  assert(not s.scout_jobs[id],'the hatched clutch stayed queued')
  assert(s.stock_size==2 and s.local_count[id]==2,'scouts are not counted in the brood stock and per-nest count')
  assert(counted('scouts_hatched_auto')==2 and storage.fed_funnel.by_kind.scouts_hatched_auto.scout==2,
    'automatic hatching was not counted per scout')
  equal(counted('scouts_hatched_model'),0,'automatic hatching was counted as a model choice')
  w.step(720)
  assert(not next(s.scout_jobs) and w.account.recon_credits==4,'a full stock started another clutch')

  -- Engine model (LuaCommandable.add_member): a script may add any unit of the
  -- group's force. join_attacks only keeps the engine's own attack gathering away.
  local scout=brood.take_scout(nest)
  equal(scout,scouts[1],'the lowest-numbered waiting scout was not taken')
  local group,_,admitted=groups.form(nest,{scout},1)
  assert(group and admitted==1 and scout.commandable.parent_group==group,
    'groups.form did not admit a scout whose prototype has join_attacks=false')
  equal(brood.take_scout(nest),scouts[2],'a scout in a party was offered again')
  w.step(780)
  assert(not next(s.scout_jobs) and w.account.recon_credits==4,'a scout out with a party left the stock')

  -- A lost scout leaves the stock and is replaced.
  scout.valid=false
  w.step(840)
  assert(s.stock_size==1 and s.scout_jobs[id] and w.account.recon_credits==2,'a lost scout was not replaced')
  assert(#groups.free_units(nest)==0,'a waiting scout was offered to recruitment')
end
print('PASS a minimum stock hatches from recon credits, waits at the nest and joins script parties')

-- Without past experience manoeuvre research stops; the scout clutch keeps running.
do
  local w=world('medium',true,2)
  local nest,id=w.nests[1],w.nests[1].unit_number
  w.account.recon_credits=2
  w.step(60)
  local s=storage.fed_brood
  local other=w.nests[2]
  s.project={branch='stagger',action='research',due=5000,nest=other}
  w.rules.experience=false
  settings.global['fed-experience'].value=false
  w.step(120)
  assert(not s.project and s.failed==0,'manoeuvre research kept running without past experience')
  assert(s.scout_jobs[id],'the scout clutch stopped without past experience')
  w.step(660)
  equal(#brood.scouts(nest),2,'scouts did not hatch without past experience')

  w=world('medium',false)
  w.account.recon_credits=2
  w.step(60)
  assert(storage.fed_brood.scout_jobs[w.nests[1].unit_number] and w.account.recon_credits==0,
    'a colony without past experience did not start its scout stock')
end
print('PASS the scout stock ignores the experience setting')

-- A crowded hatchery keeps its clutch until expiry; it is charged once and refunds nothing.
do
  local w=world('medium',true)
  local nest,id=w.nests[1],w.nests[1].unit_number
  w.crowded[nest.position.x]=true
  w.account.recon_credits=2
  w.step(60)
  local s=storage.fed_brood
  local job=s.scout_jobs[id]
  assert(job and w.account.recon_credits==0,'the crowded nest did not start a paid clutch')
  w.account.recon_credits=2
  for tick=120,job.expires,60 do w.step(tick) end
  assert(s.scout_jobs[id]==job and job.remaining==2,'a crowded hatchery dropped its clutch before expiry')
  equal(w.account.recon_credits,2,'a waiting clutch was charged twice')
  equal(#brood.scouts(nest),0,'a crowded hatchery produced scouts')
  w.account.recon_credits=0
  w.step(job.expires+60)
  assert(not s.scout_jobs[id],'an expired clutch stayed queued')
  equal(s.failed,2,'the expired clutch did not count its eggs as failed')
  equal(w.account.recon_credits,0,'an expired clutch refunded recon credits')
  equal(counted('scouts_hatched_auto'),0,'an unhatched clutch counted scouts')
  w.crowded[nest.position.x]=nil
  w.account.recon_credits=2
  w.step(job.expires+120)
  assert(s.scout_jobs[id] and w.account.recon_credits==0,'free ground and credits did not start a new clutch')
end
print('PASS a crowded hatchery waits until expiry, charged once, no refund')

-- Scout clutches share the brood limits: 16 per nest, 96 in all, eight clutches.
do
  local w=world('medium',true)
  local nest,id=w.nests[1],w.nests[1].unit_number
  w.step(0)
  local s=storage.fed_brood
  local function blocked(tick)
    w.account.recon_credits=2
    w.step(tick)
    local started=s.scout_jobs[id]~=nil
    s.scout_jobs={}
    return not started and w.account.recon_credits==2
  end
  s.local_count[id]=15
  assert(blocked(60),'a scout clutch overfilled its nest')
  local function assault(nest) return {nest=nest,units={'small-biter','small-biter','small-biter','small-biter'},
    remaining=4,due=1000,expires=2800,assault=1} end
  s.local_count[id]=11
  s.assault_jobs[id]=assault(nest)
  assert(blocked(120),'an assault clutch at the same nest did not count toward its limit')
  s.local_count[id]=10
  s.assault_jobs[id]=assault(nest)
  assert(not blocked(180),'a nest with room for the clutch started none')
  -- The stock and clutch limits are checked alone, without the assault clutch.
  s.assault_jobs[id]=nil
  s.local_count[id],s.stock_size=nil,95
  assert(blocked(240),'a scout clutch overfilled the brood stock')
  s.stock_size=0
  for i=1,8 do s.assault_jobs[100+i]={nest=w.nests[1],units={'small-biter'},remaining=1,due=5000,expires=9000,assault=i} end
  assert(blocked(300),'a ninth clutch started')
end
print('PASS scout clutches share the per-nest, stock and clutch limits')

-- Scouts hatch at the most polluted nest, otherwise at the first nest of the origin window.
do
  local w=world('medium',true,3)
  local air={}
  w.f.map.get_pollution=function(p) return air[p.x] or 0 end
  equal(planner.scout_nursery(60),w.s.nests[w.s.offer].nest,'without scent the window nest is not the nursery')
  air[200]=30
  budget.advance(w.account,w.rules,120,w.s)
  equal(planner.scout_nursery(180),w.nests[3],'the most polluted nest is not the nursery')
  w.account.recon_credits=2
  w.step(180,planner.scout_nursery(180))
  assert(storage.fed_brood.scout_jobs[w.nests[3].unit_number],'the clutch did not start at the most polluted nest')
end
print('PASS scouts hatch at the most polluted nest, else at the window nest')

-- Liquid's option: from the nursery pool, under gated fronts or without a recon slot.
local menu,labels,queued
bridge.request=function(role,_,_,_,_,_,choices)
  if role=='operation' then
    menu,labels={},{}
    for i,v in ipairs(choices) do menu[i]=v.id;labels[v.id]=v.label end
  end
  return true
end
bridge.take=function(role)
  local reply=queued and queued[role]
  if queued then queued[role]=nil end
  return reply
end
intel.propose=function(_,n)
  return {{source='intel',nest=n,kind='scout',position={x=64,y=0},id='scout:'..n.unit_number..':2:0',
    label='Send one scout to explore and return',limit=1}}
end
intel.eligible=function() return true end
colonies.propose=function() return {} end

local function find(ids,id) for _,v in ipairs(ids) do if v==id then return true end end return false end
local function recon(ids)
  local n=0
  for _,v in ipairs(ids) do if kinds.is_recon(v:match('^[^:]+')) then n=n+1 end end
  return n
end

local function planning(economy)
  local w=world('medium',true,1,economy)
  for _=1,14 do w.f.guard(w.nests[1],'small-biter') end
  function w.offer(tick,fronts,recons,credits)
    w.account.income_tick=tick
    w.account.recon_credits=credits
    return assert(budget.offer(w.account,w.rules,tick,fronts,false,recons))
  end
  function w.draft(o,tick)
    menu,labels,queued=nil,nil,nil
    planner.model_operation(o,tick,w.options)
    return menu or {}
  end
  function w.choose(o,tick,id)
    queued={operation=id}
    return planner.model_operation(o,tick,w.options)
  end
  return w
end

do
  local w=planning()
  local nest,id=w.nests[1],w.nests[1].unit_number
  local gated=w.offer(600,1,0,2)
  assert(gated.front_gate=='all_fronts_committed' and gated.recon_open,'the scene did not gate fronts')
  local ids=w.draft(gated,600)
  assert(find(ids,'incubate-scout'),'gated fronts dropped the scout breeding option')
  assert(labels['incubate-scout']:find('Breed 2 scouts for 2 recon credits in 10 s',1,true),'the option lost its label')
  assert(kinds.is_recon(ids[1]:match('^[^:]+')) and recon(ids)==1,'scout breeding took the reconnaissance place')
  equal(ids[#ids],'wait','the wait option is missing')

  local closed=w.offer(660,0,2,2)
  assert(not closed.recon_open and not closed.front_gate,'the scene did not close reconnaissance')
  ids=w.draft(closed,660)
  assert(find(ids,'incubate-scout') and recon(ids)==0,'scout breeding needed a recon slot')

  equal(w.choose(gated,675,'incubate-scout'),nil,'scout breeding launched a party')
  local job=storage.fed_brood.scout_jobs[id]
  assert(job and job.due==1275 and w.account.recon_credits==0,'the chosen clutch was not started and charged')
  equal(w.account.credits,40,'the chosen clutch touched the main bank')
  w.step(1275)
  assert(#brood.scouts(nest)==2 and counted('scouts_hatched_model')==2 and counted('scouts_hatched_auto')==0,
    'scouts chosen by the model were not counted as such')
end
print('PASS Liquid breeds scouts under gated fronts and without a recon slot')

-- Savings and a strategic reserve hold the main bank, not scout breeding.
do
  local w=planning()
  local link=storage.fed_link
  link.savings={points=4,expires=5000,area='nauvis/0,0',generation=storage.fed_generation,session=link.session,
    spent=0,multiple=false}
  assert(find(w.draft(w.offer(600,1,0,2),600),'incubate-scout'),'savings hid scout breeding')
  link.savings=nil
  link.plan={id='reserve',reference='test-reserve',author='mother-brain',sector='nauvis/0,0',
    reserve_floor=w.account.credits,expires=1800,enforced_until=1800,generation=1}
  local reserved=w.offer(660,1,0,2)
  assert(find(w.draft(reserved,660),'incubate-scout'),'a strategic reserve hid scout breeding')
  w.choose(reserved,675,'incubate-scout')
  assert(storage.fed_brood.scout_jobs[w.nests[1].unit_number] and w.account.recon_credits==0,
    'a strategic reserve refused scout breeding')
end
print('PASS savings and the strategic reserve leave scout breeding alone')

-- A stock of six hides the option; scouts out with a party still count.
do
  local w=planning()
  local nest=w.nests[1]
  local tick=600
  for _=1,3 do
    w.account.recon_credits=2
    assert(brood.choose_scouts(nest,tick,w.rules),'a clutch below the ceiling was refused')
    tick=tick+600
    w.step(tick)
  end
  local scouts=brood.scouts(nest)
  equal(#scouts,6,'three clutches did not stock six scouts')
  local ids=w.draft(w.offer(2460,1,0,2),2460)
  assert(not find(ids,'incubate-scout'),'a stock of six still offered scout breeding')
  assert(not brood.choose_scouts(nest,2460,w.rules) and w.account.recon_credits==2,'a seventh clutch was bred')
  groups.form(nest,{brood.take_scout(nest)},1)
  assert(not find(w.draft(w.offer(2520,1,0,2),2520),'incubate-scout'),'a scout out with a party left the ceiling')
  scouts[6].valid=false
  assert(find(w.draft(w.offer(2580,1,0,2),2580),'incubate-scout'),'a stock of five hid scout breeding')
  assert(not find(w.draft(w.offer(2640,1,0,1),2640),'incubate-scout'),'one recon credit offered a clutch of two')
end
print('PASS a stock of six hides scout breeding')

-- Stocked scouts never enter the front recruitment that raids use.
do
  local w=planning{start_credits=40,credit_cap=40,recruit_max=12}
  w.account.maturity=100
  local nest=w.nests[1]
  w.f.entity('solar-panel','solar-panel',22,0,w.f.player)
  w.account.recon_credits=2
  assert(brood.choose_scouts(nest,600,w.rules))
  w.step(1200)
  equal(#brood.scouts(nest),2,'the scene has no stocked scouts')
  local open=w.offer(1260,0,0,2)
  assert(open.recruit_limit>6 and not open.front_gate,'front recruitment is not in use')
  local raid
  for _,v in ipairs(w.draft(open,1260)) do if v:find('^raid:') then raid=v end end
  assert(raid,'front recruitment with stocked scouts offered no raid')
  local id,count=w.choose(open,1275,raid)
  assert(id and count>0,'the raid did not launch')
  for _,u in ipairs(brood.scouts(nest)) do assert(not u.commandable.parent_group,'a raid recruited a scout') end
end
print('PASS stocked scouts stay out of front recruitment')

-- A scout released outside its guard area walks home on its own and is offered again there.
local function released(tick)
  local w=world('medium',true)
  local nest=w.nests[1]
  defines.behavior_result={success=0,fail=1,deleted=2}
  w.account.recon_credits=2
  w.step(60)
  w.step(660)
  local scout=brood.take_scout(nest)
  local group=groups.form(nest,{scout},1)
  scout.position={x=60,y=0}
  group.destroy()
  brood.release(scout,tick)
  return w,nest,scout
end

do
  local w,nest,scout=released(700)
  local command=scout.commandable.command
  assert(command.type==defines.command.go_to_location and command.distraction==defines.distraction.none
    and command.destination.x==3 and command.destination.y==0,'a far scout did not walk to its home tile')
  equal(#brood.scouts(nest),1,'a walking scout was offered')
  scout.position={x=14,y=0}
  w.account.recon_credits=2
  w.step(720)
  equal(#brood.scouts(nest),1,'a walking scout inside the guard area was offered')
  assert(not next(storage.fed_brood.scout_jobs) and w.account.recon_credits==2,'a walking scout left the stock minimum')
  -- A completion event that names a group with the scout's number while the
  -- scout still walks is not the scout's.
  brood.command_completed{unit_number=scout.unit_number,result=defines.behavior_result.success,tick=725}
  assert(not storage.fed_brood.stock[scout.unit_number].homing.walked,'a foreign completion credited the walk home')
  -- The engine clears the command before it reports the finished walk.
  scout.position={x=12,y=0}
  scout.commandable.command=nil
  brood.command_completed{unit_number=scout.unit_number,result=defines.behavior_result.success,tick=730}
  w.step(780)
  assert(units.standby(scout,scout.commandable.command),'an arrived scout does not wait at its nest')
  equal(#brood.scouts(nest),2,'an arrived scout is not offered again')
end
print('PASS a far released scout walks home and is offered again')

-- A walk home that succeeds more than 10 tiles from the home tile is walked
-- again on the retry limits.
do
  local w,nest,scout=released(700)
  local homing=storage.fed_brood.stock[scout.unit_number].homing
  scout.position={x=20,y=0}
  scout.commandable.command=nil
  brood.command_completed{unit_number=scout.unit_number,result=defines.behavior_result.success,tick=710}
  assert(not homing.walked and homing.failed_at==710,'a walk ending 17 tiles out counted as home')
  w.account.recon_credits=0
  w.step(780)
  assert(homing.reissues==1 and scout.commandable.command and scout.commandable.command.destination.x==3,
    'the short walk home was not given again')
end
print('PASS a walk home that ends short is walked again')

-- A home walk that fails after its two re-issues, or takes 3,600 ticks, gives the scout up.
do
  local w,nest,scout=released(700)
  local s=storage.fed_brood
  local function fail(tick)
    scout.commandable.command=nil
    brood.command_completed{unit_number=scout.unit_number,result=defines.behavior_result.fail,tick=tick}
  end
  fail(710)
  w.account.recon_credits=0
  w.step(720)
  assert(s.stock[scout.unit_number].homing.reissues==0,'the failed walk was given again within 60 ticks')
  w.step(780)
  equal(s.stock[scout.unit_number].homing.reissues,1,'first re-issue')
  fail(790)
  w.step(900)
  equal(s.stock[scout.unit_number].homing.reissues,2,'second re-issue')
  fail(910)
  w.account.recon_credits=2
  w.step(960)
  assert(not s.stock[scout.unit_number] and s.stock_size==1 and s.local_count[nest.unit_number]==1,
    'a scout that cannot get home stayed in the stock')
  assert(scout.valid and scout.commandable.command.type==defines.command.stop and not scout.commandable.command.ticks_to_wait,
    'the given-up scout did not keep a plain stop')
  assert(s.scout_jobs[nest.unit_number] and w.account.recon_credits==0,'no replacement clutch started')

  w,nest,scout=released(700)
  s=storage.fed_brood
  w.account.recon_credits=0
  w.step(4260)
  assert(s.stock[scout.unit_number],'the home walk was given up before 3,600 ticks')
  w.account.recon_credits=2
  w.step(4320)
  assert(not s.stock[scout.unit_number] and s.scout_jobs[nest.unit_number],'a scout late by 3,600 ticks stayed in the stock')
end
print('PASS a scout that cannot get home leaves the stock and is replaced')

-- A stocked animal whose home dies moves to the nearest living member of its
-- base. With no member left the stock forgets it, which frees its place in
-- the 96-animal stock, and the minimum stock hatches again elsewhere.
do
  local tech=require('campaign.brood_technology')
  local fair,kept=tech.allowed,tech.kept
  tech.allowed=function() return {['artillery-1']=true} end
  tech.kept=tech.allowed
  local w=world('medium',true,2)
  local home,far=w.nests[1],w.nests[2]
  local sister=w.f.entity('unit-spawner','biter-spawner',20,0,w.f.enemy)
  combat.on_spawned{spawner=sister}
  w.account.recon_credits=2
  w.step(60)
  w.step(660)
  local s=storage.fed_brood
  local scouts=brood.scouts(home)
  equal(#scouts,2,'hatched scouts')
  -- They wait next to their home, within their new home's guard area.
  for _,u in ipairs(scouts) do u.position={x=2,y=0} end
  local spitter=w.f.entity('unit','fed-artillery-spitter-1',2,1,w.f.enemy)
  spitter.commandable={set_command=function(c) spitter.commandable.command=c end}
  s.stock[spitter.unit_number]={unit=spitter,origin=home.unit_number,home=home}
  s.stock_size,s.local_count[home.unit_number]=s.stock_size+1,s.local_count[home.unit_number]+1
  w.step(720)
  home.valid=false
  require('field.bases').remove(w.s,home.unit_number)
  w.step(780)
  for _,u in ipairs{scouts[1],scouts[2],spitter} do
    local record=s.stock[u.unit_number]
    assert(record and record.origin==sister.unit_number and record.home==sister,'an orphan was not rehomed to its base')
  end
  equal(#brood.scouts(sister),2,'rehomed scouts offered by the living member')
  assert(s.local_count[sister.unit_number]==3 and not s.local_count[home.unit_number] and s.stock_size==3,
    'the per-nest count did not move with the rehomed animals')
  sister.valid=false
  require('field.bases').remove(w.s,sister.unit_number)
  s.stock_size=s.stock_size+92
  w.account.recon_credits=2
  w.step(840,far)
  assert(not next(s.stock) and s.stock_size==92 and not s.local_count[sister.unit_number],
    'orphans of a dissolved base stayed in the stock')
  assert(s.scout_jobs[far.unit_number],'the freed stock did not hatch again')
  tech.allowed,tech.kept=fair,kept
end
print('PASS orphaned stock moves to its base or leaves the stock')

-- Asking whether scouts can be bred creates no brood state.
do
  local w=world('medium',true)
  storage.fed_brood=nil
  w.account.recon_credits=2
  assert(brood.scout_option(w.nests[1],60,w.rules),'a fresh colony was not offered scout breeding')
  assert(storage.fed_brood==nil,'the scout option created the brood state')
end
print('PASS the scout option only reads the brood state')

-- Ruling R64: below the minimum the clutch price is reserved, so continuous
-- reconnaissance at one recon credit per period cannot starve the stock. The
-- game update runs in control.lua order: the brood every 60 ticks, then the
-- reconciled offer with the scout reserve, then a one-scout booking whenever a
-- recon place is offered. Recon credits accrue through the ledger itself.
local function play(w,from,to,trip)
  w.live,w.launches=w.live or {},w.launches or 0
  for tick=from,to,15 do
    game.tick=tick
    if tick%60==0 then brood.update(tick,w.rules,w.nests[1]) end
    for id,back in pairs(w.live) do if tick>=back then w.live[id]=nil end end
    local live={}
    for id in pairs(w.live) do live[id]=1 end
    budget.release_missing(w.account,{},live)
    local offer=budget.offer(w.account,w.rules,tick,0,false,size(w.live),brood.scout_reserve(w.rules,w.nests[1]))
    if offer and offer.recon_open then
      assert(budget.book_recon(w.account,tick,1,offer),'an offered recon place was not booked')
      w.live[tick]=tick+(trip or 600)
      w.launches=w.launches+1
    end
  end
end
local function scout_count(w)
  local n=0
  for _,record in pairs(storage.fed_brood.stock) do if units.is_scout(record.unit.name) and record.unit.valid then n=n+1 end end
  return n
end

-- Medium: the first clutch starts within two periods and the stock reaches two.
-- Afterwards every recon credit is launched again.
do
  local w=world('medium',true)
  local id=w.nests[1].unit_number
  play(w,15,3600)
  equal(w.launches,0,'reconnaissance spent the reserved clutch price')
  play(w,3615,3660)
  local job=storage.fed_brood.scout_jobs[id]
  assert(job and job.funnel=='scouts_hatched_auto','the minimum clutch did not start within two periods')
  equal(w.account.recon_credits,0,'the clutch did not take the reserved credits')
  equal(brood.scout_reserve(w.rules,w.nests[1]),0,'queued eggs did not lift the reserve')
  play(w,3675,4260)
  equal(scout_count(w),2,'the stock did not reach the Medium minimum')
  play(w,4275,4*1800)
  equal(w.launches,2,'a stocked colony did not launch the credits of both later periods')
  equal(w.account.recon_credits,0,'a stocked colony held recon credits back')
end
print('PASS continuous reconnaissance at one credit per period still hatches the minimum stock')

-- Easy keeps one scout. Ruling R74: the reserve funds one clutch, so Nightmare
-- (minimum three) reserves only until its first clutch of two is queued and
-- then launches reconnaissance at the next credit; a stock that falls below
-- one clutch reserves again.
do
  local easy=world('easy',true)
  play(easy,15,3660+600)
  assert(scout_count(easy)>=1,'easy did not reach its scout minimum')
  equal(brood.scout_reserve(easy.rules,easy.nests[1]),0,'easy kept a reserve at its minimum')
  local w=world('nightmare',true)
  play(w,15,3600)
  equal(w.launches,0,'nightmare spent the reserved price of its first clutch')
  play(w,3615,3660+600)
  equal(scout_count(w),2,'the first nightmare clutch did not hatch')
  equal(brood.scout_reserve(w.rules,w.nests[1]),0,'nightmare kept a reserve after one clutch')
  play(w,3660+615,5400+60)
  equal(w.launches,1,'nightmare did not launch reconnaissance at the credit after its first clutch')
  brood.scouts(w.nests[1])[1].valid=false
  equal(brood.scout_reserve(w.rules,w.nests[1]),2,'a stock below one clutch did not reserve again')
end
print('PASS Easy reaches its minimum; Nightmare reserves for one clutch, then reconnoitres')

-- Below the minimum, credits up to the reserve open no recon place: the menu
-- offers no reconnaissance, only Liquid's top-up, and a booking may spend only
-- the credits above the reserve.
do
  local w=planning()
  local reserve=brood.scout_reserve(w.rules,w.nests[1])
  equal(reserve,2,'an empty Medium stock reserved no clutch price')
  w.account.income_tick=600
  w.account.recon_credits=2
  local held=assert(budget.offer(w.account,w.rules,600,0,false,0,reserve))
  assert(not held.recon_open and held.recon_reserve==2,'credits within the reserve opened a recon place')
  local ids=w.draft(held,600)
  assert(recon(ids)==0,'the menu offered reconnaissance from reserved credits')
  assert(find(ids,'incubate-scout'),'the reserve hid Liquid scout breeding')
  w.account.recon_credits=3
  local open=assert(budget.offer(w.account,w.rules,615,0,false,0,reserve))
  assert(open.recon_open,'a credit above the reserve opened no recon place')
  assert(budget.book_recon(w.account,'first',1,open),'the credit above the reserve was not booked')
  assert(not budget.book_recon(w.account,'second',1,open) and w.account.recon_credits==2,
    'a second booking spent the reserved clutch price')
  assert(not budget.book_recon(w.account,'escorted',1,open,4) and w.account.credits==40,
    'an escorted booking spent the reserved clutch price')
end
print('PASS reserved credits open no recon place and no booking spends them')

-- A lost scout drops the stock below the minimum and reserves the price again.
do
  local w=world('medium',true)
  play(w,15,4260)
  equal(scout_count(w),2,'the stock did not reach the Medium minimum')
  brood.scouts(w.nests[1])[1].valid=false
  equal(brood.scout_reserve(w.rules,w.nests[1]),2,'a lost scout did not re-reserve the clutch price')
  local launched=w.launches
  play(w,4275,4*1800+60)
  equal(w.launches,launched,'reconnaissance spent the re-reserved clutch price')
  assert(storage.fed_brood.scout_jobs[w.nests[1].unit_number],'the replacement clutch did not start within two periods')
  play(w,4*1800+75,4*1800+660)
  equal(scout_count(w),3,'the survivor and a clutch of two did not restock the colony')
end
print('PASS a lost scout re-reserves the clutch price until its replacement starts')

-- Ruling R72: the reserve holds only while a clutch could start. A peaceful
-- map, no nursery, model missions off or a full brood leave nothing reserved,
-- so reconnaissance spends its credits; the reserve returns with the hatching.
do
  local w=world('medium',true)
  local nest=w.nests[1]
  equal(brood.scout_reserve(w.rules,nest),2,'an empty stock at a hatching nursery reserved nothing')
  nest.surface.peaceful_mode=true
  equal(brood.scout_reserve(w.rules,nest),0,'a peaceful map that hatches no clutch kept the reserve')
  play(w,15,1860)
  equal(w.launches,1,'the peaceful map held back the first recon credit')
  nest.surface.peaceful_mode=false
  equal(brood.scout_reserve(w.rules,nest),2,'the reserve did not return once the map hatches again')
  equal(brood.scout_reserve(w.rules,nil),0,'a colony without a nursery kept the reserve')
  w.rules.model_missions=false
  equal(brood.scout_reserve(w.rules,nest),0,'model missions off kept the reserve')
  w.rules.model_missions=true
  local s=storage.fed_brood
  for i=1,8 do s.assault_jobs[1000+i]={remaining=1} end
  equal(brood.scout_reserve(w.rules,nest),0,'a brood without room for a clutch kept the reserve')
end
print('PASS the clutch price is reserved only while a clutch could start')
