-- Lost routes and escorted reconnaissance: a base remembers where it sent
-- scouts it lost, a new trail avoids those headings, and two losses close
-- together send the next scout with up to four ordinary escorts.
local fixture=dofile('qa/lua/front_fixture.lua')
local intel=require('field.intelligence')
local trail=require('field.trail')
local combat=require('field.engagements')
local budget=require('campaign.wave_budget')
local missions=require('field.missions')
local bases=require('field.bases')
local bridge=require('inference.map_session')
bridge.record=function() end
local function point(x,y) return {x=x,y=y or 0} end
local function equal(v,w,label) assert(v==w,(label or '')..' expected '..tostring(w)..' got '..tostring(v)) end
local function gap(a,b) return math.abs((a-b+180)%360-180) end
local function counted(key,kind)
  local row=storage.fed_funnel and storage.fed_funnel.by_kind and storage.fed_funnel.by_kind[key]
  return row and row[kind] or 0
end

-- Pollution rises toward +x, so a free trail leaves at heading 0. The nest
-- has six ordinary units at its side and the bank holds 40 credits.
local function world(guards)
  local f=fixture()
  prototypes=dofile('qa/lua/roles_fixture.lua').install{item={},get_entity_filtered=function() return {} end,
    entity={['small-biter']={collision_mask={layers={player=true}}},['fed-scout-biter-1']={collision_mask={layers={player=true}}}}}
  storage.fed_compatibility=require('compat.rules').describe(script.active_mods,{})
  f.map.is_chunk_generated=function() return true end
  f.map.get_pollution=function(p) return math.max(0,p.x+50) end
  local nest=f.entity('unit-spawner','biter-spawner',0,0,f.enemy)
  combat.on_spawned{spawner=nest}
  local rules=budget.rules{brain='off',difficulty='medium',experience=false,economy={start_credits=40,credit_cap=40,recruit_max=6}}
  rules.model_missions=true
  storage.fed_director=budget.new(0,rules)
  budget.advance(storage.fed_director,rules,120,combat.state())
  storage.fed_brood={research=4,research_tick=0,unlocked={},jobs={},scout_jobs={},stock={},stock_size=0,local_count={},
    born=0,spent=0,research_spent=0,failed=0}
  local escorts={}
  for i=1,guards or 0 do
    local u=f.guard(nest,'small-biter')
    u.position=point(-2,i)
    escorts[i]=u
  end
  local w={f=f,nest=nest,rules=rules,s=combat.state(),escorts=escorts}
  function w.scout()
    local u=f.entity('unit','fed-scout-biter-1',3,0,f.enemy)
    u.prototype={vision_distance=40,speed=.3}
    u.commandable={set_command=function(c) u.commandable.command=c end}
    storage.fed_brood.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest}
    return u
  end
  function w.book() return bases.book(w.s,nest) end
  -- The offer the planner would pass: recon open, the bank and its recruit limit.
  function w.offer(tick)
    local account=storage.fed_director
    account.income_tick,account.recon_credits=tick,2
    local offer=assert(budget.offer(account,w.rules,tick,0,false,0))
    assert(offer.recon_open,'the scene has no recon slot')
    offer.garrison=2
    return offer
  end
  function w.offered(kind,tick,offer)
    for _,v in ipairs(intel.propose(w.s,nest,tick,offer or w.offer(tick))) do if v.kind==kind then return v end end
  end
  return w
end

