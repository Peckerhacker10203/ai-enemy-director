package.path='mod/?.lua;'..package.path
local d=require('campaign.directives')
local link={session='a'}
local state={credits=8}
local rules={recruit_max=60,front_limit=3,recruit_limit=8}
local menu={{kind='colony',id='supply:1:4',front='G1L0F0W0',capacity=8},{id='wait'}}
assert(d.due(link,state,menu,rules,'nauvis/0,0',600,1))
d.sent(link,menu,'nauvis/0,0',600,1)
d.accept(link,'reserve',1,620,'nauvis/0,0')
assert(not d.due(link,state,menu,rules,'nauvis/0,0',9600,1),'unchanged opportunity prompted twice')
local next_menu={{kind='colony',id='supply:1:8',front='G0L2F0W0',capacity=12},{id='wait'}}
assert(d.due(link,state,next_menu,rules,'nauvis/0,0',9600,1),'material change suppressed')
assert(not d.due(link,{credits=0},next_menu,rules,'nauvis/0,0',9600,1),'unfunded call')
-- Every attack is a commanded wave: no plan saves for a raid or holds the
-- bank for one (spec 5.2.12).
d.accept(link,'save:12',1,9650,'nauvis/0,0')
assert(not link.savings and d.hold==nil and d.threshold==nil and d.reconcile==nil,'a plan still saves for a raid')
print('PASS funded, edge-triggered strategic requests and expiring reserve')

local battle={session='fronts'}
local a,b='nauvis/0,0','nauvis/2,0'
local fronts={{id='supply:1:2',kind='colony',area=a,capacity=8},
  {id='supply:3:4',kind='colony',area=b,capacity=8}}
d.sent(battle,fronts,a,600,1)
d.accept(battle,'reserve',1,630,a)
d.outcome(battle,'nauvis/99,99','defend','failure',700)
assert(not d.due(battle,state,fronts,rules,a,3000,1),'unrelated defeat reopened this menu')
d.outcome(battle,b,'defend','failure',800)
assert(d.due(battle,state,fronts,rules,a,3000,1),'new setback at second front did not wake planner')
d.sent(battle,fronts,a,3000,1)
d.accept(battle,'reserve',1,3030,a)
assert(not d.due(battle,state,fronts,rules,a,6000,1),'one setback repeatedly woke planner')
print('PASS relevant evidence wakes matching strategic fronts exactly once')

local campaign={session='abc'}
d.accept(campaign,'test-route',1,20,a,{goal=99},'mother-brain','p1')
assert(campaign.plan.stage=='recon' and campaign.plan.goal==99)
d.outcome(campaign,a,'probe','success',24,'other',99)
assert(campaign.plan.stage=='recon','another expedition changed a campaign')
d.outcome(campaign,a,'probe','success',30,'p1',99)
assert(campaign.plan.stage=='exploit','a returned, confirmed route did not advance its campaign')
d.outcome(campaign,b,'defend','failure',35,'p1',99)
assert(campaign.plan,'a different front aborted a live campaign')
d.refresh(campaign,campaign.plan.expires+1,1,false)
assert(not campaign.plan,'an expired exploitation stayed')
d.accept(campaign,'test-route',1,50,a,{goal=99},'liquid','p2')
d.outcome(campaign,a,'probe','success',60,'p2',nil)
assert(not campaign.plan,'clear ground was mistaken for a confirmed open route')
print('PASS bounded route campaigns advance only on matching, returned evidence')

storage={fed_director={spent=10}}
for _,author in ipairs{'mother-brain','liquid','laya'} do
  storage.fed_director.credits=80
  d.accept(campaign,'test-route',1,100,a,{goal=99,origin=8},author,'conditional')
  -- Only the Mother Brain's plan holds the bank for its probe's follow-up (brain_hold_spec).
  assert(campaign.plan.stage=='recon' and (author=='mother-brain')==(campaign.plan.reserve_floor~=nil),
    'reconnaissance paid from recon credits held the main bank')
  assert(not d.due(campaign,state,fronts,rules,a,101,1),'routine planning displaced active conditional recon')
  d.outcome(campaign,a,'probe','success',125,'conditional',99)
  assert(campaign.plan.stage=='exploit' and not campaign.plan.reserve_floor,'returned scout failed to release the reserve')
  d.refresh(campaign,126,1,true)
  assert(not campaign.plan,'nest emergency failed to interrupt a conditional plan')
  d.accept(campaign,'verify-supply',1,160,a,{goal=22,origin=8,deadline=190},author,'outage')
  d.outcome(campaign,a,'survey','success',165,'outage',nil)
  assert(not campaign.plan,'a working machine was mistaken for a power outage')
  d.accept(campaign,'verify-supply',1,170,a,{goal=22,origin=8,deadline=190},author,'outage')
  d.outcome(campaign,a,'survey','success',175,'outage',22)
  assert(campaign.plan.stage=='exploit' and not campaign.plan.reserve_floor)
  d.refresh(campaign,191,1,false)
  assert(not campaign.plan,'expired outage sustained an old follow-up')
end
