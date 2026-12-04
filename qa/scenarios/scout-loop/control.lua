-- The Phase 1 scouting loop on real Nauvis (design section 6, items 1-8 and
-- 6b). Every variant builds its own fixture, lets the Director draft its menus
-- in the live update and answers them through the same bridge the host uses.
-- A variant passes only when every assertion of its design item holds.
local checkpoint=require('enemy-director-qa-phase')
local engagements=require('field.engagements')
local budget=require('campaign.wave_budget')
local bridge=require('inference.map_session')
local intelligence=require('field.intelligence')
local units=require('campaign.brood_units')
local map_rules=require('campaign.map_rules')
-- The 0.11 game package that writes the save-011 checkpoint has none of these.
local function optional(name)
  local ok,module=pcall(require,name)
  return ok and module or nil
end
local funnel=optional('field.funnel')
local bases=optional('field.bases')
local kinds=optional('campaign.mission_kinds')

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
  check(b and b.stock,'brood state missing before stocking scouts')
  local list={}
  for _=1,count do
    local p=nest.surface.find_non_colliding_position('fed-scout-biter',at(nest.position,-15,-4),4,1)
    local u=assert(nest.surface.create_entity{name='fed-scout-biter',position=p,force=nest.force})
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
  link.roles={operation='ready',tactic='ready',brain='off'}
  link.world,link.session,link.brainStatus='qa','scout-loop','off'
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

-- The operation menu the Director currently waits on.
local function menu()
  local p=storage.fed_link.pending['operation:front']
  if p and not p.choice and p.expires>=game.tick then return p end
end

