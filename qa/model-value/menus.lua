-- Builds model questions with the mod's own code from given facts and hands
-- each to capture(role,state,options) as session.request gets it. Returns the
-- builders by question kind; each returns the option the code takes without
-- an answer. Runs from the repository root; kind names the one kind this
-- runtime builds, since the kinds need different stubs.
package.path='mod/?.lua;'..package.path
script={active_mods={base='2.1.25'}}
table_size=function(t) local n=0 for _ in pairs(t) do n=n+1 end return n end
local fixture=dofile('qa/lua/front_fixture.lua')
local session=require('inference.map_session')
local taken
session.request=function(role,_,_,_,_,state,options) taken={role=role,state=state,options=options} return 'r' end
session.take=function() end
session.cancel=function() end
session.waiting=function() return true end
session.close=function() end
local function result(default)
  local t=taken
  taken=nil
  if not t then return nil end
  local options={}
  for i,o in ipairs(t.options) do options[i]={id=o.id,label=o.label} end
  return {role=t.role,state=t.state,options=options,default=default}
end
local build={}

if kind=='wave' or kind=='mix' then
  local f=fixture()
  settings={global={['fed-experience']={value=true}}}
  prototypes=dofile('qa/lua/roles_fixture.lua').install(prototypes)
  local allowed={}
  for _,role in ipairs{'tank','runner','swarm','artillery','spitter','mirror','ceramic'} do allowed[role..'-1']=true end
  package.loaded['campaign.brood_technology']={allowed=function() return allowed end}
  f.enemy.get_evolution_factor=function() return 0 end
  local targets=require('campaign.wave_targets')
  local outposts={}
  targets.outpost=function(_,card) return outposts[card.id]==true end
  local decisions=require('campaign.wave_decisions')
  local order=require('campaign.target_order')
  local trials=require('campaign.brood_trials')
  local deaths=require('campaign.death_memory')
  local contacts=require('field.contact_map')
  require('campaign.wave_orders').plan_default=function() return {{type='go_to',destination={x=1,y=1}}} end
  local s={nests={},index={}}
  local serial=0
  -- n turrets of a kind around the last third of the way to the goal.
  local function turrets(list,n,name,type,reach,g)
    local d=math.sqrt(g.x*g.x+g.y*g.y)
    for i=1,n or 0 do
      serial=serial+1
      local back,off=8+(i*7)%40,((i%2==0) and 1 or -1)*(2+i%6)
      local k=(d-back)/d
      list[#list+1]={id=serial,name=name,type=type,reach=reach,seen=0,
        position={x=g.x*k-g.y/d*off,y=g.y*k+g.x/d*off}}
    end
  end
  local function world(places)
    storage={fed_generation=1,fed_link={roles={operation='ready',tactic='off',brain='off'},session='s',world='w',seq=0,
      pending={},outbox={},host_port=10},fed_waves={records={}}}
    outposts,serial={},0
    local cards,defenses={},{}
    for i,p in ipairs(places) do
      cards[i]={id=60+i,name='assembling-machine-1',kind='assembling-machine',position={x=p.x,y=p.y},seen=0,
        purpose_rank=p.rank or 1,front='G0L0F0W'..(p.walls and 6 or 0)}
      turrets(defenses,p.gun,'gun-turret','ammo-turret',18,p)
      turrets(defenses,p.laser,'laser-turret','electric-turret',24,p)
      turrets(defenses,p.flame,'flamethrower-turret','fluid-turret',30,p)
      if p.outpost then outposts[60+i]=true end
    end
    s.bases={[3]={id=3,anchor={x=0,y=0},surface=1,members={},book={cards=cards,defenses=defenses,visits={},radars={},alarms={},connections={}}}}
    for _,p in ipairs(places) do
      local sector=contacts.sector{x=p.x,y=p.y}
      local rest=p.losses or 0
      for _,k in ipairs{'laser','fire'} do
        local n=p[k..'_kills'] or 0
        if n>0 then deaths.record(s,3,sector,k,n,1000) rest=rest-n end
      end
      if rest>0 then deaths.record(s,3,sector,'physical',rest,1000) end
      if p.water then s.bases[3].book.water=s.bases[3].book.water or {} s.bases[3].book.water[sector]={seen=0} end
    end
    return cards
  end
  function build.wave(q)
    local cards=world(q.places)
    local tick=1000
    local function wave(id,slots,phase)
      local c=cards[1]
      local w={id=id,base=3,slots=slots,phase=phase,target_slots=q.target_slots,hold_deadline=tick+60*(q.seconds or 60),
        hold_from=0,staging={x=40,y=0},members={},group={valid=true},
        target={kind='sector',card=c,sector=contacts.sector(c.position),goal={x=c.position.x,y=c.position.y},seen_turrets=0,deaths=0}}
      storage.fed_waves.records[id]=w
      return w
    end
    local w=wave(q.id,q.slots,'holding')
    if q.hold then wave(q.id+1,q.coming or 12,'staging') end
    -- The wave came for the first place and takes its target anew as it stands there
    -- (waves); another wave on its way to it does the same.
    w.target=targets.weaker(s,w,tick,order.seen(s,w)) or w.target
    decisions.at_staging(s,w,tick)
    local r=result('wave:'..q.id..':go:'..w.target.sector)
    if r then
      for _,o in ipairs(r.options) do
        if o.id:sub(-5)==':hold' and q.slots<q.target_slots then r.default=o.id end
      end
    end
    return r
  end
  function build.mix(q)
    world(q.places)
    local front=contacts.sector{x=q.places[1].x,y=q.places[1].y}
    for i,t in ipairs(q.trials or {}) do trials.record(3,front,t[1],t[2],i) end
    decisions.composition(s,3,1000)
    local r=result()
    if r then r.default=r.options[1].id end
    return r
  end
