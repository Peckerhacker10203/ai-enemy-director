package.path='mod/?.lua;'..package.path
storage={}
local first={valid=true,health=100,unit_number=11,position={x=0,y=0},commandable={set_command=function() end},prototype={speed=.2}}
local group={valid=true,unique_id=9,is_script_driven=true,members={first}}
first.commandable.parent_group=group
group.set_command=function(cmd) group.command=cmd end
group.start_moving=function() end
group.destroy=function() group.valid=false end
local reports={}
local arrivals={}
local losses={}
local nest={valid=true,active=true,unit_number=4,surface={name='nauvis'},position={x=0,y=0}}
defines={command={go_to_location=1,attack=2},distraction={none=0,by_enemy=1}}
package.loaded['field.recruitment']={recruit=function() return group,first,1 end}
package.loaded['field.intelligence']={
  eligible=function() return true end,begin=function() end,
  record_loss=function(_,op,tick) losses[#losses+1]={op.spec.id,tick} end,
  step=function(_,op,scout,tick,arrived)
    arrivals[#arrivals+1]=arrived
    if arrived and op.destination.x==10 then return {position={x=0,y=0}} end
    if arrived then return {outcome='success',reason='returned'} end
  end
}
package.loaded['campaign.colonies']={observe=function() end,deliver=function() end}
-- The origin is the only member of its base.
package.loaded['field.bases']={of=function() return {id=1} end,get=function() return {id=1} end,
  home=function() return nest end,book=function() end}
package.loaded['inference.map_session']={finished=function(...) reports[#reports+1]={...} end}
local trips=require('field.missions')
local s={nests={},index={}}
local spec={source='intel',kind='scout',id='test',nest=nest,position={x=10,y=0},limit=1}
local id,count=trips.launch(s,spec,{recruit_limit=2},100)
assert(id==9 and count==1 and group.command.destination.x==10)
group.position={x=10,y=0}
assert(trips.update(s,115,{})[id] and arrivals[1]==false,'virtual group position counted as arrival')
first.position.x=10
assert(trips.update(s,130,{})[id] and group.command.destination.x==0)
first.position.x=0
assert(not trips.update(s,145,{})[id] and #reports==1 and reports[1][4]=='success')
assert(not trips.update(s,160,{})[id] and #reports==1)
group.valid=true
trips.launch(s,spec,{recruit_limit=2},200)
group.command={type=defines.command.go_to_location,destination={x=99,y=0}}
trips.update(s,215,{})
assert(group.valid and group.command.destination.x==99,'stole a commandeered group')
assert(#reports==2 and reports[2][4]=='aborted')
assert(s.recruitment_flow[1].changed_orders==1)
trips.update(s,230,{})
assert(s.recruitment_flow[1].changed_orders==1,'retired mission counted twice')
trips.launch(s,spec,{recruit_limit=2},240)
group.valid,first.health=false,0
trips.update(s,255,{})
assert(s.recruitment_flow[1].changed_orders==1,'carrier loss counted as a command change')
assert(#losses==1 and losses[1][2]==255,'the lost carrier left no lost route')
group.valid,first.health=true,100
trips.launch(s,spec,{recruit_limit=2,difficulty='easy'},300)
assert(group.command.destination.x==0,'easy scout departed before warning window')
trips.update(s,450,{})
assert(group.command.destination.x==0)
trips.update(s,480,{})
assert(group.command.destination.x==10,'assembled scout did not leave')
-- A 20-tile round trip at the group pace 0.1 of a 0.2 unit: 280 ticks + 600.
assert(trips.update(s,1179,{})[id],'the 20-tile round trip ended before its deadline')
assert(not trips.update(s,1180,{})[id] and reports[#reports][4]=='failure')
assert(#losses==2 and losses[2][2]==1180,'the deadline with the scout away left no lost route')
print('PASS physical courier return, once-only delivery and foreign command preservation')
