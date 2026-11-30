package.path='mod/?.lua;'..package.path
defines={command={go_to_location=1,attack=2},distraction={none=0,by_enemy=1},
  group_state={moving=1,finished=4},entity_status={working=1}}
local enemy={get_friend=function() return false end,get_cease_fire=function() return false end}
game={forces={enemy=enemy,neutral={}}}
local arrival=require('field.arrival')
local function point(x,y) return {x=x,y=y or 0} end

-- The scout decides arrival. A successful walk widens the radius.
local function party(scout_x,centre_x)
  return {group={valid=true,position=point(centre_x or scout_x),state=defines.group_state.finished},
    scout={valid=true,position=point(scout_x)}}
end
local home,waypoint=point(0),point(100)
assert(arrival.reached(party(7),home,true),'the measured stall 7.0 tiles from home is home')
assert(not arrival.reached(party(7.5),home,true),'7.5 tiles from home is not home')
local p=party(13,9)
assert(not arrival.reached(p,home,true),'13 tiles without a successful walk is not home')
p.walk_completed=true
assert(arrival.reached(p,home,true),'a successful walk with the centre at 9 brings a scout 13 tiles out home')
p.scout.position=point(14.5)
assert(not arrival.reached(p,home,true),'14.5 tiles is beyond the widened radius')
p.scout.position,p.group.position=point(13),point(11)
assert(not arrival.reached(p,home,true),'a group centre 11 tiles out does not widen the radius')
p.group.position,p.group.command=point(9),{type=defines.command.go_to_location}
assert(not arrival.reached(p,home,true),'a group under a new command has not completed its walk')
p.group.command,p.group.state=nil,defines.group_state.moving
assert(not arrival.reached(p,home,true),'an unfinished group has not completed its walk')
assert(arrival.reached(party(104),waypoint,false),'a waypoint is reached within 4 tiles')
assert(not arrival.reached(party(104.5),waypoint,false),'4.5 tiles from a waypoint is not arrival')
-- The engine finishes a radius-2 walk with the centre 7.6 tiles short of a
-- waypoint and the lone scout 9.5 tiles short: that is arrival.
local w=party(109.5,107.6)
w.walk_completed=true
assert(arrival.reached(w,waypoint,false),'the measured walk end 9.5 tiles from a waypoint is arrival')
w.scout.position=point(114.5)
assert(not arrival.reached(w,waypoint,false),'14.5 tiles from a waypoint is not arrival')
w.scout.position,w.group.position=point(109.5),point(111)
assert(not arrival.reached(w,waypoint,false),'a group centre 11 tiles out does not widen the waypoint radius')
-- R89 (2.0.77 gap-raid scenario): a 14-unit lead fighting its way to a gap
-- with attack_area radius 16 finished its walk with the centre 10.36 and the
-- carrier 14.07 tiles from the point. The engine moves it no further, so the
-- fighting area is its arrival; a walk without one keeps 10 and 14.
local gap=party(114.07,110.36)
gap.walk_completed=true
assert(not arrival.reached(gap,waypoint,false),'a walk without a fighting area widens to 10 and 14 only')
gap.command_radius=16
assert(arrival.reached(gap,waypoint,false),'the measured end of a fighting walk at a gap is arrival')
gap.scout.position=point(116.5)
assert(not arrival.reached(gap,waypoint,false),'16.5 tiles is beyond the fighting area')
gap.scout.position,gap.group.position=point(114.07),point(116.5)
assert(not arrival.reached(gap,waypoint,false),'a group centre outside the fighting area does not widen the radius')
local dead=party(0)
dead.scout.valid=false
assert(not arrival.reached(dead,home,true),'a dead scout never arrives')

-- Home is a free tile next to the spawner, searched at the nest's own position.
local asked
local yard={}
function yard.find_non_colliding_position(name,center,radius,precision)
  asked={name=name,x=center.x,y=center.y,radius=radius,precision=precision}
  if not yard.full then return point(center.x+3,center.y) end
end
local spawner={position=point(20,20),surface=yard}
local spot=arrival.home_point(spawner,{name='small-biter'})
assert(spot.x==23 and spot.y==20,'home must be the free tile next to the spawner, not its centre')
assert(asked.name=='small-biter' and asked.x==20 and asked.y==20 and asked.radius==12 and asked.precision==1)
yard.full=true
spot=arrival.home_point(spawner,{name='small-biter'})
assert(spot.x==20 and spot.y==20,'without a free tile home stays the nest position')
yard.full=nil
local crew={nest=spawner,scout={name='small-biter'}}
local tile=arrival.home(crew)
asked=nil
assert(tile.x==23 and arrival.home(crew)==tile and not asked,'a party keeps the home tile it was first given')

-- Frontier waypoints read terrain only. Water moves a waypoint to the nearest
-- ground tile within four tiles; buildings and cliffs are never read there.
prototypes={entity={['small-biter']={collision_mask={layers={player=true,train=true}}}}}
local intel=require('field.intelligence')
local water,shallow={water_tile=true,player=true},{resource=true,doodad=true}
local land={name='nauvis',index=1,shore=math.huge,shore_layers=water}
function land.get_tile(x,y)
  local layers=x>=land.shore and math.abs(y)<(land.strait or math.huge) and land.shore_layers or {}
  return {collides_with=function(layer) return layers[layer]==true end}
