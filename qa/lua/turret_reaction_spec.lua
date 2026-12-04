local f=dofile("qa/lua/front_fixture.lua")()
local bridge=require("inference.map_session")
local reaction=require("field.turret_reaction")
local replies,packets,applied={}, {},0
bridge.request=function(role,key,gen,tick,ttl,state,options)
  packets[#packets+1]={key=key,gen=gen,options=options,state=state}
  return true
end
bridge.take=function(_,key) local r=replies[key]; replies[key]=nil; if r then return r.choice,r.gen end end
bridge.cancel=function() end
bridge.applied=function(role) assert(role=="tactic"); applied=applied+1 end
local nest=f.entity("unit-spawner","biter-spawner",-10,0,f.enemy)
local gun=f.entity("ammo-turret","gun-turret",0,0,f.player)
gun.prototype.attack_parameters={range=18}
local function fighter(x)
  local u=f.guard(nest,"small-biter")
  u.position={x=x,y=0}
  u.commandable.set_distraction_command=function(c) u.commandable.distraction_command=c end
  return u
end
local a,b=fighter(12),fighter(13)
local function hit(u,t)
  reaction.hit({tick=t,entity=u,cause=gun,final_health=u.health,final_damage_amount=5})
end
local function update(t) reaction.update(t,{difficulty="nightmare"}) end
local function option(packet,id)
  for _,o in ipairs(packet.options) do if o.id==id then return true end end
end
hit(a,1);hit(b,2);hit(a,3);update(15)
assert(#packets==1 and option(packets[1],"withdraw") and option(packets[1],"continue"),"one incident should serve the two witnesses")
assert(packets[1].state:find('The group saw gun-turret fire.',1,true),'changed prompt for a base-game gun')
local second=f.entity("ammo-turret","gun-turret",2,0,f.player)
second.prototype.attack_parameters={range=18}
local function second_hit(u,t) reaction.hit{tick=t,entity=u,cause=second,final_health=u.health,final_damage_amount=5} end
second_hit(a,16)
assert(not option(packets[1],"strike"),"a distant melee unit must not be told to strike now")
local packet=packets[1]
replies[packet.key]={choice='withdraw',gen=packet.gen}
update(30)
assert(a.commandable.distraction_command.destination.x>18 and b.commandable.distraction_command.destination.x>18,"both survivors must leave observed gun range")
assert(applied==1 and reaction.status().applied==1)
assert(#packets==1,"two adjacent firing guns produced overlapping requests")
second_hit(b,31)
hit(a,32);update(45);assert(#packets==1,"repeated fire bypassed cooldown")

local foreign=f.map.create_unit_group{force=f.enemy,position=a.position}
foreign.add_member(a);foreign.add_member(b)
hit(a,301);update(315);assert(#packets==1,"script group was taken over")
-- A commanded wave keeps its orders too: its adopted engine group is not
-- script-driven, as the engine leaves it.
local adopted=f.map.create_unit_group{force=f.enemy,position=a.position}
adopted.is_script_driven=false
local soldier=fighter(12)
adopted.add_member(soldier)
storage.fed_waves={records={[adopted.unique_id]={id=adopted.unique_id,group=adopted,members={}}},groups={}}
local own_orders=reaction.status().foreign_order
hit(soldier,310);update(320)
assert(#packets==1 and reaction.status().foreign_order==own_orders+1,"the fire reaction took over a commanded wave")
storage.fed_waves=nil
hit(soldier,321);update(329)
assert(#packets==2,"an engine-led group was not asked")
storage.fed_turret_fire.active,storage.fed_turret_fire.claims={},{}
packets[2]=nil
local c=fighter(12)
c.commandable.command={type=defines.command.attack,target=gun}
hit(c,330);update(345);assert(#packets==1,"explicit individual order was taken over")
local d=fighter(11)
f.map.peaceful_mode=true;hit(d,355);update(360);assert(#packets==1)
f.map.peaceful_mode=false
hit(d,370);update(375);assert(#packets==2)
foreign.add_member(d)
replies[packets[2].key]={choice="withdraw",gen=packets[2].gen}
update(390)
assert(applied==1 and reaction.status().rejected>=1,"stale ownership was not rejected")

local e=fighter(10)
hit(e,680);update(690);assert(#packets==3)
local p=packets[3];replies[p.key]={choice="withdraw",gen=p.gen}
gun.valid=false;update(705)
assert(applied==1 and not e.commandable.distraction_command,"lost turret was still acted on")

-- Two survivors see two opposing guns. Exiting the first's reach would
-- place them inside the second's aim. Reject the previously offered point.
gun.valid=true
local v=fighter(12)
hit(v,980);update(990)
local cross=packets[#packets]
second.position={x=30,y=0}
second_hit(v,992)
replies[cross.key]={choice="withdraw",gen=cross.gen}
update(1005)
assert(applied==1 and not v.commandable.distraction_command,"crossfire made withdrawal unsafe")
local w=fighter(12)
hit(w,1300);update(1305)
local stale=packets[#packets]
for _,u in ipairs({w,e,v}) do u.commandable.distraction_command={type=defines.command.go_to_location,destination={x=-3,y=20}} end
replies[stale.key]={choice="withdraw",gen=stale.gen}
update(1320)
assert(w.commandable.distraction_command.destination.y==20,"new distraction order was overwritten")

-- Only a seen turret opens an incident. A hit from a shooter outside the
-- surviving unit's view and a mine under it ask nothing, also with combat
-- mods loaded.
script={active_mods={bobwarfare="2.1.0",bobvehicleequipment="2.1.1",["combat-mechanics-overhaul"]="0.7.2"}}
local far=f.entity("electric-turret","bob-plasma-turret-4",200,33,f.player)
local witness=fighter(12)
witness.position={x=92,y=33}
local mine=f.entity("land-mine","land-mine",93,33,f.player)
local asked=#packets
reaction.hit{entity=witness,cause=far,tick=1800,final_health=30,final_damage_amount=5,damage_type={name='bob-plasma'}}
reaction.hit{entity=witness,cause=mine,tick=1801,final_health=25,final_damage_amount=5,damage_type={name='explosion'}}
update(1810)
assert(#packets==asked and not witness.commandable.distraction_command,'an unseen shooter or a mine opened an incident')
mine.valid=false

-- Check the entire native withdrawal before offering it. A second visible
-- weapon covers the midpoint without covering either end.
local facing=f.entity("ammo-turret","gun-turret",17,0,f.player)
facing.prototype.attack_parameters={range=2}
second.valid=false
storage.fed_turret_fire=nil
local isolated=fighter(12)
local prev=#packets
hit(isolated,3000);update(3015)
assert(#packets==prev,'Laya was offered a withdrawal that crosses a second gun')
-- After the first inspection the blockers move or are destroyed. The original
-- witnesses are still in contact and should get the newly legal choice.
facing.valid=false
update(3030)
assert(#packets==prev+1 and option(packets[#packets],'withdraw'),
  'A safer route opened during contact, but the initial blocked inspection silenced Laya')
assert(reaction.status().reopened==1,'Missing reopened contact in the support counters')

-- The order of pairs is no contract: the incidents ask in the order of their keys.
do
  local ascending=pairs
  dofile('qa/lua/descending_pairs.lua')
  storage.fed_turret_fire=nil
  local from=#packets
  local guns={}
  for i,y in ipairs{96,32,64} do
    guns[i]=f.entity('ammo-turret','gun-turret',0,y,f.player)
    guns[i].prototype.attack_parameters={range=18}
    local u=fighter(12)
    u.position.y=y
    reaction.hit{tick=4000,entity=u,cause=guns[i],final_health=u.health,final_damage_amount=5}
  end
  update(4015)
  pairs=ascending
  assert(#packets==from+3,'the incidents did not ask: '..#packets-from)
  assert(packets[from+1].key<packets[from+2].key and packets[from+2].key<packets[from+3].key,'the incidents asked out of order')
end
