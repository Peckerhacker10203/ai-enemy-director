-- A draft offers one place for reconnaissance, then building. Every attack
-- is a commanded wave (spec 5.2.12): no draft offers a raid, a lead, a joint
-- or a massed operation. A gated front never starts from any planner path.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local actions=require('campaign.strategy_actions')
local colonies=require('campaign.colonies')
local kinds=require('campaign.mission_kinds')

-- Scouts come from the notebook in play; here the nest reports two scouting
-- grounds so the reconnaissance pool rotates.
intel.propose=function(_,n)
  local function spec(kind,suffix,x,y,label)
    return {source='intel',nest=n,kind=kind,position={x=x,y=y},id=kind..':'..n.unit_number..':'..suffix,label=label,limit=1}
  end
  return {spec('scout','2:0',64,0,'Send one scout to explore and return'),
    spec('scout','0:2',0,64,'Send one scout to explore and return')}
end
intel.eligible=function() return true end
-- Every nest also has one colony job for the building pool.
colonies.propose=function(_,n)
  return {{id='colony:'..n.unit_number..':expand:1',nest=n,kind='colony',job='expand',label='Found a colony nearby'}}
end
colonies.valid=function() return true end

local menu,queued
local plans=0
bridge.request=function(role,_,_,_,_,_,choices)
  if role=='operation' then menu=choices end
  if role=='plan' then plans=plans+1 end
  return true
end
bridge.take=function(role)
  local reply=queued and queued[role]
  if queued then queued[role]=nil end
  return reply
end

local function class(id)
  if id=='wait' then return 'wait' end
  return kinds.is_recon(id:match('^[^:]+')) and 'recon' or 'front'
end