end
function land.is_chunk_generated(c) return not (land.void and c.x==1 and c.y==0) end
-- A player building and a cliff stand on the eastern frontier point.
local entity_reads=0
local obstacles={{type='assembling-machine',position=point(48)},{type='cliff',position=point(48,1)}}
function land.find_entities_filtered() entity_reads=entity_reads+1 return obstacles end
function land.find_non_colliding_position(_,p) entity_reads=entity_reads+1 return point(p.x-6,p.y) end
function land.entity_prototype_collides() entity_reads=entity_reads+1 return true end
function land.can_place_entity() entity_reads=entity_reads+1 return false end
local n={name='biter-spawner',type='unit-spawner',unit_number=40,surface=land,valid=true,active=true,
  force=enemy,position=point(0)}
local quiet={experience=false}
local function notebook()
  local s={nests={{id=40,nest=n}},index={[40]=1}}
  require('field.bases').migrate(s)
  return s
end
local function frontier(s)
  for _,v in ipairs(intel.propose(s,n,0,quiet)) do if v.kind=='scout' then return v end end
end
local v=assert(frontier(notebook()))
assert(v.position.x==48 and v.position.y==0,'a player building or a cliff at the frontier point must not move or suppress it')
land.shore=45
v=assert(frontier(notebook()),'a frontier with a shore tile stays available')
assert(v.position.x==44.5 and v.position.y==0.5,'the waypoint must move from the water to the nearest ground tile')
land.strait=3
v=assert(frontier(notebook()))
assert(v.position.x==48.5 and v.position.y==-2.5,'equally near ground tiles are searched in a fixed order, north first')
land.strait,land.shore_layers=nil,shallow
v=assert(frontier(notebook()))
assert(v.position.x==48 and v.position.y==0,'a tile sharing no layer with the walker is ground')
land.shore,land.shore_layers=30,water
v=assert(frontier(notebook()))
assert(v.position.x==0 and v.position.y==48,'deep water without ground within four tiles is no frontier')
land.shore,land.void=45,true
v=assert(frontier(notebook()))
assert(v.position.x==0 and v.position.y==48,'ground on an ungenerated chunk is no frontier')
land.void=nil
assert(entity_reads==0,'the frontier never reads entities')
function land.find_entities_filtered() return {} end

-- Field notes use the same rule: a waypoint within 4 tiles, home within 7
-- tiles of the free tile the mission walked to.
local s=notebook()
v=frontier(s)
local scout={valid=true,unit_number=60,name='small-biter',type='unit',surface=land,force=enemy,
  position=point(v.position.x-4.5,v.position.y),prototype={vision_distance=30}}
local op={id=1,nest=n,spec=v,origin=n.position,started=0,cost=1,scout=scout,group={valid=true},destination=v.position}
intel.begin(s,op,0)
assert(not intel.step(s,op,scout,60,true,quiet),'4.5 tiles short of a waypoint is not arrival')
scout.position=point(v.position.x-4,v.position.y)
local turn=assert(intel.step(s,op,scout,120,true,quiet),'4 tiles from a waypoint is arrival')
assert(turn.position and op.field_notes.stage=='home')
op.destination=point(-3)
scout.position=point(-10.5)
assert(not intel.step(s,op,scout,180,true,quiet),'7.5 tiles from the home tile is not home')
scout.position=point(-10)
assert(intel.step(s,op,scout,240,true,quiet).outcome=='success',
  'the measured stall 7.0 tiles from the home tile delivers, although 10 tiles from the spawner centre')

-- Missions walk home to the free tile and re-walk to the nearest standable tile.
local seen={}
package.loaded['field.intelligence']={eligible=function() return true end,
  begin=function(_,trip) trip.field_notes={stage='out'} end,
  step=function(_,trip,_,_,arrived)
    seen.arrived=arrived
    local plan=seen.plan
    seen.plan=nil
    if plan then return plan(trip) end
  end}
