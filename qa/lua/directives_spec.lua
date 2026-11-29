package.path='mod/?.lua;'..package.path
local d=require('campaign.directives')
local link={session='a'}
local state={credits=8}
local rules={recruit_max=60,front_limit=3,recruit_limit=8}
local menu={{kind='objective',id='raid:1:4',front='G1L0F0W0',capacity=8},{id='wait'}}
assert(d.due(link,state,menu,rules,'nauvis/0,0',600,1))
d.sent(link,menu,'nauvis/0,0',600,1)
d.accept(link,'pressure',1,620,'nauvis/0,0')
assert(not d.due(link,state,menu,rules,'nauvis/0,0',9600,1),'unchanged opportunity prompted twice')
local next_menu={{kind='objective',id='raid:1:8',front='G0L2F0W0',capacity=12},{id='wait'}}
assert(d.due(link,state,next_menu,rules,'nauvis/0,0',9600,1),'material change suppressed')
assert(not d.due(link,{credits=0},next_menu,rules,'nauvis/0,0',9600,1),'unfunded call')
d.accept(link,'save:12',1,9650,'nauvis/0,0')
assert(d.hold(link,'nauvis/0,0','objective',state.credits,9700,1))
assert(not d.hold(link,'nauvis/0,0','defend',state.credits,9700,1))
assert(d.hold(link,'nauvis/0,0','objective',12,9700,1),'funded origin spent before strategy answered')
assert(not d.hold(link,'nauvis/0,0','objective',8,20000,1))
assert(not d.hold(link,'nauvis/0,0','objective',8,9701,2))
assert(not d.due(link,state,next_menu,rules,'nauvis/0,0',9700,1))
state.credits=12
assert(d.due(link,state,next_menu,rules,'nauvis/0,0',9700,1),'funded savings threshold did not wake planner')
d.sent(link,next_menu,'nauvis/0,0',9700,1)
assert(not d.due(link,state,next_menu,rules,'nauvis/0,0',10000,1))
assert(d.hold(link,'nauvis/0,0','objective',12,10000,1))
d.accept(link,'pressure',1,10005,'nauvis/0,0')
assert(not link.savings,'answered review did not release funds')
local guard={session='b'}
local source={nest={},target={}}
d.accept(guard,'save:18',1,120,'nauvis/1,0',source)
local offer={saving_limit=20,recruit_limit=6}
local seen={{id='raid:1:4',capacity=6,ready=17,kind='objective',nest=source.nest,target=source.target}}
assert(d.threshold(6,seen,offer)==9,'the bank must be able to grow beyond current cash')
assert(d.threshold(17,seen,offer)==nil,'never promise a larger group than the nests can supply')
assert(not d.due(guard,{credits=6},seen,offer,'nauvis/9,0',240,1),'another sector woke a reserved bank')
d.reconcile(guard,offer,seen,{},235,1)
assert(guard.savings,'another origin invalidated the promised group')
d.reconcile(guard,offer,seen,source.nest,240,1)
assert(not guard.savings,'lost physical stock left a stranded reservation')
d.accept(guard,'save:18',1,250,'nauvis/1,0')
d.reconcile(guard,{saving_limit=10},seen,'nauvis/8,0',260,1)
assert(not guard.savings,'reduced map capacity left an impossible target')
storage={fed_director={spent=10}}
d.accept(guard,'save:15',1,300,'nauvis/1,0')
assert(d.hold(guard,'nauvis/2,0','brood',6,305,1),'paid eggs consumed reserved credits')
assert(not d.hold(guard,'nauvis/2,0','scout',6,305,1),'savings held a scout paid from recon credits')
storage.fed_director.spent=12
for _,kind in ipairs{'scout','trail','escort','relay','search','probe','survey'} do
  assert(not d.hold(guard,'nauvis/2,0',kind,6,320,1),'savings held reconnaissance: '..kind)
