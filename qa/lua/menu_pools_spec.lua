-- A draft offers fronts first, then one place for reconnaissance, then
-- building and nursery. A gated front never starts from any planner path.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local actions=require('campaign.strategy_actions')
local joint=require('campaign.coordinated_operation')
local colonies=require('campaign.colonies')
local kinds=require('campaign.mission_kinds')

-- Leads and scouts come from the notebook in play; here the nest reports a
-- fixed lead and two scouting grounds so every pool is filled.
intel.propose=function(_,n)
  local function spec(kind,suffix,x,y,label)
    return {source='intel',nest=n,kind=kind,position={x=x,y=y},id=kind..':'..n.unit_number..':'..suffix,label=label,limit=1}
  end
  local lead=spec('lead','77:100',40,40,'Advance to last reported radar')
  lead.limit,lead.contact_id,lead.seen,lead.fresh_until,lead.front,lead.pursuit=3,77,100,100000,'unknown','card:77'
  return {lead,spec('scout','2:0',64,0,'Send one scout to explore and return'),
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

local function scene(third)
  local f=fixture()
  prototypes={item={},get_entity_filtered=function() return {} end}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
  for _=1,14 do f.guard(nest,'small-biter') end
  local targets={f.entity('solar-panel','solar-panel',22,0,f.player),f.entity('solar-panel','solar-panel',-22,0,f.player)}
  if third then targets[3]=f.entity('solar-panel','solar-panel',0,22,f.player) end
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

-- Base list: one raid and the lead fill the two front places, exactly one
-- scouting ground takes the reconnaissance place, then the existing extras.
do
  local w=scene()
  local open=w.offer(600,0,2)
  assert(open.free_fronts==2 and open.recon_open and not open.front_gate)
  local ids=w.draft(open,600)
  assert(class(ids[1])=='front' and ids[1]:find('^raid:'),'a raid did not lead the draft')
  assert(ids[2]:find('^lead:'),'the lead lost its front place to a second raid')
  assert(class(ids[3])=='recon','reconnaissance did not follow the fronts')
  assert(tally(ids).recon==1,'more than one reconnaissance option')
  assert(ids[4]:find('^raid:') and ids[4]~=ids[1],'the same-nest alternative raid is missing')
  assert(ids[#ids]=='wait','the wait option is missing')
  assert(not find(ids,'colony:'),'building took a place while fronts and reconnaissance filled the draft')
  local again=w.draft(open,660)
  assert(again[1]:find('^raid:') and again[1]~=ids[1],'raids stopped rotating inside their pool')
  assert(class(again[3])=='recon' and again[3]~=ids[3],'reconnaissance stopped rotating inside its pool')
end
print('PASS fronts first, one reconnaissance place, per-pool rotation and unchanged extras')

-- Full fronts leave only reconnaissance and wait; closed reconnaissance leaves fronts.
do
  local w=scene()
  local gated=w.offer(600,2,2)
  assert(gated.front_gate=='all_fronts_committed' and gated.free_fronts==0 and gated.recon_open)
  local ids=w.draft(gated,600)
  local n=tally(ids)
  assert(n.front==0,'a front was offered while fronts were full')
  local review=w.s.raid_reviews[#w.s.raid_reviews]
  assert(review.origins==0 and review.candidate==0,'raids were scanned while fronts were full')
  assert(n.recon==1 and n.wait==1 and #ids==2,'gated fronts did not leave one reconnaissance option and wait')
  local closed=w.offer(660,0,0)
  assert(not closed.recon_open and not closed.front_gate)
  ids=w.draft(closed,660)
  n=tally(ids)
  assert(n.recon==0,'reconnaissance was offered without a recon credit')
  assert(find(ids,'raid:') and find(ids,'lead:') and ids[#ids]=='wait','closed reconnaissance hid the fronts')
  assert(find(ids,'colony:'),'building did not take the place closed reconnaissance left')
end
print('PASS gated fronts and closed reconnaissance drop their options')

-- The dispatch states the booking class of what it launched.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  local id,count,kind=w.choose(open,615,ids[3])
  assert(id and count==1 and kind=='recon','a chosen scout did not return the recon class')
  ids=w.draft(open,660)
  id,count,kind=w.choose(open,675,find(ids,'raid:'))
  assert(id and count>0 and kind=='front','a chosen raid did not return the front class')
end
print('PASS chosen reconnaissance and raids return their class')

-- A menu drafted while fronts were open cannot start a front once they are gated.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  local groups=w.f.count()
  local gated=w.offer(615,2,2)
  assert(find(ids,'raid:') and find(ids,'lead:'),'the open draft offered no raid or lead to refuse')
  assert(w.choose(gated,615,find(ids,'raid:'))==nil and w.f.count()==groups,'a gated raid was launched')
  w.draft(open,660)
  assert(w.choose(gated,675,find(ids,'lead:'))==nil and w.f.count()==groups,'a gated lead was launched')
  local id,_,kind=w.choose(gated,735,find(w.draft(open,720),'scout:'))
  assert(id and kind=='recon','gated fronts blocked reconnaissance')
  local closed=w.offer(780,0,0)
  ids=w.draft(open,780)
  assert(find(ids,'scout:'),'the open draft offered no reconnaissance to refuse')
  assert(w.choose(closed,795,find(ids,'scout:'))==nil,'reconnaissance launched without a recon slot')
end
print('PASS gated fronts and closed reconnaissance refuse a chosen mission')

-- The strategic reserve path refuses a gated raid too.
do
  local w=scene()
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  storage.fed_link.plan={id='reserve',reference='test-reserve',author='mother-brain',sector='nauvis/0,0',
    reserve_floor=30,expires=1800,enforced_until=1800,generation=1}
  local groups=w.f.count()
  assert(find(ids,'raid:'),'the open draft offered no raid to refuse')
  assert(w.choose(w.offer(615,2,2),615,find(ids,'raid:'))==nil and w.f.count()==groups,'a reserved raid ignored the gate')
end
print('PASS a reserved raid respects the front gate')

-- Saving for a raid and buying brood are fronts.
do
  local w=scene()
  w.state.credits=20
  local save={kind='save',id='save:30',points=30,area='nauvis/0,0',label='Save 30 wave credits'}
  local wait={id='wait',label='Hold units at nests'}
  w.s.proposed={save,wait}
  w.choose(w.offer(600,2,2),600,'save:30')
  assert(storage.fed_link.savings==nil,'a save was accepted while fronts were gated')
  w.s.proposed={save,wait}
  w.choose(w.offer(615,0,2),615,'save:30')
  assert(storage.fed_link.savings and storage.fed_link.savings.points==30,'an open save was not accepted')
  storage.fed_link.savings=nil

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
print('PASS gated saves, chosen brood and planned brood purchases')

-- A coordinated operation continues only on an open front offer.
do
  local w=scene()
  local advance=joint.advance
  local seen={}
  joint.advance=function(_,o)
    seen[#seen+1]=o or false
    if o then return 9,4 end
  end
  w.s.joint={}
  assert(w.choose(w.offer(600,2,2),600)==nil and seen[1]==false,'a joint leg saw a gated front offer')
  local open=w.offer(615,0,2)
  local id,count,kind=w.choose(open,615)
  assert(seen[2]==open and id==9 and count==4 and kind=='front','an open joint leg lost its offer or class')
  joint.advance=advance
  w.s.joint=nil
end
print('PASS joint legs follow the front gate')

-- A draft waiting for the strategist is filtered against the offer at submission.
do
  local w=scene()
  local open=w.offer(600,0,2)
  w.draft(open,600)
  local link=storage.fed_link
  local candidates={}
  for i,v in ipairs(w.s.proposed) do candidates[i]=v end
  w.s.awaiting_plan={brief='Choose one feasible mission or hold reserves. Difficulty hard.',candidates=candidates,
    sector='nauvis/0,0',session=link.session,generation=storage.fed_generation,deadline=615,
    local_saves={{kind='save',id='save:41',points=41,area='nauvis/0,0',label='Save 41 wave credits'}}}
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
  assert(find(ids,'defend:'),'an open alarm did not offer defense')
  alarm(660)
  ids=w.draft(w.offer(660,2,2),660)
  local n=tally(ids)
  assert(not find(ids,'defend:') and not find(ids,'screen:') and n.front==0,'defense was offered while fronts were gated')
  assert(n.recon==1 and n.wait==1,'an alarm under a gate hid reconnaissance')
end
print('PASS defense follows the front gate')

-- A plan focus keeps the first front place even when the rotation would skip it.
do
  local w=scene(true)
  local open=w.offer(600,0,2)
  local ids=w.draft(open,600)
  local skipped
  for _,t in ipairs(w.targets) do
    if not find(ids,'raid:'..w.nest.unit_number..':'..t.unit_number) then skipped=t end
  end
  assert(skipped,'the rotation drafted every raid; no focus case')
  local focus='raid:'..w.nest.unit_number..':'..skipped.unit_number
  w=scene(true)
  open=w.offer(600,0,2)
  storage.fed_link.plan={id='focus:'..skipped.unit_number,expires=1800,sector='nauvis/0,0',author='liquid',reference='test-focus'}
  ids=w.draft(open,600)
  assert(ids[1]==focus,'the plan focus lost its front place')
  assert(ids[2]:find('^lead:') and class(ids[3])=='recon','the second front place stopped rotating')
end
print('PASS a plan focus keeps the first front place')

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

-- Savings hold the main bank; scouts keep working while colonies save.
do
  local function save(w,points,spent)
    storage.fed_link.savings={points=points,expires=5000,area='nauvis/0,0',generation=storage.fed_generation,
      session=storage.fed_link.session,spent=spent,multiple=false}
  end
  local w=scene()
  save(w,4,0)
  local ids=w.draft(w.offer(600,0,2),600)
  assert(find(ids,'scout:'),'funded savings hid reconnaissance while fronts were open')
  assert(find(ids,'raid:') and storage.fed_link.savings==nil,'funded savings did not release their raid')

  w=scene()
  save(w,4,0)
  ids=w.draft(w.offer(600,2,2),600)
  local n=tally(ids)
  assert(n.recon==1 and n.wait==1 and n.front==0,'funded savings hid reconnaissance while fronts were gated')
  assert(storage.fed_link.savings and storage.fed_link.savings.points==4,'a recon-only draft cleared funded savings')

  w=scene()
  w.state.credits,w.state.spent=2,5
  save(w,4,0)
  ids=w.draft(w.offer(600,0,2),600)
  n=tally(ids)
  assert(n.recon==1 and n.front==0,'spent credits during savings hid reconnaissance')

  -- A rest phase drafts no raid, so funded savings stay for the raid they wait for.
  w=scene()
  save(w,4,0)
  local resting=w.offer(600,0,2)
  resting.defense_only=true
  ids=w.draft(resting,600)
  n=tally(ids)
  assert(not resting.front_gate and n.recon==1 and n.front==0,'a rest phase did not draft reconnaissance only')
  assert(storage.fed_link.savings and storage.fed_link.savings.points==4,'a draft without a raid cleared funded savings')
end
print('PASS savings hold fronts only')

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

-- Scout breeding follows the drafted pools right before wait: two fronts and
-- one reconnaissance option, the same-nest alternative, then incubate-scout,
-- then wait.
do
  local w=scene()
  w.f.enemy.get_evolution_factor=function() return 0 end
  local ids=w.draft(w.offer(600,0,2),600)
  assert(ids[1]:find('^raid:') and ids[2]:find('^lead:') and class(ids[3])=='recon','the draft lost its pools')
  assert(ids[#ids-1]=='incubate-scout' and ids[#ids]=='wait','scout breeding did not come right before wait: '..table.concat(ids,','))
end
print('PASS scout breeding follows the drafted pools, right before wait')

-- A maximal draft: two fronts, reconnaissance, a joint offensive, a massed
-- flank and the same-nest alternative. Scout breeding still fits before wait,
-- and the menu stays within the host's eight options.
local mobilization=require('campaign.mobilization')
local function maximal()
  local w=scene()
  w.f.enemy.get_evolution_factor=function() return 0 end
  local capacity,concentrate,ready=mobilization.capacity,mobilization.concentrate,joint.ready
  joint.ready=function() return true end
  local front='G0L0F0W0'
  local legs={{nest=w.nest,target=w.targets[1],count=4,front=front},{nest=w.nest,target=w.targets[2],count=4,front=front}}
  local mass={{nest=w.nest,target=w.targets[1],count=4,front=front,concentrated=true},
    {nest=w.nest,target=w.targets[1],count=4,front=front,concentrated=true}}
  mobilization.capacity=function() return 12,2,legs end
  mobilization.concentrate=function() return mass end
  local o=w.offer(600,0,2)
  o.free_fronts,o.saving_limit,o.recruit_limit=2,7,10
  local ids=w.draft(o,600)
  mobilization.capacity,mobilization.concentrate,joint.ready=capacity,concentrate,ready
  return ids,w
end
do
  local ids=maximal()
  assert(find(ids,'joint:') and find(ids,'mass:'),'the scene drafted no joint or massed option: '..table.concat(ids,','))
  assert(#ids==8 and ids[7]=='incubate-scout' and ids[8]=='wait','the maximal draft broke the eight-option limit: '..table.concat(ids,','))
end
print('PASS a maximal draft keeps scout breeding and wait within eight options')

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
  assert(open.front_gate=='no_credits' and open.free_fronts==0,'the emptied bank did not gate the fronts')
  local ids={}
  for i,v in ipairs(menu or {}) do ids[i]=v.id end
  assert(tally(ids).recon==1 and tally(ids).front==0,'the purchase discarded the reconnaissance draft: '..table.concat(ids,','))
end
print('PASS a plan purchase that empties the bank keeps reconnaissance')

-- A lead held as the plan's focus, offered again from another member under
-- the same pursuit, is not drafted twice.
do
  local w=scene()
  local fronts=require('campaign.front_recruits')
  local current,capacity=intel.current_report,fronts.lead_capacity
  intel.current_report=function() return {} end
  fronts.lead_capacity=function() return 3 end
  local focus={source='intel',nest=w.nest,kind='lead',id='lead:99:77:100',pursuit='card:77',contact_id=77,report={},
    position={x=40,y=40},limit=3,label='Advance to last reported radar'}
  storage.fed_link.plan={id='focus',focus=focus,expires=1800,enforced_until=1800,sector='nauvis/0,0',
    author='mother-brain',reference='test-focus'}
  local ids=w.draft(w.offer(600,0,2),600)
  intel.current_report,fronts.lead_capacity=current,capacity
  local leads=0
  for _,id in ipairs(ids) do if id:find('^lead:') then leads=leads+1 end end
  assert(leads==1,'the focused lead was drafted twice: '..table.concat(ids,','))
end
print('PASS a focused lead offered from another member is drafted once')

-- A lead is sized on the units that would march: a slow seventh unit beyond
-- the six of a report-less lead does not reject it.
do
  local fronts=require('campaign.front_recruits')
  local capacity=fronts.capacity
  local fast,slow={prototype={speed=.3}},{prototype={speed=.01}}
  fronts.capacity=function() return 7,{fast,fast,fast,fast,fast,fast,slow} end
  local spec={nest={position={x=0,y=0}},position={x=150,y=0},fresh_until=2000}
  local count=fronts.lead_capacity(nil,spec,0,{},{})
  fronts.capacity=capacity
  assert(count==6,'a slow unit that would not march rejected the lead: '..count)
  -- The march is timed at the group pace: 150 tiles at half of 0.3 take
  -- 1,000 ticks after the 90-tick muster, not 500.
  fronts.capacity=function() return 6,{fast,fast,fast,fast,fast,fast} end
  spec.fresh_until=1089
  local late=fronts.lead_capacity(nil,spec,0,{},{})
  spec.fresh_until=1090
  local timely=fronts.lead_capacity(nil,spec,0,{},{})
  fronts.capacity=capacity
  assert(late==0,'a lead that arrives after its window at the group pace was offered: '..late)
  assert(timely==6,'a lead that arrives within its window at the group pace was rejected: '..timely)
end
print('PASS lead capacity counts the travel of the units that march')

-- The released host's contract holds on every option of a maximal Phase 1 draft.
do
  local ids,w=maximal()
  assert(#w.s.proposed==#ids,'the drafted candidates differ from the sent menu')
  dofile('qa/lua/host_contract.lua')(w.s.proposed,'maximal draft')
end
print('PASS a maximal draft keeps the host contract on ids, labels and size')