-- A trail whose scout dies leaves its base a lost route along the heading it
-- was sent; the next trail from the base avoids headings within 45 degrees.
do
  local w=world()
  w.scout()
  local offer=w.offer(200)
  local v=assert(w.offered('trail',200,offer),'no trail on offer')
  local id=missions.launch(w.s,v,offer,200)
  local op=w.s.missions[id]
  equal(op.field_notes.trail.sent.heading,0,'the free trail heading')
  equal(op.field_notes.trail.margin,8,'the margin without losses')
  op.scout.valid=false
  assert(not missions.update(w.s,210,offer)[id] and not w.s.missions[id],'the trip outlived its carrier')
  local book=w.book()
  equal(#book.lost_routes,1,'lost routes')
  local route=book.lost_routes[1]
  assert(route.heading==0 and route.seen==210 and route.sector=='nauvis/1,0','the lost route is not where the trail was sent')
  equal(counted('recon_lost','trail'),1,'recon_lost')
  equal(counted('lost_routes','trail'),1,'lost_routes')
  equal(counted('recon_timeout','trail'),0,'recon_timeout')
  assert(book.overdue_scouts and book.overdue_scouts[1].id=='1,0','the lost trail did not mark its cell overdue')
  w.scout()
  offer=w.offer(300)
  v=assert(w.offered('trail',300,offer),'one loss withdrew the trail')
  id=missions.launch(w.s,v,offer,300)
  local t=w.s.missions[id].field_notes.trail
  assert(gap(t.sent.heading,0)>45,'the next trail left within 45 degrees of the lost route')
  equal(t.sent.heading,60,'the best heading outside the lost route')
  equal(t.margin,8,'the margin with open headings')
end
print('PASS a lost trail is remembered and the next trail avoids its heading')

-- A trail launch charges exactly one recon credit and nothing from the bank.
do
  local w=world(6)
  w.scout()
  local offer=w.offer(200)
  local account=storage.fed_director
  local credits,recon=account.credits,account.recon_credits
  local id,count=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  equal(count,1,'trail party')
  assert(budget.book_recon(account,id,1,offer,count-1),'the trail was not booked')
  equal(account.recon_credits,recon-1,'recon credits after a trail')
  equal(account.credits,credits,'bank credits after a trail')
  equal(account.recon_booked[id],1,'trail booking')
end
print('PASS a trail launch charges exactly one recon credit')

-- With a recent loss at every heading no heading is avoided, and the trip
-- keeps reach + 16 tiles from every seen turret instead of reach + 8.
do
  local function first_leg(losses)
    local w=world()
    local book=w.book()
    book.lost_routes={}
    for i,heading in ipairs(losses) do book.lost_routes[i]={heading=heading,sector='nauvis/0,0',seen=100} end
    local u=w.scout()
    local offer=w.offer(200)
    local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
    local op=w.s.missions[id]
    local t=op.field_notes.trail
    -- A gun turret 31 tiles off the next leg's straight path: clear of reach
    -- + 8, inside reach + 16.
    u.position=point(35)
    t.turrets={{id=900,position=point(51,31),reach=18}}
    local p=trail.plan_leg(op.field_notes,u)
    return t,math.deg(math.atan2(p.y-u.position.y,p.x-u.position.x))%360
  end
  local t,heading=first_leg({})
  assert(t.margin==8 and math.abs(heading)<1e-6,'without losses the leg keeps heading 0 at reach + 8')
  t,heading=first_leg({0,90,180,270})
  equal(t.sent.heading,0,'with every heading lost no heading is avoided')
  equal(t.margin,16,'the margin with every heading lost')
  assert(math.abs(heading-330)<1e-6,'at reach + 16 the leg did not turn away from the turret')
end
print('PASS every heading lost: no heading avoided and the margin becomes reach + 16')

-- A peninsula: water on the seven headings from 270 to 90 degrees, and recent
-- losses at 150 and 210 degrees cover the five headings with ground. Every
-- heading with ground is lost, so none is avoided and the trail still leaves,
-- keeping reach + 16 tiles.
do
  local w=world()
  local book=w.book()
  book.lost_routes={{heading=210,sector='nauvis/0,0',seen=100},{heading=150,sector='nauvis/0,0',seen=90}}
  local u=w.scout()
  w.f.map.entity_prototype_collides=function(_,p)
    local bearing=math.deg(math.atan2(p.y-u.position.y,p.x-u.position.x))%360
    return bearing<105 or bearing>255
  end
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer),'no trail on offer'),offer,200)
  assert(id,'a trail whose ground headings are all lost did not launch')
  local t=w.s.missions[id].field_notes.trail
  equal(t.sent.heading,120,'the best heading with ground')
  equal(t.margin,16,'the margin with every ground heading lost')
