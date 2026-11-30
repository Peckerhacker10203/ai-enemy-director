-- One colony plays the scout loop: the stock hatches its scouts, a trail
-- scout walks three legs toward rising pollution and sees a factory, dies on
-- the way (its base records a lost route), and the stock hatches again.
-- snapshot() renders the director, brood and combat state in flight and at
-- the end, with sorted keys and engine objects by their ids, so two replicas
-- can be compared. Expects module_dir and qa_dir.
package.path=module_dir..'/?.lua;'..package.path
script={active_mods={base='2.1.25'}}
local f=dofile(qa_dir..'/front_fixture.lua')()
f.enemy.index=2
f.enemy.get_evolution_factor=function() return 0 end
prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
  entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
settings={global={['fed-experience']={value=true}}}
storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
f.map.is_chunk_generated=function() return true end
f.map.get_pollution=function(p) return math.max(0,p.x+50) end
f.map.find_non_colliding_position=function(_,p) return {x=p.x+3,y=p.y} end
f.map.create_entity=function(q)
  local u=f.entity('unit',q.name,q.position.x,q.position.y,q.force)
  u.prototype={vision_distance=40,speed=.3}
  u.ai_settings={join_attacks=false,allow_try_return_to_spawner=true}
  u.commandable={set_command=function(c) u.commandable.command=c end}
  u.destroy=function() u.valid=false end
  return u
end
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local missions=require('field.missions')
local brood=require('campaign.brood')
local intel=require('field.intelligence')
local bases=require('field.bases')
local bridge=require('inference.map_session')
bridge.record=function() end

local function canonical(v,open)
  local kind=type(v)
  if kind=='string' then return string.format('%q',v) end
  if kind=='number' then return string.format('%.17g',v) end
  if kind~='table' then return tostring(v) end
  if v.valid~=nil and v.unit_number then return '<entity '..v.unit_number..'>' end
  if v.valid~=nil and v.unique_id then return '<group '..v.unique_id..'>' end
  if v==f.map then return '<surface>' end
  assert(not open[v],'storage holds a cycle')
  open[v]=true
  local rows={}
  for key,value in pairs(v) do
    if type(value)=='function' then error('storage holds a function at '..tostring(key)) end
    rows[#rows+1]=canonical(key,open)..'='..canonical(value,open)
  end
  open[v]=nil
  table.sort(rows)
  return '{'..table.concat(rows,',')..'}'
end

checkpoints={}
local function checkpoint()
  checkpoints[#checkpoints+1]=canonical({director=storage.fed_director,brood=storage.fed_brood,combat=storage.fed_combat},{})
end

local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
combat.on_spawned{spawner=nest}
combat.on_spawned{spawner=f.entity('unit-spawner','biter-spawner',12,4,f.enemy)}
f.entity('assembling-machine','assembling-machine-1',120,10,f.player)
local rules=budget.rules{brain='off',difficulty='medium',experience=true,
  economy={start_credits=40,credit_cap=40,recruit_max=6}}
rules.model_missions=true
local account=budget.new(0,rules)
storage.fed_director=account
budget.advance(account,rules,120,combat.state())
local s=combat.state()
-- The stock hatches its minimum of two scouts from recon credits.
local function hatch(tick)
  account.income_tick,account.recon_credits=tick,2
  brood.update(tick,rules,nest)
  brood.update(tick+600,rules,nest)
end
hatch(180)
assert(#brood.scouts(nest)==2,'the stock did not hatch its minimum')

account.income_tick,account.recon_credits=900,2
local offer=assert(budget.offer(account,rules,900,0,false,0))
offer.garrison=2
local trip
for _,v in ipairs(intel.propose(s,nest,900,offer)) do if v.kind=='trail' then trip=v end end
local id,count=missions.launch(s,assert(trip,'no trail on offer'),offer,900)
assert(id and budget.book_recon(account,id,1,offer,count-1),'the trail was not booked')
local op=s.missions[id]
local scout=op.scout
assert(scout.name=='fed-scout-biter-1','the trail left without a stocked scout')
for leg=1,3 do
  local p=op.group.command.destination
  scout.position={x=p.x,y=p.y}
  op.group.command=nil
  assert(missions.update(s,900+15*leg,offer)[id],'the trail ended at leg '..leg)
end
assert(#op.field_notes.trail.legs==3 and #op.field_notes.cards==1,'the trail did not see the factory')
checkpoint()
scout.valid=false
assert(not missions.update(s,960,offer)[id],'the trail outlived its scout')
budget.release_missing(account,{},{})
assert(#bases.book(s,nest).lost_routes==1,'the base recorded no lost route')

-- The lost scout leaves the stock, which hatches a replacement clutch.
hatch(1020)
assert(#brood.scouts(nest)==3,'the stock did not replace its lost scout')
checkpoint()

-- A second VM inserts integer keys in another order: tables keyed by mission
-- or operation id then iterate differently.
if #padding>0 then
  for i=1,64 do s.missions[100000+7*i],s.operations[100000+7*i]=true,true end
  for i=1,64 do s.missions[100000+7*i],s.operations[100000+7*i]=nil,nil end
end

-- A second base, a trail that returns and delivers its card, a relay that
-- carries the card to the second base, and an escort after two losses.
local far=f.entity('unit-spawner','biter-spawner',-100,0,f.enemy)
combat.on_spawned{spawner=far}
for _=1,6 do f.guard(nest,'small-biter') end
local hard=budget.rules{brain='off',difficulty='hard',experience=true,
  economy={start_credits=40,credit_cap=40,recruit_max=6}}
hard.model_missions=true
local function open(tick)
  budget.release_missing(account,{},{})
  account.income_tick,account.recon_credits=tick,2
  local o=assert(budget.offer(account,hard,tick,0,false,0))
  o.garrison=2
  return o
end
local function launch(kind,tick)
  local o=open(tick)
  local v
  for _,candidate in ipairs(intel.propose(s,nest,tick,o)) do if candidate.kind==kind then v=candidate end end
  local trip_id,size=missions.launch(s,assert(v,'no '..kind..' on offer'),o,tick)
  assert(trip_id and budget.book_recon(account,trip_id,1,o,size-1),'the '..kind..' was not booked')
  return s.missions[trip_id],trip_id
end
-- Every member arrives where its group was sent.
local function walk(trip,trip_id,tick)
  local p=trip.group.command.destination
  for _,u in ipairs(trip.group.members) do u.position={x=p.x,y=p.y} end
  trip.group.command=nil
  return missions.update(s,tick,open(tick))[trip_id]
end
local tick=1700
op,id=launch('trail',tick)
repeat tick=tick+15 until not walk(op,id,tick) or tick>2300
assert(not s.missions[id] and #bases.book(s,nest).cards==1,'the second trail did not deliver its card')
checkpoint()
tick=tick+60
op,id=launch('relay',tick)
repeat tick=tick+15 until not walk(op,id,tick) or tick>2700
assert(#bases.book(s,far).cards==1,'the relay did not deliver to the second base')
bases.book(s,nest).lost_routes={{heading=200,sector='nauvis/-1,0',seen=tick},{heading=220,sector='nauvis/-1,0',seen=tick-10}}
tick=tick+60
op,id=launch('escort',tick)
assert(#op.group.members>1 and walk(op,id,tick+15),'the escort did not leave')
checkpoint()

function snapshot() return table.concat(checkpoints,'\n') end
