package.path='mod/?.lua;'..package.path
local f=dofile('qa/lua/front_fixture.lua')()
local combat=require('field.engagements')
local orders=require('field.squad_orders')
local rules={reserve=false,alternate_route=false,chase_ticks=180,difficulty='medium'}
local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
local factory=f.entity('assembling-machine','assembling-machine-2',30,0,f.player)
local body=f.entity('character','character',1,16,f.player)
defines.controllers={character=1,remote=2}
local pilot={valid=true,connected=true,character=body,controller_type=defines.controllers.character}
body.player=pilot
local function operation()
  local member=f.guard(nest,'medium-biter')
  local g=f.map.create_unit_group{position=member.position,force=f.enemy}
  g.add_member(member)
  local op={id=g.unique_id,group=g,scout=member,nest=nest,origin=nest.position,model=true,
    recruits={[member.unit_number]='melee'},cost=1,started=0,hits=0,damage=0,deaths=0,kind='objective',
    generation=0,objective=factory,objective_id=factory.unit_number,destination=factory.position,
    samples={},retry_intercept=0}
  combat.state().operations[op.id]=op
  local opts=orders.candidates(op,member,0,rules)
  assert(orders.apply_order(op,1,opts,opts[#opts].id,0))
  return op
end
local function shot(op,tick,force)
  combat.battle_damage{entity=op.scout,cause=body,force=force or body.force,final_health=99,final_damage_amount=1,
    tick=tick,damage_type={name='physical'}}
end
local function search(op,tick)
  local opts=orders.candidates(op,op.scout,tick,rules)
  for _,v in ipairs(opts) do if v.phase=='foot_search' then return v,opts end end
end
local op=operation()
assert(not search(op,15),'passerby offered a search')
shot(op,20)
body.position={x=800,y=800}
local choice,opts=search(op,30)
assert(choice,'the paid witness lost the last position of its on-foot attacker')
assert(choice.point.x==1 and choice.point.y==16 and not choice.entity)
assert(opts[#opts].entity==factory,'keeping the paid objective disappeared')
assert(orders.apply_order(op,2,opts,choice.id,30))
assert(op.group.command.destination.y==16 and not op.group.command.target)
body.position={x=8,y=10}
shot(op,45)
assert(search(op,60).point.y==16,'attacker dragged an active search')
assert(not search(op,225),'search continued beyond the medium chase budget')
opts=orders.candidates(op,op.scout,225,rules)
assert(orders.apply_order(op,3,opts,opts[#opts].id,225) and op.group.command.target==factory)
shot(op,255)
assert(not search(op,255),'repeated shots kept diverting a single paid mission')
for _,reject in ipairs{
  function() pilot.connected=false end,
  function() pilot.controller_type=defines.controllers.remote end,
  function() body.vehicle={} end,
  function() body.surface={} end,
  function() f.enemy.get_friend=function(force) return force==f.player end end,
  function() f.enemy.get_cease_fire=function(force) return force==f.player end end,
  function() body.position={x=100,y=0} end,
  function() pilot.character=nil end,
  function(o) o.group.command={type=90} end,
  function(o) o.recruits={} end
} do
  op=operation()
  reject(op)
  shot(op,20)
  assert(not search(op,30),'search accepted an ineligible witness or attacker')
  pilot.connected,pilot.controller_type,pilot.character=true,defines.controllers.character,body
  body.vehicle,body.surface,body.position=nil,f.map,{x=1,y=16}
  f.enemy.get_friend,f.enemy.get_cease_fire=function() return false end,function() return false end
end
op=operation()
shot(op,20,game.forces.neutral)
assert(not search(op,30),'neutral damage attributed to an engineer created a contact')
op=operation()
shot(op,20)
choice,opts=search(op,30)
op.group.set_command{type=90}
assert(not orders.apply_order(op,2,opts,choice.id,30) and op.group.command.type==90,'overrode a foreign command')
for _,invalidate in ipairs{
  function(o) o.scout.position={x=500,y=0} end,
  function(o) o.scout.commandable.parent_group=nil end,
  function(o) o.scout.health=0 end,
  function(o) o.group.add_member(f.guard(nest,'small-biter')) end
} do
  op=operation()
  shot(op,20)
  choice,opts=search(op,30)
  invalidate(op)
  assert(not orders.apply_order(op,2,opts,choice.id,45),'late choice ordered a group without a local paid witness')
end
op=operation()
shot(op,20)
choice,opts=search(op,30)
assert(not orders.apply_order(op,2,opts,choice.id,111),'expired observation was still accepted')
for _,tier in ipairs{{'easy',120,60},{'medium',180,90},{'hard',240,120},{'nightmare',300,150}} do
  rules.difficulty,rules.chase_ticks=tier[1],tier[2]
  op=operation()
  shot(op,20)
  choice,opts=search(op,30)
  assert(orders.apply_order(op,2,opts,choice.id,30))
  assert(search(op,29+tier[3]) and not search(op,30+tier[3]),'wrong search deadline for '..tier[1])
end
op=operation()
shot(op,20)
choice,opts=search(op,30)
assert(orders.apply_order(op,2,opts,choice.id,30))
op.scout.position={x=1,y=16}
assert(not search(op,31),'reaching the last firing position kept the search active')
print('PASS foot search follows the shot, keeps its deadline per difficulty and ends at the last firing position')
