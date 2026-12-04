-- The Phase 1 scouting loop on real Nauvis (design section 6, items 1-8 and
-- 6b). Every variant builds its own fixture and waits for the trips and the waves
-- the Director decides on in its live update (spec 5.9.3).
-- A variant passes only when every assertion of its design item holds.
local checkpoint=require('enemy-director-qa-phase')
local engagements=require('field.engagements')
local budget=require('campaign.wave_budget')
local bridge=require('inference.map_session')
local units=require('campaign.brood_units')
local map_rules=require('campaign.map_rules')
-- The 0.11 game package that writes the save-011 checkpoint has none of these.
local function optional(name)
  local ok,module=pcall(require,name)
  return ok and module or nil
end
local funnel=optional('field.funnel')
local bases=optional('field.bases')
local ordered=optional('field.ordered')
local work=optional('campaign.work_phases')
local waves=optional('campaign.waves')
local adoption=optional('campaign.wave_adoption')

local NAME='scout-loop'
local directions={[0]={x=1,y=0},{x=0,y=1},{x=-1,y=0},{x=0,y=-1}}

local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function heading(from,to) return math.deg(math.atan2(to.y-from.y,to.x-from.x))%360 end
local function turn(a,b) return math.abs((a-b+180)%360-180) end
local function at(o,x,y) return {x=o.x+x,y=o.y+y} end

local function variant() return script.test_arg or checkpoint end

local function check(condition,message,detail)
  if not condition then
    error('scout-loop '..tostring(variant())..': '..message..(detail and (' '..serpent.line(detail)) or ''),2)
  end
end

local function note(label,value)
  log('SCOUT-LOOP '..variant()..' '..label..' '..helpers.table_to_json(value))
end

local function pass(evidence)
  storage.qa_scout_loop.done=true
  note('evidence',evidence)
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

local function counts()
  return funnel.status()
end

local function kind_count(status,key,kind)
  local row=status.by_kind[key]
  return row and row[kind] or 0
end

-- Fixture ground: generated, cleared of every entity and native enemy, grass only.
local function prepare(o,x1,y1,x2,y2)
  local s=game.surfaces.nauvis
  for x=o.x+x1,o.x+x2+64,64 do
    for y=o.y+y1,o.y+y2+64,64 do s.request_to_generate_chunks({x,y},1) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x+x1,o.y+y1},{o.x+x2,o.y+y2}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  local tiles={}
  for x=o.x+x1,o.x+x2-1 do
    for y=o.y+y1,o.y+y2-1 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  -- Fixture defenders stay at home: plumes never buy native attacks.
  game.map_settings.pollution.enemy_attack_pollution_consumption_modifier=1000
  -- One registry for the fixture: only nests built below are Director nests.
  storage.fed_combat=nil
  return s
end

local function build(s,name,p,force,extra)
  local spec={name=name,position=p,force=force or 'player',raise_built=force=='enemy'}
  for k,v in pairs(extra or {}) do spec[k]=v end
  return assert(s.create_entity(spec),'could not place '..name)
end