local function options(p,pattern)
  local ids={}
  for id in pairs(p.options) do if id:match(pattern) then ids[#ids+1]=id end end
  table.sort(ids)
  return ids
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

-- Answer the menu with the first option matching the pattern and the filter.
-- A menu without one is withdrawn, so the planner drafts again.
local function pick(pattern,filter)
  local p=menu()
  if not p then return end
  for _,id in ipairs(options(p,pattern)) do
    if not filter or filter(id,p) then
      answer(p,id)
      return id,p
    end
  end
  bridge.cancel('operation','front')
end

local function mission(id)
  local s=engagements.state()
  for mid,op in pairs(s.missions or {}) do
    if op.spec.id==id then return op,mid end
  end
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

-- 1. A scout on a recon slot; a raid is still offered and launched on Medium.
local recon_slot={}
function recon_slot.setup(tick)
  local o={x=816,y=-784}
  local s=prepare(o,-64,-64,64,64)
  local nest,cluster=nest_with(s,o,0)
  local goal=build(s,'solar-panel',at(o,24,0))
  stock_scouts(nest,2)
  director(12,3)
  return {nest=nest,cluster=cluster,need=5,goal=goal,stage='recon',o=o,cells=line_plume(o,1,0,1,20,20,1)}
end
function recon_slot.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  plume(game.surfaces.nauvis,q.cells)
  local raid='raid:'..q.nest.unit_number..':'..q.goal.unit_number
  if q.stage=='recon' then
    local before={credits=d.credits,recon=d.recon_credits,next_wave=d.next_wave,operations=d.operations}
    local id,p=pick('^trail:'..q.nest.unit_number..':')
    if id then
      check(p.options[raid],'the menu with reconnaissance left out the visible raid',options(p,'.'))
      q.recon,q.before,q.stage=id,before,'launched'
    end
  elseif q.stage=='launched' then
    local op,mid=mission(q.recon)
    if op then
      check(d.recon_booked[mid]~=nil and d.booked[mid]==nil,'reconnaissance was not booked on the recon ledger',
        {recon=d.recon_booked,fronts=d.booked})
      check(d.next_wave==q.before.next_wave and d.operations==q.before.operations,'reconnaissance paced raids',
        {before=q.before,next_wave=d.next_wave,operations=d.operations})
      check(d.credits==q.before.credits and d.recon_credits==q.before.recon-1,'the scout was not paid from recon credits',
        {before=q.before,credits=d.credits,recon=d.recon_credits})
      check(kind_count(counts(),'recon_launched',op.spec.kind)==1,'recon launch not counted')
      q.op,q.mid,q.kind,q.stage=op,mid,op.spec.kind,'raid'
    end
  elseif q.stage=='raid' then
    check(follow(q),'the reconnaissance ended before a raid was offered')
    local id=pick('^raid:',function(id) return id==raid end)
    if id then q.stage='raided' q.chosen=tick end
  elseif q.stage=='raided' then
    for id,op in pairs(s.operations) do
      if op.objective==q.goal then
        check(d.booked[id]~=nil and d.recon_booked[id]==nil,'the raid was not booked as a front',{fronts=d.booked})
        check(follow(q) and d.recon_booked[q.mid],'the scout lost its recon slot when the raid launched')
        check(table_size(d.booked)==1 and table_size(d.recon_booked)==1,'unexpected ledger contents',
          {fronts=d.booked,recon=d.recon_booked})
        return pass{recon_kind=q.kind,recon=q.recon,raid=raid,raid_members=#op.group.members,ticks=tick-q.start}
      end
    end
    check(tick-q.chosen<300,'the chosen raid did not launch beside the scout')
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
  director(12,3)
  return {nest=nest,cluster=cluster,populate={nest},goals=goals,stage='recon',cells=line_plume(o,1,0,2,20,20,1)}
end
function spawner_return.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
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
-- delivered, the assembler ranked first, a lead offered for it.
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
  director(12,3)
  return {nest=nest,cluster=cluster,assembler=assembler,solar=solar,stage='recon',cells=line_plume(o,1,0,2,20,20,0)}
end
function two_sightings.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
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
    local leads={}
    for _,v in ipairs(intelligence.propose(s,q.nest,tick,budget.rules(map_rules.get()))) do
      if v.kind=='lead' then leads[#leads+1]=v.contact_id end
    end
    check(leads[1]==q.assembler.unit_number,'the base does not lead with the assembler',leads)
    q.stage='lead'
  elseif q.stage=='lead' then
    local p=menu()
    if not p then return end
    local found=options(p,'^lead:%d+:'..q.assembler.unit_number..':')
    if #found>0 then return pass{cards=q.cards,lead=found[1],menu=options(p,'.'),ticks=tick-q.start} end
    bridge.cancel('operation','front')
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
  director(12,3)
  return {nest=nest,cluster=cluster,factory=factory,stage='recon',cells=line_plume(o,1,0,8,10,25,1)}
end
function trail_250.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then
      check(op.spec.kind=='trail' and op.scout.name=='fed-scout-biter','the trail did not take the stocked scout',
        {kind=op.spec.kind,unit=op.scout.name})
      q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip'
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
  director(12,3)
  return {nest=nest,cluster=cluster,stage='recon',failures={},reissues={},answered={},regroups={}}
end
function blocked_path.update(q,tick)
  local s=engagements.state()
  if q.stage=='recon' then
    local id=pick('^scout:'..q.nest.unit_number..':')
    if id then q.scout_id,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.scout_id)
    if op then q.op,q.mid,q.scout_unit,q.stage=op,mid,op.scout.unit_number,'trip' end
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

-- 6. Two scouts lost on one heading: the next offer avoids it; after the
-- second loss an escorted mission is offered.
local lost_routes={}
function lost_routes.setup(tick)
  local o={x=-2800,y=2832}
  local s=prepare(o,-160,-160,160,160)
  local nest,cluster=nest_with(s,o,0)
  -- The nest's own first frontier heading: the route both losses take.
  local d=directions[nest.unit_number%4]
  stock_scouts(nest,2)
  director(12,6)
  return {nest=nest,cluster=cluster,stage='first',heading=heading({x=0,y=0},d),cells=line_plume(o,d.x,d.y,3,20,30,0)}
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
  -- Recon credits are topped up for the fixture; the escort's payment is measured.
  if q.stage~='escort-out' then d.recon_credits=math.max(d.recon_credits,4) end
  plume(game.surfaces.nauvis,q.cells)
  local n=q.nest.unit_number
  if q.stage=='first' then
    local id=pick('^trail:'..n..':')
    if id then q.first,q.stage=id,'first-out' end
  elseif q.stage=='first-out' then
    local op,mid=mission(q.first)
    if op then
      q.op,q.mid,q.first_heading,q.stage=op,mid,op.field_notes.trail.sent.heading,'first-trip'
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
    local id,p=pick('^trail:'..n..':')
    if id then
      check(#options(p,'^escort:')==0,'one loss already called for an escort',options(p,'.'))
      q.second,q.stage=id,'avoid-out'
    end
  elseif q.stage=='avoid-out' then
    local op=mission(q.second)
    if op then
      q.avoided=op.field_notes.trail.sent.heading
      check(turn(q.avoided,q.first_heading)>45,'the next trail did not avoid the lost heading',{sent=q.avoided,lost=q.first_heading})
      q.stage='second'
    end
  elseif q.stage=='second' then
    local id=pick('^scout:'..n..':',function(id)
      local v
      for _,c in ipairs(s.proposed or {}) do if c.id==id then v=c end end
      return v and turn(heading(q.nest.position,v.position),q.first_heading)<=45
    end)
    if id then q.third,q.stage=id,'second-out' end
  elseif q.stage=='second-out' then
    local op,mid=mission(q.third)
    if op then q.op,q.mid,q.stage=op,mid,'second-trip' end
  elseif q.stage=='second-trip' then
    if lost_trip(q,tick,'escort') then
      local book=bases.book(s,q.nest)
      check(#book.lost_routes>=2,'the second loss was not recorded',book.lost_routes)
    end
  elseif q.stage=='escort' then
    local before={credits=d.credits,recon=d.recon_credits}
    local id,p=pick('^escort:'..n..':')
    if id then
      check(#options(p,'^trail:'..n..':')==0,'a lone trail was offered beside the escort',options(p,'.'))
      q.escort,q.before,q.stage=id,before,'escort-out'
    end
  elseif q.stage=='escort-out' then
    local op,mid=mission(q.escort)
    if op then
      local members=op.group.members
      local scouts,ordinary=0,0
      for _,u in ipairs(members) do
        if units.is_scout(u.name) then scouts=scouts+1 else ordinary=ordinary+1 end
      end
      check(scouts==1 and ordinary>=1 and ordinary<=4 and op.scout.name=='fed-scout-biter','the escort party is not a scout with up to four escorts',
        {scouts=scouts,ordinary=ordinary})
      check(d.recon_booked[mid]==#members and d.booked[mid]==nil,'the escort was not booked on the recon ledger',d.recon_booked)
      check(d.recon_credits==q.before.recon-1 and d.credits==q.before.credits-ordinary,'the escort was not paid as designed',
        {before=q.before,credits=d.credits,recon=d.recon_credits,escorts=ordinary})
      pass{lost=q.first_heading,avoided=q.avoided,escort=q.escort,escorts=ordinary,ticks=tick-q.start}
    end
  end
end

-- 6b. A turret line with one undefended 30-tile stretch: the scout survives,
-- follows the line, reports the weak point and the objective behind it, and
-- sees no deeper behind each turret type than reach + 8 allows.
local perimeter_gap={}
local margin,vision=8,40
local function reach(name)
  local p=prototypes.entity[name]
  local attack=p and p.attack_parameters
  return attack and attack.range
end
-- The defended line of 6b and 6c: a nest with the given neighbors, a turret
-- line 160 tiles north with one undefended 30-tile stretch, the objective
-- behind it, and a plume rising toward the far side of the gap.
local function defended_line(o,extra)
  local s=prepare(o,-240,-260,320,48)
  local line=-160
  local nest,cluster=nest_with(s,o,extra)
  local segments={}
  local function segment(name,from,to,spacing)
    local row={name=name,reach=reach(name),turrets={}}
    for x=from,to,spacing do
      local t=build(s,name,at(o,x,line),'player',{direction=defines.direction.south})
      if name=='gun-turret' then t.insert{name='firearm-magazine',count=50} end
      if name=='flamethrower-turret' then t.insert_fluid{name='crude-oil',amount=100} end
      row.turrets[#row.turrets+1]=t
    end
    row.from,row.to=from,to
    segments[#segments+1]=row
    return row
  end
  -- From west to east: the gun line where the trail meets it, the flame,
  -- laser and (when the engine has it) rocket segments the probe walks
  -- along, the gap, then guns again.
  segment('gun-turret',-224,16,8)
  local kinds_along={'flamethrower-turret','laser-turret'}
  if prototypes.entity['rocket-turret'] then kinds_along[#kinds_along+1]='rocket-turret' end
  local x=24
  local tested={}
  for _,name in ipairs(kinds_along) do
    local row=segment(name,x,x+24,8)
    tested[#tested+1]=row
    x=x+32
  end
  -- Lasers draw from a hidden source behind the line.
  local power=build(s,'electric-energy-interface',at(o,0,line-60))
  power.power_production,power.electric_buffer_size=1e6,1e8
  for px=0,x,16 do build(s,'substation',at(o,px,line-8)) end
  for py=line-60,line-24,12 do build(s,'substation',at(o,0,py)) end
  local last=tested[#tested]
  local gap_from=last.to+last.reach+margin
  local gap_to=gap_from+30
  local resume=gap_to+reach('gun-turret')+margin
  segment('gun-turret',resume,resume+120,8)
  local middle=(gap_from+gap_to)/2
  local objective=build(s,'solar-panel',at(o,middle,line-28))
  -- The plume rises toward the far side of the gap.
  local cx,cy=math.floor(o.x/32),math.floor(o.y/32)
  local gx,gy=math.floor((o.x+middle)/32),math.floor((o.y+line-40)/32)
  local cells={}
  for i=cx-1,gx+2 do
    for j=gy-1,cy+1 do
      local d=math.sqrt((i-gx)^2+(j-gy)^2)
      cells[#cells+1]={x=i,y=j,value=math.max(5,200-20*d)}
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
  local q,s=defended_line({x=3856,y=3888},0)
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
  director(12,3)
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
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
  elseif q.stage=='trip' then
    if follow(q) then
      local op=q.op
      if q.scout.valid then
        local p=q.scout.position
        q.path=q.path or {}
        if tick%60==0 then q.path[#q.path+1]={math.floor(p.x-q.o.x),math.floor(p.y-q.o.y)} end
        -- Cards come from outbound inspections (every 60 ticks on stage
        -- 'out'): how close such an inspection came to each tested stretch,
        -- and whether it had a shallow marker in its sight (one tile of slack
        -- for the tick's movement).
        if tick%60==0 and op.field_notes.stage=='out' then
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
-- for every turret the trip has seen, and asserts it never stands inside.
-- The 2.1 megabase state is built on the way back, 80 tiles from home: an
-- unarmed gun turret appears 20 tiles homeward of the scout and 6 tiles off
-- that line, so the scout stands inside the gun's reach + margin with every
-- way home passing it, and backs out. When its group has finished the back-out
-- walk, the scout is put back where that walk began, behind its group, as
-- the megabase scout lagged its group. The scout never comes into the gun's
-- reach, never closer to it than where it first saw it (but for the tick in
-- which its new walk is given), leaves the spot it was put on and delivers
-- before its deadline.
local trail_home={}
function trail_home.setup(tick)
  local q,s=defended_line({x=-5904,y=-5872},0)
  stock_scouts(q.nest,2)
  director(12,3)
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
    local at={x=p.x+20*u.x-6*u.y,y=p.y+20*u.y+6*u.x}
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
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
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
    -- A unit still moves for the tick in which its new walk is given.
    local stride=prototypes.entity['fed-scout-biter'].speed
    check(gun.nearest>=gun.seen.distance-stride,'the scout came closer to the gun than where it first saw it',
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
    check(worst.outside>=0,"the scout stood inside a seen turret's reach + margin on its way home",worst)
    local seen=0
    for _ in pairs(q.closest) do seen=seen+1 end
    pass{ticks_home=q.ticks_home,turrets_seen=seen,closest=worst,gun={seen=gun.seen,nearest=gun.nearest},
      lag=q.lag,ended=q.op.field_notes.trail.ended,ticks=tick-q.start}
  end
end

-- 6c. A gap raid (R86, R89): on the line of 6b a trail scout files the gap
-- and the objective behind it, and a fixture controller chooses the lead
-- through the gap. On the leg to the gap the group fights with attack_area
-- whose radius never reaches into the reach of a turret the base has seen,
-- and it answers fire there: an unscouted gun turret on its way opens fire
-- and the group attacks it. No member enters seen reach on that leg. The
-- objective behind the gap is hit and the hits are paid to the lead. No scout
-- is lost. A weak point lies at least 8 + 12 tiles outside the reach of every
-- turret covering its line, so its leg keeps the full radius 16 here; the
-- narrower radius of R86 comes only from seen turrets off the line.
local gap_raid={}
function gap_raid.setup(tick)
  local q,s=defended_line({x=-4880,y=4912},3)
  stock_scouts(q.nest,2)
  local d=director(40,3)
  d.maturity=100
  q.leg={commands=0,radius={},clearance=math.huge,closest={},states={}}
  return q
end
-- Distance from p to the reach of a seen turret (negative inside it).
local function outside_reach(p,t) return distance(p,t.position)-t.reach end
function gap_raid.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  d.credits=math.max(d.credits,40)
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
  elseif q.stage=='trip' then
    if follow(q) then return end
    local status=counts()
    check(kind_count(status,'recon_returned','trail')==1 and q.scout.valid,'the trail scout did not return home',status)
    local book=bases.book(s,q.nest)
    local gap=filed_gap(book,q)
    check(gap,'the undefended stretch was not reported as a weak point',book.weak_points)
    local behind=card(book,q.objective.unit_number)
    check(behind and behind.delivered and behind.weak_point,'the objective behind the gap was not reported through it',behind)
    q.weak_point,q.stage={x=gap.position.x-q.o.x,y=gap.position.y-q.o.y,span=gap.span},'lead'
  elseif q.stage=='lead' then
    local target=q.objective.unit_number
    local id=pick('^lead:',function(id)
      return tonumber(id:match('^lead:%d+:(%d+):'))==target and id:find(':via:',1,true)~=nil
    end)
    if id then q.lead,q.stage=id,'lead-out' end
  elseif q.stage=='lead-out' then
    local op,mid=mission(q.lead)
    if op then
      check(op.spec.final_position and op.spec.approach and op.spec.approach.weak_point,'the lead does not march through the gap',op.spec)
      check(d.booked[mid]~=nil and d.recon_booked[mid]==nil,'the lead was not booked as a front',d.booked)
      -- The turrets the base has seen, as the gap leg's command reads them.
      q.seen_turrets={}
      for _,t in ipairs(bases.book(s,q.nest).defenses) do
        q.seen_turrets[#q.seen_turrets+1]={name=t.name,position={x=t.position.x,y=t.position.y},reach=t.reach}
      end
      check(#q.seen_turrets>0,'the base has seen no turret of the line')
      q.op,q.mid,q.size,q.mustered,q.stage=op,mid,op.cost,op.large_lead==true,'gap'
    end
  elseif q.stage=='gap' then
    local marching=follow(q)
    local op=q.op
    check(marching,'the lead ended on its way to the gap',q.leg.last)
    if op.field_notes.next_position then
      q.leg.ended=tick-q.start
      check(q.leg.commands>0,'the gap leg was never commanded to fight')
      check(q.picket and (q.picket_fired or 0)>0,'the unscouted turret never fired on the gap leg',q.picket_state)
      check(q.answered,'the group did not answer fire on the gap leg',q.picket_state)
      q.stage='goal'
      return
    end
    local g=op.group
    if not g.valid then return end
    local cmd=g.command
    if cmd and cmd.type==defines.command.attack_area then
      local clearance=math.huge
      for _,t in ipairs(q.seen_turrets) do clearance=math.min(clearance,outside_reach(cmd.destination,t)) end
      check(cmd.radius<=clearance,'the gap leg command reaches into seen turret reach',{radius=cmd.radius,clearance=clearance})
      check(cmd.distraction==defines.distraction.by_enemy,'the gap leg does not answer fire',{distraction=cmd.distraction})
      q.leg.commands=q.leg.commands+1
      q.leg.radius[tostring(cmd.radius)]=true
      q.leg.clearance=math.min(q.leg.clearance,clearance)
      q.leg.destination={x=cmd.destination.x-q.o.x,y=cmd.destination.y-q.o.y}
      -- The unscouted turret: 30 tiles ahead of the group on its way, five
      -- to the side, at least 50 tiles short of the gap, one magazine.
      local to=distance(g.position,cmd.destination)
      if not q.picket and to>=90 then
        local f=30/to
        local ux,uy=(cmd.destination.x-g.position.x)/to,(cmd.destination.y-g.position.y)/to
        local p={x=g.position.x+(cmd.destination.x-g.position.x)*f-uy*5,y=g.position.y+(cmd.destination.y-g.position.y)*f+ux*5}
        p=game.surfaces.nauvis.find_non_colliding_position('gun-turret',p,8,1)
        check(p,'no ground for the unscouted turret')
        q.picket=build(game.surfaces.nauvis,'gun-turret',p,'player')
        q.picket.insert{name='firearm-magazine',count=1}
        q.picket_state={placed=tick-q.start,at={x=p.x-q.o.x,y=p.y-q.o.y}}
      end
    end
    q.leg.states[tostring(g.state)]=true
    check(op.field_notes.stage=='out','the lead turned home on its way to the gap',q.leg.last)
    if op.command_point then
      q.leg.last={tick=tick-q.start,stage=op.field_notes.stage,state=g.state,command=cmd and cmd.type,walked=op.walk_completed,
        centre=distance(g.position,op.command_point),carrier=op.scout.valid and distance(op.scout.position,op.command_point) or nil,
        members=#g.members}
    end
    if q.picket then
      if q.picket.valid then
        local stack=q.picket.get_inventory(defines.inventory.turret_ammo)[1]
        local ammo=stack.valid_for_read and stack.ammo or 0
        local health=q.picket.health
        if ammo<10 and not q.picket_fired then q.picket_fired=tick-q.start end
        if health<q.picket.max_health then q.answered=q.answered or tick-q.start end
        q.picket_state.health,q.picket_state.ammo=health,ammo
      else
        q.answered=q.answered or tick-q.start
        q.picket_fired=q.picket_fired or tick-q.start
        q.picket_state.destroyed=q.picket_state.destroyed or tick-q.start
      end
    end
    for _,u in ipairs(g.members) do
      for i,t in ipairs(q.seen_turrets) do
        q.leg.closest[i]=math.min(q.leg.closest[i] or math.huge,outside_reach(u.position,t))
      end
    end
  elseif q.stage=='goal' then
    local marching=follow(q)
    local op=s.operations[q.mid]
    if op and op.objective==q.objective then q.stage='attack' q.adopted=tick-q.start return end
    check(marching,'the lead ended without handing over to an attack')
  elseif q.stage=='attack' then
    local status=counts()
    if kind_count(status,'paid_objective_hits','lead')>0 then
      local lost=0
      for _,row in pairs(status.by_kind.recon_lost or {}) do lost=lost+row end
      check(lost==0 and q.scout.valid,'a scout was lost',status.by_kind.recon_lost)
      local closest,near={},math.huge
      for i,t in ipairs(q.seen_turrets) do
        closest[#closest+1]={turret=t.name,x=t.position.x-q.o.x,y=t.position.y-q.o.y,outside_reach=q.leg.closest[i]}
        near=math.min(near,q.leg.closest[i] or math.huge)
      end
      check(near>0,'a member walked into seen turret reach on the gap leg',closest)
      local radii={}
      for r in pairs(q.leg.radius) do radii[#radii+1]=tonumber(r) end
      table.sort(radii)
      return pass{weak_point=q.weak_point,lead=q.lead,size=q.size,mustered=q.mustered,leg={commands=q.leg.commands,radius=radii,
        clearance=q.leg.clearance,destination=q.leg.destination,closest_member_outside_reach=near,ended=q.leg.ended,
        states=q.leg.states},picket=q.picket_state,picket_fired=q.picket_fired,answered=q.answered,adopted=q.adopted,
        hits=kind_count(status,'paid_objective_hits','lead'),seen_turrets=closest,ticks=tick-q.start}
    end
    check(s.operations[q.mid],'the adopted attack ended without a paid hit')
  end
end

-- 7. End to end with a fixture controller choosing the lead: muster,
-- departure, confirmation, paid objective hits > 0.
local end_to_end={}
function end_to_end.setup(tick)
  local o={x=-3824,y=-3856}
  local s=prepare(o,-64,-64,160,64)
  local nest,cluster=nest_with(s,o,3)
  local goals={}
  for i=0,2 do goals[#goals+1]=build(s,'solar-panel',at(o,90,-4+i*4)) end
  stock_scouts(nest,2)
  local d=director(40,3)
  d.maturity=100
  return {nest=nest,cluster=cluster,goals=goals,stage='recon',cells=line_plume(o,1,0,2,20,20,0)}
end
function end_to_end.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  d.credits=math.max(d.credits,40)
  plume(game.surfaces.nauvis,q.cells)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.stage=op,mid,'trip' end
  elseif q.stage=='trip' then
    if follow(q) then return end
    check(kind_count(counts(),'recon_returned','trail')==1,'the scout did not bring the sighting home',counts())
    q.stage='lead'
  elseif q.stage=='lead' then
    local wanted={}
    for _,g in ipairs(q.goals) do wanted[g.unit_number]=g end
    local id=pick('^lead:',function(id)
      local target=tonumber(id:match('^lead:%d+:(%d+):'))
      return target and wanted[target]
    end)
    if id then
      q.lead,q.goal,q.stage=id,wanted[tonumber(id:match('^lead:%d+:(%d+):'))],'lead-out'
    end
  elseif q.stage=='lead-out' then
    local op,mid=mission(q.lead)
    if op then
      check(d.booked[mid]~=nil and d.recon_booked[mid]==nil,'the lead was not booked as a front',d.booked)
      q.op,q.mid,q.size,q.mustered,q.stage=op,mid,op.cost,op.large_lead==true,'march'
    end
  elseif q.stage=='march' then
    local marching=follow(q)
    local op=s.operations[q.mid]
    if op and op.objective==q.goal then q.stage='attack' q.adopted=tick return end
    check(marching,'the lead ended without handing over to an attack')
  elseif q.stage=='attack' then
    local status=counts()
    if status.paid_objective_hits>0 then
      local funnel_rows={}
      for _,key in ipairs{'leads_offered','leads_chosen','leads_mustered','leads_departed','leads_confirmed'} do
        funnel_rows[key]=status[key]
        check(status[key]>=1,'the lead funnel skipped '..key,status)
      end
      check(q.mustered,'a lead at raid capacity did not muster first',{size=q.size})
      return pass{lead=q.lead,size=q.size,funnel=funnel_rows,hits=status.paid_objective_hits,ticks=tick-q.start}
    end
    check(s.operations[q.mid],'the adopted attack ended without a paid hit')
  end
end

-- 9. Stock starvation (ruling R64): no stocked scouts, and a controller that
-- takes every offered reconnaissance, as Liquid did in live play. The clutch
-- price stays reserved, so the minimum stock hatches within three income
-- periods, and the polluted nest then offers a trail.
local stock_starvation={}
local period=1800
function stock_starvation.setup(tick)
  local o={x=-5872,y=5840}
  local s=prepare(o,-64,-64,320,64)
  local nest,cluster=nest_with(s,o,0)
  director(12,0)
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
    check(stocked(q.nest)==0 and not (b and next(b.scout_jobs)),'scouts were stocked before the controller started',b)
    d.recon_credits=0
    q.minimum=budget.rules(map_rules.get()).scout_minimum
    q.stage='starve'
    return
  end
  if not q.stocked then
    local count,scouts=stocked(q.nest)
    if count>=q.minimum then q.stocked,q.hatched=tick-q.start,hatched_apart(q.nest,scouts) end
  end
  local p=menu()
  local trail=p and options(p,'^trail:'..q.nest.unit_number..':')[1]
  if trail then
    check(q.stocked,'a trail was offered before the minimum stock hatched')
    local status=counts()
    return pass{minimum=q.minimum,stocked_at=q.stocked,trail=trail,trail_at=tick-q.start,launches=q.launches,
      hatched_auto=status.scouts_hatched_auto,hatched=q.hatched,spawning_areas=spawning_areas(),scent=#d.scent,ticks=tick-q.start}
  end
  local id=pick('.',function(id) return kinds.is_recon(id:match('^[^:]+')) end)
  if id then q.launches[#q.launches+1]={id=id,tick=tick-q.start} end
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
  director(12,3)
  return {nest=nest,cluster=cluster,channel=channel,stage='hatch'}
end
function hatch_ground.update(q,tick)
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

-- 10. An assault (R77, R84, R93): the base's only sighting is a solar panel
-- under two gun turrets. The trail scout delivers it, and the base starts an
-- assault at that approach, hatches its nests' own units from the bank in
-- the nests' spawning areas, gathers and gets ready. A fixture controller
-- launches the assault's muster lead, and the assault follows the lead to
-- its end. No scout is lost.
local assault_run={}
function assault_run.setup(tick)
  local o={x=2864,y=2832}
  local s=prepare(o,-64,-64,160,64)
  local nest,cluster=nest_with(s,o,3)
  -- Just behind the guns: a scout sees them first and still sees the
  -- panel from outside their reach + 8.
  local target=build(s,'solar-panel',at(o,90,0))
  for _,dy in ipairs{-6,6} do
    build(s,'gun-turret',at(o,88,dy)).insert{name='firearm-magazine',count=50}
  end
  stock_scouts(nest,2)
  local d=director(40,3)
  d.maturity=100
  return {nest=nest,cluster=cluster,target=target,target_id=target.unit_number,stage='recon',
    cells=line_plume(o,1,0,2,20,20,0),hatched={},seen_units={}}
end
-- The base's assault and its queued eggs.
local function base_assault(s,nest)
  local base=bases.of(s,nest)
  local root=storage.fed_assaults
  local eggs=0
  for _,j in pairs(storage.fed_brood.assault_jobs or {}) do
    if base and j.assault==base.id then eggs=eggs+j.remaining end
  end
  return base and root and root.bases[base.id],eggs,base
end
-- Units the base's assault clutches hatched: brood stock of the base that
-- is no scout, each within its nest's spawning area (R88).
local function new_hatchlings(q,base,tick)
  for id,record in pairs(storage.fed_brood.stock) do
    local u=record.unit
    if not q.seen_units[id] and u.valid and record.base==base.id and not units.is_scout(u.name) then
      q.seen_units[id]=true
      local home=record.home
      local outer=home.prototype.radius+math.max(1,home.prototype.spawning_radius)
      local d=distance(u.position,home.position)
      check(d<=outer+1/128,'an assault unit hatched outside its nest\'s spawning area',{distance=d,outer=outer})
      q.hatched[#q.hatched+1]={tick=tick-q.start,name=u.name,distance=d,outer=outer}
    end
  end
end
function assault_run.update(q,tick)
  local s=engagements.state()
  plume(game.surfaces.nauvis,q.cells)
  local a,eggs,base=base_assault(s,q.nest)
  if q.stage=='recon' then
    local id=pick('^trail:'..q.nest.unit_number..':')
    if id then q.trail,q.stage=id,'out' end
  elseif q.stage=='out' then
    local op,mid=mission(q.trail)
    if op then q.op,q.mid,q.scout,q.stage=op,mid,op.scout,'trip' end
  elseif q.stage=='trip' then
    if follow(q) then return end
    check(kind_count(counts(),'recon_returned','trail')==1 and q.scout.valid,'the trail scout did not return home',counts())
    local book=bases.book(s,q.nest)
    local c=card(book,q.target_id)
    check(c and c.delivered and (c.guns or 0)>=1,'the defended sighting was not delivered',book.cards)
    q.card,q.stage={seen=c.seen-q.start,delivered=c.delivered-q.start,guns=c.guns},'start'
  elseif q.stage=='start' then
    check(tick-q.start-q.card.delivered<=1800,'no assault started on the defended sighting',counts())
    if not a then return end
    check(a.card==q.target_id,'the assault aims at another card',{card=a.card,target=a.target_name})
    q.started,q.stage={tick=a.started-q.start,exposure=a.exposure,floor=a.floor},'gather'
  elseif q.stage=='gather' then
    check(a,'the assault ended before it was ready',storage.fed_assaults.log)
    new_hatchlings(q,base,tick)
    q.eggs=math.max(q.eggs or 0,eggs)
    if a.state=='ready' then
      check(#q.hatched>0 and q.eggs>0,'the assault hatched no units from the bank',{eggs=q.eggs,hatched=#q.hatched})
      q.ready={tick=a.ready-q.start,count=a.count,goal=a.goal,floor=a.floor,gathered=a.ready-a.started,
        min_gathering=game.map_settings.unit_group.min_group_gathering_time}
      q.stage='lead'
    end
  elseif q.stage=='lead' then
    check(a and a.state=='ready','the ready assault ended before its lead launched',a and a.state)
    local target=q.target_id
    local id=pick('^lead:',function(id) return tonumber(id:match('^lead:%d+:(%d+):'))==target end)
    if id then q.lead,q.stage=id,'launch' end
  elseif q.stage=='launch' then
    local op,mid=mission(q.lead)
    check(op or (a and a.state=='ready'),'the chosen assault lead did not launch',a and a.state)
    if op then
      check(a and a.state=='launched' and a.op==mid,'the launched lead is not the assault\'s',a and a.state)
      q.launched={tick=tick-q.start,size=a.size,mustered=op.large_lead==true}
      q.stage='march'
    end
  elseif q.stage=='march' then
    if a then return end
    local row
    for _,r in ipairs(storage.fed_assaults.log) do
      if r.base==base.id and r.ended and r.card==q.target_id then row=r end
    end
    check(row and row.outcome~='cancelled','the launched assault did not end in a fight',row)
    local status=counts()
    check(status.assaults_started==1 and status.assaults_ready==1 and status.assaults_launched==1 and status.assaults_ended==1,
      'the funnel did not count one assault through its end',status)
    local lost=0
    for _,n in pairs(status.by_kind.recon_lost or {}) do lost=lost+n end
    check(lost==0 and q.scout.valid,'a scout was lost',status.by_kind.recon_lost)
    pass{card=q.card,started=q.started,eggs=q.eggs,hatched=q.hatched,ready=q.ready,lead=q.lead,launched=q.launched,
      ended={tick=row.ended-q.start,outcome=row.outcome,size=row.size,hits=row.hits,damage=row.damage,survivors=row.survivors},
      target_destroyed=not q.target.valid,paid_objective_hits=status.paid_objective_hits,ticks=tick-q.start}
  end
end

-- 8. A 0.11 save with an in-flight scout and booked fronts loads and continues.
-- Phase save-011-old runs on the 0.11 game package and writes the checkpoint.
local save_old={}
function save_old.setup(tick)
  local o={x=4880,y=-4848}
  local s=prepare(o,-80,-80,80,80)
  local nest,cluster=nest_with(s,o,0)
  local goal=build(s,'rocket-silo',at(o,26,0))
  director(3)
  return {nest=nest,cluster=cluster,goal=goal,stage='raid'}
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
      storage.qa_save={mission=mid,raid=q.raid_id,nest=q.nest.unit_number,booked=table_size(d.booked),tick=tick}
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
  check(s.operations[saved.raid],'the booked raid did not survive the load')
  return {saved=saved,stage='moved',op=op,mid=saved.mission,scout=op.scout}
end
function save_new.update(q,tick)
  local s=engagements.state()
  local d=storage.fed_director
  local raid=q.saved.raid
  if q.stage=='moved' then
    if tick-q.start<30 then return end
    follow(q)
    check(d.recon_booked[q.mid] and not d.booked[q.mid],'the scout booking did not move to the recon ledger',
      {fronts=d.booked,recon=d.recon_booked})
    if s.operations[raid] then check(d.booked[raid],'the raid lost its front booking',d.booked) end
    q.stage='trip'
  elseif q.stage=='trip' then
    if follow(q) then
      check(d.recon_booked[q.mid],'the in-flight scout lost its recon booking')
      return
    end
    local status=counts()
    check(kind_count(status,'recon_returned','scout')==1,'the migrated scout did not return home',status)
    check(d.recon_booked[q.mid]==nil and d.booked[q.mid]==nil,'the finished scout left a stuck booking',{d.booked,d.recon_booked})
    if not s.operations[raid] then check(d.booked[raid]==nil,'the finished raid left a stuck booking',d.booked) end
    check(q.scout.valid,'the migrated carrier died at home')
    pass{mission=q.saved.mission,raid=raid,raid_live=s.operations[raid]~=nil,cards_delivered=status.cards_delivered,ticks=tick-q.start}
  end
end

-- The whole run: a walled factory with boilers (without a polluter the engine's
-- attack groups never start) between two enemy bases, for 60,000 ticks. Nobody
-- answers the wave layer's questions, so every wave goes by its defaults.
-- Reconnaissance has no default: 'whole-run' takes the first one the menu
-- offers, and 'host-off' runs without a host, so without scouts.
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
        -- One infinity pipe gives the water, the other takes the steam.
        for _,pipe in ipairs{{2,.5,'water',1,'at-least'},{0,-1.5,'steam',0,'exactly'}} do
          local place=at(p,pipe[1],pipe[2])
          local old=s.find_entity('infinity-pipe',place)
          if old then old.destroy() end
          build(s,'infinity-pipe',place).set_infinity_pipe_filter{name=pipe[3],percentage=pipe[4],mode=pipe[5]}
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
  local q={factory=o,plan=factory_plan(),built={},waves={},cells={}}
  rebuild(q)
  for i,p in ipairs{at(o,-224,0),at(o,0,-224)} do
    nest_with(s,p,5)
    for _,cell in ipairs(line_plume(p,i==1 and 1 or 0,i==2 and 1 or 0,7,8,8,1)) do q.cells[#q.cells+1]=cell end
  end
  director(0)
  return q
end

-- What the living waves have done so far, by wave.
local function watch_waves(q)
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
  local seen={waves=0,staged=0,dispatched=0,reached=0,fought=0}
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
  if q.variant=='whole-run' then pick('^%a+:',function(id) return kinds.is_recon(id:match('^%a+')) end) end
  if (tick-q.start)%SAMPLE==0 then note('sample',summary(q)) end
  if tick-q.start<RUN then return end
  local result=summary(q)
  note('waves',q.waves)
  local seen,f=result.seen,result.funnel
  check(f.waves_adopted>0 and seen.staged>0 and f.waves_dispatched>0,'no wave was adopted, staged and dispatched',result)
  check(seen.reached>0 and seen.fought>0 and next(result.losses),'no wave reached and damaged the factory',result)
  check(f.clutches_bought>0 and f.clutch_waves>0,'no clutch was bought and hatched',result)
  if q.variant=='whole-run' then check(f.recon_returned>0 and f.cards_delivered>0,'no scout came home with a report',result) end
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
  local p=storage.fed_link.pending['operation:front']
  note('trace',{stage=q.stage,tick=game.tick,missions=trips,fronts=d.booked,recon=d.recon_booked,credits=d.credits,
    recon_credits=d.recon_credits,menu=p and options(p,'.') or nil,funnel=funnel and funnel.status() or nil})
end

local variants={
  ['recon-slot']={recon_slot,3000},
  ['spawner-return']={spawner_return,6000},
  ['two-sightings']={two_sightings,9000},
  ['trail-250']={trail_250,12000},
  ['blocked-path']={blocked_path,8000},
  ['lost-routes']={lost_routes,24000},
  ['perimeter-gap']={perimeter_gap,16000},
  ['gap-raid']={gap_raid,30000},
  ['trail-home']={trail_home,16000},
  ['end-to-end']={end_to_end,16000},
  ['stock-starvation']={stock_starvation,16000},
  ['hatch-ground']={hatch_ground,8000},
  ['assault']={assault_run,24000},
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
    if not ready then
      check(tick-q.start<4000,'the fixture spawners did not spawn their defenders')
      return
    end
    q.populating,q.start=false,tick
    director(storage.fed_director.credits,storage.fed_director.recon_credits)
    note('populated',{tick=tick})
  end
  if (tick-q.start)%(q.populating==false and tick-q.start<900 and 60 or 600)==0 then trace(q) end
  row[1].update(q,tick)
  check(tick-q.start<row[2],'timed out in stage '..tostring(q.stage))
end)

-- DBG-BEGIN
do
  local o_seen=require('field.seen_turret')
  local o_order,o_targets=require('campaign.target_order'),require('campaign.wave_targets')
  local names={} for k,v in pairs(defines.group_state) do names[v]=k end
  local cmds={} for k,v in pairs(defines.command) do cmds[v]=k end
  local res={} for k,v in pairs(defines.behavior_result) do res[v]=k end
  local function records() return storage.fed_waves and storage.fed_waves.records or {} end
  local function describe(w)
    local g=w.group
    local t=w.phase..' step '..tostring(w.step)..'/'..#(w.steps or {})..' slots '..w.slots..' members '..table_size(w.members)
    local st=w.steps and w.steps[w.step]
    if st then t=t..' '..st.type..(st.destination and (' to '..math.floor(st.destination.x)..','..math.floor(st.destination.y)) or '') end
    if g.valid then t=t..' | '..names[g.state]..' at '..math.floor(g.position.x)..','..math.floor(g.position.y)..' cmd '..(g.command and cmds[g.command.type] or 'none')..' n '..#g.members
      if st and st.destination then local m,c=1e9,0 for _,u in pairs(g.members) do local a=math.sqrt((u.position.x-st.destination.x)^2+(u.position.y-st.destination.y)^2) if a<m then m=a end end t=t..' front '..math.floor(m)..' centre '..math.floor(math.sqrt((g.position.x-st.destination.x)^2+(g.position.y-st.destination.y)^2)) end
    else t=t..' | INVALID' end
    return t
  end
  local function wrap(event,f)
    local id=defines.events[event]
    local product,filters=script.get_event_handler(id),script.get_event_filter(id)
    script.on_event(id,function(e) f(e,'before') product(e) f(e,'after') end,filters)
  end
  wrap('on_unit_group_finished_gathering',function(e,w) if w=='before' then log('DBG gathered '..e.group.unique_id..' n '..#e.group.members..' script '..tostring(e.group.is_script_driven)..' state '..names[e.group.state]..' cmd '..(e.group.command and cmds[e.group.command.type] or 'none')) else local r=records()[e.group.unique_id] log('DBG   -> '..(r and describe(r) or 'not adopted')) end end)
  wrap('on_ai_command_completed',function(e,w) local r=records()[e.unit_number] if r and w=='after' and r.phase=='staging' and not r.dbg_staged then
    r.dbg_staged=true
    local rows={}
    for _,d in ipairs(o_order.seen(storage.fed_combat,r)) do rows[#rows+1]=math.floor(d.position.x)..','..math.floor(d.position.y)..'r'..math.floor(d.reach) end
    local book=o_targets.seen(storage.fed_combat,r.base)
    log('DBG STAGE '..game.tick..' wave '..e.unit_number..' goal '..serpent.line(r.target.goal)..' at '..serpent.line(r.staging)..' book '..#book..' own '..#(r.notes.defenses or {})..' seen '..table.concat(rows,' '))
  end
  if r then log('DBG t'..game.tick..' completed '..w..' '..e.unit_number..' '..res[e.result]..' '..tostring(e.was_distracted)..': '..describe(r)) end end)
  wrap('on_object_destroyed',function(e,w) if w=='before' then local s=storage.fed_waves local id=s and s.registrations[e.registration_number] if id then log('DBG t'..game.tick..' destroyed '..id..' '..(s.records[id] and describe(s.records[id]) or 'no record')) end end end)

  local repair=o_order.repair
  o_order.repair=function(list,e,before,ticks)
    local class,rate=repair(list,e,before,ticks)
    log('DBG t'..game.tick..' ABORT '..e.name..' '..e.position.x..','..e.position.y..' health '..e.health..' before '..before..' ticks '..ticks..' class '..tostring(class)..' rate '..tostring(rate))
    return class,rate
  end
  script.on_nth_tick(30,function(e)
    for id,r in pairs(records()) do
      local f=r.focus
      if f and r.group.valid then
        local t=o_seen.find(f.id,f)
        if t then
          local near,n5,ranged=1e9,0,0
          for _,u in pairs(r.group.members) do
            local d=math.sqrt((u.position.x-t.position.x)^2+(u.position.y-t.position.y)^2)
            if d<near then near=d end
            if d<5 then n5=n5+1 end
            if d<16 then ranged=ranged+1 end
          end
          local w=r.group.surface.count_entities_filtered{type={'wall','gate'},force='player'}
          log('DBG t'..e.tick..' FOCUS '..id..' '..math.floor(t.position.x)..','..math.floor(t.position.y)..' health '..math.floor(t.health)..' since '..tostring(f.tick)..' '..names[r.group.state]..' near '..math.floor(near)..' n5 '..n5..' n16 '..ranged..' walls '..w..' n '..#r.group.members..' grouppos '..math.floor(r.group.position.x)..','..math.floor(r.group.position.y))
        end
      end
    end
  end)
  script.on_nth_tick(7,function(e)
    if e.tick%5==0 then
      for id,r in pairs(records()) do if e.tick%1050==0 then log('DBG t'..e.tick..' wave '..id..' '..describe(r)) end end
    end
    if e.tick%2100==0 then
      local by={}
      for _,u in pairs(game.surfaces.nauvis.find_entities_filtered{force='enemy',type='unit'}) do
        local g=u.commandable.parent_group
        local k=g and (names[g.state]..(g.is_script_driven and '*' or '')) or 'free'
        by[k]=(by[k] or 0)+1
      end
      log('DBG t'..e.tick..' units '..serpent.line(by))
    end
  end)
end
-- DBG-END