end
print('PASS a peninsula whose ground headings are all lost still sends its trail at reach + 16')

-- Two recent losses within 45 degrees make the base offer an escort along
-- the newer route instead of a lone trail. A loss is recent for 18,000 ticks.
do
  local w=world(6)
  w.scout()
  local book=w.book()
  book.lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=0}}
  local escort=w.offered('escort',18000)
  assert(escort and not w.offered('trail',18000),'the base did not offer an escort instead of a trail')
  equal(escort.id,'escort:'..w.nest.unit_number..':lost:500','escort identity')
  equal(escort.label,'Send a scout with up to 4 escorts along the lost route; 1 recon credit and escort units','escort label')
  equal(escort.heading,30,'escort heading')
  assert(not w.offered('escort',18001) and w.offered('trail',18001),'the loss at tick 0 had not decayed at 18,001')
  book.lost_routes={{heading=60,sector='nauvis/1,0',seen=18050},{heading=0,sector='nauvis/1,0',seen=18040}}
  assert(not w.offered('escort',18100) and w.offered('trail',18100),'two losses 60 degrees apart offered an escort')
  local lone=world()
  lone.scout()
  lone.book().lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  assert(not lone.offered('escort',600) and lone.offered('trail',600),'an escort was offered without a unit to spare')
end
print('PASS two close losses offer an escort; losses decay after 18,000 ticks')