local function scene()
  local f=fixture()
  prototypes={item={},get_entity_filtered=function() return {} end}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
  for _=1,14 do f.guard(nest,'small-biter') end
  local targets={f.entity('solar-panel','solar-panel',22,0,f.player),f.entity('solar-panel','solar-panel',-22,0,f.player)}
  local options={brain='off',difficulty='hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  local rules=budget.rules(options)
  rules.model_missions=true
  local state=budget.new(0,rules)
  state.maturity=100
  storage.fed_director=state
  local function offer(tick,live,recon_credits)
    state.recon_credits=recon_credits
    return assert(budget.offer(state,rules,tick,live,false))
  end
  local function draft(o,tick)
    menu,queued=nil,nil
    planner.model_operation(o,tick,options)
    local ids={}
    for i,v in ipairs(menu or {}) do ids[i]=v.id end
    return ids
  end
  local function choose(o,tick,id,role)
    queued={[role or 'operation']=id}
    return planner.model_operation(o,tick,options)
  end
  return {f=f,nest=nest,targets=targets,state=state,offer=offer,draft=draft,choose=choose,s=combat.state()}
end

local function tally(ids)
  local n={front=0,recon=0,wait=0}
  for _,id in ipairs(ids) do n[class(id)]=n[class(id)]+1 end
  return n
end

local function find(ids,prefix)
  for _,id in ipairs(ids) do if id:sub(1,#prefix)==prefix then return id end end
end

local function retired(ids)
  for _,prefix in ipairs{'raid:','lead:','joint:','mass:','save:','save-fronts:'} do
    if find(ids,prefix) then return prefix end
  end
end

-- Base list: exactly one scouting ground takes the reconnaissance place, the
-- colony job follows, then wait. Nests in sight of factory buildings offer
-- no raid.
do
  local w=scene()
  local open=w.offer(600,0,2)
  assert(open.recon_open and not open.front_gate)
  local ids=w.draft(open,600)
  assert(not retired(ids),'a retired operation was drafted: '..table.concat(ids,','))
  assert(class(ids[1])=='recon' and tally(ids).recon==1,'one reconnaissance option did not lead the draft')
  assert(find(ids,'colony:') and ids[#ids]=='wait','the colony job or the wait option is missing')
  local again=w.draft(open,660)
  assert(class(again[1])=='recon' and again[1]~=ids[1],'reconnaissance stopped rotating inside its pool')
end
print('PASS one reconnaissance place, rotation, building and no raid')

-- Full fronts leave only reconnaissance and wait; closed reconnaissance leaves the colony job.
do
  local w=scene()
  local gated=w.offer(600,2,2)
  assert(gated.front_gate=='all_fronts_committed' and gated.recon_open)
  local ids=w.draft(gated,600)
  local n=tally(ids)
  assert(n.front==0,'a front was offered while fronts were full')
  assert(n.recon==1 and n.wait==1 and #ids==2,'gated fronts did not leave one reconnaissance option and wait')
  local closed=w.offer(660,0,0)
  assert(not closed.recon_open and not closed.front_gate)
  ids=w.draft(closed,660)
  n=tally(ids)
  assert(n.recon==0,'reconnaissance was offered without a recon credit')
  assert(find(ids,'colony:') and ids[#ids]=='wait','closed reconnaissance hid the colony job')
end
print('PASS gated fronts and closed reconnaissance drop their options')

-- The dispatch states the booking class of what it launched: a scout is
-- reconnaissance, a defense a front.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  local id,count,kind=w.choose(open,615,find(ids,'scout:'))
  assert(id and count==1 and kind=='recon','a chosen scout did not return the recon class')
  local attacker=w.f.entity('character','character',6,0,w.f.player)
  w.s.alarm={nest=w.nest,attacker=attacker,episode=1,tick=660,burst={hits=3,damage=30,started=630,remaining=300}}
  ids=w.draft(w.offer(660,0,2),660)
  id,count,kind=w.choose(w.offer(675,0,2),675,find(ids,'defend:'))
  assert(id and count>0 and kind=='front','a chosen defense did not return the front class')
end
print('PASS chosen reconnaissance and defense return their class')

-- A menu drafted while fronts were open cannot start a front once they are gated.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  local groups=w.f.count()
  local gated=w.offer(615,2,2)
  assert(find(ids,'colony:'),'the open draft offered no colony job to refuse')
  assert(w.choose(gated,615,find(ids,'colony:'))==nil and w.f.count()==groups,'a gated colony job was launched')
  local id,_,kind=w.choose(gated,675,find(w.draft(open,660),'scout:'))
  assert(id and kind=='recon','gated fronts blocked reconnaissance')
  local closed=w.offer(780,0,0)
  ids=w.draft(open,780)
  assert(find(ids,'scout:'),'the open draft offered no reconnaissance to refuse')
  assert(w.choose(closed,795,find(ids,'scout:'))==nil,'reconnaissance launched without a recon slot')
end
print('PASS gated fronts and closed reconnaissance refuse a chosen mission')

-- The strategic reserve path refuses a gated front too.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  storage.fed_link.plan={id='reserve',reference='test-reserve',author='mother-brain',sector='nauvis/0,0',
    reserve_floor=30,expires=1800,enforced_until=1800,generation=1}
  local groups=w.f.count()
  assert(find(ids,'colony:'),'the open draft offered no colony job to refuse')
  assert(w.choose(w.offer(615,2,2),615,find(ids,'colony:'))==nil and w.f.count()==groups,'a reserved front ignored the gate')
end
print('PASS a reserved front respects the front gate')

-- Buying brood is a front.
do
  local w=scene()
  local wait={id='wait',label='Hold units at nests'}
  local current,purchase=actions.current,actions.purchase
  local bought={}
  actions.current=function() return true end
  actions.purchase=function(_,_,rules) bought[#bought+1]=rules or false return false end
  local clutch={id='incubate-ranged',label='Incubate ranged',source='brood',kind='brood',nest=w.nest,sector='nauvis/0,0'}
  w.s.proposed={clutch,wait}
  w.choose(w.offer(660,2,2),660,'incubate-ranged')
  assert(#bought==0,'a brood purchase was chosen while fronts were gated')
  local open=w.offer(675,0,2)
  w.s.proposed={clutch,wait}
  w.choose(open,675,'incubate-ranged')
  assert(#bought==1 and bought[1]==open,'an open brood purchase was refused')

  -- A strategist's brood purchase sees no offer while fronts are gated.
  local link=storage.fed_link
  link.plan,link.plan_sector,link.plan_purchases=nil,'nauvis/0,0',{['incubate-ranged']=clutch}
  w.choose(w.offer(720,2,2),720,'incubate-ranged','plan')
  assert(#bought==2 and bought[2]==false,'a plan purchase saw a gated front offer')
  link.plan,link.plan_sector,link.plan_purchases=nil,'nauvis/0,0',{['incubate-ranged']=clutch}
  open=w.offer(780,0,2)
  w.choose(open,780,'incubate-ranged','plan')
  assert(#bought==3 and bought[3]==open,'an open plan purchase lost its offer')
  actions.current,actions.purchase=current,purchase
end
print('PASS chosen brood and planned brood purchases follow the front gate')

-- A draft waiting for the strategist is filtered against the offer at submission.
do
  local w=scene()
  local open=w.offer(600,0,2)
  w.draft(open,600)
  local link=storage.fed_link
  local candidates={}
  for i,v in ipairs(w.s.proposed) do candidates[i]=v end
  w.s.awaiting_plan={brief='Choose one feasible mission or hold reserves. Difficulty hard.',candidates=candidates,
    sector='nauvis/0,0',session=link.session,generation=storage.fed_generation,deadline=615}
  menu=nil
  planner.model_operation(w.offer(615,2,2),615,{brain='off',difficulty='hard'})
  local ids={}
  for i,v in ipairs(menu or {}) do ids[i]=v.id end
  local n=tally(ids)
  assert(n.front==0 and n.recon==1 and n.wait==1,'a waiting draft kept fronts after the gate closed')
end
print('PASS a waiting draft drops fronts once they are gated')

-- An alarm offers defense only while fronts are open.
do
  local w=scene()
  local attacker=w.f.entity('character','character',6,0,w.f.player)
  local function alarm(tick)
    w.s.alarm={nest=w.nest,attacker=attacker,episode=1,tick=tick,
      burst={hits=3,damage=30,started=tick-30,remaining=300}}
  end
  alarm(600)
  local ids=w.draft(w.offer(600,0,2),600)
  assert(find(ids,'defend:') and find(ids,'screen:'),'an open alarm did not offer defense')
  alarm(660)
  ids=w.draft(w.offer(660,2,2),660)
  local n=tally(ids)
  assert(not find(ids,'defend:') and not find(ids,'screen:') and n.front==0,'defense was offered while fronts were gated')
  assert(n.recon==1 and n.wait==1,'an alarm under a gate hid reconnaissance')
end
print('PASS defense follows the front gate')

-- Scouts are paid from recon credits, so an empty bank does not stop them.
do
  local w=scene()
  w.state.credits=0
  local broke=w.offer(600,0,2)
  assert(broke.front_gate=='no_credits' and broke.recon_open and broke.recruit_limit==0)
  local ids=w.draft(broke,600)
  assert(#ids==2 and class(ids[1])=='recon' and ids[2]=='wait','an empty bank hid reconnaissance')
  local id,count,kind=w.choose(broke,615,ids[1])
  assert(id and count==1 and kind=='recon','an empty bank stopped a scout')
  assert(budget.book_recon(w.state,id,1,broke,count-1) and w.state.recon_credits==1 and w.state.credits==0,
    'the scout was not booked from recon credits')
end
print('PASS scouts launch and book with an empty bank')

-- A strategic reserve with nothing to spare protects the bank, not reconnaissance.
do
  local w=scene()
  local credits=w.state.credits
  storage.fed_link.plan={id='reserve',reference='test-reserve',author='mother-brain',sector='nauvis/0,0',
    reserve_floor=credits,expires=1800,enforced_until=1800,generation=1}
  local reserved=w.offer(600,0,2)
  local ids=w.draft(reserved,600)
  local scout=find(ids,'scout:')
  assert(scout and tally(ids).recon==1,'a reserve with no spare credits hid reconnaissance')
  local id,count,kind=w.choose(reserved,615,scout)
  assert(id and count==1 and kind=='recon','a reserve with no spare credits stopped a scout')
  assert(budget.book_recon(w.state,id,1,reserved,count-1) and w.state.credits==credits and w.state.recon_credits==1,
    'a scout under the reserve touched the bank')
end
print('PASS scouts ignore a strategic reserve with nothing to spare')

-- A gated, recon-only draft asks no strategist for a front plan.
do
  local brain={brain='default',difficulty='hard',experience=false}
  local w=scene()
  plans,menu=0,nil
  planner.model_operation(w.offer(600,2,2),600,brain)
  assert(plans==0 and storage.fed_link.last_plan==nil and not w.s.awaiting_plan,'a gated draft asked for a front plan')
  local ids={}
  for i,v in ipairs(menu or {}) do ids[i]=v.id end
  assert(tally(ids).recon==1,'a gated draft did not go straight to submission')
  -- A colony job is a front a rest phase may still offer; without one the draft is reconnaissance only.
  local propose=colonies.propose
  colonies.propose=function() return {} end
  w=scene()
  local resting=w.offer(600,0,2)
  resting.defense_only=true
  plans,menu=0,nil
  planner.model_operation(resting,600,brain)
  assert(plans==0 and storage.fed_link.last_plan==nil and not w.s.awaiting_plan and menu,
    'a rest-phase recon draft asked for a front plan')
  colonies.propose=propose
  w=scene()
  plans=0
  planner.model_operation(w.offer(600,0,2),600,brain)
  assert(plans==1 and w.s.awaiting_plan,'an open draft no longer asks the strategist')
end
print('PASS gated drafts skip the strategist')

-- Scout breeding follows the drafted pools right before wait.
local function bred()
  local w=scene()
  w.f.enemy.get_evolution_factor=function() return 0 end
  return w.draft(w.offer(600,0,2),600),w
end
do
  local ids=bred()
  assert(class(ids[1])=='recon' and find(ids,'colony:'),'the draft lost its pools')
  assert(ids[#ids-1]=='incubate-scout' and ids[#ids]=='wait','scout breeding did not come right before wait: '..table.concat(ids,','))
end
print('PASS scout breeding follows the drafted pools, right before wait')

-- A strategist's brood purchase that empties the bank gates the fronts but
-- keeps the offer: the same update still drafts reconnaissance.
do
  local w=scene()
  local current,purchase=actions.current,actions.purchase
  actions.current=function() return true end
  actions.purchase=function() w.state.credits=0 return true end
  local clutch={id='incubate-ranged',label='Incubate ranged',source='brood',kind='brood',nest=w.nest,sector='nauvis/0,0'}
  local link=storage.fed_link
  link.plan,link.plan_sector,link.plan_purchases=nil,'nauvis/0,0',{['incubate-ranged']=clutch}
  queued={plan='incubate-ranged'}
  menu=nil
  local open=w.offer(600,0,2)
  planner.model_operation(open,600,{brain='off',difficulty='hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}})
  actions.current,actions.purchase=current,purchase
  assert(open.front_gate=='no_credits','the emptied bank did not gate the fronts')
  local ids={}
  for i,v in ipairs(menu or {}) do ids[i]=v.id end
  assert(tally(ids).recon==1 and tally(ids).front==0,'the purchase discarded the reconnaissance draft: '..table.concat(ids,','))
end
print('PASS a plan purchase that empties the bank keeps reconnaissance')

-- The released host's contract holds on every option of a full draft.
do
  local ids,w=bred()
  assert(#w.s.proposed==#ids,'the drafted candidates differ from the sent menu')
  dofile('qa/lua/host_contract.lua')(w.s.proposed,'full draft')
end
print('PASS a full draft keeps the host contract on ids, labels and size')
