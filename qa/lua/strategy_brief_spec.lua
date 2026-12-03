package.path='mod/?.lua;'..package.path
local brief=require('campaign.strategy_brief')
local history={connections={{origin=4,last=895,count=1},{origin=2,last=890,count=2}},
  radars={{id='0,0',seen=840,count=2}}}
local lines=brief.for_nest(history,1000,true)
assert(#lines==2 and lines[1]:find('Alarm from nest 2') and lines[2]:find('Sector 0,0'))
assert(#brief.for_nest(history,1000,false)==0)
assert(#brief.for_nest(history,25000,true)==0)
storage={}
print('PASS bounded strategic evidence and expiry')

do
  local contacts=require('field.contact_map')
  game={forces={neutral={}}}
  local map={find_entities_filtered=function() return {} end}
  local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
  local function option(i)
    local nest={valid=true,surface=map,unit_number=i,position={x=32*i,y=0},force=enemy}
    local target={valid=true,surface=map,name='lab',unit_number=100+i,health=120,destructible=true,
      position={x=32*i+16,y=0},force={}}
    return {id='defend:'..i,kind='defend',target=target,nest=nest,capacity=8,area=contacts.sector(nest.position)}
  end
  local a,b,c=option(1),option(2),option(3)
  -- The middle nest offers a colony job: no target, so it comes after the
  -- options with a live target.
  b.kind,b.id,b.target='colony','colony:2',nil
  local keys,labels,descriptions,reps=brief.fronts({c,b,a})
  local inv=brief.fronts({a,c,b})
  assert(table.concat(keys,'|')==table.concat(inv,'|') and #keys==3)
  local txt,grid,panels=brief.compare(reps,{nests={},index={}},900,false,true)
  assert(panels=='F1/F2' and #grid==5 and #grid[3]==10,'missing local sketch borrowed another view')
  assert(labels['colony:2']=='F3' and descriptions[2]:find('lab') and descriptions[3]:find('colony') and #txt==0)
end
