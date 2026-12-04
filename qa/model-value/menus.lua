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
    decisions.at_staging(s,w,tick,0)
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

if kind=='plan' or kind=='breach' then
  fixture()
  settings={global={}}
  prototypes.mod_data={}
  local decisions=require('campaign.wave_decisions')
  local order=require('campaign.target_order')
  local breach=require('field.breach')
  local function link()
    storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready',brain='off'},session='s',world='w',seq=0,
      pending={},outbox={},host_port=10}}
  end
  -- The estimates are given; the menu, its labels and its default are the mod's.
  local function estimate(e,set)
    local focus={}
    for i,t in ipairs(set) do focus[i]=t.id end
    local win=({high=.8,medium=.45,low=.1})[e.band]
    return {killable=e.killable~=false,time_under_fire=e.seconds*60,destroyed_value=e.band=='low' and 0 or e.value,win=win,band=e.band,
      focus=focus,prior_known=true}
  end
  local function set(names)
    local list={}
    for _,row in ipairs(names or {}) do
      for _=1,row[2] do list[#list+1]={id=#list+1,name=row[1]} end
    end
    return list
  end
  function build.plan(q)
    link()
    local w={id=q.id,base=3,slots=q.slots or 20,hold_deadline=1000+60*(q.merge or 0),group={valid=true,position={x=0,y=0}},target={}}
    local list={}
    local approach={kind='direct',set=set(q.turrets)}
    approach.estimate=estimate(q.approach,approach.set)
    list[1]=approach
    if q.breach then
      local weak={kind='weak',section=q.section or '180,60',set={}}
      weak.estimate=estimate(q.breach,weak.set)
      list[2]=weak
    end
    order.corridors=function() return list end
    order.estimate=function() return estimate(q.direct,approach.set) end
    order.bind{coming=function() return q.merge~=nil end,steps=function() return {} end}
    order.peripheral=function()
      local p=q.peripheral
      return p and {target={card={name=p.name,position={x=p.x,y=p.y}}},corridor={set={},estimate=estimate(p,{})}}
    end
    local options,default=order.options(nil,w,1000,false,false)
    decisions.ask('plan',q.id,options,default,120,1000)
    return result(default)
  end
  function build.breach(q)
    link()
    local w={id=q.id,slots=q.slots,dispatch_slots=q.sent and q.of or nil,sent=q.sent or nil,staging={x=0,y=0}}
    local entry={position={x=100,y=0},turrets={}}
    for i=1,q.left do entry.turrets[#entry.turrets+1]={position={x=100,y=-5-i}} end
    for i=1,q.right do entry.turrets[#entry.turrets+1]={position={x=100,y=5+i}} end
    local options={}
    for i,id in ipairs(breach.moves(w,entry)) do options[i]={id=id,label=breach.label(w,entry,id)} end
    local default='breach:'..breach.default(w,entry)
    decisions.ask('breach',q.id,options,default,120,1000)
    return result(default)
  end
end

if kind=='fire' then
  local f=fixture()
  local reaction=require('field.turret_reaction')
  function build.fire(q)
    storage={fed_generation=1,fed_link={roles={tactic='ready'},session='s'}}
    local x0=1000*(q.serial or 1)
    local nest=f.entity('unit-spawner','biter-spawner',x0-40,0,f.enemy)
    local gun=f.entity(q.type,q.turret,x0,0,f.player)
    gun.prototype.attack_parameters={range=q.range,turn_range=q.turn or 1,min_range=0}
    gun.direction=4
    local first
    for i=1,q.units do
      local u=f.guard(nest,q.ranged and 'small-spitter' or 'small-biter')
      u.position={x=x0+q.at+i*.2,y=0}
      u.prototype.attack_parameters={range=q.ranged and 13 or 1,cooldown=30}
      u.health=i<=q.fit and 90 or 20
      u.get_health_ratio=function() return u.health/100 end
      u.commandable.set_distraction_command=function() end
      first=first or u
      reaction.hit{tick=100+i,entity=u,cause=gun,final_health=u.health,final_damage_amount=5}
    end
    reaction.update(150,{difficulty='medium'})
    gun.valid,nest.valid=false,false
    return result('continue')
  end
end

if kind=='alarm' or kind=='draft' then
  local f
  local combat=require('field.engagements')
  local budget=require('campaign.wave_budget')
  local planner=require('campaign.operation_planner')
  local intel=require('field.intelligence')
  local colonies=require('campaign.colonies')
  local brood=require('campaign.brood')
  local offers
  intel.propose=function(_,n)
    local list={}
    for i,o in ipairs(offers.recon) do
      list[i]={source='intel',nest=n,kind=o.kind,position={x=64,y=0},id=o.kind..':'..n.unit_number..':'..o.suffix,label=o.label,
        limit=1,front=o.front,contact_id=o.contact}
    end
    return list
  end
  intel.eligible=function() return true end
  colonies.propose=function(_,n)
    local list={}
    for i,o in ipairs(offers.colony) do
      list[i]={id='colony:'..n.unit_number..':'..o.job..':'..o.key,nest=n,kind='colony',job=o.job,label=o.label}
    end
    return list
  end
  colonies.valid=function() return true end
  brood.take_scout=function() return true end
  brood.scout_option=function() return offers.scouts and {id='incubate-scout',label=offers.scouts} or nil end
  local function scene(q)
    f=fixture()
    prototypes={item={},get_entity_filtered=function() return {} end}
    storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
    local nest=f.entity('unit-spawner','biter-spawner',q.x or 0,q.y or 0,f.enemy)
    combat.on_spawned{spawner=nest}
    for _=1,q.guards or 14 do f.guard(nest,'small-biter') end
    local options={brain='off',difficulty=q.difficulty or 'hard',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=q.defenders or 6}}
    local rules=budget.rules(options)
    rules.model_missions=true
    local state=budget.new(0,rules)
    state.maturity,state.recon_credits=100,2
    storage.fed_director=state
    return nest,options,assert(budget.offer(state,rules,630,0,false))
  end
  function build.alarm(q)
    offers={recon={},colony={}}
    local nest,options,offer=scene(q)
    local attacker=f.entity(q.attacker_type or 'character',q.attacker or 'character',q.distance,0,f.player)
    attacker.health=q.attacker_hp
    if q.relief then
      for _,u in ipairs(f.map.find_entities_filtered{position=nest.position,radius=20,type='unit'}) do u.valid=false end
      local n2=f.entity('unit-spawner','biter-spawner',0,16,f.enemy)
      combat.on_spawned{spawner=n2}
      for _=1,q.relief+3 do f.guard(n2,'small-biter') end
    end
    combat.state().alarm={nest=nest,attacker=attacker,episode=1,tick=690,
      burst={hits=q.hits,damage=q.damage,started=690-q.ticks,remaining=q.nest_hp,damage_since_wait=q.since_wait}}
    planner.model_operation(offer,690,options)
    local r=result()
    if r then r.default=r.options[1].id end
    return r
  end
  function build.draft(q)
    offers=q
    q.recon,q.colony=q.recon or {},q.colony or {}
    local nest,options,offer=scene(q)
    if q.intent=='probe' then
      storage.fed_link.plan={id='test-route',stage='recon',sector=require('field.contact_map').sector(nest.position),expires=9000,
        goal=q.recon[1].contact,origin=nest.unit_number,reference='p',author='mother-brain'}
    elseif q.intent=='reserve' then
      storage.fed_link.plan={id='reserve',sector=require('field.contact_map').sector(nest.position),expires=9000,reference='p',author='mother-brain'}
    end
    planner.model_operation(offer,630,options)
    return result('wait')
  end
end

if kind=='convoy' then
  fixture()
  local colonies=require('campaign.colonies')
  local sites=require('campaign.colony_sites')
  game.map_settings.enemy_expansion={enabled=true}
  defines.distraction={none=0}
  local enemy,surface=game.forces.enemy,game.surfaces.nauvis
  surface.find_entities_filtered=function() return {} end
  local seq=10
  local function alloc() seq=seq+1 return seq end
  function build.convoy(q)
    storage={fed_generation=1,fed_link={roles={operation='ready',tactic='ready'},session='holdout'}}
    local n={valid=true,active=true,unit_number=alloc(),name='biter-spawner',type='unit-spawner',force=enemy,position={x=0,y=0},surface=surface}
    local e=sites.get(n)
    local g={valid=true,unique_id=alloc(),is_script_driven=true,members={},surface=surface,force=enemy,position={x=0,y=0}}
    g.set_command=function() end
    for i=1,q.alive do
      local u={unit_number=alloc(),valid=true,position={x=0,y=0},commandable={parent_group=g},surface=surface,force=enemy,type='unit',
        name='small-biter',health=i<=q.wounded and 10 or 90,max_health=100,prototype={vision_distance=30,speed=.2}}
      u.get_health_ratio=function() return u.health/u.max_health end
      g.members[i]=u
    end
    local m={id=g.unique_id,group=g,origin=e.id,p={x=50,y=0},cost=q.sent,phase='out',members={},
      spec={job=q.job,min_count=q.min},deadline=3000,sector='nauvis/0,0'}
    for _,u in ipairs(g.members) do m.members[u.unit_number]=true end
    sites.state().missions[m.id]=m
    colonies.update(1805,{reserve=true,alternate_route=false,front_limit=2})
    return result('continue')
  end
end

-- The defense of a nest: battle.condition and the options are the mod's; the
-- prompt is joined as engagements.model_order joins it.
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
    local prompt='Current order '..op.phase..'. '..battle.condition(op,tick)
    local advice=orders.field_advice(options)
    if advice then prompt=prompt..' '..advice end
    for _,e in ipairs{nest,target,fire or nest,worm or nest} do e.valid=false end
    if #public<2 then return nil end
    return {role='tactic',state=prompt,options=public,default=public[#public].id}
  end
end
return build
