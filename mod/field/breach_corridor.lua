local contacts=require('field.contact_map')
local weapons=require('compat.weapons')
local purpose=require('field.target_purpose')
local groups=require('field.recruitment')
local bridge=require('inference.map_session')
local approaches=require('field.facility_approaches')
local arrival=require('field.arrival')
local corridor={}

local function distance(a,b)
  return (a.x-b.x)^2+(a.y-b.y)^2
end

local function sight(u)
  return math.min(36,u.prototype.vision_distance or 30)
end

local function visible(u,p)
  return distance(u.position,p)<=sight(u)^2
end

local function counts(s,key)
  local c=s.corridors.counts
  c[key]=(c[key] or 0)+1
end

local function paid(op,u)
  return u and u.valid and (u.health or 0)>0 and op.recruits and op.recruits[u.unit_number]
    and u.commandable and u.commandable.parent_group==op.group
end

local function roster_owned(op)
  for _,part in ipairs{op,op.battle.reserve} do
    if not groups.owned(part) then return false end
    for _,member in ipairs(part.group.members) do
      if not op.recruits[member.unit_number] then return false end
    end
  end
  return true
end

local function depth(r,p)
  return (p[r.axis]-r.plane)*r.sign
end

local function crosses(r,a,b)
  local da,db=depth(r,a),depth(r,b)
  if da>0 or db<=0 then return false end
  local at=a[r.side]+(b[r.side]-a[r.side])*(-da)/(db-da)
  return at>r.low and at<r.high
end