local delivered=0
package.loaded['campaign.colonies']={observe=function() return {} end,deliver=function() delivered=delivered+1 end}
package.loaded['inference.map_session']={record=function() end}
local map={name='nauvis',index=1}
local standable={[0]=3,[40]=35}
local reads={}
function map.find_non_colliding_position(name,center,radius,precision)
  reads[#reads+1]={name=name,x=center.x,radius=radius,precision=precision}
  return point(standable[center.x] or center.x,center.y)
end
local nest={name='biter-spawner',type='unit-spawner',force=enemy,valid=true,active=true,unit_number=4,surface=map,position=point(0)}
local group,courier
local orders,serial={},20
package.loaded['field.recruitment']={recruit=function()
  serial=serial+1
  courier={valid=true,unit_number=serial,name='small-biter',surface=map,position=point(0),
    prototype={vision_distance=30,speed=.2},commandable={set_command=function() end}}
  group={valid=true,unique_id=serial,is_script_driven=true,members={courier},position=point(0)}
  courier.commandable.parent_group=group
  function group.set_command(cmd) group.command=cmd orders[#orders+1]=cmd end
  function group.start_moving() end
  function group.destroy() group.valid=false end
  return group,courier,1
end}
storage={}
local missions=require('field.missions')
local camp={nests={{id=4,nest=nest}},index={[4]=1}}
require('field.bases').migrate(camp)
local rules={recruit_limit=2,difficulty='medium'}
local outbound={source='intel',kind='scout',id='arrival',nest=nest,position=point(40),limit=1}
local id=missions.launch(camp,outbound,rules,100)
assert(group.command.destination.x==40)
courier.position=point(40)
seen.plan=function(trip) trip.field_notes.stage='home' return {position=point(0)} end
missions.update(camp,110,rules)
assert(group.command.destination.x==3 and group.command.destination.y==0,'the courier must walk home to the free tile')
local home_read=reads[#reads]
assert(home_read.x==0 and home_read.radius==12 and home_read.precision==1 and home_read.name=='small-biter')
courier.position=point(10.5)
assert(missions.update(camp,130,rules)[id] and seen.arrived==false,'7.5 tiles from the home tile is not home')
courier.position=point(10)
seen.plan=function() return {outcome='success',reason='returned'} end
assert(not missions.update(camp,150,rules)[id] and seen.arrived==true,'the measured stall must finish the trip')
assert(storage.fed_funnel.by_kind.recon_returned.scout==1,'the scout that came home was not counted as returned')
assert(delivered==1,'a courier at home delivers its colony report')
local relay={source='intel',kind='relay',id='relay',nest=nest,position=point(60),limit=1}
id=missions.launch(camp,relay,rules,160)
courier.position=point(66)
seen.plan=function() return {outcome='success',reason='relayed'} end
assert(not missions.update(camp,170,rules)[id] and seen.arrived==true,'a relay reaches the receiving nest within 7 tiles')
assert(delivered==1,'a relay at the receiving nest never delivers to its own colony')

id=missions.launch(camp,outbound,rules,200)
local trip=camp.missions[id]
courier.position,group.command=point(30),nil
local issued=#orders
missions.update(camp,210,rules)
assert(#orders==issued+1 and group.command.destination.x==35,'a short walk re-walks to the nearest standable tile')
assert(trip.destination.x==40,'a re-walk keeps the arrival point')
local probe=reads[#reads]
assert(probe.x==40 and probe.radius==8 and probe.precision==1)
group.command=nil
missions.update(camp,240,rules)
assert(#orders==issued+1,'re-walks are at least 60 ticks apart')
for tick=270,390,60 do group.command=nil missions.update(camp,tick,rules) end
assert(#orders==issued+3,'a leg allows at most three re-walks')
seen.plan=function() return {position=point(50)} end
missions.update(camp,400,rules)
assert(group.command.destination.x==50)
group.command=nil
missions.update(camp,460,rules)
assert(#orders==issued+5 and group.command.destination.x==50,'a new leg resets the re-walks')
courier.position=point(10)
seen.plan=function() return {position=point(40)} end
missions.update(camp,470,rules)
local before=#reads
group.command=nil
missions.update(camp,530,rules)
assert(#reads==before and not group.command,'a re-walk never reads the map beyond the courier sight')

-- Operations judge every animal with the same radii.
local battle=require('field.battle')
local squad={group={valid=true,position=point(1),state=defines.group_state.finished,
  members={{valid=true,position=point(5)},{valid=true,position=point(-3)}}}}
assert(battle.arrived(squad,home,true),'a squad within 7 tiles of a nest point is home')
assert(not battle.arrived(squad,home,false),'a squad 5 tiles from a waypoint has not arrived')
squad.walk_completed=true
assert(battle.arrived(squad,home,false),'after a successful walk every animal within 14 tiles has arrived')
squad.group.members[1].position=point(15)
assert(not battle.arrived(squad,home,false),'every animal must arrive, not only the scout')

-- A corridor that loses its crossing recalls the group to the home tile.
local corridor=require('field.breach_corridor')
package.loaded['inference.map_session'].cancel=function() end
storage={fed_combat={corridors={counts={}}}}
local den={name='biter-spawner',valid=true,active=true,force=enemy,surface=map,position=point(0)}
local function crossing_lost()
  local walker={valid=true,name='small-biter',surface={request_path=function() end},position=point(30)}
  local raid={id=7,kind='objective',recruits={},nest=den,scout=walker,origin=den.position,
    battle={corridor={},crossing_used=true}}
  return corridor.option(raid,walker,600,{})
end
local retreat,exclusive=crossing_lost()
assert(exclusive and retreat.phase=='retreat' and retreat.point.x==3 and retreat.point.y==0,
  'a lost crossing recalls the group to the free tile next to the spawner')
den.valid=false
retreat,exclusive=crossing_lost()
assert(exclusive and not retreat,'without a living nest a lost crossing offers no walk home')
print('PASS one arrival rule, free home tile, walkable frontier and re-walk to the nearest standable tile')
