-- External, private test observer. Original defenders, their ammunition, power,
-- research, targeting and all terrain stay under the native simulation.
local mass={}
local api='megabase-qa'
local function pos(p) return {x=p.x,y=p.y} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p,dx,dy,forward,side)
  return {x=p.x+forward*dx-side*dy,y=p.y+forward*dy+side*dx}
end

local function choose(s,count,rear)
  local guns=s.find_entities_filtered{type='electric-turret',force='player'}
  table.sort(guns,function(a,b)
    local da,db=dist(a.position,{x=0,y=0}),dist(b.position,{x=0,y=0})
    return da>db or (da==db and a.unit_number<b.unit_number)
  end)
  local sites={}
  for _,gun in ipairs(guns) do
    local separate=true
    for _,site in ipairs(sites) do if dist(site.target.position,gun.position)<256^2 then separate=false end end
    if separate and gun.active and gun.destructible and gun.health>0 and gun.energy>0 then
      local p=gun.position
      local a=math.atan2(p.y,p.x)
      for _,offset in ipairs{0,.45,-.45,.9,-.9} do
        local dx,dy=math.cos(a+offset),math.sin(a+offset)
        local q=s.find_non_colliding_position('biter-spawner',point(p,dx,dy,34,0),2,1)
        if q and dist(p,q)<=35^2 and dist(p,q)>=32^2 and
          s.count_entities_filtered{position=q,radius=24,force='player',limit=1}==0 and
          s.count_entities_filtered{position=point(q,dx,dy,26,0),radius=24,force='player',limit=1}==0 then
          local donor=s.find_non_colliding_position('spitter-spawner',point(q,dx,dy,10,9),3,1)
          local rally=rear and s.find_non_colliding_position('behemoth-biter',point(q,dx,dy,18,0),3,1)
          local land=true
          for step=3,32,3 do
            if s.get_tile(point(p,dx,dy,step,0)).collides_with('water_tile') then land=false break end
          end
          if land and donor and (not rear or rally) then
            sites[#sites+1]={target=gun,origin=q,donor=donor,dx=dx,dy=dy,rally=rally or nil}
            break
          end
        end
      end
      if #sites==count then return sites end
    end
  end
  error('Fewer than '..count..' separated powered perimeter defenses with accessible exterior staging')
end

local function place(s,site)
  local donors={}
  for i,p in ipairs{site.origin,site.donor} do
    donors[i]=assert(s.create_entity{name=i==1 and 'biter-spawner' or 'spitter-spawner',position=p,
      force='enemy',raise_built=true})
  end
  site.nest,site.donors=donors[1],donors
  local added=0
  for i=0,79 do
    local name=i%2==0 and 'behemoth-biter' or 'behemoth-spitter'
    local anchor=point(site.origin,site.dx,site.dy,(site.rally and 10 or 3)+math.floor(i/10)*1.35,(i%10-4.5)*1.65)
    local p=s.find_non_colliding_position(name,anchor,6,.5)
    if p and (dist(p,site.origin)<=19^2 or dist(p,site.donor)<=19^2) and
      s.create_entity{name=name,position=p,force='enemy'} then added=added+1 end
  end
  return added
end

local function ensure(s,cfg,tick)
  local rear=cfg.mass=='controlled' and cfg.rear_rally==true
  local sites=choose(s,cfg.fronts,rear)
  local report={mode=cfg.mass,requested_fronts=cfg.fronts,setup_tick=tick,status='ready',sites={},groups={},offers={},
    max_offered_animals=0,max_offered_fronts=0,max_group_size=0,peak_simultaneous_animals=0,peak_simultaneous_fronts=0,
    full_strength_ticks=0,all_fronts_active_ticks=0,credit_seed=60*cfg.fronts,
    assembly=rear and 'scripted exterior rear rally via production field orders' or 'native production muster',
    planner_setup=cfg.mass=='free' and 'stocked in scheduled draft tick; first census cursor at first staged nest; normal planner resumed immediately' or nil}
  local m={sites=sites,report=report,roster={},by_id={},original={},seen_offers={},placed=0}
  storage.mass_state=m
  for i,site in ipairs(sites) do
    site.first,site.last=i==1,i==#sites
    local goal=site.target
    report.sites[i]={target_id=goal.unit_number,target_name=goal.name,target_position=pos(goal.position),
      target_initial_hp=goal.health,target_initial_energy=goal.energy,staging=pos(site.origin),second_donor=pos(site.donor),
      rally_position=site.rally and pos(site.rally)}
    for _,e in ipairs(s.find_entities_filtered{position=goal.position,radius=96,force='player'}) do
      if e.unit_number and e.prototype.is_building then m.original[e.unit_number]=true end
    end
  end
  report.baseline_spent=remote.call(api,'seed',cfg.fronts)
  return m
end

local function stage(s,m,cfg,i,tick)
  local site,row=m.sites[i],m.report.sites[i]
  row.animals_added=place(s,site)
  row.nest_id,row.second_donor_id=site.nest.unit_number,site.donors[2].unit_number
  row.staged_tick=tick
  local admission=remote.call(api,'stage',site,cfg.mass,m.report.setup_tick+(cfg.fronts-1)*300+90)
  row.legal_capacity,row.controlled_group,row.booked=admission.capacity,admission.id,admission.paid
  row.production_assembly_point=admission.assembly_point
  row.cumulative_mobilizable,row.cumulative_fronts=admission.mobilizable,admission.parts
  m.next_tick=admission.next_tick
  m.placed=i
end

local function sample(m,tick)
  local r=m.report
  local state=remote.call(api,'sample')
  local groups,seen,n={}, {},0
  for _,op in ipairs(state.groups) do
    local row=m.by_id[op.id]
    if not row then
      for i,site in ipairs(r.sites) do
        if site.nest_id==op.nest or site.second_donor_id==op.nest or
          (op.objective and dist(op.objective.position,site.target_position)<=48^2) then
          row={id=op.id,site=i,nest_id=op.nest,target_id=op.goal,started=op.started,booked=op.paid,
            target_name=op.objective and op.objective.name,target_position=op.objective and pos(op.objective.position),
            target_first_hp=op.objective and op.objective.health,first_roster=op.members,original_hits=0,
            original_damage=0,objective_hits=0,objective_damage=0,losses=0,player_damage_received=0,
            original_defender_hits=0,original_structures_destroyed=0,post_lease_losses=0,hit_targets={},status='active'}
          r.groups[#r.groups+1]=row
          m.by_id[op.id]=row
          break
        end
      end
    end
    if row then
      local members={}
      for _,id in ipairs(op.members) do
        assert(not seen[id],'animal present twice in current paid formations')
        seen[id]=true
        m.roster[id]=op.id
        members[#members+1]=id
      end
      n=n+#members
      if #members>0 then groups[#groups+1]={id=op.id,members=members} end
      row.last_active_tick,row.phase,row.engine_hits,row.engine_damage,row.engine_deaths=tick,op.phase,op.hits,op.damage,op.deaths
      row.duration_ticks=tick-row.started
      r.max_group_size=math.max(r.max_group_size,#members)
    end
  end
  for _,row in ipairs(r.groups) do
    if row.last_active_tick~=tick and row.status=='active' then
      row.ended_tick,row.duration_ticks,row.status=tick,tick-row.started,'ended'
    end
  end
  for _,offer in ipairs(state.offers) do
    local key=offer.request..'/'..offer.id
    if not m.seen_offers[key] then
      m.seen_offers[key]=true
      r.max_offered_animals=math.max(r.max_offered_animals,offer.animals)
      r.max_offered_fronts=math.max(r.max_offered_fronts,offer.fronts)
      if #r.offers<128 then r.offers[#r.offers+1]=offer end
    end
  end
  if n>r.peak_simultaneous_animals then
    r.peak_simultaneous_animals=n
    r.peak_formation={tick=tick,groups=groups}
  end
  if r.mode=='controlled' and n==r.requested_fronts*60 then
    local targets={}
    for _,part in ipairs(groups) do
      local row=m.by_id[part.id]
      local site=r.sites[row.site]
      assert(site.controlled_group==part.id and site.target_id==row.target_id and not targets[row.target_id]
        and #part.members==60,'invalid or overlapping controlled target/roster')
      targets[row.target_id]=true
    end
    assert(table_size(targets)==r.requested_fronts)
    r.distinct_original_targets_verified=true
  end
  r.peak_simultaneous_fronts=math.max(r.peak_simultaneous_fronts,#groups)
  if n==r.requested_fronts*60 then r.full_strength_ticks=r.full_strength_ticks+1 end
  if #groups==r.requested_fronts then r.all_fronts_active_ticks=r.all_fronts_active_ticks+1 end
  r.elapsed_ticks,r.spent_since_seed=tick-r.setup_tick,state.spent-r.baseline_spent
  for i,site in ipairs(m.sites) do
    r.sites[i].target_current_hp=site.target.valid and site.target.health or 0
    if site.nest then r.sites[i].nest_survived=site.nest.valid end
  end
  if m.placed==r.requested_fronts and #r.groups>=r.requested_fronts and #groups==0 then r.status='complete' end
end

function mass.tick(cfg,tick)
  local s=game.surfaces.nauvis
  local m=storage.mass_state
  if not m then
    if (cfg.mass=='free' and tick%60~=0) or (cfg.mass~='free' and tick%15~=1) then return end
    local idle=remote.call(api,'arm')
    if not idle or remote.call('factorio-enemy-director','status').status~='ready' then return end
    m=ensure(s,cfg,tick)
  end
  if m.report.status=='complete' then return end
  if cfg.mass=='free' then
    while m.placed<cfg.fronts do stage(s,m,cfg,m.placed+1,tick) end
  elseif m.placed<cfg.fronts and tick>=(m.next_tick or tick) then
    stage(s,m,cfg,m.placed+1,tick)
  end
  sample(m,tick)
end

function mass.event(e,death)
  local m=storage.mass_state
  if not m then return end
  local victim,cause=e.entity,e.cause
  local id=victim.unit_number
  local row=m.by_id[m.roster[id]]
  if row then
    local owned=remote.call(api,'owns',row.id,victim)
    if death and not owned then row.post_lease_losses=row.post_lease_losses+1
    elseif not owned then return
    elseif death then row.losses=row.losses+1
    elseif e.force==game.forces.player then
      row.player_damage_received=row.player_damage_received+e.final_damage_amount
      if cause and cause.valid and m.original[cause.unit_number] then row.original_defender_hits=row.original_defender_hits+1 end
    end
  end
  if not m.original[id] or not cause or not cause.valid or cause.type~='unit' then return end
  row=m.by_id[m.roster[cause.unit_number]]
  local group=cause.commandable and cause.commandable.parent_group
  if not row or not group or group.unique_id~=row.id or not remote.call(api,'owns',row.id,cause) then return end
  if death then row.original_structures_destroyed=row.original_structures_destroyed+1
  elseif e.final_damage_amount>0 then
    row.original_hits,row.original_damage=row.original_hits+1,row.original_damage+e.final_damage_amount
    row.hit_targets[tostring(id)]=victim.name
    if row.target_id==id then
      row.objective_hits,row.objective_damage=row.objective_hits+1,row.objective_damage+e.final_damage_amount
    end
  end
end
return mass
