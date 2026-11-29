package.path='mod/?.lua;'..package.path
local fixture=dofile('qa/lua/front_fixture.lua')
local LIMIT=512

-- A fresh world and registry. Nest i stands at x=100*i, so every nest founds
-- its own base unless a test places it beside another.
local function world()
  local f=fixture()
  defines.group_state={moving=1,finished=4}
  local combat=require('field.engagements')
  local s=combat.state()
  local function spawn(i,dx)
    local n=f.entity('unit-spawner','biter-spawner',100*i+(dx or 0),0,f.enemy)
    combat.on_spawned{entity=n}
    return n
  end
  return f,s,spawn,combat,require('field.bases')
end

-- Reads of registry slots while the call runs.
local function visits(s,call)
  local real,reads=s.nests,0
  s.nests=setmetatable({},{__index=function(_,k) reads=reads+1 return real[k] end,
    __newindex=function(_,k,v) real[k]=v end,__len=function() return #real end})
  call()
  s.nests=real
  return reads
end

-- The array stays dense and the index names exactly its slots.
local function consistent(s)
  local count=0
  for id,slot in pairs(s.index) do
    count=count+1
    assert(s.nests[slot].id==id,'the index points at another entry')
  end
  assert(count==#s.nests and #s.nests==LIMIT,'the registry lost density or index entries')
end

-- 600 new nests on a full registry: the hand clears a used entry once and
-- evicts the first unused one; nests the planner keeps touching stay.
do
  local _,s,spawn,combat=world()
  local touched={}
  for i=1,LIMIT do
    local n=spawn(i)
    if i%2==0 then touched[n.unit_number]=true end
  end
  local total=0
  for i=1,600 do
    for id in pairs(touched) do combat.touch(s,id) end
    local used,unused={},false
    for _,e in ipairs(s.nests) do
      used[e.id]=e.used
      unused=unused or not e.used
    end
    local cost=visits(s,function() spawn(LIMIT+i) end)
    -- Two laps of the hand, plus the evicted entry's base lookup.
    assert(cost<=2*LIMIT+1,'an insert visited more than two laps')
    total=total+cost
    local gone={}
    for id in pairs(used) do if not s.index[id] then gone[#gone+1]=id end end
    assert(#gone==1,'one insert must evict exactly one entry')
    assert(not touched[gone[1]],'a touched nest was evicted')
    assert(not unused or not used[gone[1]],'a used entry was evicted while an unused one waited')
  end
  for id in pairs(touched) do assert(s.index[id],'a touched nest left the registry') end
  consistent(s)
  assert(total/600<=4,'eviction is not amortized constant: '..total/600)
end

-- A base whose notebook holds a card younger than report_ticks keeps its
-- nests through 10,000 spawn events; once the card ages out it may go.
do
  local f,s,spawn,_,bases=world()
  local intel=require('field.intelligence')
  local guarded=spawn(1)
  intel.impact(s,guarded,f.entity('radar','radar',160,0,f.player),0)
  assert(#bases.book(s,guarded).cards==1)
  for i=2,LIMIT do spawn(i) end
  for i=1,10000 do
    game.tick=math.floor(i*bases.report_ticks/10000)
    spawn(LIMIT+i)
    assert(s.index[guarded.unit_number],'a nest with a fresh card was evicted')
  end
  consistent(s)
  local id=bases.of(s,guarded).id
  game.tick=bases.report_ticks+1
  for i=1,2*LIMIT do spawn(LIMIT+10000+i) end
  assert(not s.index[guarded.unit_number] and not s.bases[id],'an expired card still protected its base')
  consistent(s)
end

-- Active missions, operations and colony jobs protect every member of their
-- base; Task 20's mid-trip origin keeps its notebook.
do
  local _,s,spawn,_,bases=world()
  local a,b,c=spawn(1),spawn(2),spawn(3)
  local mate=spawn(1,10)
  assert(bases.of(s,mate)==bases.of(s,a),'the base-mate founded its own base')
  for i=4,LIMIT-1 do spawn(i) end
  s.missions={[1]={nest=a,base=bases.of(s,a).id}}
  s.operations={[2]={nest=b}}
  storage.fed_colonies={missions={[3]={spec={nest=c}}}}
  for i=1,3*LIMIT do spawn(LIMIT+i) end
  for _,n in ipairs{a,b,c,mate} do assert(s.index[n.unit_number],'an active job did not protect its base') end
  assert(bases.book(s,a),'the mission origin lost its notebook mid-trip')
  s.missions,s.operations,storage.fed_colonies={},{},nil
  for i=1,2*LIMIT do spawn(4*LIMIT+i) end
  for _,n in ipairs{a,b,c,mate} do assert(not s.index[n.unit_number],'a finished job still protected its base') end
  consistent(s)
end

-- A fully protected registry registers nothing new, in at most two laps. A
-- dead entry is always evictable and leaves its base.
do
  local f,s,spawn,combat,bases=world()
  local intel=require('field.intelligence')
  local nests={}
  for i=1,LIMIT do
    nests[i]=spawn(i)
    intel.impact(s,nests[i],f.entity('radar','radar',100*i+60,0,f.player),0)
  end
  local stranger=f.entity('unit-spawner','biter-spawner',-500,0,f.enemy)
  local origin=s.new_origin
  local cost=visits(s,function() combat.on_spawned{entity=stranger} end)
  assert(cost<=2*LIMIT,'a refused insert visited more than two laps')
  assert(not s.index[stranger.unit_number] and s.new_origin==origin,'a fully protected registry took a new nest')
  consistent(s)
  local attacker=f.entity('character','character',-495,0,f.player)
  assert(combat.on_damage{entity=stranger,cause=attacker,final_damage_amount=5,final_health=95,tick=0}==false,
    'an unregistered nest raised an alarm')
  assert(not s.index[stranger.unit_number])
  -- Inside the refusal window further births and hits refuse without a sweep.
  local dead=nests[300]
  local base=bases.of(s,dead).id
  dead.valid=false
  for tick=0,59 do
    game.tick=tick
    cost=visits(s,function()
      combat.on_spawned{entity=stranger}
      combat.on_damage{entity=stranger,cause=attacker,final_damage_amount=5,final_health=95,tick=tick}
    end)
    assert(cost==0,'a refusal inside the window swept the registry')
    assert(not s.index[stranger.unit_number],'an insert inside the refusal window registered a nest')
  end
  -- The first insert after the window sweeps again and frees the dead entry.
  game.tick=60
  combat.on_spawned{entity=stranger}
  assert(s.index[stranger.unit_number] and not s.index[dead.unit_number],'a dead entry was not evicted')
  assert(not s.bases[base],'the evicted dead nest stayed in its base')
  consistent(s)
end

-- Visits are no use: a nest the census samples on every pass is evicted
-- after one lap without use, while a drafted origin keeps its place.
do
  local _,s,spawn,combat=world()
  local budget=require('campaign.wave_budget')
  local rules=budget.rules{difficulty='medium'}
  local bank=budget.new(0,rules)
  local nests={}
  for i=1,LIMIT do nests[i]=spawn(i) end
  combat.migrate(s)
  for _,e in ipairs(s.nests) do e.used=true end
  local drafted=nests[2]
  local tick=1800
  local function census()
    bank.census_next=1
    budget.advance(bank,rules,tick,s)
    tick=tick+120
  end
  for i=1,2 do
    census()
    combat.touch(s,drafted.unit_number)
    local cost=visits(s,function() spawn(LIMIT+i) end)
    assert(cost<=2*LIMIT+1,'an insert visited more than two laps')
  end
  assert(not s.index[nests[1].unit_number] and not s.index[nests[3].unit_number],
    'a nest only the census visited kept its place')
  assert(s.index[drafted.unit_number],'a drafted origin was evicted')
  consistent(s)
end

-- A nest in the standing scent list, a trail-scouting origin, is protected
-- while its row stands.
do
  local _,s,spawn=world()
  local budget=require('campaign.wave_budget')
  storage.fed_director=budget.new(0,budget.rules{difficulty='medium'})
  local polluted=spawn(1)
  for i=2,LIMIT do spawn(i) end
  storage.fed_director.scent={{id=polluted.unit_number,value=50,tick=0}}
  for i=1,3*LIMIT do spawn(LIMIT+i) end
  assert(s.index[polluted.unit_number],'a scent-row nest was evicted')
  storage.fed_director.scent={}
  for i=1,2*LIMIT do spawn(4*LIMIT+i) end
  assert(not s.index[polluted.unit_number],'a nest kept its protection after its scent row went')
  consistent(s)
end

-- Old registries count every entry as used.
do
  local _,s,spawn,combat=world()
  for i=1,4 do spawn(i) end
  for _,e in ipairs(s.nests) do e.used=nil end
  combat.migrate(s)
  for _,e in ipairs(s.nests) do assert(e.used==true,'migration left an entry unused') end
end

print('PASS nest registry: clock eviction, protected bases, refused inserts, bounded visits, visits without use, scent rows and migration')
