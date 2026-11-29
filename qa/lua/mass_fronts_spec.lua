-- The requests and replies cross the production map-session allowlist. Only
-- Factorio's map, native member transfers and the remote model are simulated.
package.path='mod/?.lua;'..package.path
local combat=require('field.engagements')
local planner=require('campaign.operation_planner')
local session=require('inference.map_session')
local budget=require('campaign.wave_budget')
local recruitment=require('field.recruitment')
local fixture=dofile('qa/lua/front_fixture.lua')()
local entity,guard,enemy,player,packets=fixture.entity,fixture.guard,fixture.enemy,fixture.player,fixture.packets
local nests,radars={},{}
for i=0,2 do
  local x=i*320
  radars[#radars+1]=entity('radar','radar',x+24,0,player)
  for j=0,2 do
    local n=entity('unit-spawner','biter-spawner',x,j*24,enemy)
    combat.on_spawned{spawner=n}
    nests[#nests+1]=n
    for k=1,24 do guard(n,k%2==0 and 'small-biter' or 'small-spitter') end
  end
end
local outsider=guard(nests[1],'small-biter')
outsider.commandable.command={type=defines.command.attack,target=radars[1]}
local opts={brain='off',difficulty='nightmare',experience=true,economy={start_credits=180,credit_cap=180,
  recruit_max=60,active_limit=180,max_fronts=3,income=20}}
local rules=budget.rules(opts)
rules.model_missions=true
local state=budget.new(0,rules)
state.maturity=100
storage.fed_director=state
local s=combat.state()
local ids,used,targets={},{},{}
local stale_checked=false
local function accept(req,option,tick)
  local p={v=1,kind='choice',world='w',session='s',request=req.request,role=req.role,group=req.group,
    generation=req.generation,option=option}
  session.receive{source_port=10,player_index=1,tick=tick,payload=helpers.table_to_json(p)}
end
for t=600,3300,60 do
  if t>=state.next_wave then
  game.tick=t
  local offer=assert(budget.offer(state,rules,t,#ids,false))
  planner.model_operation(offer,t,opts)
  local req
  for i=#packets,1,-1 do
    local p=packets[i]
    if p.kind=='observe' and p.tick==t and p.group=='front' and p.role=='operation' then req=p break end
  end
  local raid
  for _,v in ipairs(req and req.options or {}) do if v.id:match('^raid:') then raid=v break end end
  if raid then
    accept(req,raid.id,t+15)
    if not stale_checked then
      stale_checked=true
      offer.recruit_limit=3
      local before=fixture.count()
      assert(not planner.model_operation(offer,t+15,opts) and before==fixture.count(),
        'a proposal for 60 silently dispatched a group of three after budget changed')
    else
    local id,count=planner.model_operation(offer,t+15,opts)
    assert(id and count==60,'expected 60 real recruits in the offered raid, got '..tostring(count))
    assert(budget.book(state,id,count,t+15,offer))
    local op=s.operations[id]
    assert(not targets[op.objective_id] and #op.group.members==60)
    targets[op.objective_id]=true
    ids[#ids+1]=id
    local source,melee,ranged={},0,0
    for _,u in ipairs(op.group.members) do
      assert(u.commandable.parent_group==op.group and not used[u.unit_number])
      used[u.unit_number]=true
      local n=u.commandable.spawner.unit_number
      source[n]=(source[n] or 0)+1
      if u.name=='small-biter' then melee=melee+1 else ranged=ranged+1 end
    end
    assert(melee==30 and ranged==30,'balanced trial unavailable')
    for _,count_from_nest in pairs(source) do assert(count_from_nest==20,'unbalanced contributions') end
    if #ids==3 then break end
    end
  elseif req then accept(req,'wait',t+15) planner.model_operation(offer,t+15,opts) end
  end
end
assert(#ids==3 and state.spent==180 and state.credits==0,'third paid front missing')
assert(not outsider.commandable.parent_group and outsider.commandable.command.target==radars[1])
for _,n in ipairs(nests) do
  assert(recruitment.capacity(n,100,0)==4,'donor garrison was consumed')
end
print('PASS three separately approved fronts, 180 physical members, balanced mix and intact garrisons')
local op=s.operations[ids[1]]
assert(op.phase=="muster","large front departed before its members gathered")
local muster=op.battle.muster.point
for i,u in ipairs(op.group.members) do
  u.position=i<=45 and muster or {x=muster.x-55,y=muster.y}
end
local active=combat.update(game.tick+105,rules)
assert(active[op.id]==60 and op.phase=="objective","45 of 60 at muster must release without the stragglers")
local late=s.operations[ids[2]]
local point=late.battle.muster.point
for i,u in ipairs(late.group.members) do
  u.position=i<=22 and point or {x=point.x-55,y=point.y}
end
local deadline=late.battle.muster.deadline
combat.update(deadline,rules)
local req
for _,p in ipairs(packets) do
  if p.kind=='observe' and p.role=='operation' and p.group=='muster:'..late.id then req=p end
end
assert(req and req.state:find('22/60',1,true),'Liquid did not see the arrived strength at timeout')
accept(req,'advance',deadline+15)
combat.update(deadline+15,rules)
assert(late.phase=='objective' and late.battle.muster_arrived==22)
print('PASS physical muster quorum, late arrivals, actual strength at operational decision')
local held=guard(nests[1],'small-biter')
op.recruits[held.unit_number]='melee'
assert(not recruitment.eligible(held,nests[1]),'a detached paid unit was claimed a second time')
op.recruits[held.unit_number]=nil
local brood=require('campaign.brood')
local target=op.objective
local contacts=require('field.contact_map')
local key=contacts.front_key(op.nest,target)
local sector=contacts.sector(target.position)
game.tick=deadline+30
target.health=95
assert(combat.hit(op.scout,target,5,target.health),'paid attack on the original radar did not register')
-- Each attack window counts from its own attack command, so the fronts end
-- at different ticks.
repeat
  game.tick=game.tick+15
  budget.release_missing(state,combat.update(game.tick,rules))
until not next(s.operations)
local report
for _,event in ipairs(storage.fed_recent_decisions or {}) do
  if event.event=='outcome' and event.summary:find('Mix 30 melee/30 ranged',1,true) then report=event.summary end
end
assert(report and report:find('cost 60',1,true),'Mother Brain did not receive real mix and costs for review')
assert(not next(state.booked) and brood.mix(sector,key,game.tick,target)==.75,'actual completed 30/30 trial did not trigger comparison')
game.forces.player=player
player.recipes={["gun-turret"]={enabled=true},["laser-turret"]={enabled=true}}
prototypes={entity={['small-biter']={collision_mask={layers={player=true}}},["gun-turret"]={attack_parameters={range=18}},["laser-turret"]={attack_parameters={range=24}},
  ["fed-siege-spitter"]={attack_parameters={range=20}}}}
for _,n in ipairs(nests) do
  if math.abs(n.position.x-target.position.x)<64 then
    for i=1,20 do guard(n,'fed-siege-spitter') guard(n,'small-spitter') end
    for i=1,12 do guard(n,'small-biter') end
  end
end
local g,count
for tick=math.ceil(game.tick/60)*60,game.tick+1800,60 do
  game.tick=tick
  local offer=assert(budget.offer(state,rules,tick,0,false))
  planner.model_operation(offer,tick,opts)
  local request
  for i=#packets,1,-1 do
    local p=packets[i]
    if p.tick==tick and p.kind=="observe" and p.group=="front" and p.role=="operation" then request=p break end
  end
  if request then
    local choice='wait'
    for _,v in ipairs(s.proposed) do if v.kind=='objective' and v.target==target and v.capacity==60 then choice=v.id break end end
    accept(request,choice,tick+15)
    local id,n=planner.model_operation(offer,tick+15,opts)
    if id then
      assert(budget.book(state,id,n,tick+15,offer))
      g,count=s.operations[id].group,n
      break
    end
  end
end
assert(g and count==60 and state.spent==240,'next 60-member paid trial unavailable')
local ranged_count,siege_count=0,0
for _,u in ipairs(g.members) do
  if brood.role(u.name)=='ranged' then ranged_count=ranged_count+1 end
  if brood.is_siege(u.name) then siege_count=siege_count+1 end
end
assert(count==60 and ranged_count==45 and siege_count==7,'learned 15/45 or actual siege cap lost')
print('PASS detached recruit exclusion and 15/45 learned mix with 7/60 siege limit')
local lost=s.operations[g.unique_id]
for _,u in ipairs(g.members) do u.position=lost.battle.muster.point end
game.tick=lost.started+105
combat.update(game.tick,rules)
target.health=90
assert(combat.hit(lost.scout,target,5,90))
g.destroy() -- engine group disappeared, but none of its animals was seen dying
combat.update(game.tick+15,rules)
assert(lost.trial.uncertain,'unexplained group disappearance became a comparable result')

-- A full raid should rally its formation outside the reach of locally observed guns.
do
  local fronts=require('campaign.front_recruits')
  local f=dofile('qa/lua/front_fixture.lua')()
  local home=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  local goal=f.entity('radar','radar',33,0,f.player)
  local gun=f.entity('electric-turret','laser-turret',32,0,f.player)
  gun.prototype.attack_parameters={range=26}
  local map=f.map
  local context=combat.state()
  combat.on_spawned{spawner=home}
  for i=1,68 do f.guard(home,'behemoth-biter') end
  f.guard(home,'small-spitter') -- The mix selects this ranged recruit first.
  local function gather(difficulty)
    local r=budget.rules{difficulty=difficulty,economy={}}
    r.recruit_limit,r.experience=60,false
    local g,_,n=fronts.recruit(context,home,goal,100,r,60)
    assert(g and n==60)
    local p=g.position
    g.destroy()
    return p
  end
  local function away(p)
    return (p.x-32)^2+p.y^2>(26+8)^2
  end
  assert(away(gather('nightmare')),'Nightmare must protect the rally footprint from the known laser')
  gun.position={x=37,y=0}
  assert(gather('hard').x==8,'a gun beyond the nest sight changed the assembly order')
  gun.position={x=32,y=0}
  assert(gather('easy').x==8,'Easy unexpectedly used the advanced assembly behavior')
  map.entity_prototype_collides=function(_,p) return p.x<0 end
  local flank=gather('hard')
  assert(flank.x>=0 and flank.y~=0,'a blocked rear fallback should try a passable flank')
  -- A one-tile water channel between the halfway point and the rear rally
  -- divides the map into two shores. The near side is otherwise passable.
  map.entity_prototype_collides=function(_,p)
    return p.x>=-10.5 and p.x<=-9.5 or p.x*p.x+p.y*p.y<16
  end
  flank=gather('hard')
  assert(flank.x>=0 and flank.y~=0,'rear rally across a water channel stranded the formation')
  local checked={}
  map.entity_prototype_collides=function(name,p)
    if p.x==0 and p.y==10 then checked[name]=(checked[name] or 0)+1 end
    if p.x>=-10.5 and p.x<=-9.5 then
      return name=='behemoth-biter'
    end
    return false
  end
  flank=gather('nightmare')
  assert(flank.x>=0 and flank.y~=0,'a small recruit admitted the mixed formation through a behemoth-blocked passage')
  assert(checked['small-spitter']==1 and checked['behemoth-biter']==1,
    'the passable flank must be checked once per paid prototype at each sample')
end
