local trials=require('campaign.brood_trials')
local brief=require('campaign.strategy_brief')
local ratios={melee=.25,balanced=.5,ranged=.75}
local now=0
local sector='nauvis/0,0'
local function field()
  storage={}
  now=0
end
local function record(mix,damage,patch)
  now=now+120
  local r={sector=sector,front='G2L0F0W0',objective='radar',target_id=100+now,
    cost=8,max_health=100,initial_health=100,damage=damage,melee=8-8*ratios[mix],ranged=8*ratios[mix],
    started=now-60,dead_melee=0,dead_ranged=0,observed=true}
  for k,v in pairs(patch or {}) do r[k]=v end
  return trials.record(r,now)
end
local function evidence()
  return trials.evidence(sector,'G2L0F0W0',now)
end
for _,best in ipairs{'melee','balanced','ranged'} do
  field()
  for round=1,2 do
    for _,mix in ipairs{'balanced','ranged','melee'} do
      assert(record(mix,best==mix and 90 or 10))
    end
  end
  local e=evidence()
  assert(e.preferred_ranged==ratios[best] and e.comparisons==4,'three-way winner: '..best)
  assert(e.melee_wins==(best=='melee' and 2 or 0) and e.ranged_wins==(best=='ranged' and 2 or 0))
  assert(trials.evidence(sector,'other',now).ranged==.5)
  assert(trials.evidence(sector,'G2L0F0W0',now,{valid=true,name='stone-wall',health=100,max_health=100}).ranged==.5)
  if best=='melee' then
    assert(e.ranged==.25)
    local comp=trials.summary(now).latest_comparison
    assert(comp.melee_heavy and comp.melee_heavy.ranged==2 and comp.balanced.ranged==4)
    local note=brief.for_target({target={valid=true,name='radar',health=100,max_health=100,position={x=0,y=0}},
      front='G2L0F0W0'},now,true)
    assert(note:find('2 melee%-heavy') and note:find('Current preference: 25%% ranged'))
    local stored=storage.fed_brood_trials.fronts[sector..'\nG2L0F0W0']
    for _,r in ipairs(stored) do if r.mix=='melee' then r.mix=nil end end
    assert(evidence().preferred_ranged==.25,'0.7.3 rows with actual counts remain readable')
    assert(record('melee',0) and evidence().ranged==.5,'poor result needs a new control')
  end
end
field()
local chosen={}
for i=1,14 do
  local fraction=evidence().ranged
  local mix=fraction==.25 and 'melee' or fraction==.75 and 'ranged' or 'balanced'
  if i<=3 then assert(mix==({'balanced','ranged','melee'})[i],'opening trial '..i..' chose '..mix) end
  chosen[mix]=(chosen[mix] or 0)+1
  assert(record(mix,mix=='melee' and 90 or 10))
end
assert(chosen.melee>=2 and chosen.ranged>=2 and chosen.balanced>=2 and evidence().preferred_ranged==.25,
  'the learner must discover a melee advantage from ordinary play')
field()
assert(record('balanced',10))
local opening_note=brief.for_target({target={valid=true,name='radar',health=100,max_health=100,position={x=0,y=0}},
  front='G2L0F0W0'},now,true)
assert(opening_note:find('0 comparable pairs') and opening_note:find('Current preference: 50%% ranged'))
assert(record('melee',90,{cost=9}))
assert(evidence().comparisons==0,'different paid cost cannot choose the winner')
assert(not record('melee',90,{uncertain=true}) and not record('melee',90,{observed=false}))
assert(not record('ranged',90,{front='unknown'}))
field()
do
  local partial='G1L0F0W1P324+'
  assert(record('balanced',10,{front=partial,target_id=17}) and record('melee',90,{front=partial,target_id=17}),
    'witnessed results on a partially observed front are local evidence')
  assert(trials.evidence(sector,partial,now).samples==2 and trials.evidence(sector,partial,now).partial)
  assert(trials.evidence(sector,partial,now).comparisons==1)
  assert(record('balanced',10,{front=partial,target_id=18}))
  assert(trials.evidence(sector,partial,now).comparisons==0,'partial view cannot match a different physical objective')
  assert(trials.evidence(sector,partial:sub(1,-2),now).samples==0,'partial sightings cannot certify a full front')