end
assert(not d.hold(guard,'nauvis/2,0','defend',6,320,1),'emergency defense blocked')
assert(d.hold(guard,'nauvis/2,0','objective',15,330,1),'a different front spent the just-funded reservation')
local multi={session='m'}
d.accept(multi,'save-fronts:180',2,500,'nauvis/0,0')
local shared={recruit_limit=60,saving_limit=60,bank_room=180,mobilizable=180,mobilized_fronts=3}
assert(d.hold(multi,'nauvis/2,0','objective',110,505,2),'multi-front savings did not survive a rotation')
assert(not d.due(multi,{credits=120},menu,shared,'nauvis/2,0',510,2),'multi-front savings woke early')
assert(d.due(multi,{credits=180},menu,shared,'nauvis/2,0',525,2),'fully funded three-front plan cannot wake')
d.sent(multi,menu,'nauvis/2,0',525,2,shared)
assert(multi.savings and d.hold(multi,'nauvis/2,0','objective',180,526,2),'pending review lost the multi-front balance')
d.accept(multi,'pressure',2,527,'nauvis/2,0')
assert(not multi.savings,'answered review still blocked authorized departures')
d.accept(multi,'save-fronts:120',2,530,'nauvis/0,0')
shared.mobilizable=60
d.reconcile(multi,shared,menu,'nauvis/1,0',540,2)
assert(not multi.savings,'a lost front left a stranded multi-front reservation')
print('PASS funded, edge-triggered strategic requests and expiring reserve')

local battle={session='fronts'}
local a,b='nauvis/0,0','nauvis/2,0'
local raids={{id='raid:1:2',kind='objective',area=a,capacity=8},
  {id='raid:3:4',kind='objective',area=b,capacity=8}}
d.sent(battle,raids,a,600,1)
d.accept(battle,'reserve',1,630,a)
d.outcome(battle,'nauvis/99,99','raid','failure',700)
assert(not d.due(battle,state,raids,rules,a,3000,1),'unrelated defeat reopened this menu')
d.outcome(battle,b,'raid','failure',800)
assert(d.due(battle,state,raids,rules,a,3000,1),'new setback at second front did not wake planner')
d.sent(battle,raids,a,3000,1)
d.accept(battle,'reserve',1,3030,a)
assert(not d.due(battle,state,raids,rules,a,6000,1),'one setback repeatedly woke planner')
print('PASS relevant evidence wakes matching strategic fronts exactly once')

local campaign={session='abc'}
d.accept(campaign,'test-route',1,20,a,{goal=99},'mother-brain','p1')
assert(campaign.plan.stage=='recon' and campaign.plan.goal==99)
d.outcome(campaign,a,'probe','success',24,'other',99)
assert(campaign.plan.stage=='recon','another expedition changed a campaign')
d.outcome(campaign,a,'probe','success',30,'p1',99)
assert(campaign.plan.stage=='exploit','a returned, confirmed route did not advance its campaign')
d.outcome(campaign,b,'raid','failure',35,'p1',99)
assert(campaign.plan,'a different front aborted a live campaign')
d.outcome(campaign,a,'raid','partial',40,'p1',99)
assert(not campaign.plan,'review must replace an unsuccessful, completed exploitation')
d.accept(campaign,'test-route',1,50,a,{goal=99},'liquid','p2')
d.outcome(campaign,a,'probe','success',60,'p2',nil)
assert(not campaign.plan,'clear ground was mistaken for a confirmed open route')
print('PASS bounded route campaigns advance only on matching, returned evidence')

for _,author in ipairs{'mother-brain','liquid','laya'} do
  storage.fed_director.credits=80
  d.accept(campaign,'test-route',1,100,a,{goal=99,origin=8},author,'conditional')
  assert(campaign.plan.reserve_floor==79,'conditional recon left the other groups unreserved')
  assert(not d.due(campaign,state,raids,rules,a,101,1),'routine planning displaced active conditional recon')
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