end

-- The defense of a nest: the report and the options are the mod's.
if kind=='battle' then
  local f=fixture()
  local battle=require('field.battle')
  local orders=require('field.squad_orders')
  function build.battle(q)
    local x0=1000*(q.serial or 1)
    local nest=f.entity('unit-spawner','biter-spawner',x0,0,f.enemy)
    local target=f.entity('character','character',x0+(q.gap or 10),0,f.player)
    local g=f.map.create_unit_group{force=f.enemy,position={x=x0+3,y=0}}
    for i=1,q.alive do
      local u=f.entity('unit','small-biter',x0+3,0,f.enemy)
      u.commandable={}
      u.health=i<=q.hurt and 20 or 95
      g.add_member(u)
    end
    local tick=2000
    local op={group=g,id=g.unique_id,model=true,scout=g.members[1],origin=nest.position,nest=nest,kind='defend',phase='defend',
      objective=target,objective_id=target.unit_number,objective_name='character',destination=target.position,
      cost=q.sent,deaths=q.sent-q.alive,hits=q.hits or 0,damage=0,generation=0,started=tick-600,battle={repairs=0}}
    local b=op.battle
    if q.hurt_age then b.last_hurt=tick-q.hurt_age end
    local fire
    if q.burning then
      b.fire_tick,b.fire_at=tick-20,{x=x0+6,y=0}
      fire=f.entity('fire','fire-flame',x0+6,0,f.player)
    end
    if q.shot then b.shot_tick=tick-20 end
    if not q.stalled then b.last_progress=tick-30 end
    local worm=q.worm and f.entity('turret','small-worm-turret',x0+5,4,f.enemy)
    local options=orders.candidates(op,op.scout,tick,{reserve=true,alternate_route=false,front_limit=3})
    local public={}
    for i,v in ipairs(options) do
      public[i]={id=v.id,label=v.label or (v.phase=='defend' and 'Protect the threatened nest' or 'Continue to observed character')}
    end
    local prompt=battle.report(op,options,tick)
    for _,e in ipairs{nest,target,fire or nest,worm or nest} do e.valid=false end
    if #public<2 then return nil end
    return {role='tactic',state=prompt,options=public,default=public[#public].id}
  end
end
return build
