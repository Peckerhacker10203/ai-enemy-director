-- The wave census keeps the most polluted nests as long-scouting origins, and
-- the planner gives one of its four origin places to them in rotation.
local fixture=dofile('qa/lua/front_fixture.lua')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local planner=require('campaign.operation_planner')
local bridge=require('inference.map_session')
local intel=require('field.intelligence')
local colonies=require('campaign.colonies')

local lifetime=6*1800
local options={brain='off',difficulty='medium',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}

-- Nest i stands at x=i*100 and breathes levels[i]; its unit number is i.
local function world(levels)
  local f=fixture()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,entity={['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  local air={}
  f.map.get_pollution=function(p) return air[p.x] or 0 end
  local nests={}
  for i,level in ipairs(levels) do
    nests[i]=f.entity('unit-spawner','biter-spawner',i*100,0,f.enemy)
    assert(nests[i].unit_number==i)
    combat.on_spawned{spawner=nests[i]}
    air[i*100]=level
  end
  local rules=budget.rules(options)
  rules.model_missions=true
  return {f=f,nests=nests,air=air,rules=rules,state=budget.new(0,rules),s=combat.state()}
end

-- A stocked scout waits in its nest's guard area, in no party.
local function stock_scout(w,nest)
  storage.fed_brood=storage.fed_brood or {research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},
    stock_size=0,local_count={},born=0,spent=0,research_spent=0,failed=0}
  local u=w.f.entity('unit','fed-scout-biter-1',nest.position.x+3,nest.position.y,w.f.enemy)
  u.commandable={}
  storage.fed_brood.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest}
  return u
end

local function ids(list)
  local out={}
  for i,v in ipairs(list) do out[i]=v.id end
  return table.concat(out,',')
end