end
local function roster(mix,tier,health)
  local cohort={}
  for i=1,8 do
    local role=i<=8*ratios[mix] and 'spitter' or 'biter'
    cohort[i]={name=tier..'-'..role,health=health,max_health=100}
  end
  return trials.roster(cohort)
end
assert(record('balanced',10,{roster=roster('balanced','small',100)}))
assert(record('melee',90,{roster=roster('melee','behemoth',100)}) and evidence().comparisons==0)
assert(record('balanced',10,{roster=roster('balanced','behemoth',40)}) and evidence().comparisons==0)
assert(record('balanced',10,{roster=roster('balanced','behemoth',100)}) and evidence().comparisons==1)
-- Use the normal two-phase path: observed physical roster, then the restricted
-- joint roster. Both phases must agree even when the lowest IDs are all biters.
local fronts=require('campaign.front_recruits')
local contacts=require('field.contact_map')
for _,best in ipairs{'melee','balanced','ranged'} do
  local f=dofile('qa/lua/front_fixture.lua')()
  now=0
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local target=f.entity('radar','radar',12,0,f.player)
  local key=contacts.front_key(nest,target)
  local s={operations={},nests={{nest=nest}},index={[nest.unit_number]=1}}
  for i=1,12 do f.guard(nest,'small-biter') end
  for i=1,12 do f.guard(nest,'small-spitter') end
  for round=1,2 do
    for _,mix in ipairs{'balanced','ranged','melee'} do
      assert(record(mix,mix==best and 90 or 10,{front=key}))
    end
  end
  local rules={recruit_limit=8,experience=true}
  local cap,roster=fronts.capacity(s,nest,target,now,rules,{},key)
  rules.joint_roster={}
  local function ranged(members)
    local count=0
    for _,unit in ipairs(members) do
      if unit.name=='small-spitter' then count=count+1 end
    end
    return count
  end
  for _,unit in ipairs(roster) do rules.joint_roster[unit.unit_number]=unit end
  assert(cap==8 and ranged(roster)==cap*ratios[best],'wrong roster in the forecast for '..best)
  local group,_,count,actual_front,requested=fronts.recruit(s,nest,target,now,rules,cap)
  assert(group and count==cap and actual_front==key and requested==ratios[best] and ranged(group.members)==cap*ratios[best])
  for _,unit in ipairs(group.members) do assert(rules.joint_roster[unit.unit_number]==unit) end
end
for _,initial in ipairs{'ranged','melee'} do
  field()
  local replacement=initial=='melee' and 'ranged' or 'melee'
  for round=1,2 do
    for _,mix in ipairs{'balanced','ranged','melee'} do assert(record(mix,mix==initial and 90 or 20)) end
  end
  assert(evidence().preferred_ranged==ratios[initial])
  local delay,misses=nil,0
  for i=1,32 do
    local fraction=evidence().ranged
    local mix=fraction==.25 and 'melee' or fraction==.75 and 'ranged' or 'balanced'
    if mix~=replacement then misses=misses+1 end
    assert(record(mix,mix==replacement and 95 or 5))
    if evidence().preferred_ranged==ratios[replacement] then delay=delay or i
    elseif delay then error('unchanged conditions reverted the learned preference') end
  end
  assert(delay and delay<=16 and misses<=20,'front failed to adapt within a full rolling history')
  print(string.format('Composition reversal %s to %s: %d trials, %d/32 non-optimal probes',initial,replacement,delay,misses))
end
-- The evidence holds only what a decision reads: no supply shortage and no
-- loss counters, and a trial row keeps no requested mix.
assert(record('melee',10,{requested_ranged=.75}))
local e=evidence()
for _,unread in ipairs{'shortage','melee_losses','approach_trials','engaged_trials'} do
  assert(e[unread]==nil,'the evidence still holds '..unread)
end
local rows=storage.fed_brood_trials.fronts[sector..'\nG2L0F0W0']
assert(rows[#rows].requested_ranged==nil,'a trial row still keeps its requested mix')
print('PASS three recruitment ratios, independent controls, fair cost, old rows, periodic tests and uncertainty')
