package.path='mod/?.lua;'..package.path
local front=require('campaign.front_recruits')
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
local player={}
local map={name='nauvis',index=1}
local units,nests,goals={},{},{}
storage={fed_generation=1,fed_combat={nests={},index={},operations={}}}
game={forces={enemy=enemy,neutral={}}}
defines={command={wander=1,compound=2,attack=3}}
local registry=storage.fed_combat
local offer={difficulty='nightmare',reserve=true,experience=false,saving_limit=60,
  bank_room=180,free_fronts=3,recruit_limit=60}
local link={session='one'}
local function nest(x,n)
  local id=#nests+1
  local spawner={valid=true,active=true,type='unit-spawner',name='biter-spawner',unit_number=id,
    position={x=x,y=0},surface=map,force=enemy}
  nests[id]=spawner
  registry.index[id]=id
  registry.nests[id]={id=id,nest=spawner}
  goals[id]={type='radar',name='radar',unit_number=100+id,position={x=x+12,y=0},surface=map,
    force=player,destructible=true,valid=true,health=250}
  for _=1,n do
    units[#units+1]={type='unit',name='small-biter',unit_number=1000+#units,valid=true,active=true,
      position={x=x+2,y=0},surface=map,force=enemy,ai_settings={join_attacks=true},commandable={spawner=spawner}}
  end
  return spawner
end
function map.find_entities_filtered(q)
  local result={}
  for _,u in ipairs(units) do
    if u.valid and math.abs(u.position.x-q.position.x)<=q.radius then
      result[#result+1]=u
      if #result==q.limit then break end
    end
  end
  return result
end
nest(0,63); nest(256,63); nest(512,63)
local function observed(i,tick,target)
  local n=nests[i]
  local amount,animals=front.capacity(registry,n,target or goals[i],tick,offer)
  assert(animals and #animals==amount,'forecast must return exclusive physical animals as its second result')
  return animals
end
local animals=observed(1,60)
local mobilization=require('campaign.mobilization')
local function remember(i,now,target)
  mobilization.observe(link,nests[i],target or goals[i],observed(i,now,target),now,1)
end
local function check(tick,count,fronts)
  local actual,parts=mobilization.capacity(link,offer,tick,1)
  assert(actual==count and parts==fronts,string.format('wanted %d / %d fronts; got %s / %s',count,fronts,actual,parts))
end
for i=1,3 do remember(i,60*i) end
check(195,180,3)
-- A new unobserved body must neither inflate the reported number nor
-- displace a living, observed recruit from the forecast.
local extra={}
for k,v in pairs(units[4]) do extra[k]=v end
extra.unit_number=99999
units[#units+1]=extra
check(200,180,3)
extra.valid=false
offer.bank_room=89;check(195,89,2);offer.bank_room=180
offer.free_fronts=1;check(195,60,1);offer.free_fronts=3
offer.saving_limit=30;check(195,90,3);offer.saving_limit=60
animals[1].commandable.parent_group={unique_id=99}
check(210,179,3)
units[1].valid=false -- an unselected garrison animal disappears
check(225,178,3)
goals[2].valid=false;check(240,118,2);goals[2].valid=true
registry.operations[44]={objective_id=goals[2].unit_number,nest=nests[2],kind='objective'}
check(255,118,2);registry.operations[44]=nil
nests[3].active=false;check(270,118,2);nests[3].active=true
map.peaceful_mode=true;check(285,0,0);map.peaceful_mode=false
link.session='other';check(300,0,0)
link={session='one'}
nest(32,0)
remember(4,390)
offer.saving_limit=3;check(392,0,0);offer.saving_limit=60
remember(1,390)
-- Both origins draw on the same diminished donor of 61 free animals.
check(405,58,1)
-- Two independent sources seeing one objective remain a single front.
link={session='one'}
nest(544,63)
remember(3,420)
remember(5,420,goals[3])
check(435,60,1)
assert(mobilization.capacity(link,offer,440,2)==0)
check(10000,0,0)
local donor=nest(1024,83)
local left=nest(1056,0)
local right=nest(1088,0)
local pool={}
for _,u in ipairs(units) do if u.commandable.spawner==donor then pool[#pool+1]=u end end
local a,b,c={},{},{}
for i=1,80 do
  if i<=60 then a[#a+1]=pool[i] end
  if i<=30 or (i>=61 and i<=70) then b[#b+1]=pool[i] end
  if (i>30 and i<=60) or i>70 then c[#c+1]=pool[i] end
end
link={session='one'}
offer.free_fronts=2
mobilization.observe(link,donor,goals[donor.unit_number],a,11000,1)
mobilization.observe(link,left,goals[left.unit_number],b,11000,1)
mobilization.observe(link,right,goals[right.unit_number],c,11000,1)
check(11015,80,2) -- the largest single proposal plus either neighbor can supply only 70
storage.fed_director={credits=80}
offer.saving_limit,offer.bank_room,offer.recruit_limit=40,80,40
local strength,parts,legs=mobilization.capacity(link,offer,11015,1)
assert(strength==80 and parts==2 and legs and #legs==2 and mobilization.confirm(legs,registry,11015,offer))
local assigned={}
for _,leg in ipairs(legs) do
  local count=0
  for id,unit in pairs(leg.roster) do
    assert(not assigned[id] and unit.unit_number==id,'joint offer spent a shared donor twice')
    assigned[id]=true
    count=count+1
  end
  assert(count==40 and leg.count==40)
end
local absent=pool[81]
assert(not assigned[absent.unit_number])
absent.valid=false
assert(not mobilization.confirm(legs,registry,11030,offer),'joint spending left a shared donor below its garrison')
absent.valid=true
offer.saving_limit,offer.bank_room,offer.recruit_limit=60,180,60
link={session='one'}
offer.free_fronts=3
remember(2,12000)
for i=1,12 do local n=nest(2000+i*256,4);remember(n.unit_number,12000+i) end
check(12030,3,3) -- the thirteenth sector evicted the old 60-animal opportunity
print('PASS multi-front savings backed by current distinct recruits, local garrisons, targets, bank, slots and dated knowledge')
