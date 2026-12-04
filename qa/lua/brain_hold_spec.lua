-- The Mother Brain follow-up hold (spec 5.9.2): a Mother Brain plan may hold
-- main-bank credits for the follow-up of the probe it linked, only while that
-- probe is out, at most 3,600 ticks, released when the probe ends.
-- Reconnaissance itself never holds the bank, and with Mother Brain off nothing
-- is held. The plans are accepted as the planner accepts them: with the probe
-- they linked (probe_spec plays the planner).
package.path='mod/?.lua;'..package.path
local d=require('campaign.directives')
local area='nauvis/0,0'
storage={fed_director={credits=80,spent=10}}

local function link() return {session='s1'} end
-- What the planner passes for the linked mission of a plan question.
local function mission(goal,deadline) return {area=area,origin=8,goal=goal,deadline=deadline} end

-- The plan holds the bank for the probe it linked, as the reserve plan does: at
-- least half of the bank, at most six credits to spare.
local brain=link()
d.accept(brain,'test-route',1,100,area,mission(99,1900),'p1')
local plan=brain.plan
assert(plan.stage=='recon' and plan.goal==99,'the plan did not link its probe')
assert(plan.reserve_floor==74,'the plan holds no main-bank credits for its follow-up: '..tostring(plan.reserve_floor))
assert(plan.enforced_until==1901,'the hold does not last as long as the probe may be out: '..tostring(plan.enforced_until))
print('PASS a Mother Brain plan for a probe holds credits for its follow-up')

-- A small bank holds half, so the rest stays free.
storage.fed_director.credits=5
local small=link()
d.accept(small,'test-route',1,100,area,mission(99,1900),'p1')
assert(small.plan.reserve_floor==3,'a bank of five did not hold its half')
storage.fed_director.credits=0
local empty=link()
d.accept(empty,'test-route',1,100,area,mission(99,1900),'p1')
assert(empty.plan.reserve_floor==0,'an empty bank held credits')
storage.fed_director.credits=80
print('PASS the hold is half the bank at most six credits short of it')

-- Never longer than 3,600 ticks, whatever deadline the mission carries.
local long=link()
d.accept(long,'test-route',1,100,area,mission(99,100000),'p1')
assert(long.plan.enforced_until==3700,'the hold outlasted 3,600 ticks: '..tostring(long.plan.enforced_until))
print('PASS the hold ends 3,600 ticks after the plan at the latest')

-- Released when its probe ends, whichever way it ends.
local ended=link()
d.accept(ended,'test-route',1,100,area,mission(99,1900),'p1')
d.outcome(ended,area,'probe','success',130,'other')
assert(ended.plan.reserve_floor==74,'another expedition released the hold')
d.outcome(ended,area,'escort','success',135,'p1')
assert(ended.plan.reserve_floor==74,'a mission that is not its probe released the hold')
d.outcome(ended,area,'probe','success',140,'p1')
assert(ended.plan==nil,'the returned probe did not release the hold')
local lost=link()
d.accept(lost,'test-route',1,100,area,mission(99,1900),'p1')
d.outcome(lost,area,'probe','failure',140,'p1')
assert(lost.plan==nil,'a lost probe left its plan and hold')
local late=link()
d.accept(late,'test-route',1,100,area,mission(99,1900),'p1')
d.refresh(late,1901,1,false)
assert(late.plan==nil,'a probe that never returned kept the hold past the plan')
local alarm=link()
d.accept(alarm,'test-route',1,100,area,mission(99,1900),'p1')
d.refresh(alarm,200,1,true)
assert(alarm.plan==nil,'a nest alarm did not release the hold')
print('PASS the hold is released when the probe ends, the plan expires or a nest raises an alarm')

-- A draft that did not send the probe leaves nothing out to wait for, so the hold
-- ends with its plan; once the probe left, the later drafts keep the hold.
local unsent=link()
d.accept(unsent,'test-route',1,100,area,mission(99,1900),'p1')
d.drafted(unsent,false)
assert(unsent.plan==nil,'a draft without the probe kept the hold')
local sent=link()
d.accept(sent,'test-route',1,100,area,mission(99,1900),'p1')
d.drafted(sent,true)
for _=1,3 do d.drafted(sent,false) end
assert(sent.plan and sent.plan.reserve_floor==74,'a later draft ended the hold of a probe that is out')
local reserve=link()
d.accept(reserve,'reserve',1,100,area,nil,'p1')
d.drafted(reserve,false)
assert(reserve.plan and reserve.plan.reserve_floor==74,'a draft ended a reserve, which no probe ends')
print('PASS a probe that a draft did not send holds nothing')

-- A plan that linked no probe holds nothing for one.
local unlinked=link()
d.accept(unlinked,'test-route',1,100,area,nil,'p1')
assert(unlinked.plan.stage==nil and unlinked.plan.reserve_floor==nil and unlinked.plan.enforced_until==nil,
  'a plan without a linked probe held the bank')
print('PASS a plan without a probe holds nothing')

-- With Mother Brain off, or its session gone, nothing is held.
local off=link()
d.accept(off,'test-route',1,100,area,mission(99,1900),'p1')
off.session=nil
d.refresh(off,200,1,false)
assert(off.plan==nil,'a plan outlived its Mother Brain session')
print('PASS nothing is held once Mother Brain is off')
