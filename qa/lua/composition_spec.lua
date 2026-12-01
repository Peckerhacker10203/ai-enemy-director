-- The composition trials (spec 5.5.3, 5.5.5): each base keeps, per front,
-- the outcomes of its waves by preset, at most 16 per front across at most
-- 64 fronts, and the consecutive failures of each preset since the last
-- success there. Only recent outcomes are evidence, and only with past
-- experience enabled.
local trials=require('campaign.brood_trials')
local FRONT='nauvis/6,0'
local function field()
  storage={}
  settings={global={['fed-experience']={value=true}}}
end

-- Successes and failures by preset; a failure extends the preset's run of
-- failures, a success ends every run at the front.
field()
assert(trials.record(3,FRONT,'siege-line','failure',100))
assert(trials.record(3,FRONT,'siege-line','failure',200))
assert(trials.record(3,FRONT,'flood','failure',300))
local e=trials.evidence(3,FRONT,400)
assert(e.samples==3 and e.failures['siege-line']==2 and e.failures.flood==1 and next(e.successes)==nil)
assert(e.streaks['siege-line']==2 and e.streaks.flood==1)
assert(trials.record(3,FRONT,'flood','success',400))
e=trials.evidence(3,FRONT,500)
assert(e.samples==4 and e.successes.flood==1 and next(e.streaks)==nil,'a success left a run of failures')
-- The evidence is a copy: reading it changes nothing stored.
e.streaks.flood=9
e.successes.flood=9
assert(trials.evidence(3,FRONT,500).successes.flood==1 and next(trials.evidence(3,FRONT,500).streaks)==nil)
-- Each base and front keeps its own.
assert(trials.evidence(4,FRONT,500).samples==0 and trials.evidence(3,'nauvis/9,9',500).samples==0)
print('PASS outcomes by preset and runs of failures per base and front')

-- Recent outcomes only: a row older than 36,000 ticks is no evidence, while
-- the run of failures stays until a success.
field()
assert(trials.record(3,FRONT,'shore','failure',0))
assert(trials.record(3,FRONT,'shore','failure',100))
e=trials.evidence(3,FRONT,36050)
assert(e.samples==1 and e.failures.shore==1 and e.streaks.shore==2)
assert(trials.evidence(3,FRONT,36101).samples==0 and trials.evidence(3,FRONT,36101).streaks.shore==2)
assert(trials.evidence(3,FRONT,50).samples==1,'an outcome counted before its tick')
print('PASS outcomes older than 36,000 ticks are no evidence')

-- At most 16 outcomes per front, the oldest dropped; at most 64 fronts, the
-- first kept dropped.
field()
for i=1,17 do assert(trials.record(3,FRONT,i==1 and 'shore' or 'flood','success',i)) end
e=trials.evidence(3,FRONT,100)
assert(e.samples==16 and e.successes.flood==16 and not e.successes.shore)
for i=1,64 do assert(trials.record(3,'nauvis/'..i..',1','nests','failure',i)) end
assert(trials.evidence(3,FRONT,100).samples==0,'the first front outlived 64 newer ones')
assert(trials.evidence(3,'nauvis/1,1',100).samples==1 and #storage.fed_brood_trials.order==64)
print('PASS at most 16 outcomes per front across 64 fronts')

-- The summary over every front for the support report.
field()
assert(trials.record(3,FRONT,'siege-line','failure',100))
assert(trials.record(3,FRONT,'laser-shield','success',200))
assert(trials.record(4,FRONT,'laser-shield','success',300))
assert(trials.record(5,FRONT,'flood','failure',0))
local summary=trials.summary(36050)
assert(summary.fronts==2 and summary.samples==3,'summary '..summary.fronts..'/'..summary.samples)
assert(summary.successes['laser-shield']==2 and summary.failures['siege-line']==1 and not summary.failures.flood)
print('PASS the summary counts recent outcomes by preset over every front')

-- Without past experience nothing is kept or read; malformed outcomes are
-- refused.
field()
assert(trials.record(3,FRONT,'flood','failure',100))
settings.global['fed-experience'].value=false
assert(not trials.record(3,FRONT,'flood','failure',200))
assert(trials.evidence(3,FRONT,300).samples==0 and next(trials.evidence(3,FRONT,300).streaks)==nil)
assert(trials.summary(300).samples==0)
settings.global['fed-experience'].value=true
assert(trials.evidence(3,FRONT,300).samples==1)
for _,bad in ipairs{
    {nil,FRONT,'flood','failure',1},{1.5,FRONT,'flood','failure',1},{3,'','flood','failure',1},
    {3,string.rep('x',81),'flood','failure',1},{3,FRONT,'','failure',1},{3,FRONT,'flood','done',1},
    {3,FRONT,'flood','failure',-1},{3,FRONT,'flood','failure',1.5}} do
  assert(not trials.record(bad[1],bad[2],bad[3],bad[4],bad[5]),'a malformed outcome was kept')
end
assert(trials.evidence(3,FRONT,300).samples==1)
print('PASS outcomes are kept only with past experience and in their shape')

-- Field effects stay apart from the outcomes, per sector and defense layout.
field()
trials.note('nauvis/6,0','G1L0F0W0','repair',100)
assert(trials.effects('nauvis/6,0','G1L0F0W0',200).repair and trials.evidence(3,FRONT,200).samples==0)
print('PASS field effects are kept apart from the composition outcomes')
