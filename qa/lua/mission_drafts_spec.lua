-- The missions of the colonies (spec 5.9.3): a draft has one place for
-- reconnaissance, then building, and the first mission that may leave now leaves.
-- No model is asked for one. Every attack is a commanded wave (spec 5.2.12): no draft
-- starts a raid, a lead, a joint or a massed operation. A gated front never starts.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local brood=require('campaign.brood')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')
local missions=require('field.missions')

-- Scouts come from the notebook in play; here the nest reports two scouting
-- grounds so the reconnaissance place rotates.
intel.propose=function(_,n)
  local function spec(suffix,x,y)
    return {source='intel',nest=n,kind='scout',position={x=x,y=y},id='scout:'..n.unit_number..':'..suffix,limit=1}
  end
  return {spec('2:0',64,0),spec('0:2',0,64)}
end
intel.eligible=function() return true end
-- Every nest also has one colony job for the building places.
local JOB
colonies.propose=function(_,n)
  return {{id='colony:'..n.unit_number..':expand:1',nest=n,kind='colony',job='expand',min_count=4,capacity=8}}
end
colonies.valid=function() return true end

-- What the planner tried to start and what left: nothing leaves whose kind is held.
local tried,held
local launch=missions.launch
missions.launch=function(s,v,offer,tick)
  tried[#tried+1]=v.id
  if not held[v.kind] then return launch(s,v,offer,tick) end
end
colonies.launch=function(v,offer)
  tried[#tried+1]=v.id
  if not held.colony then return 'party:'..v.id,offer.recruit_limit end
end
brood.top_up_scouts=function() tried[#tried+1]='breed' end

bridge.request=function(role) error('the '..role..' model was asked for a mission') end

local function scene()
  tried,held={},{}
  local f=fixture()
  prototypes={item={},get_entity_filtered=function() return {} end}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  JOB='colony:'..nest.unit_number..':expand:1'
  combat.on_spawned{spawner=nest}
  for _=1,14 do f.guard(nest,'small-biter') end
  f.entity('solar-panel','solar-panel',22,0,f.player)
  local options={difficulty='hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  local rules=budget.rules(options)
  rules.model_missions=true
  local state=budget.new(0,rules)
  state.maturity=100
  storage.fed_director=state
  local w={f=f,nest=nest,state=state,s=combat.state()}
  function w.offer(tick,live,recon_credits)
    state.recon_credits=recon_credits
    return assert(budget.offer(state,rules,tick,live,false))
  end
  -- Drafts and launches; the missions tried are in tried.
  function w.launch(offer,tick)
    tried={}
    return planner.launch(offer,tick)
  end
  return w
end
local function scout(id) return id~=nil and id:find('^scout:')~=nil end

-- Reconnaissance leaves first, a colony job when it does not, and nests in sight of
-- factory buildings start no raid. The reconnaissance place rotates.
do
  local w=scene()
  local open=w.offer(630,0,2)
  assert(open.recon_open and not open.front_gate)
  local id,count,class=w.launch(open,630)
  assert(id and count==1 and class=='recon' and #tried==1 and scout(tried[1]),'no scout left first: '..table.concat(tried,','))
  local first=tried[1]
  assert(storage.fed_campaign_orders[1].selected==first,'the order of the scout is not recorded')
  w=scene()
  held.scout=true
  id,count,class=w.launch(w.offer(630,0,2),630)
  assert(id=='party:'..JOB and count==6 and class=='front','the colony job did not leave: '..table.concat(tried,','))
  assert(#tried==2 and tried[1]==first and tried[2]==JOB,'the draft has other places: '..table.concat(tried,','))
  w.launch(w.offer(690,0,2),690)
  assert(scout(tried[1]) and tried[1]~=first,'reconnaissance stopped rotating')
  w.launch(w.offer(750,0,2),750)
  assert(tried[1]==first,'the rotation lost a scouting ground')
  held.colony=true
  assert(w.launch(w.offer(810,0,2),810)==nil and tried[#tried]=='breed' and #tried==3,
    'a draft of which nothing left bred no scouts: '..table.concat(tried,','))
end
print('PASS one place for reconnaissance, then building; the first that may leave leaves')

-- The reconnaissance place takes turns over the drafts in which it is open and has a
-- candidate: at slots 30 drafts apart each trip of a pool leaves once before any leaves
-- twice, whatever the size of the pool.
for _,size in ipairs{1,2,3,5,6,7} do
  local w=scene()
  local propose=intel.propose
  intel.propose=function(_,n)
    local list={}
    for i=1,size do list[i]={source='intel',nest=n,kind='scout',position={x=32*i,y=0},id='scout:'..n.unit_number..':'..i..':0',limit=1} end
    return list
  end
  held.colony,held.scout=true,true
  local left,tick={},630
  for _=1,2*size do
    w.launch(w.offer(tick,0,2),tick)
    assert(scout(tried[1]),'no trip at an open slot')
    left[#left+1]=tried[1]
    for i=1,28 do
      local closed=w.offer(tick+60*i,0,0)
      closed.recon_open=false
      w.launch(closed,tick+60*i)
    end
    -- An open slot without a candidate takes no turn.
    local filled=intel.propose
    intel.propose=function() return {} end
    w.launch(w.offer(tick+1740,0,2),tick+1740)
    intel.propose=filled
    tick=tick+1800
  end
  local seen={}
  for i=1,size do
    assert(not seen[left[i]] and left[i+size]==left[i],size..' trips: '..table.concat(left,','))
    seen[left[i]]=true
  end
  intel.propose=propose
end
-- Without a nest nothing leaves.
do
  local w=scene()
  w.s.nests={}
  assert(w.launch(w.offer(630,0,2),630)==nil and tried[1]=='breed')
end
print('PASS each reconnaissance trip leaves once before any leaves twice')

-- The turn is one for the whole map, not one per nest window: the slot opens once in 30
-- drafts, and between two slots the windows move on, so on a map of many nests a turn
-- per window never left the first candidate and the probes, which stand last, never went.
-- With 100 and with 512 nests the first probe leaves within 12 slots, the length of one
-- window's candidates (four nests with a scout, a search and a probe each).
for _,count in ipairs{100,512} do
  local w=scene()
  for i=2,count do
    local nest=w.f.entity('unit-spawner','biter-spawner',(i%25)*70,math.floor(i/25)*70,w.f.enemy)
    combat.on_spawned{spawner=nest}
  end
  assert(#w.s.nests==count,'the nests are not registered')
  local propose,take=intel.propose,brood.take_scout
  intel.propose=function(_,n)
    local list={}
    for _,kind in ipairs{'scout','search','probe'} do
      list[#list+1]={source='intel',nest=n,kind=kind,position={x=32,y=0},id=kind..':'..n.unit_number,limit=1}
    end
    return list
  end
  brood.take_scout=function() return {} end
  held.colony,held.scout,held.search,held.probe=true,true,true,true
  local first,tick
  tick=630
  for slot=1,12 do
    w.launch(w.offer(tick,0,2),tick)
    if tried[1]:find('^probe:') then first=first or slot end
    for i=1,29 do
      local closed=w.offer(tick+60*i,0,0)
      closed.recon_open=false
      w.launch(closed,tick+60*i)
    end
    tick=tick+1800
  end
  intel.propose,brood.take_scout=propose,take
  assert(first,count..' nests: no probe left in 12 slots')
end
-- A save of the per-window turns goes on without them: the migration clears them.
do
  local w=scene()
  w.s.nests[1].recon_turn=7
  combat.migrate(w.s)
  assert(w.s.nests[1].recon_turn==nil,'the turn of a nest window stays in the registry')
end
print('PASS the reconnaissance turn is one for the whole map')

-- The building places rotate: of more jobs than places each is tried in its turn.
do
  local w=scene()
  held.scout,held.colony=true,true
  local propose=colonies.propose
  colonies.propose=function(_,n)
    local list={}
    for _,job in ipairs{'guard','brood','lookout','rally'} do
      list[#list+1]={id=job,nest=n,kind='colony',job=job,min_count=1,capacity=4}
    end
    return list
  end
  local seen={}
  for round=0,3 do
    w.launch(w.offer(630+60*round,0,2),630+60*round)
    assert(#tried==4,'a draft has other places: '..table.concat(tried,','))
    for i=2,3 do seen[tried[i]]=(seen[tried[i]] or 0)+1 end
  end
  for _,job in ipairs{'guard','brood','lookout','rally'} do
    assert(seen[job]==2,job..' was tried '..tostring(seen[job])..' times in four drafts')
  end
  colonies.propose=propose
end
print('PASS the building places rotate')

-- Full fronts leave only reconnaissance; closed reconnaissance leaves the colony job.
do
  local w=scene()
  local gated=w.offer(630,2,2)
  assert(gated.front_gate=='all_fronts_committed' and gated.recon_open)
  held.scout=true
  assert(w.launch(gated,630)==nil and #tried==2 and scout(tried[1]) and tried[2]=='breed',
    'a front was tried while fronts were full: '..table.concat(tried,','))
  held.scout=nil
  local _,_,class=w.launch(gated,690)
  assert(class=='recon','gated fronts stopped reconnaissance')
  local closed=w.offer(750,0,0)
  assert(not closed.recon_open and not closed.front_gate)
  _,_,class=w.launch(closed,750)
  assert(class=='front' and #tried==1 and tried[1]==JOB,'reconnaissance was tried without a recon credit')
end
print('PASS gated fronts and closed reconnaissance drop their missions')

-- Scouts are paid from recon credits, so an empty bank does not stop them.
do
  local w=scene()
  w.state.credits=0
  local broke=w.offer(630,0,2)
  assert(broke.front_gate=='no_credits' and broke.recon_open and broke.recruit_limit==0)
  local id,count,class=w.launch(broke,630)
  assert(id and count==1 and class=='recon','an empty bank stopped a scout')
  assert(budget.book_recon(w.state,id,1,broke,count-1) and w.state.recon_credits==1 and w.state.credits==0,
    'the scout was not booked from recon credits')
end
print('PASS scouts launch and book with an empty bank')

-- A gate that closes the fronts is counted once per decision, and without an offer
-- nothing leaves.
do
  local w=scene()
  for i=1,3 do
    tried={}
    assert(planner.launch(nil,570+60*i,'no_credits')==nil and #tried==0,'something left without an offer')
    local rows=w.s.raid_reviews
    local n=0
    for _,row in ipairs(rows) do n=n+(row.no_credits or 0) end
    assert(n==i,'the gate was counted '..n..' times in '..i..' decisions')
  end
end
print('PASS a closed gate is counted once per decision')

-- The limits of the map and of the mission stand above the draft: a peaceful map, a
-- mission no longer due and missions switched off start nothing.
do
  local w=scene()
  w.nest.surface.peaceful_mode=true
  assert(w.launch(w.offer(630,0,2),630)==nil and #tried==1,'a peaceful map started a mission: '..table.concat(tried,','))
  w=scene()
  local eligible,valid=intel.eligible,colonies.valid
  intel.eligible,colonies.valid=function() return false end,function() return false end
  assert(w.launch(w.offer(630,0,2),630)==nil and #tried==1,'a mission that is not due left: '..table.concat(tried,','))
  intel.eligible,colonies.valid=eligible,valid
end
print('PASS no mission leaves that may not')