local function snapshot(u,types,limit)
  local found=u.surface.find_entities_filtered{position=u.position,radius=sight(u),type=types,limit=limit}
  if #found==limit then return end
  local enemies={}
  for _,e in ipairs(found) do
    if visible(u,e.position) and contacts.hostile(u,e) then enemies[#enemies+1]=e end
  end
  return enemies
end

local turrets={'turret','ammo-turret','electric-turret','fluid-turret','artillery-turret'}
local function coverage(guns,p)
  local n=0
  for _,gun in ipairs(guns) do
    if weapons.covers(gun,p) then
      n=n+1
      if n>=2 then break end
    end
  end
  return n
end

local function crossfire(guns,p)
  return coverage(guns,p)>=2
end

local function candidate(u,s,battle,tick,other_than,lead_route,wanted)
  local walls=snapshot(u,{'wall','gate'},49)
  if not walls then counts(s,'partial') return end
  if #walls<2 then return end
  local guns=snapshot(u,turrets,17)
  local facilities=snapshot(u,weapons.facilities,25)
  if not guns or not facilities then counts(s,'partial') return end
  for _,e in ipairs(contacts.infrastructure(u,sight(u))) do
    if e.valid and e.unit_number and e.prototype.is_building and visible(u,e.position)
      and contacts.hostile(u,e) and e.type~='unit-spawner' and not weapons.carrier(e.type) then
      facilities[#facilities+1]=e
    end
  end
  if #facilities==0 then return end
  local ranked={}
  for _,e in ipairs(facilities) do
    local rank,reason=purpose.observe(e,u)
    ranked[#ranked+1]={entity=e,rank=rank,reason=reason}
  end
  table.sort(ranked,function(a,b)
    return a.rank>b.rank or (a.rank==b.rank and a.entity.unit_number<b.entity.unit_number)
  end)
  local best,blocked
  -- Consecutive collinear wall ends delimit a local crossing. A lone wall or
  -- a target on the same side cannot establish an interior.
  for _,axis in ipairs{'x','y'} do
    local side=axis=='x' and 'y' or 'x'
    table.sort(walls,function(a,b)
      local x,y=a.position,b.position
      return x[axis]<y[axis] or (x[axis]==y[axis] and x[side]<y[side])
    end)
    for i=2,#walls do
      local a,b=walls[i-1],walls[i]
      local plane=a.position[axis]
      local low,high=a.bounding_box.right_bottom[side],b.bounding_box.left_top[side]
      local width=high-low
      local offset=plane-u.position[axis]
      if plane==b.position[axis] and a.force==b.force and width>=1 and width<=9 and math.abs(offset)>=1 then
        local gap={[axis]=plane,[side]=(low+high)/2}
        local sign=offset>0 and 1 or -1
        for _,row in ipairs(ranked) do
          local e=row.entity
          if best and best.rank>row.rank then break end
          local p=e.position
          local inside=sign*(p[axis]-plane)
          local key=a.unit_number..'/'..b.unit_number..'/'..e.unit_number
          local eligible=not other_than or (e==other_than.goal and key~=other_than.key and
            approaches.kind(lead_route,{key=key,axis=axis,side=side,sign=sign,plane=plane,
              low=low,high=high,gap=gap})==wanted)
          local rejected=false
          for _,old in ipairs(battle.rejected_openings or {}) do
            if not other_than and old.key==key and old.expires>=tick then rejected=true break end
          end
          if not rejected and eligible and
            e.force==a.force and inside>=5 and math.abs(p[side]-gap[side])<=inside+2 then
            battle.saw_factory=true
            -- Stage outside the machine's near face, inside current sight.
            local box=e.bounding_box
            local stage={[axis]=(sign>0 and box.left_top[axis] or box.right_bottom[axis])-sign*1.5,[side]=p[side]}
            if other_than then
              stage[side]=math.max(box.left_top[side]-2,math.min(box.right_bottom[side]+2,gap[side]))
            end
            local length=math.sqrt(distance(u.position,gap))+math.sqrt(distance(gap,stage))
            if visible(u,stage) and sign*(stage[axis]-plane)>=2 and length<=sight(u)+4 then
              local risk=math.max(coverage(guns,gap),coverage(guns,stage),coverage(guns,p))
              if risk>=2 then blocked=true
              elseif not best or row.rank>best.rank or (row.rank==best.rank and
                (risk<best.risk or (risk==best.risk and length<best.length))) then
                best={axis=axis,side=side,plane=plane,sign=sign,low=low,high=high,gap=gap,stage=stage,
                  a=a,b=b,goal=e,rank=row.rank,reason=row.reason,length=length,risk=risk,key=key}
              end
            end
          end
        end
      end
    end
  end
  if not best and blocked then counts(s,'crossfire') end
  return best
end

local function in_box(a,b,box)
  local lo,hi=0,1
  for _,axis in ipairs{'x','y'} do
    local step=b[axis]-a[axis]
    local first,last=box.left_top[axis],box.right_bottom[axis]
    if step==0 then
      if a[axis]<first or a[axis]>last then return false end
    else
      local enter,leave=(first-a[axis])/step,(last-a[axis])/step
      lo,hi=math.max(lo,math.min(enter,leave)),math.min(hi,math.max(enter,leave))
      if lo>hi then return false end
    end
  end
  return true
end

local function current(r,u)
  if not r.goal.valid or r.goal.surface~=u.surface or not visible(u,r.goal.position)
    or not contacts.hostile(u,r.goal) or not r.a.valid or not r.b.valid or not visible(u,r.a.position)
    or not visible(u,r.b.position) or not visible(u,r.gap) or not visible(u,r.stage)
    or r.a.force~=r.goal.force or r.b.force~=r.goal.force then return 'stale' end
  -- Capped scan restricted to the witnessed aperture. Any replacement
  -- wall invalidates the recorded opening, even if another route exists.
  local lo={[r.axis]=r.plane-.35,[r.side]=r.low+.05}
  local hi={[r.axis]=r.plane+.35,[r.side]=r.high-.05}
  local builds=u.surface.find_entities_filtered{area={lo,hi},type={'wall','gate'},limit=3}
  for _,e in ipairs(builds) do
    if e~=r.a and e~=r.b then return 'geometry' end
  end
  local guns=snapshot(u,turrets,17)
  if not guns then return 'partial' end
  if crossfire(guns,r.gap) or crossfire(guns,r.stage) or crossfire(guns,r.goal.position) then return 'crossfire' end
  if r.path then
    local obstacles=u.surface.find_entities_filtered{position=u.position,radius=sight(u),type={'wall','gate','cliff'},limit=49}
    if #obstacles==49 then return 'partial' end
    local a=r.start
    for _,p in ipairs(r.path) do
      -- Only the route still ahead matters as the scout crosses.
      if depth(r,p)>=depth(r,u.position)-1 then
        if not visible(u,p) then return 'stale' end
        if crossfire(guns,p) then return 'crossfire' end
        for _,e in ipairs(obstacles) do
          if visible(u,e.position) and in_box(a,p,e.bounding_box) then return 'geometry' end
        end
      end
      a=p
    end
  end
  return nil,guns
end

local function validated(r,path,guns)
  if not path or #path==0 or #path>64 then return end
  local a=r.start
  local crossed=depth(r,a)>0
  local length=0
  local samples={}
  for _,node in ipairs(path) do
    local p=node.position
    -- Checking endpoints of every segment suffices for a convex vision disk.
    if node.needs_destroy_to_reach or distance(r.observer or r.start,p)>r.radius^2 or
      (depth(r,a)>0 and depth(r,p)<=0) then return end
    if depth(r,a)<=0 and depth(r,p)>0 then
      if not crosses(r,a,p) then return end
      crossed=true
    end
    local span=math.sqrt(distance(a,p))
    length=length+span
    if length>r.length+6 then return end
    local n=math.max(1,math.ceil(span/2))
    for i=1,n do
      local q={x=a.x+(p.x-a.x)*i/n,y=a.y+(p.y-a.y)*i/n}
      if crossfire(guns,q) then return end
      samples[#samples+1]=q
    end
    a=p
  end
  if crossed and distance(a,r.stage)<=2^2 then return samples end
end

function corridor.path_finished(event)
  local s=storage.fed_combat
  local state=s and s.corridors
  local pending=state and state.pending[event.id]
  if not pending then return end
  state.pending[event.id]=nil
  local op=s.operations[pending.id]
  local main=op and op.battle and op.battle.corridor
  local r=main
  if pending.alternative then r=main and main.alternative end
  if not r or r.request~=event.id then counts(s,'stale') return end
  r.request=nil
  local leg=r.next_leg or r
  local failed
  if not roster_owned(op) or not paid(op,r.witness) then failed='ownership'
  elseif event.tick>pending.expires then failed='stale'
  elseif event.try_again_later then failed='busy'
  else
    local why,guns=current(leg,r.witness)
    if why then failed=why
    else
      leg.path=validated(leg,event.path,guns)
      if not leg.path then failed='geometry' end
    end
  end
  if failed then
    if pending.alternative then
      main.alternative=nil
      counts(s,failed)
      return
    end
    if failed=='geometry' and r.key then
      local blocked=op.battle.rejected_openings or {}
      if #blocked>=4 then table.remove(blocked,1) end
      blocked[#blocked+1]={key=r.key,expires=event.tick+270}
      op.battle.rejected_openings=blocked
    end
    if r.committed then r.failed=failed else counts(s,failed) op.battle.corridor=nil end
  elseif r.tail and r.next_leg then
    for _,p in ipairs(leg.path) do r.path[#r.path+1]=p end
    r.follow_stage=r.tail
    r.tail,r.next_leg,r.expires=nil,nil,event.tick+240
  elseif r.next_leg then
    r.stage,r.path,r.start,r.leg,r.next_leg=leg.stage,leg.path,leg.start,(r.leg or 1)+1,nil
  else r.expires=event.tick+240 end
end

local function room(s,tick)
  local c=s.corridors
  local active=0
  -- A timed-out answer still occupies its native slot until Factorio sends
  -- the completion event. An overloaded pathfinder cannot accumulate jobs.
  for _ in pairs(c.pending) do active=active+1 end
  if tick-c.window>=60 then c.window,c.issued=tick,0 end
  if active>=2 or c.issued>=4 then counts(s,'busy') return false end
  return true
end

local function request(s,op,u,r,leg,tick,alternative)
  local proto=prototypes.entity[r.body]
  if not proto then r.failed='stale' return end
  leg.start,leg.radius=leg.start or u.position,sight(u)
  r.request=u.surface.request_path{bounding_box=r.box,collision_mask=proto.collision_mask,
    start=leg.start,goal=leg.stage,radius=.7,force=u.force,entity_to_ignore=u,can_open_gates=false,
    pathfind_flags={cache=false,allow_paths_through_own_entities=true,low_priority=true}}
  local c=s.corridors
  c.pending[r.request]={id=op.id,expires=tick+90,alternative=alternative}
  c.issued=c.issued+1
  counts(s,'requested')
end

local function probe(s,op,u,tick)
  local b=op.battle
  if tick<(b.corridor_scan or 0) or not paid(op,u) then return end
  b.corridor_scan=tick+90
  s.corridors=s.corridors or {pending={},counts={},window=tick,issued=0}
  if not room(s,tick) then return end
  local r=candidate(u,s,b,tick)
  if not r or depth(r,op.origin)>0 then return end
  -- Cover the union of paid animals' footprints, including rectangular
  -- modded units. One request cannot certify two different collision masks.
  local mask=u.prototype.collision_mask
  local box=u.prototype.collision_box
  local footprint={left_top={x=box.left_top.x,y=box.left_top.y},right_bottom={x=box.right_bottom.x,y=box.right_bottom.y}}
  for _,part in ipairs{op,b.reserve} do
    if not groups.owned(part) then return end
    for _,member in ipairs(part.group.members) do
      if not op.recruits[member.unit_number] then return end
      local proto=member.prototype
      local other=proto.collision_mask
      for key,value in pairs(mask) do if key~='layers' and other[key]~=value then return end end
      for key,value in pairs(other) do if key~='layers' and mask[key]~=value then return end end
      for name in pairs(mask.layers) do if not other.layers[name] then return end end
      for name in pairs(other.layers) do if not mask.layers[name] then return end end
      local bounds=proto.collision_box
      for _,axis in ipairs{'x','y'} do
        footprint.left_top[axis]=math.min(footprint.left_top[axis],bounds.left_top[axis])
        footprint.right_bottom[axis]=math.max(footprint.right_bottom[axis],bounds.right_bottom[axis])
      end
    end
  end
  r.witness,r.body,r.box,r.expires=u,u.name,footprint,tick+90
  op.paid_only=true
  if b.reserve then b.reserve.paid_only,b.reserve.recruits=true,op.recruits end
  request(s,op,u,r,r,tick)
  b.corridor=r
end

local function booked(op)
  local bank=storage.fed_director
  return bank and bank.booked and bank.booked[op.id]
end

local function lead_for(s,op,r,u,tick)
  local first
  for id,other in pairs(s.operations) do
    local route=other.battle and other.battle.corridor
    if id~=op.id and booked(other) and route and route.committed and not route.failed and tick<=route.expires and
      route.goal==r.goal and other.group.valid and roster_owned(other) and paid(other,other.scout) and
      other.scout.surface==u.surface and visible(u,other.scout.position) and visible(u,route.gap) and
      not other.battle.recall and not current(route,other.scout) and (not first or id<first.id) then first=other end
  end
  return first
end

local function authorized(s,op,r,u,tick,check_only)
  if not booked(op) then return false end
  local lead=lead_for(s,op,r,u,tick)
  if not lead then return not r.asked and not r.lead end
  local keep=op.battle.keep_opening
  if keep and keep.lead==lead.id and keep.goal==r.goal.unit_number and tick<=keep.expires then return false end
  if r.lead and r.lead~=lead.id then return false end
  if not r.coordinate then return false end
  if r.approved then return r.key==r.approved_key or (not r.approved_key and distance(lead.battle.corridor.gap,r.gap)<1) end
  if check_only then return false end
  local key='opening:'..op.id
  local primary=approaches.kind(lead.battle.corridor,r)
  if not primary then return false end
  r.lead=lead.id
  if not r.checked_alternative then
    if not room(s,tick) then return false end
    local other=candidate(u,s,op.battle,tick,r,lead.battle.corridor,primary=='split' and 'reinforce' or 'split')
    r.checked_alternative=true
    if other and depth(other,op.origin)<=0 then
      other.witness,other.body,other.box,other.expires=u,r.body,r.box,tick+90
      -- A shortest path to the machine may always use the first opening.
      -- Ask the engine for both legs through the actual second aperture.
      other.tail=other.stage
      other.stage={[other.axis]=other.plane+other.sign*math.min(1.5,depth(other,other.tail)-1),
        [other.side]=other.gap[other.side]}
      if not visible(u,other.stage) then return false end
      r.alternative=other
      request(s,op,u,other,other,tick,true)
    end
  end
  local other=r.alternative
  if other and other.request and tick<=other.expires then return false end
  if other and tick<=other.expires and other.path and other.tail and not other.request then
    if not room(s,tick) then return false end
    local leg={axis=other.axis,side=other.side,plane=other.plane,sign=other.sign,low=other.low,high=other.high,
      gap=other.gap,a=other.a,b=other.b,goal=other.goal,stage=other.tail,start=other.stage,
      observer=u.position,length=math.sqrt(distance(other.stage,other.tail))}
    other.next_leg=leg
    request(s,op,u,other,leg,tick,true)
    return false
  end
  if other and (not other.path or tick>other.expires or not paid(op,other.witness) or current(other,u)) then
    r.alternative,other=nil,nil
  end
  local alternate=other and approaches.kind(lead.battle.corridor,other)
  if not alternate then other=nil end
  if r.asked then
    local answer,generation=bridge.take('operation',key,tick)
    if generation==op.generation and (answer==primary or (alternate and answer==alternate) or answer=='keep') then
      bridge.applied('operation')
      if answer=='keep' then
        op.battle.keep_opening={lead=lead.id,goal=r.goal.unit_number,expires=tick+600}
      else
        local selected=answer==primary and r or other
        selected.approved,selected.lead,selected.approved_key=true,lead.id,selected.key
        selected.formation,selected.alternative=answer,nil
        op.battle.corridor=selected
        return selected==r
      end
    end
  else
    local prompt,choices=approaches.menu(op,lead,r,other)
    if bridge.request('operation',key,op.generation,tick,120,prompt,choices,op.sector) then
      r.asked=tick
    end
  end
  return r.approved
end

local function abandon(s,op,why)
  counts(s,why)
  local b=op.battle
  bridge.cancel('operation','opening:'..op.id)
  b.corridor=nil
  if b.crossing_used then
    b.recall=true
    -- Without a living nest the recall ends as a failed return.
    if not contacts.is_nest(op.nest) then return nil,true end
    -- The retreat it returns is timed from where the group stands.
    b.return_by=nil
    return {phase='retreat',id='retreat',point=arrival.home(op),label='Return after losing the factory approach'},true
  end
end

function corridor.wall_lost(op,shooter,wall,tick)
  if (wall.type=='wall' or wall.type=='gate') and paid(op,shooter) and visible(shooter,wall.position) then
    op.battle.wall_loss={witness=shooter,position=wall.position,expires=tick+240}
    local r=op.battle.corridor
    if r and not r.committed then op.battle.corridor=nil end
    op.battle.corridor_scan=nil
  end
end

function corridor.option(op,u,tick,rules)
  local s=storage and storage.fed_combat
  local b=op.battle
  if not s or not u.surface.request_path or op.kind~='objective' or not op.recruits then return end
  local r=b.corridor
  if not (rules.reserve or rules.alternate_route) or b.stagger or b.rescue_all then
    if r then return abandon(s,op,'stale') end
    return
  end
  if r and r.committed and not booked(op) then
    b.finished='paid booking ended'
    return nil,true
  end
  if not r and not b.crossing_used and (not op.phase or op.phase=='objective' or op.phase=='detour' or
    (op.phase=='gap_check' and b.wall_loss and tick<=b.wall_loss.expires) or
    (b.breached and (op.phase=='gap_watch' or op.phase=='breach') and not b.wall.valid)) then
    probe(s,op,u,tick)
    r=b.corridor
  end
  if not r then return end
  r.coordinate=(rules.front_limit or 1)>=2
  if r.failed then return abandon(s,op,r.failed) end
  if tick>r.expires then return abandon(s,op,'stale') end
  if not r.path then return end
  if not paid(op,u) or not paid(op,r.witness) or not roster_owned(op) then return abandon(s,op,'ownership') end
  if r.committed and (op.hits or 0)>0 and op.lethal_hit then
    b.finished='interior objective destroyed'
    return nil,true
  end
  local why=current(r,u)
  if why then return abandon(s,op,why) end
  if r.committed then
    if (op.deaths or 0)-r.initial_losses>=math.max(2,math.ceil(op.cost/2)) then return abandon(s,op,'attrition') end
    local present,crossed=0,0
    for _,member in ipairs(op.group.members) do
      if paid(op,member) then
        present=present+1
        local id,p=member.unit_number,member.position
        if r.last[id] and depth(r,r.last[id])<=0 and depth(r,p)>0 then
          if not crosses(r,r.last[id],p) then return abandon(s,op,'geometry') end
          r.crossed[id]=true
        end
        r.last[id]=p
        if r.crossed[id] and depth(r,p)>1 then crossed=crossed+1 end
      end
    end
    if r.inside or (crossed>=math.max(1,math.ceil(present/2)) and depth(r,u.position)>1) then
      if not r.inside then counts(s,'crossed') end
      r.inside=true
      return {phase='interior_attack',id='interior/'..r.goal.unit_number,entity=r.goal,label='Strike the observed interior '..r.goal.name},true
    end
    -- The engine may declare the virtual formation finished well before
    -- the actual animals cross. Validate one longer leg from the witness's
    -- new position, still on the same paid mission and within sight.
    local turn=r.follow_stage and not r.leg
    local extend=not op.group.command or (turn and distance(u.position,r.gap)<=5^2)
    if extend and (not r.leg or (r.follow_stage and r.leg==2)) and not r.request and room(s,tick) then
      local box=r.goal.bounding_box
      local flank=r.gap[r.side]<=r.goal.position[r.side] and box.left_top[r.side]-3 or box.right_bottom[r.side]+3
      local stage=turn and r.follow_stage or
        {[r.axis]=(r.sign>0 and box.right_bottom[r.axis] or box.left_top[r.axis])+r.sign*7,[r.side]=flank}
      if visible(u,stage) then
        local leg={axis=r.axis,side=r.side,plane=r.plane,sign=r.sign,low=r.low,high=r.high,gap=r.gap,
          a=r.a,b=r.b,goal=r.goal,stage=stage,length=math.sqrt(distance(u.position,stage))+4}
        r.next_leg=leg
        request(s,op,u,r,leg,tick)
      end
    end
  elseif depth(r,u.position)>0 or not authorized(s,op,r,u,tick) then return end
  return {phase='cross_opening',id='cross/'..r.goal.unit_number..'/'..r.a.unit_number..'/'..r.b.unit_number..'/'..(r.leg or 1),
    point=r.stage,entity=r.goal,label='Pass the witnessed opening to '..r.goal.name..(r.reason and ' ('..r.reason..')' or '')},r.committed
end

function corridor.select(op,choice,tick)
  local b=op.battle
  local r=b.corridor
  local s=storage.fed_combat
  if r and r.committed then return r.leg and r.leg>=2 and not r.failed end
  if not r or not r.path or tick>r.expires or not paid(op,op.scout) or not paid(op,r.witness)
    or not roster_owned(op) or current(r,op.scout) or
    choice.id~='cross/'..r.goal.unit_number..'/'..r.a.unit_number..'/'..r.b.unit_number..'/1' or
    not authorized(s,op,r,op.scout,tick,true) then return false end
  r.committed,r.expires,r.last,r.crossed,r.initial_losses=true,tick+900,{},{},op.deaths or 0
  for _,part in ipairs{op,b.reserve} do
    for _,member in ipairs(part.group.members) do r.last[member.unit_number]=member.position end
  end
  if r.lead then counts(s,r.formation=='split' and 'split' or 'reinforced') end
  b.crossing_used=true
  -- A second objective starts a distinct damage record. Neither the old
  -- composition trial nor an earlier kill can be credited to the factory.
  if op.objective_id~=r.goal.unit_number then
    op.trial,op.industry_before,op.learned_reached,op.terrain_note=nil,nil,nil,nil
    op.hits,op.damage,op.lethal_hit=0,0,nil
    b.repairs,b.repaired,b.last_health,b.last_progress=0,nil,nil,nil
    op.objective,op.objective_id,op.objective_name,op.destination=r.goal,r.goal.unit_number,r.goal.name,r.goal.position
  end
  return true
end

function corridor.hit(op,cause)
  local r=op.battle and op.battle.corridor
  if op.phase=='interior_attack' and r and r.inside and paid(op,cause) and r.crossed[cause.unit_number]
    and depth(r,cause.position)>0 then
    counts(storage.fed_combat,'hits')
    return true
  end
  return op.phase~='interior_attack'
end

function corridor.reconfigure(s)
  if not s or not s.corridors then return end
  s.corridors.pending={}
  for _,op in pairs(s.operations) do
    local b=op.battle
    if b then
      -- The recall's return window is timed from its first update.
      if b.corridor and b.corridor.committed then b.recall,b.return_by=true,nil end
      b.corridor,b.wall_loss,b.rejected_openings,b.corridor_scan,b.saw_factory=nil,nil,nil,nil,nil
    end
  end
end

return corridor