-- New and migrated directors start with an empty scent list and its cursor.
do
  local fresh=budget.new(0,budget.rules(options))
  assert(#fresh.scent==0 and fresh.scent_cursor==1,'a new director has no empty scent list')
  local old={credits=3,booked={}}
  budget.migrate(old)
  assert(type(old.scent)=='table' and #old.scent==0 and old.scent_cursor==1,'migration did not start the scent list')
  local kept={{id=4,value=9,tick=120}}
  old.scent,old.scent_cursor=kept,2
  budget.migrate(old)
  assert(old.scent==kept and old.scent_cursor==2,'migration reset a live scent list')
end
print('PASS new and migrated directors carry the scent list')

-- The census keeps the eight most polluted nests in order, ties by unit number.
do
  local w=world{0,5,40,0,12,40,7,90,3,0,25,60}
  local state,s=w.state,w.s
  budget.advance(state,w.rules,120,s)
  assert(ids(state.scent)=='8,3,6,5,7,2','the first batch did not rank its polluted nests')
  budget.advance(state,w.rules,240,s)
  assert(ids(state.scent)=='8,12,3,6,11,5,7,2','the census did not keep the eight most polluted nests in order')
  local top=state.scent[1]
  assert(top.value==90 and top.tick==120 and state.scent[3].tick==240,'a row lost its reading or its tick')
  for _,row in ipairs(state.scent) do
    assert(row.value>0 and row.id~=1 and row.id~=4 and row.id~=10,'a zero-pollution nest entered the scent list')
  end

  -- A re-sampled nest replaces its row; a nest whose air cleared leaves.
  w.air[800],w.air[900]=0,50
  budget.advance(state,w.rules,360,s)
  assert(ids(state.scent)=='12,9,3,6,11,5,7,2','a re-sampled nest did not replace its row')

  -- A dead nest leaves at the next census, though its own slot is not sampled.
  w.nests[12].valid=false
  budget.advance(state,w.rules,480,s)
  assert(ids(state.scent)=='9,3,6,11,5,7,2','a dead nest kept its scent row')

  -- Origins are the live registry entries of the rows, in row order.
  w.nests[9].valid=false
  local origins=budget.scent_origins(state,s,500)
  assert(ids(origins)=='3,6,11,5,7,2','scent origins included a dead nest or lost the row order')
  for _,e in ipairs(origins) do assert(e==s.nests[s.index[e.id]],'a scent origin is not the registry entry') end
  assert(state.scent[1].id==9,'reading the origins changed the census list')

  -- Expired readings neither count as origins nor survive the next census.
  assert(#budget.scent_origins(state,s,480+lifetime)==0,'an expired reading remained an origin')
  budget.advance(state,w.rules,480+lifetime,s)
  assert(ids(state.scent)=='3,11,2','an expired row survived the census')
end
print('PASS the census keeps the eight most polluted live nests in order')

-- A row whose nest left the registry yields no origin, even while another
-- nest holds its old registry slot.
do
  local w=world{0,0,40,0,0,0,0,90}
  local state,s=w.state,w.s
  budget.advance(state,w.rules,120,s)
  assert(ids(state.scent)=='8,3','the scene did not rank its polluted nests')
  local slot=s.index[8]
  s.index[8]=nil
  s.nests[slot]={id=99,nest=w.nests[1]}
  s.index[99]=slot
  assert(ids(budget.scent_origins(state,s,130))=='3','an evicted nest stayed a scent origin')
end
print('PASS an evicted registry row is no scent origin')

-- The scent list ranks raw readings; income reads them capped at 100.
do
  local w=world{250,120,60}
  budget.advance(w.state,w.rules,120,w.s)
  assert(ids(w.state.scent)=='1,2,3' and w.state.scent[1].value==250 and w.state.scent[2].value==120,
    'the scent list capped its readings')
  assert(w.s.nests[w.s.index[1]].air.value==100,'the income reading was not capped at 100')
end
print('PASS scent rows keep the raw reading')

-- A polluted nest whose ground ends within three legs, here an island in a
-- lake, is no long-scouting origin: a trail from it never reaches the
-- factory. The next nests take the rows and scouts hatch at the best open
-- one. Its ground is read once and again after the census lifetime, when
-- landfill may have joined the island to the land.
do
  local w=world{0,0,90,40,20}
  local lake=true
  local looks=0
  w.f.map.get_tile=function(x,y)
    looks=looks+1
    local d2=(x-300)^2+y^2
    local water=lake and d2>30^2 and d2<=70^2
    return {name=water and 'deepwater' or 'grass-1',collides_with=function(layer) return water and layer=='player' end}
  end
  storage.fed_director=w.state
  budget.advance(w.state,w.rules,120,w.s)
  assert(ids(w.state.scent)=='4,5','an island nest became a scent origin')
  assert(w.s.nests[w.s.index[3]].ground.open==false and w.s.nests[w.s.index[4]].ground.open==true,
    'the ground of the nests was not kept on their registry entries')
  assert(planner.scout_nursery(130).unit_number==4,'scouts would hatch on the island')
  local read=looks
  budget.advance(w.state,w.rules,240,w.s)
  assert(looks==read and ids(w.state.scent)=='4,5','a later census read the known ground again')
  lake=false
  budget.advance(w.state,w.rules,120+lifetime-120,w.s)
  assert(ids(w.state.scent)=='4,5','closed ground was read again within the census lifetime')
  budget.advance(w.state,w.rules,120+lifetime,w.s)
  assert(ids(w.state.scent)=='3,4,5','landfill did not open the island after the census lifetime')
  local open=looks
  budget.advance(w.state,w.rules,240+lifetime*2,w.s)
  assert(looks==open,'open ground was read again')
end
print('PASS a nest a scout cannot walk away from is no scent origin')

-- The planner visits nests through colony proposals, one call per origin place.
local visits
colonies.propose=function(_,n) visits[#visits+1]=n.unit_number return {} end
intel.propose=function() return {} end
bridge.request=function() return true end
bridge.take=function() end

-- Every polluted nest has a stocked scout unless the scene names the stocked ones.
local function planning(levels,difficulty,stocked)
  local w=world(levels)
  local play={brain='off',difficulty=difficulty or 'medium',experience=false,economy=options.economy}
  w.rules=budget.rules(play)
  w.rules.model_missions=true
  for i,level in ipairs(levels) do
    if (stocked and stocked[i]) or (not stocked and level>0) then stock_scout(w,w.nests[i]) end
  end
  storage.fed_director=w.state
  budget.advance(w.state,w.rules,120,w.s)
  budget.advance(w.state,w.rules,240,w.s)
  function w.draft(tick)
    visits={}
    planner.model_operation(assert(budget.offer(w.state,w.rules,tick,0,false)),tick,play)
    return table.concat(visits,',')
  end
  return w
end

-- One place goes to the next polluted nest; the rotation walks the scent list.
do
  local w=planning{0,0,0,0,0,0,0,0,0,30,20,10}
  assert(ids(w.state.scent)=='10,11,12','the scent list was not ready before drafting')
  assert(w.draft(630)=='10,1,2,3','the first draft did not start long scouting at the most polluted nest')
  assert(w.draft(690)=='11,4,5,6','the scent place did not rotate to the next nest')
  assert(w.draft(750)=='12,7,8,9','the scent place did not reach the last nest')
  assert(w.draft(810)=='10,11,12,1','the scent place did not wrap around its list')
end
print('PASS one origin place rotates through the polluted nests')

-- A nest already in the list passes the scent place to the next one.
do
  local w=planning{0,0,0,0,0,0,0,0,0,30,20,10}
  local panel=w.f.entity('solar-panel','solar-panel',1020,0,w.f.player)
  w.s.origin_reports={{id=10,goal=panel,seen=630}}
  assert(w.draft(630)=='10,11,1,2','a sighted nest held the scent place twice')
  assert(w.state.scent_cursor==3,'the cursor did not pass the skipped nest')
  assert(w.draft(690)=='12,3,4,5','the rotation did not continue after the skipped nest')
end
print('PASS a listed nest passes the scent place on')

-- A draft whose fronts are gated keeps an industry sighting for the next
-- draft that can raid it.
do
  local w=planning{0,0,0,0,0,0,0,0,0,30,20,10}
  local panel=w.f.entity('solar-panel','solar-panel',1020,0,w.f.player)
  w.s.origin_reports={{id=10,goal=panel,seen=630}}
  local gated=assert(budget.offer(w.state,w.rules,630,0,false))
  gated.front_gate='no_credits'
  planner.model_operation(gated,630,{brain='off',difficulty='medium',experience=false})
  assert(#w.s.origin_reports==1,'a gated draft spent the industry sighting')
  assert(w.draft(690):sub(1,2)=='10','the next open draft did not take the sighting first')
end
print('PASS a gated draft keeps its industry sighting')

-- Without polluted nests the four places rotate exactly as before.
do
  local w=planning{0,0,0,0,0,0,0,0,0,0,0,0}
  assert(#w.state.scent==0,'a clean colony has scent rows')
  assert(w.draft(630)=='1,2,3,4' and w.draft(690)=='5,6,7,8' and w.draft(750)=='9,10,11,12',
    'origins changed without polluted nests')
  assert(w.state.scent_cursor==1,'the scent cursor moved without polluted nests')
end
print('PASS clean colonies keep the plain origin rotation')

-- Only a nest with a stocked scout in its guard area takes the scent place.
do
  local w=planning({0,0,0,0,0,0,0,0,0,30,20,10},'medium',{[11]=true})
  assert(w.draft(630)=='11,1,2,3','an unstocked polluted nest took the scent place')
  local scout=storage.fed_brood.stock[13].unit
  scout.position={x=1100+21,y=0}
  assert(w.draft(690)=='4,5,6,7','a scout outside the guard area stocked its nest')
  scout.position={x=1103,y=0}
  scout.commandable.parent_group={}
  assert(w.draft(750)=='8,9,10,11','a scout out with a party stocked its nest')
end
print('PASS the scent place needs a stocked scout')

-- Easy keeps the plain origin rotation, polluted nests and scouts notwithstanding.
do
  local w=planning({0,0,0,0,0,0,0,0,0,30,20,10},'easy')
  assert(w.draft(630)=='1,2,3,4' and w.draft(690)=='5,6,7,8','Easy gave a place to a polluted nest')
  assert(w.state.scent_cursor==1,'the scent cursor moved on Easy')
end
print('PASS Easy has no scent place')
