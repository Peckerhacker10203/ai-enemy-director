package.path='mod/?.lua;'..package.path
local brief=require('campaign.strategy_brief')
local history={routes={
  {target=11,side='west',failures=2,seen=900},
  {target=11,side='north',failures=0,seen=850,success=true},
  {target=13,side='south',failures=3,seen=-20000}},
  connections={{origin=2,last=890,count=2}},
  radars={{id='0,0',seen=840,count=2}}}
local lines=brief.for_nest(history,1000,true)
assert(#lines<=4 and #lines>=3)
local txt=table.concat(lines,' ')
assert(txt:find('west') and txt:find('north') and not txt:find('south'))
assert(#brief.for_nest(history,1000,false)==0)
assert(#brief.for_nest(history,25000,true)==0)
local untouched=history.routes[1].seen
brief.for_nest(history,1100,true)
assert(history.routes[1].seen==untouched)
local first={kind='objective',target={valid=true,name='radar',max_health=250,health=250,position={x=1,y=2}},front='G1L0F0W0'}
local sample={started=100,sector='nauvis/0,0',front=first.front,objective='radar',initial_health=250,max_health=250,
  melee=30,ranged=30,dead_melee=24,dead_ranged=8,damage=50,cost=60,observed=true}
storage={}
assert(require('campaign.brood_trials').record(sample,500))
local note=assert(brief.for_target(first,600,true))
assert(note:find('radar') and note:find('1 witnessed') and note:find('0 comparable pairs'))
local card={name='radar',position=first.target.position,health=250,max_health=250,seen=500,fresh_until=700}
assert(brief.for_target({front=first.front,lead={report=card}},650,true)==note)
assert(not brief.for_target({front=first.front,report=card},701,true),'expired report revived current research evidence')
first.target.name='stone-wall'
assert(not brief.for_target(first,600,true),'unrelated objective inherited strategic evidence')
print('PASS bounded strategic evidence, local counterexample and expiry')

do
  local intel=require('field.intelligence')
  local entry={opening={seen=1200,x=30,y=40,facility='boiler'}}
  local point={x=31,y=42}
  assert(intel.opening_history(entry,point,1250):find('boiler',1,true))
  assert(not intel.opening_history(entry,{x=90,y=40},1250))
  assert(not intel.opening_history(entry,point,1199))
  assert(not intel.opening_history(entry,point,2401))
end

do
  local contacts=require('field.contact_map')
  game={forces={neutral={}}}
  local map={find_entities_filtered=function() return {} end}
  local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
  local function option(i)
    local nest={valid=true,surface=map,unit_number=i,position={x=32*i,y=0},force=enemy}
    local target={valid=true,surface=map,name='lab',unit_number=100+i,health=120,destructible=true,
      position={x=32*i+16,y=0},force={}}
    return {id='raid:'..i,kind='objective',target=target,nest=nest,capacity=8,area=contacts.sector(nest.position)}
  end
  local a,b,c=option(1),option(2),option(3)
  -- The middle nest has a dated courier report and no current view of the remote goal.
  b.report,b.target=b.target,nil
  b.report.position.x=500
  local keys,labels,descriptions,reps=brief.fronts({c,b,a})
  local inv=brief.fronts({a,c,b})
  assert(table.concat(keys,'|')==table.concat(inv,'|') and #keys==3)
  local txt,grid,panels=brief.compare(reps,{nests={},index={}},900,false,true)
  assert(panels=='F1/F3' and #grid==5 and #grid[3]==10,'missing local sketch borrowed another view')
  assert(labels['raid:2']=='F2' and descriptions[2]:find('lab') and #txt==0)
end