-- The escort takes the stocked scout and four ordinary units into one group,
-- sized by the bank before it forms, so the booking accepts it. Only the
-- scout carries notes: when it dies the escort delivers nothing.
do
  local w=world(6)
  local scout=w.scout()
  local book=w.book()
  book.lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  local offer=w.offer(600)
  local v=assert(w.offered('escort',600,offer))
  local id,count=missions.launch(w.s,v,offer,600)
  equal(count,5,'escort party')
  local op=w.s.missions[id]
  assert(op.scout==scout and scout.commandable.parent_group==op.group,'the scout does not lead the escort')
  for _,u in ipairs(op.group.members) do
    assert(u==scout or u.name=='small-biter','a non-ordinary unit joined the escort')
  end
  assert(op.group.command.distraction==defines.distraction.none,'the escort may be distracted into a fight')
  local t=op.field_notes.trail
  assert(t.sent.heading==30 and t.margin==8,'the escort did not leave along the lost route')
  equal(op.deadline,600+math.ceil(trail.route/(.2*.5)*1.4)+600,'the escort walks at the group pace of its slowest member')
  local account=storage.fed_director
  local credits,recon=account.credits,account.recon_credits
  assert(budget.book_recon(account,id,1,offer,count-1),'the escort was not booked')
  missions.booked(w.s,id)
  equal(counted('escorts_launched','escort'),1,'escorts_launched')
  equal(counted('recon_launched','escort'),1,'recon_launched of the escort')
  equal(account.recon_credits,recon-1,'recon credits after an escort')
  equal(account.credits,credits-4,'bank credits after an escort')
  -- An escort member dies while the scout lives: the trip goes on.
  local fallen
  for i,u in ipairs(op.group.members) do
    if u~=scout then fallen=u table.remove(op.group.members,i) break end
  end
  fallen.valid=false
  assert(missions.update(w.s,645,offer)[id] and w.s.missions[id]==op and op.scout==scout,'an escort death ended the trip')
  -- A factory comes into view beyond the nest's own surroundings: the scout
  -- carries it, no escort does.
  local factory=w.f.entity('assembling-machine','assembling-machine-1',40,0,w.f.player)
  factory.status,factory.prototype=defines.entity_status.working,{is_building=true}
  assert(missions.update(w.s,690,offer)[id],'the escort ended on its first look')
  local notes=op.field_notes
  assert(notes.cards[1] and notes.cards[1].id==factory.unit_number and notes.bearer==scout.unit_number,
    'the scout did not carry what it saw')
  scout.valid=false
  assert(not missions.update(w.s,700,offer)[id] and not w.s.missions[id],'an escort took over the report')
  equal(#book.cards,0,'the escort delivered a card')
  equal(counted('recon_lost','escort'),1,'recon_lost of the escort')
  equal(book.lost_routes[1].heading,30,'the lost escort route')
  assert(not book.overdue_scouts,'a lost escort marked a frontier cell')
  -- The bank pays two escorts: the group forms with two and books in full.
  local small=world(6)
  small.scout()
  small.book().lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  offer=small.offer(600)
  storage.fed_director.credits=2
  offer.recruit_limit=math.min(offer.recruit_limit,2)
  id,count=missions.launch(small.s,assert(small.offered('escort',600,offer)),offer,600)
  equal(count,3,'escorts sized by the bank')
  assert(budget.book_recon(storage.fed_director,id,1,offer,count-1) and storage.fed_director.credits==0,
    'the booking refused a group that formed')
  -- The escort's budget counts the walk home at the group pace of its
  -- slowest member: 140 tiles out at tick 9,630 leave time at the scout's
  -- own pace, not at the escorts'.
  op=small.s.missions[id]
  op.scout.position=point(140)
  assert(missions.update(small.s,9630,offer)[id],'the escort ended on its budget check')
  equal(op.field_notes.trail.ended,'budget','the escort did not turn home on its slowest member')
end
print('PASS the escort is one group of scout and ordinary units; only the scout carries notes')

-- No ground one leg out along the lost route: the escort leaves on the
-- nearest heading within 60 degrees that has ground. With none of those
-- open it chooses like a trail, avoiding the lost headings, and still leaves.
do
  local function escort_with_blocked(blocked)
    local w=world(6)
    local scout=w.scout()
    local book=w.book()
    book.lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
    local walls={}
    for i,heading in ipairs(blocked) do
      local r=math.rad(heading)
      walls[i]=point(scout.position.x+32*math.cos(r),scout.position.y+32*math.sin(r))
    end
    w.f.map.entity_prototype_collides=function(_,p)
      for _,wall in ipairs(walls) do if (p.x-wall.x)^2+(p.y-wall.y)^2<1 then return true end end
      return false
    end
    local offer=w.offer(600)
    local id,count=missions.launch(w.s,assert(w.offered('escort',600,offer)),offer,600)
    assert(id and count==5,'the escort did not launch')
    assert(book.lost_routes[1].escorted and book.lost_routes[2].escorted,'the escorted pair was not marked')
    return w.s.missions[id].field_notes.trail
  end
  local t=escort_with_blocked({30})
  equal(t.sent.heading,0,'the escort beside a blocked lost route')
  t=escort_with_blocked({330,0,30,60,90})
  equal(t.sent.heading,300,'the escort with every nearby heading blocked')
  equal(t.margin,8,'the margin of the fallback escort')
end
print('PASS a blocked lost route still lets the escort leave')

-- A pair of losses is escorted once. When the escort is lost too, the base
-- sends a lone trail that avoids the route until its losses decay.
do
  local w=world(6)
  local scout=w.scout()
  local book=w.book()
  book.lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  local offer=w.offer(600)
  local id=missions.launch(w.s,assert(w.offered('escort',600,offer)),offer,600)
  scout.valid=false
  assert(not missions.update(w.s,610,offer)[id],'the escort outlived its scout')
  equal(#book.lost_routes,3,'lost routes after the escort')
  assert(book.lost_routes[1].heading==30 and book.lost_routes[1].escorted,'the lost escort route is not marked')
  w.scout()
  offer=w.offer(700)
  assert(not w.offered('escort',700,offer),'a second escort was sent down the same route')
  local v=assert(w.offered('trail',700,offer),'no lone trail after the lost escort')
  id=missions.launch(w.s,v,offer,700)
  local t=w.s.missions[id].field_notes.trail
  assert(gap(t.sent.heading,30)>45 and gap(t.sent.heading,0)>45,'the lone trail did not avoid the lost route')
  equal(t.margin,8,'the margin of the lone trail')
end
print('PASS a lost escort is not followed by another escort on the same route')

-- A living scout whose deadline passes away from home walks home; when the
-- walk home also runs out it counts as timed out: the base records the
-- route, but no frontier cell is marked overdue.
do
  local w=world()
  local scout=w.scout()
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  local op=w.s.missions[id]
  scout.position=point(20)
  -- R83: out of time it walks home first; the deadline of that walk ends it away.
  assert(missions.update(w.s,op.deadline,offer)[id] and op.overtime,'a trail out of time did not walk home')
  equal(op.field_notes.trail.ended,'timeout','end of a trail out of time')
  assert(not missions.update(w.s,op.deadline,offer)[id] and not w.s.missions[id],'the trip outlived its deadline')
  equal(counted('recon_timeout','trail'),1,'recon_timeout')
  equal(counted('recon_lost','trail'),0,'recon_lost')
  equal(counted('trail_end_timeout','trail'),1,'trail_end_timeout')
  equal(counted('trail_end_lost','trail'),0,'trail_end_lost')
  local book=w.book()
  assert(#book.lost_routes==1 and book.lost_routes[1].heading==0,'the timed-out route was not recorded')
  assert(not book.overdue_scouts,'a living scout marked its cell overdue')
end
-- A trail already on its way home has ended: it keeps its reason.
do
  local w=world()
  local scout=w.scout()
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  local op=w.s.missions[id]
  scout.position=point(60)
  op.field_notes.trail.legs={point(30)}
  op.field_notes.hit=true
  missions.update(w.s,225,offer)
  equal(op.field_notes.stage,'back','stage after the first damage')
  assert(missions.update(w.s,op.deadline,offer)[id] and op.overtime,'a trail out of time did not walk home')
  equal(op.field_notes.trail.ended,'hit','end of a trail out of time on its way home')
  equal(counted('trail_end_hit','trail'),1,'trail_end_hit')
  equal(counted('trail_end_timeout','trail'),0,'trail_end_timeout of a trail that had ended')
end
print('PASS a living scout timed out away from home counts as recon_timeout')

-- The member a trip chose stays its goal through every order home, also when
-- another member is nearer.
do
  local w=world()
  local other=w.f.entity('unit-spawner','biter-spawner',0,30,w.f.enemy)
  combat.on_spawned{spawner=other}
  equal(bases.of(w.s,other).id,bases.of(w.s,w.nest).id,'base of the second nest')
  local scout=w.scout()
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  local op=w.s.missions[id]
  -- A turret the trip knows stands before the near nest.
  scout.position=point(40,-10)
  op.field_notes.trail.turrets={{id=7,position=point(20,-5),reach=1}}
  op.field_notes.trail.homing={nest=w.nest.unit_number,best=41,walks=2,changes=2}
  op.field_notes.trail.ended,op.field_notes.stage,op.field_notes.trail.back='hit','back',1
  op.field_notes.trail.home=point(40,-10)
  op.destination=point(40,-10)
  missions.update(w.s,225,offer)
  equal(op.nest,other,'nest after the nearest failed')
  equal(op.field_notes.stage,'home','stage with a clear way to the next member')
  local function goal() return op.group.command.destination end
  assert((goal().x)^2+(goal().y-30)^2<=12^2,'the scout is not sent to the next member')
  scout.position=point(12,2)
  op.field_notes.trail.turrets={}
  missions.update(w.s,240,offer)
  equal(op.nest,other,'nest while another is nearer')
end
print('PASS the next member stays the goal of the way home')

-- Losses of other reconnaissance kinds within 45 degrees of an escorted route
-- inherit its mark: two of them never call for a second escort on that route.
do
  local w=world()
  local book=w.book()
  book.lost_routes={{heading=30,sector='nauvis/0,0',seen=100,escorted=true}}
  local base=bases.of(w.s,w.nest)
  local function lose(kind,heading,tick)
    local r=math.rad(heading)
    intel.record_loss(w.s,{scout={valid=false},group={valid=false},origin=w.nest.position,base=base.id,
      spec={kind=kind,position={x=60*math.cos(r),y=60*math.sin(r)}}},tick)
  end
  lose('search',50,200)
  lose('probe',10,300)
  lose('relay',120,400)
  assert(book.lost_routes[3].escorted and book.lost_routes[2].escorted,'a loss near an escorted route lost the mark')
  assert(not book.lost_routes[1].escorted,'a loss far from the escorted route inherited the mark')
  assert(not trail.lost_pair(book.lost_routes,400),'losses near an escorted route called for another escort')
end
print('PASS losses near an escorted route inherit its mark')

-- The planner offers the escort on the recon place, which it holds on every
-- draft while it is available (R70), and counts each draft that offers it.
do
  local planner=require('campaign.operation_planner')
  local colonies=require('campaign.colonies')
  colonies.propose=function() return {} end
  local labels
  bridge.request=function(role,_,_,_,_,_,choices)
    if role=='operation' then
      labels={}
      for _,v in ipairs(choices) do labels[v.id]=v.label end
    end
    return true
  end
  bridge.take=function() end
  local w=world(6)
  w.scout()
  w.book().lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  local account=storage.fed_director
  local escort,lone='escort:'..w.nest.unit_number..':lost:500','trail:'..w.nest.unit_number..':scent'
  local drafts=0
  for _,tick in ipairs{630,750} do
    account.income_tick,account.recon_credits=tick,2
    w.s.proposed,labels=nil,nil
    planner.model_operation(assert(budget.offer(account,w.rules,tick,0,false,0)),tick,
      {brain='off',difficulty='medium',experience=false})
    assert(labels and not labels[lone],'the menu offered a lone trail beside the escort')
    dofile('qa/lua/host_contract.lua')(w.s.proposed,'escort draft')
    if labels[escort] then
      drafts=drafts+1
      assert(labels[escort]:find(trail.escort_label,1,true),'the escort label')
    end
  end
  equal(drafts,2,'drafts with the escort')
  equal(counted('escorts_offered','escort'),2,'escorts_offered')
end
print('PASS the planner offers the escort and counts it')

-- Reconnaissance other than a trail takes the stocked scout. When the scout
-- cannot join the party, the mission goes with an ordinary unit, as from a
-- nest with no scout stocked.
do
  local w=world(3)
  local scout=w.scout()
  local commandable=scout.commandable
  scout.commandable=setmetatable({},{__index=commandable,
    __newindex=function(t,k,v) if k~='parent_group' then rawset(t,k,v) end end})
  local id,count=missions.launch(w.s,assert(w.offered('scout',200),'no scout on offer'),w.offer(200),200)
  local op=assert(id and w.s.missions[id],'a scout that could not join kept the mission from launching')
  equal(count,1,'party size')
  assert(op.scout~=scout and op.scout.name=='small-biter' and op.group.members[1]==op.scout,
    'the mission did not go with an ordinary unit')
  assert(not scout.commandable.parent_group,'the refused scout was left in a party')
end
print('PASS a stocked scout that cannot join leaves the reconnaissance to an ordinary unit')

-- A reconnaissance party whose booking is refused after it formed ends at
-- once: it counts as launched and failed ("not booked"), its group is gone
-- and its stocked scout waits in the stock again.
do
  local w=world(3)
  local scout=w.scout()
  local id=missions.launch(w.s,assert(w.offered('scout',200),'no scout on offer'),w.offer(200),200)
  local group=w.s.missions[id].group
  missions.refused(w.s,id,200)
  assert(not w.s.missions[id] and not group.valid and not scout.commandable.parent_group,'the refused party kept running')
  equal(counted('recon_launched','scout'),1,'recon_launched')
  equal(counted('recon_failed','scout'),1,'recon_failed')
  assert(require('campaign.brood').take_scout(w.nest)==scout,'the refused scout did not return to the stock')
end
print('PASS a refused reconnaissance booking ends the party as launched and failed')

-- Between two walks a unit group holds no command, and in the engine its
-- members then attack what they see: a scout with 40 tiles of vision walks
-- straight at a turret beyond reach + 8. Every member of a reconnaissance
-- party follows its group with its own distraction, none, from launch and
-- again when the party re-forms.
do
  local function holds(u,g)
    local c=u.commandable.command
    return c and c.type==defines.command.group and c.group==g and c.distraction==defines.distraction.none
      and c.use_group_distraction==false
  end
  local w=world(6)
  w.scout()
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  local op=w.s.missions[id]
  assert(holds(op.scout,op.group),'the trail scout may be drawn off by what it sees')
  -- After the engine dissolves the group the scout leads a new one.
  op.group.destroy()
  missions.update(w.s,215,offer)
  assert(op.id~=id and op.group.valid and op.scout.commandable.parent_group==op.group,'the trail did not re-form')
  assert(holds(op.scout,op.group),'the re-formed trail scout may be drawn off by what it sees')
  w=world(6)
  local scout=w.scout()
  local book=w.book()
  book.lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  offer=w.offer(600)
  id=missions.launch(w.s,assert(w.offered('escort',600,offer)),offer,600)
  op=w.s.missions[id]
  equal(#op.group.members,5,'escort party')
  for _,u in ipairs(op.group.members) do
    assert(holds(u,op.group),(u==scout and 'the escorted scout' or 'an escort')..' may be drawn off by what it sees')
  end
  -- Every other reconnaissance party holds the same command; no party is
  -- handed over to an attack (spec 5.2.12).
  w=world(3)
  scout=w.scout()
  id=missions.launch(w.s,assert(w.offered('scout',200),'no scout on offer'),w.offer(200),200)
  op=w.s.missions[id]
  assert(op.scout==scout and holds(scout,op.group),'a scout mission may be drawn off by what it sees')
end
print('PASS reconnaissance members follow their group undistracted, from launch and after re-forming')

-- A stocked scout the engine will not admit to a trail's group leaves the
-- trip to the next stocked scout by unit number, for a trail and an escort.
-- When none can join, nothing launches and nothing is counted.
do
  local function stubborn(u)
    local commandable=u.commandable
    u.commandable=setmetatable({},{__index=commandable,
      __newindex=function(t,k,v) if k~='parent_group' then rawset(t,k,v) end end})
  end
  local w=world(6)
  local first,second=w.scout(),w.scout()
  assert(first.unit_number<second.unit_number,'the scene needs the refused scout first')
  stubborn(first)
  local offer=w.offer(200)
  local id=missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200)
  local op=assert(id and w.s.missions[id],'a scout that could not join kept the trail from launching')
  assert(op.scout==second and second.commandable.parent_group==op.group and not first.commandable.parent_group,
    'the trail did not go with the next stocked scout')
  w=world(6)
  first,second=w.scout(),w.scout()
  stubborn(first)
  w.book().lost_routes={{heading=30,sector='nauvis/1,0',seen=500},{heading=0,sector='nauvis/1,0',seen=400}}
  offer=w.offer(600)
  local count
  id,count=missions.launch(w.s,assert(w.offered('escort',600,offer)),offer,600)
  op=assert(id and w.s.missions[id],'a scout that could not join kept the escort from launching')
  assert(op.scout==second and count==5,'the escort did not go with the next stocked scout and its escorts')
  w=world(6)
  first,second=w.scout(),w.scout()
  stubborn(first)
  stubborn(second)
  offer=w.offer(200)
  assert(not missions.launch(w.s,assert(w.offered('trail',200,offer)),offer,200),'a trail launched with no scout in it')
  assert(next(w.s.missions)==nil and counted('recon_launched','trail')==0,'a trail that never formed left a trace')
  for _,u in ipairs(w.escorts) do assert(not u.commandable.parent_group,'an escort was left in a party') end
end
print('PASS a stocked scout that cannot join leaves the trail or escort to the next one')