-- A nest with the given number of neighbor spawners. Recruits are the
-- spawners' own defenders, which the engine spawns; the fixture waits for them.
local neighbors={{-14,10},{14,10},{0,18},{-16,-8},{16,-8}}
local function nest_with(s,p,extra)
  local nest=build(s,'biter-spawner',p,'enemy')
  local cluster={nest}
  for i=1,extra or 0 do cluster[#cluster+1]=build(s,'biter-spawner',at(p,neighbors[i][1],neighbors[i][2]),'enemy') end
  return nest,cluster
end

local function defenders(nest)
  local count=0
  for _,u in ipairs(nest.surface.find_entities_filtered{position=nest.position,radius=20,force=nest.force,type='unit'}) do
    if u.commandable and u.commandable.spawner==nest then count=count+1 end
  end
  return count
end

-- Stock scouts as the brood mechanism keeps them: homed at the nest and waiting there.
local function stock_scouts(nest,count)
  local b=storage.fed_brood
  local name=units.scout_name(nest.force.get_evolution_factor(nest.surface),false)
  check(b and b.stock,'brood state missing before stocking scouts')
  local list={}
  for _=1,count do
    local p=nest.surface.find_non_colliding_position(name,at(nest.position,-15,-4),4,1)
    local u=assert(nest.surface.create_entity{name=name,position=p,force=nest.force})
    b.stock[u.unit_number]={unit=u,origin=nest.unit_number,home=nest}
    b.stock_size=b.stock_size+1
    b.local_count[nest.unit_number]=(b.local_count[nest.unit_number] or 0)+1
    units.wait_at_nest(u)
    list[#list+1]=u
  end
  return list
end

-- A polluting factory leaves a plume: chunk readings rising toward it. The
-- fixture keeps every listed chunk at least at its reading.
local function plume(s,cells)
  for _,cell in ipairs(cells) do
    local p={x=cell.x*32+16,y=cell.y*32+16}
    local now=s.get_pollution(p)
    if now<cell.value then s.pollute(p,cell.value-now) end
  end
end

-- A plume along a heading from the origin's chunk: rising by step per chunk
-- for the given number of chunks, then flat, with lower side rows.
local function line_plume(o,dx,dy,length,base,step,beyond)
  local cx,cy=math.floor(o.x/32),math.floor(o.y/32)
  local cells={}
  for i=0,length+(beyond or 0) do
    local value=base+step*math.min(i,length)
    cells[#cells+1]={x=cx+dx*i,y=cy+dy*i,value=value}
    for side=1,2 do
      for _,sign in ipairs{-1,1} do
        cells[#cells+1]={x=cx+dx*i+dy*side*sign,y=cy+dy*i+dx*side*sign,value=value*(side==1 and .5 or .2)}
      end
    end
  end
  return cells
end

local function connect()
  local link=storage.fed_link
  link.roles={operation='ready',tactic='ready'}
  link.world,link.session='qa','scout-loop'
  link.pending=link.pending or {}
end

local function keep_link(tick)
  local link=storage.fed_link
  if not link.roles or link.session~='scout-loop' then connect() end
  link.last_packet=tick
end

local function director(credits,recon)
  local d=storage.fed_director
  d.grace_until,d.next_wave=0,0
  d.credits=credits
  if recon then d.recon_credits=recon end
  return d
end

-- The trip the bank pays next, once it has left. The scene pays for one trip and for
-- nothing beside it, so all that the base does and the funnel counts until it ends
-- belongs to that trip. A trail leaves from a nest the census has ranked by its air:
-- the credit waits for that, and a trail goes before a short scout.
local function sent(q,kind)
  local d=storage.fed_director
  local list=engagements.state().missions or {}
  for _,mid in ipairs(ordered.keys(list)) do
    local op=list[mid]
    if op~=q.beside then
      check(op.spec.kind==kind and op.nest==q.nest,'another trip left than a '..kind,op.spec.id)
      check(d.recon_credits==0,'the scout was not paid from recon credits',{recon_credits=d.recon_credits})
      q.recon=0
      q.op,q.mid,q.scout=op,mid,op.scout
      return true
    end
  end
  q.recon=(kind=='scout' or #d.scent>0) and 1 or 0
end

-- The wave of a group of the named units beside the nest, which the product adopts: it
-- takes the engine's own groups alone, so this one passes for such a group.
local function wave_from(q,name,count,tick)
  local s=q.nest.surface
  local p=at(q.nest.position,24,24)
  local group=s.create_unit_group{position=p,force='enemy'}
  for _=1,count do
    local unit=build(s,name,assert(s.find_non_colliding_position(name,p,16,.5),'no room for the group'),'enemy')
    group.add_member(unit)
  end
  local eligible=adoption.eligible
  adoption.eligible=function() return true end
  waves.on_gathered{group=group,tick=tick}
  adoption.eligible=eligible
  return assert(waves.state().records[group.unique_id],'the product did not adopt the group')
end

-- The id a trip runs under now. A trip whose group the engine dissolved
-- around its living scout moves to the group re-formed around the scout:
-- the same table under the new group's id.
local function trip_id(op)
  for mid,trip in pairs(engagements.state().missions or {}) do
    if trip==op then return mid end
  end
end

-- Follows the trip q.op through a regroup: q.mid becomes the id it runs
-- under now. True while the trip runs.
local function follow(q)
  local mid=trip_id(q.op)
  if mid then q.mid=mid end
  return mid~=nil
end

local function card(book,id)
  for _,c in ipairs(book.cards) do if c.id==id then return c end end
end

local function kill(unit)
  check(unit.valid,'the carrier to remove is already gone')
  unit.die(game.forces.player)
end

-- 1. A scout on a recon slot; an attack on the nest is still met, as a front.
local recon_slot={}
function recon_slot.setup(tick)
  local o={x=816,y=-784}
  local s=prepare(o,-64,-64,320,64)
  local nest,cluster=nest_with(s,o,0)
  stock_scouts(nest,2)
  return {nest=nest,cluster=cluster,need=5,bank=12,stage='recon',o=o,cells=line_plume(o,1,0,8,10,25,1)}
end
function recon_slot.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local before=q.before
    if not sent(q,'trail') then
      q.before={credits=d.credits,next_wave=d.next_wave,operations=d.operations}
      return
    end
    local paid,reserved=d.recon_booked[q.mid],d.booked[q.mid]
    check(paid==1 and reserved==nil,'reconnaissance was not booked on the recon ledger',{recon=d.recon_booked,fronts=d.booked})
    check(d.next_wave==before.next_wave and d.operations==before.operations,'reconnaissance paced fronts',
      {before=before,next_wave=d.next_wave,operations=d.operations})
    check(d.credits==before.credits,'the scout was not paid from recon credits',{before=before,credits=d.credits})
    check(kind_count(counts(),'recon_launched','trail')==1,'recon launch not counted')
    q.stage='away'
  elseif q.stage=='away' then
    check(follow(q),'the reconnaissance ended on its way out')
    if distance(q.scout.position,q.o)<60 then return end
    -- The scout sees the nest no more: from a turret there the nest takes a shot.
    q.attacker=build(game.surfaces.nauvis,'gun-turret',at(q.o,-32,0))
    q.nest.damage(20,game.forces.player,'physical',q.attacker)
    check(engagements.has_alarm(tick),'the shot at the nest raised no alarm')
    q.credits,q.opened,q.stage=d.credits,tick,'defense'
  elseif q.stage=='defense' then
    check(follow(q),'the reconnaissance ended before the nest was defended')
    for id,op in pairs(s.operations) do
      check(op.kind=='defend' and op.objective==q.attacker and op.nest==q.nest,'another front than the defense left',op.objective_name)
      check(d.booked[id]==#op.group.members and d.recon_booked[id]==nil,'the defense was not booked as a front',{fronts=d.booked})
      check(d.credits==q.credits-d.booked[id],'the defense was not paid from the bank',{before=q.credits,credits=d.credits})
      check(d.recon_booked[q.mid],'the scout lost its recon slot when the defense left')
      check(table_size(d.booked)==1 and table_size(d.recon_booked)==1,'unexpected ledger contents',
        {fronts=d.booked,recon=d.recon_booked})
      return pass{recon=q.op.spec.id,defenders=d.booked[id],ticks=tick-q.start}
    end
    check(tick-q.opened<120,'the attack on the nest was not met beside the scout',{alarm=s.alarm~=nil,health=q.nest.health})
  end
end

-- 2. Return into a spawner cluster with worms and neighbors; delivery succeeds.
local spawner_return={}
function spawner_return.setup(tick)
  local o={x=-784,y=816}
  local s=prepare(o,-64,-64,128,64)
  local nest=nest_with(s,o,0)
  local cluster={nest}
  for _,p in ipairs{{-11,-7},{11,-8},{-9,10},{10,11}} do cluster[#cluster+1]=build(s,'biter-spawner',at(o,p[1],p[2]),'enemy') end
  for _,p in ipairs{{0,-8},{-7,1},{6,-3},{1,8},{-13,2},{14,2}} do
    build(s,p[2]%2==0 and 'small-worm-turret' or 'medium-worm-turret',at(o,p[1],p[2]),'enemy')
  end
  local goals={}
  for i=0,1 do goals[#goals+1]=build(s,'solar-panel',at(o,72,-2+i*4)) end
  stock_scouts(nest,2)
  return {nest=nest,cluster=cluster,populate={nest},goals=goals,stage='recon',cells=line_plume(o,1,0,2,20,20,1)}
end
function spawner_return.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then q.stage='trip' end
  elseif q.stage=='trip' then
    if follow(q) then
      q.far=math.max(q.far or 0,q.scout.valid and distance(q.scout.position,q.nest.position) or 0)
      return
    end
    local status=counts()
    check(kind_count(status,'recon_returned','trail')==1,'the trail scout did not return home',status)
    check(kind_count(status,'recon_lost','trail')==0 and kind_count(status,'recon_timeout','trail')==0,'trail lost or timed out',status)
    check(q.scout.valid,'the scout died in its own cluster')
    local book=bases.book(s,q.nest)
    local delivered={}
    for _,goal in ipairs(q.goals) do
      local c=card(book,goal.unit_number)
      if c then delivered[#delivered+1]={id=c.id,delivered=c.delivered} end
    end
    check(#delivered>=1 and delivered[1].delivered and delivered[1].delivered>=q.start,'no sighting delivered at the cluster',book.cards)
    local home
    for _,n in ipairs(q.cluster) do home=math.min(home or math.huge,distance(q.scout.position,n.position)) end
    check(home<=16,'the scout did not stand next to a spawner of its cluster',{distance=home})
    pass{delivered=delivered,farthest=q.far,home_distance=home,cards_delivered=status.cards_delivered,ticks=tick-q.start}
  end
end

-- 3. Equally distant turret-covered solar panel and unguarded assembler: both
-- delivered, the assembler ranked first, and the base's next wave goes for it.
local two_sightings={}
function two_sightings.setup(tick)
  local o={x=1840,y=1808}
  local s=prepare(o,-64,-96,192,96)
  local nest,cluster=nest_with(s,o,0)
  -- The turret stands 28 tiles off the trail, nearer the nest than the
  -- panel it covers, so the scout sees it first and never needs to turn.
  local assembler=build(s,'assembling-machine-1',at(o,80,-28))
  local solar=build(s,'solar-panel',at(o,80,28))
  local turret=build(s,'gun-turret',at(o,68,28))
  turret.insert{name='firearm-magazine',count=50}
  stock_scouts(nest,2)
  return {nest=nest,cluster=cluster,assembler=assembler,solar=solar,stage='recon',cells=line_plume(o,1,0,2,20,20,0)}
end
function two_sightings.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then q.stage='trip' end
  elseif q.stage=='trip' then
    if follow(q) then return end
    local status=counts()
    check(kind_count(status,'recon_returned','trail')==1,'the trail scout did not return',status)
    local book=bases.book(s,q.nest)
    local a,b=card(book,q.assembler.unit_number),card(book,q.solar.unit_number)
    check(a and b,'both sightings were not delivered',book.cards)
    check(a.delivered and b.delivered,'a delivered card has no delivery tick',{a,b})
    check((b.guns or 0)>=1 and (a.guns or 0)==0,'the cards lost the observed cover',{assembler=a,solar=b})
    q.cards={assembler={risk=a.risk,guns=a.guns,rank=a.purpose_rank},solar={risk=b.risk,guns=b.guns,rank=b.purpose_rank}}
    -- Observed risk first, then purpose rank, then distance (design 5.5).
    check(a.risk<b.risk,'the covered solar panel did not rank below the unguarded assembler',q.cards)
    local wave=wave_from(q,'small-biter',16,tick)
    local target=wave.target
    check(wave.phase=='staging' and target and target.card and target.card.id==q.assembler.unit_number,
      'the next wave does not go for the assembler',{phase=wave.phase,target=target and target.card and target.card.name})
    pass{cards=q.cards,wave={phase=wave.phase,target=target.card.name,score=target.score},ticks=tick-q.start}
  end
end

-- 4. Trail: a polluting factory 250 tiles from a polluted nest; the scout
-- follows the trail, sees the factory, returns and delivers.
local trail_250={}
function trail_250.setup(tick)
  local o={x=-1776,y=-1808}
  local s=prepare(o,-48,-64,320,64)
  local nest,cluster=nest_with(s,o,0)
  local factory={}
  for i=0,2 do factory[#factory+1]=build(s,'solar-panel',at(o,250,-4+i*4)) end
  for i=0,1 do factory[#factory+1]=build(s,'assembling-machine-1',at(o,256,-2+i*4)) end
  stock_scouts(nest,2)
  return {nest=nest,cluster=cluster,factory=factory,stage='recon',cells=line_plume(o,1,0,8,10,25,1)}
end
function trail_250.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then
      check(units.is_scout(q.scout.name),'the trail did not take the stocked scout',q.scout.name)
      q.stage='trip'
    end
  elseif q.stage=='trip' then
    if follow(q) then
      if q.scout.valid then q.far=math.max(q.far or 0,distance(q.scout.position,q.nest.position)) end
      return
    end
    local status=counts()
    local route=q.op.field_notes.trail
    note('route',{legs=route and #route.legs,ended=route and route.ended,farthest=q.far})
    check(kind_count(status,'recon_returned','trail')==1,'the trail scout did not return home',status)
    check((q.far or 0)>=200,'the scout did not follow the trail toward the factory',{farthest=q.far})
    local book=bases.book(s,q.nest)
    local seen
    for _,e in ipairs(q.factory) do
      local c=card(book,e.unit_number)
      if c and c.delivered then seen=seen or {id=c.id,name=c.name,delivered=c.delivered,distance=distance(c.position,q.nest.position)} end
    end
    check(seen,'no factory sighting was delivered',book.cards)
    pass{farthest=q.far,legs=#route.legs,ended=route.ended,card=seen,ticks=tick-q.start}
  end
end

-- 5. Blocked path: the order is re-issued twice, then the scout returns.
local blocked_path={}
function blocked_path.setup(tick)
  local o={x=2832,y=-2800}
  local s=prepare(o,-80,-80,80,80)
  local nest,cluster=nest_with(s,o,0)
  -- Every frontier point the nest can choose is an island in a ring of water.
  local tiles={}
  for _,p in ipairs{{48,0},{0,48},{-48,0},{0,-48},{34,34},{-34,34},{-34,-34},{34,-34}} do
    local c=at(o,p[1],p[2])
    for x=-9,9 do
      for y=-9,9 do
        local r=math.sqrt(x*x+y*y)
        if r>=3.5 and r<=9 then tiles[#tiles+1]={name='water',position={math.floor(c.x)+x,math.floor(c.y)+y}} end
      end
    end
  end
  s.set_tiles(tiles)
  stock_scouts(nest,2)
  return {nest=nest,cluster=cluster,stage='recon',failures={},reissues={},answered={},regroups={}}
end
function blocked_path.update(q,tick)
  local s=engagements.state()
  if q.stage=='recon' then
    if sent(q,'scout') then q.scout_unit,q.stage=q.scout.unit_number,'trip' end
  elseif q.stage=='trip' then
    local op=q.op
    local mid=trip_id(op)
    if mid then
      -- A regroup keeps the trip's scout and runs the trip under the scout's new group.
      if mid~=q.mid then
        local u=op.scout
        check(u.valid and u.unit_number==q.scout_unit and op.group.valid and op.group.unique_id==mid
          and u.commandable.parent_group==op.group,'the regroup did not keep the scout',
          {from=q.mid,to=mid,scout=q.scout_unit,unit=u.valid and u.unit_number or nil})
        q.regroups[#q.regroups+1]={tick=tick,from=q.mid,to=mid}
        q.mid=mid
      end
      q.last={unit=op.scout.valid,group=op.group.valid,member=op.scout.valid and op.group.valid
        and op.scout.commandable.parent_group==op.group,health=op.scout.valid and op.scout.health or nil}
      -- A re-issue answers the latest failure before it; a failure seen in the
      -- same tick came after it. A regroup counts as one more failure. The
      -- first failure after the second re-issue sends the scout home.
      local r=op.retry
      if r and r.reissues and r.reissues>#q.reissues then
        q.reissues[#q.reissues+1]=tick
        q.answered[#q.answered+1]=q.failures[#q.failures]
      end
      if r and r.failed_at and r.failed_at~=q.failures[#q.failures] then
        q.failures[#q.failures+1]=r.failed_at
        if #q.reissues>=2 and not q.spent then q.spent=r.failed_at end
      end
      if op.field_notes.stage=='home' and not q.home then q.home=tick end
      return
    end
    local status=counts()
    note('retries',{failures=q.failures,reissues=q.reissues,answered=q.answered,spent=q.spent,home=q.home,
      regroups=q.regroups,last=q.last,status=status.by_kind})
    check(kind_count(status,'recon_lost','scout')==0 and kind_count(status,'recon_timeout','scout')==0,
      'the blocked scout was lost instead of turning home',{failures=q.failures,reissues=q.reissues,status=status.by_kind})
    check(kind_count(status,'command_failures','scout')>=3,'the blocked walk did not fail three times',status)
    check(kind_count(status,'command_reissues','scout')==2,'the blocked walk was not re-issued exactly twice',status)
    for i,reissued in ipairs(q.reissues) do
      check(q.answered[i] and reissued-q.answered[i]>=60,'a re-issue came sooner than 60 ticks after its failure',
        {failures=q.failures,reissues=q.reissues,answered=q.answered})
    end
    check(q.spent and q.home and q.home>=q.spent,'the scout did not turn home after the second re-issue failed',
      {failures=q.failures,reissues=q.reissues,spent=q.spent,home=q.home})
    if q.regroups[1] then
      local book=bases.book(s,q.nest)
      check(kind_count(status,'lost_routes','scout')==0 and not (book and book.lost_routes and book.lost_routes[1]),
        'the regroup filed a lost route',{regroups=q.regroups,lost=book and book.lost_routes,status=status.by_kind})
    end
    check(kind_count(status,'recon_returned','scout')==1,'the scout did not return home',status)
    pass{failures=q.failures,reissues=q.reissues,turned_home=q.home,regroups=q.regroups,ticks=tick-q.start}
  end
end

-- 6. Two scouts lost on one heading: the next trail avoids it; after the
-- second loss an escorted scout leaves, and no lone trail.
local lost_routes={}
function lost_routes.setup(tick)
  local o={x=-2800,y=2832}
  local s=prepare(o,-160,-160,160,160)
  local nest,cluster=nest_with(s,o,0)
  -- The nest's own first frontier heading: the route both losses take.
  local d=directions[nest.unit_number%4]
  stock_scouts(nest,4)
  return {nest=nest,cluster=cluster,need=5,bank=12,stage='first',heading=heading({x=0,y=0},d),cells=line_plume(o,d.x,d.y,3,20,30,0)}
end
local function lost_trip(q,tick,next_stage)
  if follow(q) then
    local op=q.op
    if not q.killed and op.scout.valid then
      q.from=q.from or {x=op.scout.position.x,y=op.scout.position.y}
      if distance(op.scout.position,q.from)<16 then return end
      kill(op.scout)
      q.killed=tick
    end
    return
  end
  check(q.killed,'the trip ended before its carrier was lost')
  q.killed,q.from,q.stage=nil,nil,next_stage
  return true
end
function lost_routes.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='first' then
    if sent(q,'trail') then
      q.first_heading,q.stage=q.op.field_notes.trail.sent.heading,'first-trip'
      check(turn(q.first_heading,q.heading)<=30,'the first trail did not follow the plume',{sent=q.first_heading,plume=q.heading})
    end
  elseif q.stage=='first-trip' then
    if lost_trip(q,tick,'avoid') then
      local book=bases.book(s,q.nest)
      local row=book.lost_routes and book.lost_routes[1]
      check(row and turn(row.heading,q.first_heading)<1,'the loss did not record the route',book.lost_routes)
      check(kind_count(counts(),'recon_lost','trail')==1,'the loss was not counted')
    end
  elseif q.stage=='avoid' then
    -- One loss calls for no escort: a lone trail leaves.
    if sent(q,'trail') then
      q.avoided=q.op.field_notes.trail.sent.heading
      check(turn(q.avoided,q.first_heading)>45,'the next trail did not avoid the lost heading',{sent=q.avoided,lost=q.first_heading})
      q.beside,q.stage=q.op,'second'
    end
  elseif q.stage=='second' then
    -- Beside the trail a short scout leaves, on the nest's own first heading.
    if sent(q,'scout') then
      local sent_to=heading(q.nest.position,q.op.spec.position)
      check(turn(sent_to,q.first_heading)<=45,'the short scout left on another heading',{sent=sent_to,lost=q.first_heading})
      q.stage='second-trip'
    end
  elseif q.stage=='second-trip' then
    if lost_trip(q,tick,'escort') then
      local book=bases.book(s,q.nest)
      check(#book.lost_routes==2,'the second loss was not recorded',book.lost_routes)
      check(trip_id(q.beside),'the trail ended before the second loss')
    end
  elseif q.stage=='escort' then
    local before=q.before
    if not sent(q,'escort') then
      q.before={credits=d.credits}
      return
    end
    local scouts,ordinary=0,0
    for _,u in ipairs(q.op.group.members) do
      if units.is_scout(u.name) then scouts=scouts+1 else ordinary=ordinary+1 end
    end
    check(scouts==1 and ordinary>=1 and ordinary<=4 and units.is_scout(q.scout.name),'the escort party is not a scout with up to four escorts',
      {scouts=scouts,ordinary=ordinary})
    check(d.recon_booked[q.mid]==scouts+ordinary and d.booked[q.mid]==nil,'the escort was not booked on the recon ledger',d.recon_booked)
    check(d.credits==before.credits-ordinary,'the escort was not paid as designed',{before=before,credits=d.credits,escorts=ordinary})
    pass{lost=q.first_heading,avoided=q.avoided,escort=q.op.spec.id,escorts=ordinary,ticks=tick-q.start}
  end
end

-- 6b. A turret line with one undefended 30-tile stretch: the scout survives,
-- follows the line, reports the weak point and the objective behind it, and
-- sees no deeper behind each turret type than reach + 8 allows.
local perimeter_gap={}
local margin,vision=8,40
-- The engine walks a unit up to 4 tiles off the straight way the mod gave it: a unit on the
-- move turns on an arc of some 25 ticks (1.7 tiles deep measured on 2.1.25, 3.2 on 2.0.77),
-- a scout walks beside its group's path (2.6 tiles into a margin on 2.0.77), and the members
-- of a wave walk beside each other (2.9 tiles into a reach on 2.0.77).
local drift=4
local function reach(name)
  local p=prototypes.entity[name]
  local attack=p and p.attack_parameters
  return attack and attack.range
end
-- The defended line of 6b and 6c: a nest and a turret line 112 tiles north, with one undefended 30-tile stretch and the objective behind it. A gun
-- line closes the east, and the plume draws the trail into that corner: no leg within 90
-- degrees of its way leads on, so it probes the line. The corner stands where the eight
-- walks of a side pass every tested stretch and see the gap west of them. With
-- `aside` the objective stands that many tiles east of the gap's middle, and the base was
-- founded by a nest further east: its straight way to the objective leads through the
-- reach of the laser beside the gap.
local function defended_line(o,names,aside)
  local s=prepare(o,-240,-212,128,48)
  local line,corner=-112,80
  if aside then build(s,'biter-spawner',at(o,30,8),'enemy') end
  local nest,cluster=nest_with(s,o,0)
  local segments={}
  local function turret(name,x,y,direction)
    local t=build(s,name,at(o,x,y),'player',{direction=direction})
    if name=='gun-turret' then t.insert{name='firearm-magazine',count=50} end
    if name=='flamethrower-turret' then t.insert_fluid{name='crude-oil',amount=100} end
    return t
  end
  local function segment(name,from,to)
    local row={name=name,reach=reach(name),turrets={},from=from,to=to}
    for x=from,to,8 do row.turrets[#row.turrets+1]=turret(name,x,line,defines.direction.south) end
    segments[#segments+1]=row
    return row
  end
  -- From east to west: the closed corner, a segment of each named turret the probe walks
  -- along, the gap, then guns again.
  local east={name='gun-turret',reach=reach('gun-turret'),turrets={}}
  for y=line,-32,8 do east.turrets[#east.turrets+1]=turret('gun-turret',corner,y,defines.direction.west) end
  segments[#segments+1]=east
  local x=corner-16
  local tested={}
  for i,name in ipairs(names) do
    local from=i==1 and 40 or x-8
    tested[#tested+1]=segment(name,from,x)
    x=from-8
  end
  -- Lasers draw from a hidden source behind the line.
  local power=build(s,'electric-energy-interface',at(o,0,line-60))
  power.power_production,power.electric_buffer_size=1e6,1e8
  for px=0,corner,16 do build(s,'substation',at(o,px,line-8)) end
  for py=line-60,line-24,12 do build(s,'substation',at(o,0,py)) end
  local last=tested[#tested]
  local gap_to=last.from-last.reach-margin
  local gap_from=gap_to-30
  local resume=gap_from-reach('gun-turret')-margin
  segment('gun-turret',resume-120,resume)
  local objective=build(s,'solar-panel',at(o,(gap_from+gap_to)/2+(aside or 0),line-(aside and 20 or 28)))
  local cx,cy=math.floor(o.x/32),math.floor(o.y/32)
  local cells={}
  for i=-2,4 do
    for j=-6,1 do
      -- It rises to the east first, so the trail's mean way points northeast. Before the
      -- line it is even from the nest's column to the next and thinner beyond, so the
      -- probe walks west first.
      local across=j<=-2 and i==0 and 1 or i
      cells[#cells+1]={x=cx+i,y=cy+j,value=math.max(5,200-25*math.sqrt((3*(across-1.4))^2+(j+4)^2))}
    end
  end
  return {nest=nest,cluster=cluster,o=o,line=line,segments=segments,tested=tested,objective=objective,gap={from=gap_from,to=gap_to},
    stage='recon',cells=cells},s
end

-- The weak point the trip's base filed in the stretch, if any.
local function filed_gap(book,q)
  for _,w in ipairs(book.weak_points or {}) do
    local x=w.position.x-q.o.x
    if w.span>=24 and x>=q.gap.from-4 and x<=q.gap.to+4 then return w end
  end
end

function perimeter_gap.setup(tick)
  local names={'flamethrower-turret','laser-turret'}
  if prototypes.entity['rocket-turret'] then names[#names+1]='rocket-turret' end
  local q,s=defended_line({x=3856,y=3888},names)
  -- Behind every tested stretch: a marker the scout must never see, and,
  -- where the visible depth 40 - (reach + 8) exceeds 3 tiles, a marker it may
  -- see inside that depth (none behind the flamethrower stretch, depth 2).
  for _,row in ipairs(q.tested) do
    local depth=vision-(row.reach+margin)
    local mid=(row.from+row.to)/2
    if depth>3 then row.shallow=build(s,'solar-panel',at(q.o,mid,q.line-depth+2)) end
    row.deep=build(s,'solar-panel',at(q.o,mid,q.line-depth-6))
    row.depth=depth
  end
  stock_scouts(q.nest,2)
  q.seen,q.nearest,q.shallow_in_sight={},{},{}
  return q
end
-- Distance from p to the line stretch of a tested row.
local function stretch_gap(q,row,p)
  local x=math.max(q.o.x+row.from,math.min(q.o.x+row.to,p.x))
  return distance(p,{x=x,y=q.o.y+q.line})
end
function perimeter_gap.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then q.stage='trip' end
  elseif q.stage=='trip' then
    if follow(q) then
      local op=q.op
      if q.scout.valid then
        local p=q.scout.position
        q.path=q.path or {}
        if tick%60==0 then q.path[#q.path+1]={math.floor(p.x-q.o.x),math.floor(p.y-q.o.y)} end
        -- Cards come from outbound inspections (every 60 ticks on stage
        -- 'out', in the missions' phase of the work cycle): how close such an
        -- inspection came to each tested stretch, and whether it had a shallow
        -- marker in its sight (one tile of slack for the tick's movement).
        if tick%15==0 and work.phase(tick)==2 and op.field_notes.stage=='out' then
          for i,row in ipairs(q.tested) do
            q.nearest[i]=math.min(q.nearest[i] or math.huge,stretch_gap(q,row,p))
            if row.shallow and distance(p,row.shallow.position)<=vision-1 then q.shallow_in_sight[i]=true end
          end
        end
        -- The scout keeps reach + 8 from every turret it has seen.
        for _,row in ipairs(q.segments) do
          for _,t in ipairs(row.turrets) do
            local d=distance(p,t.position)
            if d<row.reach and not q.inside then
              local route=op.field_notes.trail
              q.inside={turret=row.name,distance=d,at={p.x-q.o.x,p.y-q.o.y},tick=tick,walk=route and route.walk and route.walk.kind,
                perimeter=route and route.perimeter~=nil,seen=route and #route.turrets}
            end
          end
        end
      end
      for _,c in ipairs(op.field_notes.cards or {}) do q.seen[c.id]=true end
      q.last={unit=op.scout.valid,group=op.group.valid,member=op.scout.valid and op.group.valid
        and op.scout.commandable.parent_group==op.group,health=op.scout.valid and op.scout.health or nil}
      if op.field_notes.trail and op.field_notes.trail.perimeter then q.probed=true end
      return
    end
    local status=counts()
    local notes=q.op.field_notes
    note('path',{path=q.path,ended=notes.trail and notes.trail.ended,probed=q.probed,weak_points=notes.weak_points,last=q.last})
    check(not q.inside,'the scout walked inside a turret reach',q.inside)
    check(q.scout.valid and not notes.hit,'the scout did not survive the defended line',{hit=notes.hit})
    check(kind_count(status,'recon_returned','trail')==1,'the scout did not return home',status)
    check(q.probed,'the scout never followed the defended line')
    local book=bases.book(s,q.nest)
    local gap=filed_gap(book,q)
    check(gap,'the undefended stretch was not reported as a weak point',book.weak_points)
    local behind=card(book,q.objective.unit_number)
    check(behind and behind.delivered,'the objective behind the gap was not reported',book.cards)
    check(behind.weak_point,'the objective behind the gap was not tied to the weak point',behind)
    -- The depth check counts only where an outbound inspection had the
    -- stretch in sight; a shallow marker such an inspection had in sight is seen.
    local depths={}
    for i,row in ipairs(q.tested) do
      local nearest=q.nearest[i]
      check(nearest and nearest<=vision,'no outbound inspection had the '..row.name..' stretch in sight',
        {from=row.from,to=row.to,nearest=nearest})
      check(not q.seen[row.deep.unit_number] and not card(book,row.deep.unit_number),
        'the scout saw deeper than reach + 8 allows behind '..row.name,{depth=row.depth})
      local shallow_seen=row.shallow and (q.seen[row.shallow.unit_number] or card(book,row.shallow.unit_number)~=nil) or nil
      check(shallow_seen or not q.shallow_in_sight[i],'the scout missed the marker in its sight behind '..row.name,{depth=row.depth})
      depths[#depths+1]={turret=row.name,reach=row.reach,visible_depth=row.depth,nearest=nearest,
        shallow_in_sight=q.shallow_in_sight[i],shallow_seen=shallow_seen}
    end
    local rocket=prototypes.entity['rocket-turret'] and 'tested'
      or 'not covered on the base game: rocket-turret needs Space Age'
    pass{weak_point={x=gap.position.x-q.o.x,span=gap.span},objective=behind.id,depths=depths,
      gun_depth='Lua spec only',rocket_depth=rocket,ended=notes.trail.ended,ticks=tick-q.start}
  end
end

-- 6d. The way home keeps the margin (R95) and ends in movement (R96): on the
-- line of 6b the trail scout probes the line and walks home. At every tick of
-- its way home (trail points and the walk to the nest) the variant records
-- how far the scout stands outside each turret's reach + the trip's margin,
-- for every turret the trip has seen, and asserts it never stands further
-- inside than the engine's drift.
-- The 2.1 megabase state is built on the way back, 80 tiles from home: an
-- unarmed gun turret appears 22 tiles homeward of the scout and 6 tiles off
-- that line, so the scout stands inside the gun's reach + margin with every
-- way home passing it, and backs out. When its group has finished the back-out
-- walk, the scout is put back where that walk began, behind its group, as
-- the megabase scout lagged its group. The scout never comes into the gun's
-- reach, never closer to it than where it first saw it (but for the
-- drift: the arc on which it turns into its new walk), leaves the spot it was
-- put on and delivers before its deadline.
local trail_home={}
function trail_home.setup(tick)
  local q,s=defended_line({x=-5904,y=-5872},{'flamethrower-turret','laser-turret'})
  stock_scouts(q.nest,2)
  q.closest,q.ticks_home={},0
  return q
end
local function same_point(a,b) return a and b and distance(a,b)<0.01 end
-- The gun appears one tick before the mod's 15-tick read, so the scout has
-- not moved on before it sees the gun.
local function lag_scene(q,tick)
  local op,unit=q.op,q.scout
  local notes=op.field_notes
  local t=notes.trail
  local p=unit.position
  if not q.gun then
    local home=q.nest.position
    local d=distance(p,home)
    if notes.stage~='back' or d>80 or tick%15~=14 then return end
    local u={x=(home.x-p.x)/d,y=(home.y-p.y)/d}
    local at={x=p.x+22*u.x+6*u.y,y=p.y+22*u.y-6*u.x}
    -- A turret within 36 tiles of home is no sighting; the gun's 2 tiles
    -- of footprint snap it to the grid.
    check(distance(at,home)>36+2,'the gun would stand within 36 tiles of home, where no sighting counts',{at=at})
    local gun=build(unit.surface,'gun-turret',at,'player')
    q.gun={entity=gun,id=gun.unit_number,reach=reach('gun-turret'),placed=tick-q.start}
    return
  end
  local gun=q.gun
  local d=distance(p,gun.entity.position)
  if not gun.seen then
    for _,turret in ipairs(t.turrets) do
      if turret.id==gun.id then gun.seen={distance=d,tick=tick-q.start} end
    end
    if not gun.seen then return end
  end
  gun.nearest=math.min(gun.nearest or math.huge,d)
  -- The back-out walk: a point that is neither a trail point nor home.
  if not q.lag then
    local target=t.back>0 and t.legs[t.back] or q.nest.position
    if notes.stage=='back' and t.home and not same_point(t.home,target) and same_point(op.command_point,t.home) and op.walk_from then
      q.lag={point={x=t.home.x,y=t.home.y},from={x=op.walk_from.x,y=op.walk_from.y},id=q.mid}
    end
    return
  end
  -- The group finished that walk and the mod has not judged it yet.
  if not q.lag.put and q.mid==q.lag.id and op.walk_completed and op.group.valid and not op.group.command
      and same_point(op.command_point,q.lag.point) then
    check(unit.teleport(q.lag.from),'the scout could not be put back where its back-out walk began')
    q.lag.put={tick=tick-q.start,group=distance(op.group.position,q.lag.from)}
    return
  end
  -- The scout leaves the spot it was put on.
  if q.lag.put and not q.lag.left and distance(p,q.lag.from)>1 then q.lag.left=tick-q.start end
end
function trail_home.update(q,tick)
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then q.stage='trip' end
  elseif q.stage=='trip' then
    if follow(q) then
      local notes=q.op.field_notes
      local t=notes.trail
      if q.scout.valid and t and (notes.stage=='back' or notes.stage=='home') then
        q.ticks_home=q.ticks_home+1
        local p=q.scout.position
        for _,turret in ipairs(t.turrets) do
          local key=tostring(turret.id)
          local outside=distance(p,turret.position)-(turret.reach+t.margin)
          local row=q.closest[key]
          if not row or outside<row.outside then
            q.closest[key]={outside=outside,turret=turret.name,at={x=p.x-q.o.x,y=p.y-q.o.y},stage=notes.stage,tick=tick-q.start}
          end
        end
        lag_scene(q,tick)
      end
      q.deadline,q.overtime=q.op.deadline,q.op.overtime
      return
    end
    local status=counts()
    local gun=q.gun
    note('lag',{gun=gun and {placed=gun.placed,seen=gun.seen,nearest=gun.nearest,reach=gun.reach},lag=q.lag,
      deadline=q.deadline and q.deadline-q.start,overtime=q.overtime,ended=tick-q.start,funnel=status.by_kind})
    check(gun and gun.seen,'the scout never saw the gun on its way home',gun and {placed=gun.placed})
    check(gun.nearest>=gun.reach,"the scout walked into the gun's reach",{nearest=gun.nearest,reach=gun.reach})
    check(gun.nearest>=gun.seen.distance-drift,'the scout came closer to the gun than where it first saw it',
      {nearest=gun.nearest,seen=gun.seen})
    check(q.lag and q.lag.put,'the scout never backed out from the gun, or its group never finished the walk',q.lag)
    check(q.lag.left,'the scout stood where it was put behind its finished group',q.lag)
    check(not q.overtime and kind_count(status,'recon_timeout','trail')==0 and tick<q.deadline,
      'the trail scout did not deliver before its deadline',{deadline=q.deadline-q.start,ended=tick-q.start})
    check(kind_count(status,'recon_returned','trail')==1 and q.scout.valid,'the trail scout did not return home',status)
    check(q.ticks_home>0,'the scout never walked home')
    local worst
    for key,row in pairs(q.closest) do
      if key~=tostring(gun.id) and (not worst or row.outside<worst.outside) then worst=row end
    end
    check(worst,'the scout saw no turret of the line on its way home')
    check(worst.outside>=-drift,"the scout stood inside a seen turret's reach + margin on its way home",worst)
    local seen=0
    for _ in pairs(q.closest) do seen=seen+1 end
    pass{ticks_home=q.ticks_home,turrets_seen=seen,closest=worst,gun={seen=gun.seen,nearest=gun.nearest},
      lag=q.lag,ended=q.op.field_notes.trail.ended,ticks=tick-q.start}
  end
end

-- 6c. A wave through the gap (R86, R89): on the line of 6b a trail scout files the gap
-- and the objective behind it. The base's next wave goes for that objective through the
-- gap, the only way without fire, with a strike there whose radius never reaches into the
-- reach of a turret the base has seen. It answers fire: an unscouted gun turret on its
-- way opens fire and the wave attacks it. No member walks further into
-- seen reach than the engine's drift until the objective behind the gap is hit. No scout is
-- lost.
local gap_wave={}
function gap_wave.setup(tick)
  local q,s=defended_line({x=-4880,y=4912},{'flamethrower-turret','laser-turret'},20)
  stock_scouts(q.nest,2)
  q.closest={}
  return q
end
-- Distance from p to the reach of a seen turret (negative inside it).
local function outside_reach(p,t) return distance(p,t.position)-t.reach end
-- An unscouted turret with one magazine, 22 tiles ahead of the wave and five to the side,
-- away from the laser beside the gap.
local function place_picket(q,wave,tick)
  local from,to=wave.group.position,wave.corridor.staging
  local left=distance(from,to)
  if left<40 then
    from,to=to,wave.corridor.weak_point.position
    left=distance(from,to)
  end
  check(left>=40,'the way of the wave has no room for the unscouted turret',{left=left})
  local ux,uy=(to.x-from.x)/left,(to.y-from.y)/left
  local p=game.surfaces.nauvis.find_non_colliding_position('gun-turret',{x=from.x+ux*22+uy*5,y=from.y+uy*22-ux*5},8,1)
  check(p,'no ground for the unscouted turret')
  q.picket=build(game.surfaces.nauvis,'gun-turret',p,'player')
  q.picket.insert{name='firearm-magazine',count=1}
  q.picket_state={placed=tick-q.start,at={x=p.x-q.o.x,y=p.y-q.o.y}}
end
local function watch_picket(q,tick)
  local state=q.picket_state
  if state.destroyed then return end
  if not q.picket.valid then
    state.destroyed=tick-q.start
    return
  end
  local stack=q.picket.get_inventory(defines.inventory.turret_ammo)[1]
  if not (stack.valid_for_read and stack.ammo==10) then state.fired=state.fired or tick-q.start end
  if q.picket.health<q.picket.max_health then state.answered=state.answered or tick-q.start end
end
function gap_wave.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    if sent(q,'trail') then q.stage='trip' end
  elseif q.stage=='trip' then
    if follow(q) then return end
    local status=counts()
    check(kind_count(status,'recon_returned','trail')==1 and q.scout.valid,'the trail scout did not return home',status)
    local book=bases.book(s,q.nest)
    local gap=filed_gap(book,q)
    check(gap,'the undefended stretch was not reported as a weak point',book.weak_points)
    local behind=card(book,q.objective.unit_number)
    check(behind and behind.delivered and behind.weak_point,'the objective behind the gap was not reported through it',behind)
    q.seen_turrets={}
    for _,t in ipairs(book.defenses) do
      q.seen_turrets[#q.seen_turrets+1]={name=t.name,position={x=t.position.x,y=t.position.y},reach=t.reach}
    end
    check(#q.seen_turrets>0,'the base has seen no turret of the line')
    q.wave=wave_from(q,'small-biter',24,tick)
    local target=q.wave.target
    check(target and target.card and target.card.id==behind.id,'the wave does not go for the objective behind the gap',
      {target=target and target.card and target.card.name,phase=q.wave.phase})
    q.weak_point,q.stage={x=gap.position.x-q.o.x,y=gap.position.y-q.o.y,span=gap.span},'staging'
  elseif q.stage=='staging' then
    if q.wave.phase=='staging' or q.wave.phase=='holding' then return end
    local c=q.wave.corridor
    check(q.wave.phase=='dispatched' and c and c.kind=='weak','the wave does not go through the gap',
      {phase=q.wave.phase,corridor=c and c.kind})
    local w,clearance=c.weak_point,math.huge
    local x=w.position.x-q.o.x
    check(x>=q.gap.from-4 and x<=q.gap.to+4,'the wave goes through another weak point',{x=x,gap=q.gap})
    for _,t in ipairs(q.seen_turrets) do clearance=math.min(clearance,outside_reach(w.position,t)) end
    check(w.radius<=clearance,'the strike at the gap reaches into seen turret reach',{radius=w.radius,clearance=clearance})
    q.leg={radius=w.radius,clearance=clearance,dispatched=tick-q.start,slots=q.wave.slots}
    place_picket(q,q.wave,tick)
    q.stage='attack'
  elseif q.stage=='attack' then
    check(q.wave.group.valid,'the wave ended before it hit the objective',{phase=q.wave.phase,picket=q.picket_state})
    watch_picket(q,tick)
    for _,u in ipairs(q.wave.group.members) do
      for i,t in ipairs(q.seen_turrets) do q.closest[i]=math.min(q.closest[i] or math.huge,outside_reach(u.position,t)) end
    end
    if q.objective.valid and q.objective.health==q.objective.max_health then return end
    local near=math.huge
    for _,d in pairs(q.closest) do near=math.min(near,d) end
    check(near>=-drift,'a member walked into seen turret reach on the way through the gap',{closest=near,seen=#q.seen_turrets})
    local picket=q.picket_state
    check(picket.fired,'the unscouted turret never fired on the wave',picket)
    check(picket.answered or picket.destroyed,'the wave did not answer fire on its way',picket)
    local lost=0
    for _,n in pairs(counts().by_kind.recon_lost or {}) do lost=lost+n end
    check(lost==0 and q.scout.valid,'a scout was lost',{lost=lost})
    pass{weak_point=q.weak_point,leg=q.leg,picket=picket,closest_member_outside_reach=near,seen_turrets=#q.seen_turrets,
      slots=q.wave.slots,ticks=tick-q.start}
  end
end

-- 9. Stock starvation (ruling R64): no stocked scouts, and the Director sends every
-- reconnaissance it can pay. The clutch price stays reserved, so the minimum stock
-- hatches within three income periods, and a trail then leaves the polluted nest.
local stock_starvation={}
local period=1800
function stock_starvation.setup(tick)
  local o={x=-5872,y=5840}
  local s=prepare(o,-64,-64,320,64)
  local nest,cluster=nest_with(s,o,0)
  return {nest=nest,cluster=cluster,stage='start',cells=line_plume(o,1,0,8,10,25,1),launches={}}
end
local function stocked(nest)
  local count,list=0,{}
  for _,record in pairs(storage.fed_brood and storage.fed_brood.stock or {}) do
    if record.unit.valid and units.is_scout(record.unit.name) and record.home==nest then
      count=count+1
      list[#list+1]=record.unit
    end
  end
  return count,list
end
-- R88: every spawner prototype reports the spawning area its units are
-- placed in, and the clutch hatched in the nest's area: within its spawning
-- radius of the nest's edge, no two on one spot.
local function spawning_areas()
  local rows={}
  for name,p in pairs(prototypes.get_entity_filtered{{filter='type',type='unit-spawner'}}) do
    check(type(p.spawning_radius)=='number' and type(p.spawning_spacing)=='number','a spawner prototype reports no spawning area',name)
    rows[name]={radius=p.spawning_radius,spacing=p.spawning_spacing}
  end
  return rows
end
local function hatched_apart(nest,scouts)
  local outer=nest.prototype.radius+math.max(1,nest.prototype.spawning_radius)
  local seen,rows={},{}
  for _,u in ipairs(scouts) do
    local p=u.position
    local key=p.x..','..p.y
    check(not seen[key],'two scouts of the clutch hatched on one spot',key)
    seen[key]=true
    local d=distance(p,nest.position)
    check(d<=outer+1/128,'a scout hatched outside the spawning area',{distance=d,outer=outer})
    rows[#rows+1]={x=p.x-nest.position.x,y=p.y-nest.position.y,distance=d}
  end
  return rows
end
function stock_starvation.update(q,tick)
  local d=storage.fed_director
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='start' then
    local b=storage.fed_brood
    check(stocked(q.nest)==0 and not (b and next(b.scout_jobs)),'scouts were stocked before the bank opened',b)
    d.recon_credits=0
    q.minimum=budget.rules(map_rules.get()).scout_minimum
    q.stage='starve'
    return
  end
  if not q.stocked then
    local count,scouts=stocked(q.nest)
    if count>=q.minimum then q.stocked,q.hatched=tick-q.start,hatched_apart(q.nest,scouts) end
  end
  for id,op in pairs(engagements.state().missions or {}) do
    if op.spec.kind=='trail' then
      check(q.stocked,'a trail left before the minimum stock hatched')
      check(op.nest==q.nest and units.is_scout(op.scout.name),'the trail left without a scout of the polluted nest',op.spec.id)
      local status=counts()
      return pass{minimum=q.minimum,stocked_at=q.stocked,trail=op.spec.id,trail_at=tick-q.start,launches=q.launches,
        hatched_auto=status.scouts_hatched_auto,hatched=q.hatched,spawning_areas=spawning_areas(),scent=#d.scent,ticks=tick-q.start}
    end
    if not q.launches[op.spec.id] then q.launches[op.spec.id]=tick-q.start end
  end
  check(q.stocked or tick-q.start<3*period,'the minimum scout stock did not hatch within three income periods',
    {stock=stocked(q.nest),jobs=storage.fed_brood and storage.fed_brood.scout_jobs,recon_credits=d.recon_credits,
      launches=q.launches})
end

-- 9b. Hatch ground (R88): a water channel two tiles wide runs north to
-- south four tiles east of the nest's centre. The first scout clutch hatches
-- in the nest's spawning area on dry ground joined to the nest: never across
-- the channel, never beyond the area. The nest's first hatch spot lies due
-- east, so at least one found position is refused: the nest's cursor, which
-- steps once per search, stands past its hatchlings.
local hatch_ground={}
function hatch_ground.setup(tick)
  local o={x=5904,y=-5872}
  local s=prepare(o,-64,-64,64,64)
  local nest,cluster=nest_with(s,o,0)
  local channel=math.floor(nest.position.x)+4
  local tiles={}
  for x=channel,channel+1 do
    for y=math.floor(nest.position.y)-12,math.floor(nest.position.y)+11 do tiles[#tiles+1]={name='water',position={x,y}} end
  end
  s.set_tiles(tiles)
  return {nest=nest,cluster=cluster,channel=channel,stage='start'}
end
function hatch_ground.update(q,tick)
  -- The bank pays for one clutch and for no trip.
  if q.stage=='start' then
    check(stocked(q.nest)==0,'scouts were stocked before the bank opened')
    storage.fed_director.recon_credits,q.stage=2,'hatch'
  end
  local count,scouts=stocked(q.nest)
  if count<2 then return end
  local b=storage.fed_brood
  local rows=hatched_apart(q.nest,scouts)
  for _,u in ipairs(scouts) do
    check(u.position.x<q.channel,'a scout hatched across the water from its nest',{x=u.position.x,channel=q.channel})
  end
  local cursor=b.spots[q.nest.unit_number]
  check(cursor and cursor.at>b.born,'no found position across the water or beyond the area was refused',
    {at=cursor and cursor.at,born=b.born})
  pass{hatched=rows,channel=q.channel-q.nest.position.x,spot_cursor=cursor.at,born=b.born,area={radius=q.nest.prototype.spawning_radius,
    spacing=q.nest.prototype.spawning_spacing,nest_radius=q.nest.prototype.radius},ticks=tick-q.start}
end

-- 8. A 0.11 save with an in-flight scout and a booked raid loads: the scout goes on and
-- brings its report home, and the raid, which no longer exists, dissolves and gives its
-- front slot back.
-- Phase save-011-old runs on the 0.11 game package and writes the checkpoint. There a
-- host chose the missions from a menu, so the scene answers as it did.
-- The operation menu the Director currently waits on.
local function menu()
  local p=storage.fed_link.pending['operation:front']
  if p and not p.choice and p.expires>=game.tick then return p end
end

local function answer(p,option)
  local link=storage.fed_link
  local console=bridge.console_input()
  local index
  if not console then index=game.is_multiplayer() and 0 or (game.connected_players[1] and game.connected_players[1].index) end
  bridge.receive({tick=game.tick,player_index=index,source_port=link.host_port,payload=helpers.table_to_json{
    v=1,kind='choice',world=link.world,session=link.session,role='operation',group='front',request=p.request,
    generation=p.generation,option=option}},console)
  check(p.choice==option,'the bridge rejected the menu reply',option)
end

-- Answer the menu with its first option that matches the pattern. A menu
-- without one is withdrawn, so the planner drafts again.
local function pick(pattern)
  local p=menu()
  if not p then return end
  local ids={}
  for id in pairs(p.options) do if id:match(pattern) then ids[#ids+1]=id end end
  table.sort(ids)
  if ids[1] then
    answer(p,ids[1])
    return ids[1]
  end
  bridge.cancel('operation','front')
end

local function mission(id)
  for mid,op in pairs(engagements.state().missions or {}) do
    if op.spec.id==id then return op,mid end
  end
end

local save_old={}
function save_old.setup(tick)
  local o={x=4880,y=-4848}
  local s=prepare(o,-80,-80,80,80)
  local nest,cluster=nest_with(s,o,0)
  local goal=build(s,'rocket-silo',at(o,26,0))
  return {nest=nest,cluster=cluster,goal=goal,bank=3,stage='raid'}
end
function save_old.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  if q.stage=='raid' then
    local id=pick('^raid:'..q.nest.unit_number..':'..q.goal.unit_number..'$')
    if id then q.raid,q.stage=id,'raid-out' end
  elseif q.stage=='raid-out' then
    for id,op in pairs(s.operations) do
      if op.objective==q.goal then q.raid_id,q.stage=id,'scout' end
    end
  elseif q.stage=='scout' then
    check(s.operations[q.raid_id],'the raid ended before the scout left')
    d.credits=math.max(d.credits,2)
    local id=pick('^scout:'..q.nest.unit_number..':')
    if id then q.scout,q.stage=id,'scout-out' end
  elseif q.stage=='scout-out' then
    local op,mid=mission(q.scout)
    if op and d.booked[mid] and d.booked[q.raid_id] then
      check(op.field_notes and op.field_notes.stage=='out','the scout is not in flight')
      storage.qa_save={mission=mid,raid=q.raid_id,raid_group=s.operations[q.raid_id].group,nest=q.nest.unit_number,booked=table_size(d.booked),tick=tick}
      q.stage='saved'
      if checkpoint=='save-011-old' then
        game.server_save('qa-save-011-old')
      else
        pass{mission=mid,raid=q.raid_id,booked=table_size(d.booked)}
      end
    end
  end
end

-- Phase save-011 loads that checkpoint with this package.
local save_new={}
function save_new.setup(tick)
  local saved=storage.qa_save
  check(saved,'the checkpoint holds no 0.11 fixture')
  local s=engagements.state()
  local d=storage.fed_director
  check(type(d.recon_credits)=='number' and type(d.recon_booked)=='table','the configuration change did not add the recon ledger')
  local op=s.missions and s.missions[saved.mission]
  check(op and op.deadline and op.field_notes and type(op.field_notes.cards)=='table' and op.field_notes.card==nil,
    'the in-flight scout was not migrated',op and op.field_notes)
  check(bases.of(s,op.nest),'the origin nest has no base after migration')
  check(saved.raid_group and not s.operations[saved.raid] and not saved.raid_group.valid and d.booked[saved.raid]==nil,
    'the raid was not dissolved, or it still holds its front slot',{booked=d.booked})
  return {saved=saved,stage='moved',op=op,mid=saved.mission,scout=op.scout}
end
function save_new.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  if q.stage=='moved' then
    if tick-q.start<30 then return end
    follow(q)
    check(d.recon_booked[q.mid] and not d.booked[q.mid],'the scout booking did not move to the recon ledger',
      {fronts=d.booked,recon=d.recon_booked})
    q.stage='trip'
  elseif q.stage=='trip' then
    if follow(q) then
      check(d.recon_booked[q.mid],'the in-flight scout lost its recon booking')
      return
    end
    local status=counts()
    check(kind_count(status,'recon_returned','scout')==1,'the migrated scout did not return home',status)
    check(d.recon_booked[q.mid]==nil and d.booked[q.mid]==nil,'the finished scout left a stuck booking',{d.booked,d.recon_booked})
    check(q.scout.valid,'the migrated carrier died at home')
    pass{mission=q.saved.mission,cards_delivered=status.cards_delivered,ticks=tick-q.start}
  end
end

-- The whole run: a walled factory with boilers (without a polluter the engine's
-- attack groups never start) between two enemy bases, for 60,000 ticks. In
-- 'whole-run' a host is there and answers none of the questions, so every wave goes
-- by its default once the window has passed; 'host-off' runs without a host.
local whole={}
local RUN,SAMPLE=60000,3000
local WALL=24

local function factory_plan()
  local plan={}
  local function add(name,x,y) plan[#plan+1]={name=name,x=x,y=y} end
  for i=-WALL,WALL do
    for _,side in ipairs{-WALL,WALL} do
      add('stone-wall',i+.5,side+.5)
      if math.abs(i)<WALL then add('stone-wall',side+.5,i+.5) end
    end
  end
  for _,x in ipairs{-19,19} do
    for _,y in ipairs{-19,19} do add('gun-turret',x,y) end
  end
  for x=-9,9,6 do
    for y=-9,3,6 do add('assembling-machine-1',x+.5,y+.5) end
  end
  for x=-9,9,6 do add('solar-panel',x+.5,12.5) end
  add('radar',15.5,.5)
  for y=-9,6,5 do add('boiler',-17.5,y) end
  return plan
end

-- Puts up what is missing, as a player's robots would.
local function rebuild(q)
  local s=game.surfaces.nauvis
  for i,row in ipairs(q.plan) do
    local e=q.built[i]
    local p=at(q.factory,row.x,row.y)
    if not (e and e.valid) then
      e=s.can_place_entity{name=row.name,position=p,force='player'} and build(s,row.name,p) or nil
      q.built[i]=e
      if e and row.name=='boiler' then
        -- One infinity pipe gives the water, the other takes the steam. Nothing can
        -- damage them, so they are no targets.
        for _,pipe in ipairs{{2,.5,'water',1,'at-least'},{0,-1.5,'steam',0,'exactly'}} do
          local place=at(p,pipe[1],pipe[2])
          local old=s.find_entity('infinity-pipe',place)
          if old then old.destroy() end
          local supply=build(s,'infinity-pipe',place)
          supply.destructible=false
          supply.set_infinity_pipe_filter{name=pipe[3],percentage=pipe[4],mode=pipe[5]}
        end
      end
    end
    if e and row.name=='gun-turret' and e.get_item_count('firearm-magazine')<10 then
      e.insert{name='firearm-magazine',count=10}
    elseif e and row.name=='boiler' then e.get_fuel_inventory().insert{name='coal',count=20} end
  end
end

function whole.setup(tick)
  local pollution=game.map_settings.pollution
  local modifier=pollution.enemy_attack_pollution_consumption_modifier
  local o={x=-3184,y=-3184}
  local s=prepare(o,-352,-352,160,160)
  pollution.enemy_attack_pollution_consumption_modifier=modifier
  game.forces.enemy.set_evolution_factor(0.3,s)
  local q={factory=o,plan=factory_plan(),built={},waves={},hatched={},cells={}}
  rebuild(q)
  for i,p in ipairs{at(o,-224,0),at(o,0,-224)} do
    nest_with(s,p,5)
    for _,cell in ipairs(line_plume(p,i==1 and 1 or 0,i==2 and 1 or 0,7,8,8,1)) do q.cells[#q.cells+1]=cell end
  end
  director(0)
  return q
end

-- What the living waves have done so far, by wave, and the clutches' hatchlings
-- at their nests.
local function watch_waves(q)
  for id,record in pairs(storage.fed_brood and storage.fed_brood.stock or {}) do
    if record.clutch then q.hatched[id]=true end
  end
  for id,wave in pairs(storage.fed_waves and storage.fed_waves.records or {}) do
    local row=q.waves[id] or {phases={},closest=math.huge}
    q.waves[id]=row
    row.phases[wave.phase]=true
    row.slots=math.max(row.slots or 0,wave.slots)
    if wave.group.valid then
      row.closest=math.min(row.closest,math.floor(distance(wave.group.position,q.factory)))
      row.fought=row.fought or wave.group.state==defines.group_state.attacking_target
        or wave.group.state==defines.group_state.attacking_distraction
    end
  end
end

-- The factory's losses to the enemy force, by name.
local function losses()
  local lost={}
  for name,n in pairs(game.forces.enemy.get_kill_count_statistics(game.surfaces.nauvis).input_counts) do lost[name]=n end
  return lost
end

local function summary(q)
  local seen={waves=0,staged=0,dispatched=0,reached=0,fought=0,hatched=table_size(q.hatched)}
  for _,row in pairs(q.waves) do
    seen.waves=seen.waves+1
    if row.phases.staging or row.phases.holding then seen.staged=seen.staged+1 end
    if row.phases.dispatched or row.phases.breach then seen.dispatched=seen.dispatched+1 end
    if row.closest<=WALL+16 then seen.reached=seen.reached+1 end
    if row.fought then seen.fought=seen.fought+1 end
  end
  return {seen=seen,losses=losses(),funnel=counts(),credits=math.floor(storage.fed_director.credits),
    waves=remote.call('factorio-enemy-director','status').waves}
end

function whole.update(q,tick)
  local s=game.surfaces.nauvis
  if tick%600==0 then
    plume(s,q.cells)
    rebuild(q)
  end
  if tick%15==1 then watch_waves(q) end
  if (tick-q.start)%SAMPLE==0 then note('sample',summary(q)) end
  if tick-q.start<RUN then return end
  local result=summary(q)
  note('waves',q.waves)
  local seen,f=result.seen,result.funnel
  check(f.waves_adopted>0 and seen.staged>0 and f.waves_dispatched>0,'no wave was adopted, staged and dispatched',result)
  check(seen.reached>0 and seen.fought>0 and next(result.losses),'no wave reached and damaged the factory',result)
  check(f.clutches_bought>0 and seen.hatched>0,'no clutch was bought and hatched',result)
  check(f.recon_returned>0 and f.cards_delivered>0,'no scout came home with a report',result)
  return pass(result)
end

-- A periodic snapshot of the loop for the evidence log.
local function trace(q)
  local s=engagements.state()
  local d=storage.fed_director
  local trips={}
  for id,op in pairs(s.missions or {}) do
    local u=op.scout
    local cmd=op.group.valid and op.group.command
    trips[#trips+1]={id=id,spec=op.spec.id,stage=op.field_notes and op.field_notes.stage,
      unit=u.valid and u.name or 'lost',at=u.valid and {math.floor(u.position.x),math.floor(u.position.y)} or nil,
      command=cmd and cmd.type,group=op.group.valid and op.group.state,deadline=op.deadline,
      gat=op.group.valid and {math.floor(op.group.position.x),math.floor(op.group.position.y)} or nil,
      dest=op.destination,point=op.command_point,walked=op.walk_completed,approaches=op.approaches,retry=op.retry,
      members=op.group.valid and #op.group.members or nil}
  end
  note('trace',{stage=q.stage,tick=game.tick,missions=trips,fronts=d.booked,recon=d.recon_booked,credits=d.credits,
    recon_credits=d.recon_credits,funnel=funnel and funnel.status() or nil})
end

local variants={
  ['recon-slot']={recon_slot,3000},
  ['spawner-return']={spawner_return,6000},
  ['two-sightings']={two_sightings,9000},
  ['trail-250']={trail_250,12000},
  ['blocked-path']={blocked_path,8000},
  ['lost-routes']={lost_routes,24000},
  ['perimeter-gap']={perimeter_gap,16000},
  ['gap-wave']={gap_wave,30000},
  ['trail-home']={trail_home,16000},
  ['stock-starvation']={stock_starvation,16000},
  ['hatch-ground']={hatch_ground,8000},
  ['whole-run']={whole,RUN+1000},
  ['host-off']={whole,RUN+1000},
  ['save-011-old']={save_old,6000},
  ['save-011']={save_new,8000},
}

script.on_nth_tick(1,function(event)
  local name=variant()
  if not name or event.tick<600 then return end
  local row=variants[name]
  check(row,'unknown variant')
  local tick=event.tick
  if name~='host-off' then keep_link(tick) end
  local q=storage.qa_scout_loop
  if q and q.variant~=name then q=nil end
  if not q then
    q=row[1].setup(tick)
    q.variant,q.start=name,tick
    storage.qa_scout_loop=q
    note('setup',{tick=tick})
  end
  if q.stage=='saved' or q.done then return end
  -- The engine spawns each fixture spawner's own defenders before the test starts.
  if q.populating~=false and q.cluster then
    local ready=true
    for _,n in ipairs(q.populate or q.cluster) do ready=ready and defenders(n)>=(q.need or 4) end
    -- Nothing hatches and nothing leaves before they are there. A 0.11 bank has no
    -- recon credits.
    director(0,storage.fed_director.recon_credits and 0)
    if not ready then
      check(tick-q.start<4000,'the fixture spawners did not spawn their defenders')
      return
    end
    q.populating,q.start=false,tick
    director(q.bank or 0)
    note('populated',{tick=tick})
  end
  if (tick-q.start)%(q.populating==false and tick-q.start<900 and 60 or 600)==0 then trace(q) end
  row[1].update(q,tick)
  if q.recon then storage.fed_director.recon_credits=q.recon end
  check(tick-q.start<row[2],'timed out in stage '..tostring(q.stage))
end)
