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

-- 600 new nests on a full registry: each insert evicts exactly one entry,
-- the least recently witnessed. Never-witnessed entries go first, in the
-- order they were registered; nests that keep witnessing stay.
do
  local _,s,spawn=world()
  local registry=require('field.nest_registry')
  local witnessing={}
  for i=1,LIMIT do
    local n=spawn(i)
    if i%2==0 then witnessing[n.unit_number]=true end
  end
  local total=0
  for i=1,600 do
    game.tick=i
    for _,id in ipairs(require('field.ordered').keys(witnessing)) do registry.witness(s,id,i) end
    local before={}
    for _,e in ipairs(s.nests) do before[e.id]=e end
    local cost=visits(s,function() spawn(LIMIT+i) end)
    total=total+cost
    local gone={}
    for id in pairs(before) do if not s.index[id] then gone[#gone+1]=id end end
    assert(#gone==1,'one insert must evict exactly one entry')
    local evicted=before[gone[1]]
    assert(not witnessing[gone[1]],'a witnessing nest was evicted')
    for _,e in pairs(before) do
      assert(e.witnessed or not evicted.witnessed,'a witnessed entry was evicted while a never-witnessed one waited')
      assert(evicted.witnessed or e.witnessed or e.id>=evicted.id,'never-witnessed entries did not go in registration order')
    end
  end
  for id in pairs(witnessing) do assert(s.index[id],'a witnessing nest left the registry') end
  consistent(s)
  -- Per insert: the evicted entry, its queue neighbor, the new entry's base
  -- members and the queue end it joins, plus the slot write: at most 6 reads.
  assert(total/600<=6,'eviction is not amortized constant: '..total/600)
end

-- An alarm a nest raises and a hit it observes are witnessed at that tick.
do
  local f,s,spawn=world()
  local intel=require('field.intelligence')
  local a,b=spawn(1),spawn(2)
  intel.alarm(s,a,70,{experience=true})
  intel.impact(s,b,f.entity('radar','radar',260,0,f.player),80)
  assert(s.nests[1].witnessed==70 and s.nests[2].witnessed==80,'an observation was not witnessed')
end

-- Without never-witnessed entries the least recently witnessed goes first.
do
  local _,s,spawn=world()
  local registry=require('field.nest_registry')
  local nests={}
  for i=1,LIMIT do nests[i]=spawn(i) end
  for i=1,LIMIT do registry.witness(s,nests[i].unit_number,i) end
  registry.witness(s,nests[2].unit_number,1000)
  game.tick=1000
  local newcomer=spawn(LIMIT+1)
  assert(not s.index[nests[1].unit_number],'the least recently witnessed entry stayed')
  registry.witness(s,newcomer.unit_number,1001)
  spawn(LIMIT+2)
  assert(not s.index[nests[3].unit_number] and s.index[nests[2].unit_number] and s.index[newcomer.unit_number],
    'a newer witness did not protect its entry')
  consistent(s)
end

-- Eviction is least recently witnessed per base: a witness at one member
-- witnesses its whole base, and a nest joining a witnessed base takes the
-- base's time. A long-silent base loses its nest before an active base's
-- members that never witnessed anything themselves.
do
  local _,s,spawn,_,bases=world()
  local registry=require('field.nest_registry')
  local silent=spawn(1)
  local active,quiet_mate=spawn(2),spawn(2,10)
  assert(bases.of(s,active)==bases.of(s,quiet_mate),'the active base did not form')
  registry.witness(s,silent.unit_number,10)
  for i=3,LIMIT-2 do registry.witness(s,spawn(i).unit_number,500) end
  registry.witness(s,active.unit_number,1000)
  local late=spawn(2,20)
  assert(bases.of(s,late)==bases.of(s,active) and s.nests[s.index[late.unit_number]].witnessed==1000,
    'a nest joining a witnessed base did not take its time')
  game.tick=1000
  registry.witness(s,spawn(LIMIT+1).unit_number,1000)
  assert(not s.index[silent.unit_number],'the long-silent base kept its nest')
  assert(s.index[quiet_mate.unit_number] and s.index[late.unit_number],'an active base lost a member first')
  consistent(s)
end

-- With 400 of 512 entries protected at the old end, eviction stays amortized
-- constant: a walk passes the protected run once and moves it behind the
-- newest entry, so it is passed again only after the 112 unprotected entries
-- went. Per insert that adds 400/112 (about 3.6) reads on average to the
-- same inserts without protection; the bound allows one read more.
do
  local function average(protect)
    local _,s,spawn=world()
    local registry=require('field.nest_registry')
    local nests={}
    for i=1,LIMIT do
      nests[i]=spawn(i)
      registry.witness(s,nests[i].unit_number,i)
    end
    s.missions={}
    for i=1,protect do s.missions[i]={base=require('field.bases').of(s,nests[i]).id} end
    local total,inserts=0,336
    for i=1,inserts do
      game.tick=LIMIT+i
      total=total+visits(s,function() registry.witness(s,spawn(LIMIT+i).unit_number,LIMIT+i) end)
    end
    for i=1,protect do assert(s.index[nests[i].unit_number],'a protected entry was evicted') end
    consistent(s)
    return total/inserts
  end
  local free,held=average(0),average(400)
  assert(held<=free+400/112+1,'eviction with a protected run is not amortized constant: '..held..' against '..free)
end

-- A base whose notebook holds a card younger than report_ticks keeps its
-- nests through 10,000 spawn events while it is the least recently witnessed;
-- once the card ages out it goes within one turn of the queue, since each
-- protected pass moved it to the newest end. Every other nest witnesses on
-- arrival.
do
  local f,s,spawn,_,bases=world()
  local intel=require('field.intelligence')
  local registry=require('field.nest_registry')
  local guarded=spawn(1)
  intel.impact(s,guarded,f.entity('radar','radar',160,0,f.player),0)
  assert(#bases.book(s,guarded).cards==1 and s.nests[1].witnessed==0)
  local function arrive(i)
    local n=spawn(i)
    registry.witness(s,n.unit_number,game.tick+1)
  end
  for i=2,LIMIT do arrive(i) end
  for i=1,10000 do
    game.tick=math.floor(i*bases.report_ticks/10000)
    arrive(LIMIT+i)
    assert(s.index[guarded.unit_number],'a nest with a fresh card was evicted')
  end
  consistent(s)
  local id=bases.of(s,guarded).id
  game.tick=bases.report_ticks+1
  local inserts=0
  while s.index[guarded.unit_number] and inserts<LIMIT do
    inserts=inserts+1
    arrive(LIMIT+10000+inserts)
  end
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

-- Visits witness nothing: a nest the census samples on every pass is
-- evicted in its turn, while a nest that witnessed something keeps its place.
do
  local _,s,spawn=world()
  local registry=require('field.nest_registry')
  local budget=require('campaign.wave_budget')
  local rules=budget.rules{difficulty='medium'}
  local bank=budget.new(0,rules)
  local nests={}
  for i=1,LIMIT do nests[i]=spawn(i) end
  local drafted=nests[2]
  local tick=1800
  local function census()
    bank.census_next=1
    budget.advance(bank,rules,tick,s)
    tick=tick+120
  end
  for i=1,2 do
    census()
    registry.witness(s,drafted.unit_number,tick)
    local cost=visits(s,function() spawn(LIMIT+i) end)
    assert(cost<=LIMIT+1,'an insert visited more than one lap')
  end
  assert(not s.index[nests[1].unit_number] and not s.index[nests[3].unit_number],
    'a nest only the census visited kept its place')
  assert(s.index[drafted.unit_number],'a witnessing nest was evicted')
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

-- Registries from second-chance eviction line their entries up as never
-- witnessed, in slot order, and drop the use flag and the hand.
do
  local _,s,spawn,combat=world()
  for i=1,4 do spawn(i) end
  s.queues,s.replace=nil,1
  for _,e in ipairs(s.nests) do e.used,e.queue,e.older,e.newer=true,nil,nil,nil end
  combat.migrate(s)
  assert(s.replace==nil and s.queues.fresh.oldest==s.nests[1].id and s.queues.fresh.newest==s.nests[4].id)
  for i,e in ipairs(s.nests) do
    assert(e.used==nil and e.queue=='fresh','migration kept the use flag')
    assert(e.newer==(s.nests[i+1] and s.nests[i+1].id),'migration lost the slot order')
  end
end

print('PASS nest registry: least recently witnessed eviction, protected bases, refused inserts, bounded visits, visits without witness, scent rows and migration')
