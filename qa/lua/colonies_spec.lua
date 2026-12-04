-- Run with the project's Lua 5.2 VM and mod/?.lua in package.path.
package.path="mod/?.lua;"..package.path
local requests,reports={},{}
-- Colony trips and their planner ask no model: the session records their orders and
-- their outcome.
package.loaded["inference.map_session"]={
  request=function(...) requests[#requests+1]={...}; return true end,
  take=function() end,
  assign=function() end,
  record=function(...) reports[#reports+1]={...} end
}
local fair_worms={["small-worm-turret"]=true}
package.loaded["campaign.brood_technology"]={allowed=function() return fair_worms end}
local colonies = require("campaign.colonies")
local force = {get_evolution_factor=function() return 0.1 end}
local player = {}
force.get_friend=function(other) return other==force end
force.get_cease_fire=function() return false end
defines={command={go_to_location=1, wander=2, compound=3,stop=4},distraction={none=0}}
local rules={difficulty="hard",recruit_limit=4}
local function world()
  storage={}
  game={forces={enemy=force,neutral={}},map_settings={enemy_expansion={enabled=true,max_expansion_distance=7,min_expansion_cooldown=14400}}}
  prototypes={entity={["small-biter"]={collision_mask={layers={player=true}}}}}
  local w={name="nauvis",index=1,no_enemies_mode=false,peaceful_mode=false,things={}, pollution=0,serial=20}
  function w.get_tile() return {collides_with=function() return false end} end
  -- The free tile next to a spawner lies three tiles east of its centre.
  function w.find_non_colliding_position(_,p) return {x=p.x+3,y=p.y} end
  function w.entity(name,type,x,y,owner)
    w.serial=w.serial+1
    local e={valid=true,active=true,force=owner or force,unit_number=w.serial,position={x=x,y=y},name=name,type=type,surface=w}
    e.destroy=function() e.valid=false return true end
    w.things[#w.things+1]=e
    return e
  end
  function w.find_entities_filtered(query)
    local found={}
    for _,e in ipairs(w.things) do
      local typ=query.type==nil or query.type==e.type
      if type(query.type)=="table" then for _,t in ipairs(query.type) do if t==e.type then typ=true end end end
      local p=query.position
      if e.valid and typ and (not query.force or query.force==e.force) and (not query.name or query.name==e.name)
          and (not p or (e.position.x-p.x)^2+(e.position.y-p.y)^2 <= query.radius^2) then found[#found+1]=e end
    end
    return found
  end
  w.get_pollution=function() return w.pollution end
  w.is_chunk_generated=function() return true end
  w.can_place_entity=function(q) return not w.block and #w.find_entities_filtered{type={"unit-spawner","turret","mining-drill"},position=q.position,radius=4}==0 end
  w.create_entity=function(q)
    if not w.can_place_entity(q) then return end
    return w.entity(q.name,q.name=="small-worm-turret" and "turret" or "unit-spawner",q.position.x,q.position.y,q.force)
  end
  function w.create_unit_group(q)
    w.serial=w.serial+1
    local g={valid=true,unique_id=w.serial,members={},position=q.position,surface=w,force=q.force,is_script_driven=true}
    g.add_member=function(u) g.members[#g.members+1]=u u.commandable.parent_group=g end
    g.set_command=function(cmd) g.command=cmd end
    g.start_moving=function() end
    g.destroy=function() g.valid=false for _,u in ipairs(g.members) do u.commandable.parent_group=nil end end
    return g
  end
  function w.nest(x,y) return w.entity("biter-spawner","unit-spawner",x,y) end
  function w.units(n,k)
    local list={}
    for i=1,k do
      local u=w.entity("small-biter","unit",n.position.x,n.position.y+i/10)
      u.commandable={spawner=n};u.ai_settings={join_attacks=true};u.prototype={vision_distance=30}
      u.get_health_ratio=function() return 1 end
      list[i]=u
    end
    return list
  end
  function w.native(mother,x,y,tick)
    local u=w.units(mother,1)[1]; u.position={x=x,y=y}
    colonies.on_build_arrived{unit=u,tick=tick}
    local child=w.nest(x,y); colonies.on_built{entity=child,tick=tick+5}
    return child
  end
  return w
end
local function job(nest,tick,name)
  for _,s in ipairs(colonies.propose({},nest,tick,rules)) do if s.job==name then return s end end
end
local function move(group,p)
  for _,u in ipairs(group.members) do if u.valid then u.position={x=p.x,y=p.y} end end
end

do
  local w=world()
  local n=w.nest(0,0); w.units(n,9)
  local child=w.native(n,45,0,100)
  colonies.on_built{entity=child,tick=110}
  assert(not colonies.raid_allowed(child,150),"new daughter must receive physical supply")
  local spec=assert(job(n,300,"supply"))
  local id,cost=colonies.launch(spec,rules,300)
  assert(id and cost>=1 and cost<=rules.recruit_limit)
  local group=assert(colonies.active_groups()[1])
  group.position=child.position
  colonies.update(315,rules)
  assert(not colonies.raid_allowed(child,315),"expected group position must not deliver")
  move(group,child.position)
  colonies.update(330,rules)
  assert(colonies.raid_allowed(child,330),"actual arrival unlocks raids")
  colonies.update(345,rules)
  assert(not job(n,345,"supply"),"duplicate arrival generated another supply")
  game.tick=7531
  assert(colonies.status().supplied==0,"expired stock must disappear from the support report")
  assert(not colonies.raid_allowed(child,7531),"an outpost cannot raid indefinitely on one delivery")
  assert(colonies.raid_allowed(n,7531),"the failed connection does not disable a parent nest")
end
do
  local w=world();local n=w.nest(0,0);w.units(n,12)
  local child=w.native(n,55,0,10)
  for _,tick in ipairs{300,900} do
    local s=assert(job(n,tick,"supply"))
    assert(colonies.launch(s,rules,tick))
    local g=colonies.active_groups()[1]
    for _,u in ipairs(g.members) do u.destroy() end
    colonies.update(tick+15,rules)
  end
  assert(not colonies.raid_allowed(child,1000),"failed convoys grant no supply")
  w.units(child,6)
  assert(job(child,1200,"evacuate"),"a repeatedly cut-off outpost must allow withdrawal")
  game.map_settings.enemy_expansion.enabled=false
  assert(not job(n,1500,"supply"),"expansion disabled")
  w.peaceful_mode=true
  assert(#colonies.propose({},n,1500,rules)==0)
end
do
  local w=world(); local a=w.nest(0,0);local b=w.nest(0,32)
  local u=w.units(a,1)[1];local v=w.units(b,1)[1]
  local p={x=50,y=16};u.position=p;v.position=p
  colonies.on_build_arrived{unit=u,tick=30}
  colonies.on_build_arrived{unit=v,tick=32}
  local child=w.nest(51,16);colonies.on_built{entity=child,tick=35}
  assert(colonies.raid_allowed(child,35),"ambiguous migration must remain vanilla")
  local unknown=w.units(a,1)[1];unknown.commandable.spawner=nil
  unknown.position={x=95,y=16};u.position=unknown.position
  colonies.on_build_arrived{unit=unknown,tick=40}
  colonies.on_build_arrived{unit=u,tick=45}
  local disputed=w.nest(96,16);colonies.on_built{entity=disputed,tick=60}
  assert(colonies.raid_allowed(disputed,60),"unattributed settlers also make matching ambiguous")
end
do
  local w=world(); local a=w.nest(0,0);w.units(a,9)
  w.pollution=50
  for _,tick in ipairs{0,600,1200} do colonies.sample(a,tick) end
  local sentry=assert(job(a,1300,"guard"),"sustained exposure")
  local id=assert(colonies.launch(sentry,rules,1300))
  local g=colonies.active_groups()[1]
  move(g,sentry.destination)
  assert(colonies.update(1320,rules)[id],"watches must cost a live group")
  w.pollution=0
  for _,tick in ipairs{1800,2400,3000} do colonies.sample(a,tick);colonies.update(tick,rules) end
  move(g,a.position);colonies.update(3030,rules)
  assert(not colonies.active_groups()[1],"clean production releases guard after confirmed homecoming")
end
do
  local w=world();local n=w.nest(0,0);w.units(n,12)
  local attacker=w.entity("car","car",-8,0,player)
  for _,t in ipairs{5,80,160} do colonies.on_damage{entity=n,cause=attacker,tick=t,final_damage_amount=10} end
  fair_worms["small-worm-turret"]=nil
  assert(not job(n,240,"fortify"),"threat alone cannot authorize a worm")
  fair_worms["small-worm-turret"]=true
  local s=assert(job(n,240,"fortify"));assert(s.destination.x<0 and s.worm=="small-worm-turret")
  assert(colonies.launch(s,rules,240));local g=colonies.active_groups()[1]
  move(g,s.destination);colonies.update(255,rules)
  assert(#w.find_entities_filtered{type="turret"}==0,"construction takes time")
  w.block=true;colonies.update(2000,rules)
  assert(#w.find_entities_filtered{type="turret"}==0,"cannot build over a new obstruction")
end
do
  local w=world();local a=w.nest(0,0);local unit=w.units(a,12)[1]
  local p={x=55,y=24};unit.position=p
  local mine=w.entity("electric-mining-drill","mining-drill",55,24,player)
  local evidence=assert(colonies.observe(a,unit,100))
  assert(not job(a,120,"settle"))
  unit.position=a.position;colonies.deliver(a,evidence,130)
  mine.destroy();unit.position=p
  local clearing=assert(colonies.observe(a,unit,360))
  assert(not job(a,375,"settle"),"unreturned reconnaissance")
  unit.position=a.position;colonies.deliver(a,clearing,390)
  local settling=assert(job(a,405,"settle"))
  assert(colonies.launch(settling,rules,405)); local g=colonies.active_groups()[1]
  move(g,settling.destination);colonies.update(420,rules)
  colonies.update(435,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==1)
  colonies.update(1500,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==2,"colonists build once after occupation")
  local paid=0;for _,u in ipairs(g.members) do if not u.valid then paid=paid+1 end end
  assert(paid>=2,"settlement costs actual attending members")
end
do
  local w=world();local a=w.nest(0,0);w.units(a,9)
  local child=w.native(a,60,0,30)
  local s=assert(job(a,100,"supply"));assert(colonies.launch(s,rules,100))
  local g=colonies.active_groups()[1];move(g,{x=25,y=0})
  w.entity("straight-rail","straight-rail",30,0,player)
  local train=w.entity("locomotive","locomotive",31,0,player);train.speed=0.4
  colonies.update(120,rules)
  assert(g.command.type==defines.command.stop,"local train passage pauses the crossing")
  train.position={x=100,y=0}
  colonies.update(150,rules)
  assert(g.command.type==defines.command.stop,"wait for a quiet window")
  colonies.update(225,rules)
  assert(g.command.type==defines.command.go_to_location,"clear interval releases the crossing")
  move(g,child.position);colonies.update(240,rules)
  assert(colonies.raid_allowed(child,240))
end
do
  local w=world();local a=w.nest(0,0);w.units(a,12)
  local child=w.native(a,50,0,30)
  assert(colonies.raid_allowed(child,100,{difficulty="medium"}),"no supply gate below colony difficulty")
  local offer={difficulty="hard",defense_only=true,model_missions=true,recruit_limit=4}
  local specs=colonies.propose({},a,100,offer)
  assert(specs[1] and specs[1].job=="supply","rest allows a paid supply trip")
  assert(colonies.valid(specs[1],100,offer))
  for _,s in ipairs(specs) do assert(s.job~="settle" and s.job~="fortify") end
end
do
  -- Two destinations equally distant in opposite directions. A warning about
  -- the western approach is carried by the surviving convoy to its daughter.
  local w=world();local a=w.nest(-20,-10);w.units(a,12)
  local child=w.native(a,0,0,10);local u=w.units(child,8)[1]
  local west=w.entity("electric-mining-drill","mining-drill",-30,-45,player)
  local east=w.entity("electric-mining-drill","mining-drill",45,25,player)
  for _,d in ipairs{east,west} do u.position=d.position;colonies.deliver(child,colonies.observe(child,u,40),55) end
  for _,d in ipairs{east,west} do u.position=d.position;d.destroy();colonies.deliver(child,colonies.observe(child,u,70),90) end
  u.position=child.position
  local danger=w.entity("car","car",-20,-22,player)
  for _,t in ipairs{120,190,260} do colonies.on_damage{entity=a,cause=danger,tick=t,final_damage_amount=4} end
  local s=assert(job(a,300,"supply"));colonies.launch(s,rules,300)
  local g=colonies.active_groups()[1];move(g,child.position);colonies.update(315,rules)
  assert(job(child,330,"settle").destination.x==45,"daughter should prefer its previously known safe approach")
  assert(job(child,4100,"settle").destination.x==-30,"stale inherited warnings stop influencing a choice")
  local distant=w.entity("electric-mining-drill","mining-drill",-60,-2,player)
  u.position=distant.position;colonies.deliver(child,colonies.observe(child,u,420),435)
  distant.destroy();colonies.deliver(child,colonies.observe(child,u,450),465)
  assert(job(child,480,"settle").destination.x==-60,"located warning must not forbid the entire half of the map")
end
do
  local w=world();local a=w.nest(-60,0);local b=w.nest(60,0)
  local ua=w.units(a,10)[1];local ub=w.units(b,10)[1]
  local d=w.entity("electric-mining-drill","mining-drill",0,50,player)
  local second=w.entity("electric-mining-drill","mining-drill",60,52,player)
  local function evidence(n,u,drill,t)
    u.position=drill.position
    local report=colonies.observe(n,u,t)
    u.position=n.position;colonies.deliver(n,report,t+5)
  end
  evidence(b,ub,second,10);second.destroy();evidence(b,ub,second,20)
  evidence(a,ua,d,30);evidence(b,ub,d,30)
  d.destroy();evidence(a,ua,d,60);evidence(b,ub,d,60)
  assert(colonies.launch(assert(job(a,100,"settle")),rules,100))
  assert(colonies.launch(assert(job(b,100,"settle")),rules,100))
  local gs=colonies.active_groups()
  assert(#gs==2);for _,g in ipairs(gs) do move(g,d.position) end
  colonies.update(130,rules)
  assert(gs[1].command.type==defines.command.stop)
  assert(gs[2].command.destination.x==second.position.x,"rival chooses an already known free alternative")
  move(gs[2],second.position);colonies.update(160,rules);colonies.update(800,rules)
  assert(#w.find_entities_filtered{type="unit-spawner"}==4,"distinct paid occupied sites may complete concurrently")
end
-- A convoy decides on its way by its own count, with a host or without: it
-- turns home when no fit carrier is left and goes on otherwise (spec 5.9.3).
for _,link in ipairs{false,{roles={tactic="ready"}}} do
  local w=world();local n=w.nest(0,0);w.units(n,12);local child=w.native(n,62,0,10)
  storage.fed_link=link or {}
  assert(colonies.launch(assert(job(n,100,"supply")),rules,100))
  local g=colonies.active_groups()[1];move(g,{x=20,y=0})
  local wounds={}
  for i,u in ipairs(g.members) do u.get_health_ratio=function() return wounds[i] or 1 end end
  local way=g.command.destination
  wounds[1]=.2
  colonies.update(115,rules)
  assert(#g.members==2 and g.command.destination==way,"a convoy with a fit carrier turned back")
  g.members[1].destroy();wounds[2]=.5
  colonies.update(130,rules)
  assert(g.command.destination==way,"a carrier at half health does not count as fit")
  wounds[2]=.49
  colonies.update(145,rules)
  assert(g.command.destination.x==n.position.x+3,'a spent convoy does not walk to the free tile next to its spawner')
  local home=g.command
  colonies.update(160,rules)
  assert(g.command==home,'a convoy on its way home was sent home again')
  move(g,n.position);colonies.update(175,rules)
  assert(not colonies.raid_allowed(child,175))
  assert(#requests==0,'a convoy asked a model')
  assert(#reports>0 and reports[#reports][2]=="failure","returned but failed delivery supplies Mother Brain evidence")
end
-- Carriers that reached their daughter deliver, however badly they are wounded, and a
-- party that withdraws to its parent does not turn back.
do
  local w=world();local n=w.nest(0,0);w.units(n,12);local child=w.native(n,55,0,10)
  local function launch(nest,name,tick)
    assert(colonies.launch(assert(job(nest,tick,name)),rules,tick))
    local g=colonies.active_groups()[1]
    for _,u in ipairs(g.members) do u.get_health_ratio=function() return .2 end end
    return g
  end
  local g=launch(n,"supply",100)
  move(g,child.position);colonies.update(115,rules)
  assert(colonies.raid_allowed(child,115),"wounded carriers at their daughter did not deliver")
  w=world();n=w.nest(0,0);w.units(n,12);child=w.native(n,55,0,10)
  for _,tick in ipairs{300,900} do
    for _,u in ipairs(launch(n,"supply",tick).members) do u.destroy() end
    colonies.update(tick+15,rules)
  end
  w.units(child,6)
  g=launch(child,"evacuate",1200)
  local way=g.command
  move(g,{x=30,y=0});colonies.update(1215,rules)
  assert(g.command==way,"a wounded party that withdraws turned back")
end
do
  local w=world();local a=w.nest(0,0);w.units(a,12);local u=w.entity("car","car",12,0,player)
  for _,t in ipairs{5,90,165} do colonies.on_damage{entity=a,cause=u,tick=t,final_damage_amount=3} end
  local s=assert(job(a,300,"fortify"));assert(s.destination.x>0)
  colonies.launch(s,rules,300);local g=colonies.active_groups()[1];move(g,s.destination)
  colonies.update(315,rules);colonies.update(915,rules)
  assert(#w.find_entities_filtered{type="turret",name="small-worm-turret"}==1)
  assert(not g.members[1].valid and not g.members[2].valid,"builders paid the cost")
  local child=w.native(a,48,0,1000)
  assert(child.valid);move(g,a.position);colonies.update(1020,rules)
  local brood=assert(job(a,4000,"brood"));assert(colonies.launch(brood,rules,4000))
  g=colonies.active_groups()[1];move(g,brood.destination);colonies.update(4020,rules)
  assert(colonies.garrison(a)==2)
  colonies.update(5000,rules);move(g,a.position);colonies.update(5015,rules)
  colonies.sample(a,12000);assert(colonies.garrison(a)==0)
end
do
  local w=world()
  local engagements=require("field.engagements")
  local planner=require("campaign.operation_planner")
  local sites=require("campaign.colony_sites")
  local mother=w.nest(0,0);w.units(mother,14)
  local function notice(n) colonies.sample(n,0);engagements.on_spawned{entity=n} end
  notice(mother)
  local reads=0
  for i=1,540 do
    local n=w.nest(1000+i,0)
    notice(n)
    n.valid=nil;setmetatable(n,{__index=function(_,k) if k=="valid" then reads=reads+1;return true end end})
  end
  local child=w.native(mother,50,0,10);notice(child)
  assert(not colonies.raid_allowed(child,20,rules),"healthy observer 513 silently bypassed daughter supply")
  reads=0
  notice(w.nest(2000,0))
  assert(reads<10,"registering one observation scanned the entire nest population")
  for i=1,530 do notice(w.nest(3000+i,0)) end
  local s=engagements.state()
  assert(not s.index[mother.unit_number] and not s.index[child.unit_number],"fixture did not evict both combat observers")
  assert(not colonies.raid_allowed(child,120,rules))
  local supply=assert(job(mother,120,"supply"))
  storage.fed_link={roles={operation="ready"},session="test",outbox={},pending={}}
  storage.fed_director=require("campaign.wave_budget").new(0)
  local offer={difficulty="hard",model_missions=true,recruit_limit=4,reserve=true,building_open=true}
  local launch,started=colonies.launch,nil
  colonies.launch=function(v) started=v.id return 90,1 end
  planner.launch(offer,210,{difficulty="hard",brain="off"})
  colonies.launch=launch
  assert(started==supply.id,"parent outside the 512 combat observers never reaches the planner")
  storage.fed_link,storage.fed_director=nil,nil
  assert(colonies.launch(supply,rules,240));local convoy=colonies.active_groups()[1]
  for i=1,530 do notice(w.nest(4000+i,0)) end
  assert(not colonies.raid_allowed(child,250,rules))
  move(convoy,child.position);colonies.update(255,rules)
  assert(colonies.raid_allowed(child,260,rules) and colonies.status().delivered==1)
  assert(#sites.state().order<=512,"pure observation memory grew without bound")
  local miner=w.entity("electric-mining-drill","mining-drill",0,62,player)
  local scout=w.units(mother,1)[1]
  scout.position=miner.position
  local record=colonies.observe(mother,scout,300);scout.position=mother.position;colonies.deliver(mother,record,320)
  miner.destroy();scout.position=miner.position
  record=colonies.observe(mother,scout,390);scout.position=mother.position;colonies.deliver(mother,record,410)
  local work=assert(job(mother,435,"settle"));assert(colonies.launch(work,rules,435))
  local builders=colonies.active_groups()[1];move(builders,work.destination)
  colonies.update(450,rules);colonies.update(1050,rules)
  local founded=w.find_entities_filtered{position=work.destination,radius=8,type="unit-spawner"}
  assert(#founded==1 and not colonies.raid_allowed(founded[1],1050,rules),"paid construction rolled back in a full observer cache")
  -- The original children's limit was a second fail-open path on the same map.
  for i=1,15 do
    local daughter=w.native(mother,400+i*32,100,600+i*200)
    assert(not colonies.raid_allowed(daughter,600+i*200+8,rules),"real family member dropped")
  end
end
do
  local w=world();local mother=w.nest(0,0);w.units(mother,10)
  local child=w.native(mother,50,0,50)
  local watch=w.nest(0,200);w.units(watch,10);w.pollution=50
  for _,t in ipairs{0,600,1200} do colonies.sample(watch,t) end
  assert(colonies.launch(assert(job(watch,1300,"guard")),rules,1300))
  local id=colonies.active_groups()[1].unique_id
  local sites=require("campaign.colony_sites")
  local st=sites.state()
  -- Layout written by the previous package with a paid group in flight.
  st.order={mother.unit_number,child.unit_number,watch.unit_number};st.protected=nil
  for _,e in pairs(st.sites) do e.protected_slot=nil;e.observer_slot=nil;e.child_slot=nil end
  for i=1,560 do colonies.sample(w.nest(500+i,200),1320) end
  assert(not colonies.raid_allowed(child,1320,rules) and colonies.active_groups()[1].unique_id==id)
  assert(st.sites[watch.unit_number] and st.sites[watch.unit_number].mission==id)
  child.destroy()
  for _=1,6 do colonies.next_origin(1335) end
  assert(not st.sites[child.unit_number] and #st.sites[mother.unit_number].children==0)
end
do
  local w=world();local mother=w.nest(0,0);local child=w.native(mother,52,0,0)
  local unreachable=w.nest(70,0)
  local empty=w.nest(74,0)
  local helper=w.nest(78,0);w.units(child,5);w.units(helper,5)
  local sites=require('campaign.colony_sites')
  local record=sites.get(child)
  record.failed=2;record.supplied=false
  local ask=assert(job(child,600,'seek-supply'),'isolated nest does not request a visible neighbor')
  assert(ask.other==unreachable.unit_number)
  assert(not job(helper,600,'supply'),'undelivered request created a supply route')
  assert(colonies.launch(ask,rules,600))
  local messenger=colonies.active_groups()[1]
  messenger.members[1].destroy();colonies.update(615,rules)
  ask=assert(job(child,750,'seek-supply'))
  assert(ask.other==empty.unit_number,'after a lost messenger try a different observed supplier')
  assert(colonies.launch(ask,rules,750))
  move(colonies.active_groups()[1],empty.position);colonies.update(765,rules)
  assert(not record.supplier and not job(empty,780,'supply'),'an empty donor promised a convoy')
  ask=assert(job(child,900,'seek-supply'));assert(ask.other==helper.unit_number)
  assert(colonies.launch(ask,rules,900))
  move(colonies.active_groups()[1],helper.position);colonies.update(915,rules)
  assert(record.parent==mother.unit_number and not colonies.raid_allowed(child,915,rules))
  local delivery=assert(job(helper,930,'supply'),'messenger failed to deliver the request')
  assert(not job(mother,930,'supply'),'two suppliers can dispatch the same convoy')
  assert(colonies.launch(delivery,rules,930))
  move(colonies.active_groups()[1],child.position);colonies.update(945,rules)
  assert(colonies.raid_allowed(child,945,rules) and record.parent==mother.unit_number)
  assert(colonies.status().delivered==1)
end
do
  -- A front-gated offer funds no colony job: propose, validate and launch all refuse it.
  local w=world();local n=w.nest(0,0);w.units(n,9);w.native(n,45,0,100)
  local gated={}
  for k,v in pairs(rules) do gated[k]=v end
  gated.front_gate='wave_cooldown'
  assert(#colonies.propose({},n,300,gated)==0,'a gated offer proposed a colony job')
  local spec=assert(job(n,300,'supply'))
  assert(not colonies.valid(spec,300,gated),'a gated offer validated a colony job')
  assert(not colonies.launch(spec,gated,300) and #colonies.active_groups()==0,'a gated offer recruited a colony party')
  assert(colonies.launch(spec,rules,300),'the open offer still launches the job')
end
print("PASS colony settlement, live supplies, alternate supplier, map rules, warnings, guards, rail crossings, competition, roles, a spent convoy that turns home and large maps")
return true
