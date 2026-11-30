-- Engine probe P0 (Phase 2 design 5.2.10). Wood-burning boilers pollute the
-- chunk of a spawner cluster, the engine forms its own attack groups, and the
-- probe takes the finished groups over with plain commands. The Director is
-- disabled, so only the engine and this script touch the groups. Every variant
-- logs its measured values as TAKEOVER-PROBE <variant> <json> and passes only
-- when every assertion of its question holds.
local NAME='takeover-probe'
local HOLD_TICKS=7200
local WAIT=600

local state_names={}
for name,value in pairs(defines.group_state) do state_names[value]=name end
local result_names={}
for name,value in pairs(defines.behavior_result) do result_names[value]=name end
local command_names={}
for name,value in pairs(defines.command) do command_names[value]=name end
local function kinds(c)
  local name=command_names[c.type]
  if c.type~=defines.command.compound then return name end
  local inner={}
  for _,sub in ipairs(c.commands) do inner[#inner+1]=command_names[sub.type] end
  return name..'('..table.concat(inner,',')..')'
end

local function variant() return script.test_arg end
local function at(o,x,y) return {x=o.x+x,y=o.y+y} end
local function distance(a,b) return math.sqrt((a.x-b.x)^2+(a.y-b.y)^2) end
local function round(v) return math.floor(v*100+0.5)/100 end
local function point(p) return {x=math.floor(p.x+0.5),y=math.floor(p.y+0.5)} end

local function note(q)
  log('TAKEOVER-PROBE '..q.variant..' '..helpers.table_to_json(q.m))
end

local function check(q,condition,message)
  if condition then return end
  q.m.failed=message
  note(q)
  error(NAME..' '..q.variant..': '..message,2)
end

local function pass(q)
  q.done=true
  note(q)
  log('ENEMY-DIRECTOR-PASS '..NAME)
  script.finish_test(true)
end

local function by_unit_number(units)
  local list={}
  for _,u in ipairs(units) do if u.valid then list[#list+1]=u end end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

local function snapshot(group)
  return {id=group.unique_id,members=#group.members,state=state_names[group.state],
    script_driven=group.is_script_driven,at=point(group.position)}
end

-- Fixture ground: generated, cleared of every entity and native enemy, grass only.
local function prepare(o)
  local s=game.surfaces.nauvis
  for x=o.x-96,o.x+160,32 do
    for y=o.y-96,o.y+160,32 do s.request_to_generate_chunks({x,y},0) end
  end
  s.force_generate_chunk_requests()
  for _,e in ipairs(s.find_entities_filtered{area={{o.x-96,o.y-96},{o.x+128,o.y+128}}}) do
    if e.valid and e.type~='character' then e.destroy() end
  end
  for _,e in ipairs(s.find_entities_filtered{force='enemy'}) do
    if e.valid then e.destroy() end
  end
  local tiles={}
  for x=o.x-96,o.x+127 do
    for y=o.y-96,o.y+127 do tiles[#tiles+1]={name='grass-1',position={x,y}} end
  end
  s.set_tiles(tiles)
  s.clear_pollution()
  s.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=false
  game.forces.enemy.set_evolution_factor(0,s)
  -- Vanilla draws each pollution group's gathering time between these bounds
  -- (default 3,600 to 36,000 ticks); the probe keeps every run inside the
  -- engine runners' tick budget. Every other unit group setting stays vanilla.
  game.map_settings.unit_group.min_group_gathering_time=1200
  game.map_settings.unit_group.max_group_gathering_time=1800
  return s
end

local function build(s,name,p,force)
  return assert(s.create_entity{name=name,position=p,force=force or 'player'},'could not place '..name)
end

-- Two clusters, each in its own chunk two chunks apart, so two groups gather
-- apart from each other. In each, the six spawners and the four boilers share
-- the chunk, so the spawners absorb the boilers' smoke directly.
local function fixture(q)
  local o={x=4000,y=4000}
  local s=prepare(o)
  q.origin,q.surface=o,s
  q.spawners,q.boilers={},{}
  for _,corner in ipairs{o,at(o,0,64)} do
    for _,p in ipairs{{4,6},{12,6},{4,16},{12,16},{4,26},{12,26}} do
      q.spawners[#q.spawners+1]=build(s,'biter-spawner',at(corner,p[1],p[2]),'enemy')
    end
    -- Each boiler draws water from one infinity pipe and dumps its steam into another.
    for i=0,3 do
      local b=at(corner,24.5,4+i*7)
      q.boilers[#q.boilers+1]=build(s,'boiler',b)
      build(s,'infinity-pipe',at(b,2,0.5)).set_infinity_pipe_filter{name='water',percentage=1,mode='at-least'}
      build(s,'infinity-pipe',at(b,0,-1.5)).set_infinity_pipe_filter{name='steam',percentage=0,mode='exactly'}
    end
  end
  return s
end

local function stoke(q)
  for _,b in ipairs(q.boilers) do
    if b.valid then
      local fuel=b.get_fuel_inventory()
      local missing=50-fuel.get_item_count('wood')
      if missing>0 then fuel.insert{name='wood',count=missing} end
    end
  end
end

-- Quiet variants need no further groups once theirs are taken: the smoke ends
-- and every unit of another group is removed, so no stray group reaches the targets.
local function quiet(q,taken)
  for _,b in ipairs(q.boilers) do if b.valid then b.destroy() end end
  q.boilers={}
  q.surface.clear_pollution()
  local strays=0
  for _,u in ipairs(by_unit_number(q.surface.find_entities_filtered{force='enemy',type='unit'})) do
    local parent=u.commandable and u.commandable.parent_group
    if parent and not taken[parent.unique_id] then
      u.destroy()
      strays=strays+1
    end
  end
  q.m.stray_units_removed=strays
end

local function command(group,spec) group.set_command(spec) end

local function go_to(group,destination,radius)
  command(group,{type=defines.command.go_to_location,destination=destination,radius=radius,
    distraction=defines.distraction.by_damage})
end

-- A hold is a stop order of 600 ticks, renewed when it completes and by the
-- 15-tick check whenever the group has no stop order.
local function hold(q,group,why)
  command(group,{type=defines.command.stop,ticks_to_wait=WAIT,distraction=defines.distraction.by_enemy})
  q.m.renewals[why]=(q.m.renewals[why] or 0)+1
end

local function keep_holding(q,group,tick)
  if tick%15~=0 then return end
  local current=group.command
  if not group.has_command or not current or current.type~=defines.command.stop then hold(q,group,'check') end
end

-- 1. set_command right after gathering is obeyed and the group stays valid.
local p0_command={needs=1,limit=8000}
function p0_command.taken(q,group,_,tick)
  q.group=group
  q.dest=at(group.position,-64,0)
  q.m.start=point(group.position)
  q.m.destination=point(q.dest)
  go_to(group,q.dest,8)
  q.m.after_command=snapshot(group)
  q.commanded=tick
end
function p0_command.update(q,tick)
  check(q,q.group.valid,'the commanded group became invalid')
  local progress=distance(q.m.start,q.dest)-distance(q.group.position,q.dest)
  q.m.progress=round(progress)
  q.m.ticks=tick-q.commanded
  if progress>=16 then
    q.m.final=snapshot(q.group)
    pass(q)
    return
  end
  check(q,tick-q.commanded<3600,'the group did not move 16 tiles toward its destination in 3600 ticks')
end

-- 2'. A wave the Director releases dissolves, with no set_autonomous(): within
-- 600 ticks every former member is idle and in no group. Three samples:
-- destroy() after a walk away completes, destroy() while a walk is still
-- running (dissolve in place), and destroy() after a walk home completes.
-- is_script_driven is logged for the record only.
local function walk_out(q,group,tick,length)
  q.group=group
  q.home=point(group.position)
  go_to(group,at(group.position,-length,0),4)
  q.m.after_command=snapshot(group)
  q.commanded=tick
end
local function release(q,tick)
  q.units=by_unit_number(q.group.members)
  q.m.before_release=snapshot(q.group)
  q.m.before_release.command=q.group.has_command and q.group.command and kinds(q.group.command) or 'none'
  q.group.destroy()
  q.released=tick
  q.m.released=tick-q.commanded
  q.m.group_valid_after_release=q.group.valid
end
-- The former members by state: an idle unit is in no group and has no order
-- other than the engine's own idle order, wander.
local function former(q)
  local alive,grouped,busy,orders=0,0,0,{}
  for _,u in ipairs(q.units) do
    if u.valid then
      alive=alive+1
      local c=u.commandable
      local order=c.has_command and c.command
      if c.parent_group then grouped=grouped+1 end
      if order and order.type~=defines.command.wander then busy=busy+1 end
      local name=order and kinds(order) or 'none'
      orders[name]=(orders[name] or 0)+1
    end
  end
  return {alive=alive,in_a_group=grouped,busy=busy,orders=orders}
end
local function dissolved(q,tick)
  if not q.released then
    check(q,q.group.valid,'the group became invalid before its release')
    check(q,tick-q.commanded<3600,'the walk before the release did not complete in 3600 ticks')
    return
  end
  check(q,not q.group.valid,'the released wave is still a valid group')
  local now=former(q)
  q.m.members=now
  if (tick-q.released)%100==0 then
    q.m.trace=q.m.trace or {}
    q.m.trace[#q.m.trace+1]={tick-q.released,now.in_a_group,now.busy}
  end
  if now.in_a_group==0 and now.busy==0 then
    q.m.idle_after=tick-q.released
    check(q,now.alive==#q.units,'a former member died after the release')
    pass(q)
    return
  end
  check(q,tick-q.released<WAIT,'the former members were not all idle and out of any group within 600 ticks')
end

local p0_release={needs=1,limit=10000,quiet=true,update=dissolved}
function p0_release.taken(q,group,_,tick) walk_out(q,group,tick,24) end
function p0_release.completed(q,event)
  if q.released then return end
  check(q,event.result==defines.behavior_result.success,'the walk before the release did not succeed')
  release(q,event.tick)
end

-- Dissolve in place: the release lands while the walk still runs.
local IN_PLACE=30
local p0_release_in_place={needs=1,limit=10000,quiet=true}
function p0_release_in_place.taken(q,group,_,tick) walk_out(q,group,tick,64) end
function p0_release_in_place.update(q,tick)
  if not q.released and tick==q.commanded+IN_PLACE then
    check(q,q.group.valid,'the group became invalid before its release')
    local state=state_names[q.group.state]
    check(q,q.group.has_command and (state=='moving' or state=='pathfinding'),
      'the walk was not running when the group was released ('..state..')')
    release(q,tick)
    return
  end
  dissolved(q,tick)
end

-- The walk home completes, then the release.
local p0_release_home={needs=1,limit=10000,quiet=true,update=dissolved}
function p0_release_home.taken(q,group,_,tick) walk_out(q,group,tick,24) end
function p0_release_home.completed(q,event)
  if q.released then return end
  check(q,event.result==defines.behavior_result.success,'a walk before the release did not succeed')
  if not q.homeward then
    q.homeward=event.tick
    q.m.homeward=event.tick-q.commanded
    go_to(q.group,q.home,4)
    return
  end
  q.m.home_distance=round(distance(q.group.position,q.home))
  release(q,event.tick)
end

-- 3. A group held with renewed stop orders keeps 95 % of the members it was
-- held with for 7,200 ticks.
local p0_hold={needs=1,limit=14000}
function p0_hold.taken(q,group,_,tick)
  q.group=group
  q.staging=at(group.position,-32,0)
  go_to(group,q.staging,4)
  q.m.after_command=snapshot(group)
  q.commanded=tick
end
function p0_hold.completed(q,event)
  if not q.holding then
    check(q,event.result==defines.behavior_result.success,'the walk to the staging point did not succeed')
    q.holding=event.tick
    q.m.held=snapshot(q.group)
    q.held={}
    for _,u in ipairs(q.group.members) do q.held[u.unit_number]=true end
    q.m.min_members=q.m.held.members
    q.m.renewals={}
  end
  hold(q,q.group,'completed')
end
function p0_hold.update(q,tick)
  check(q,q.group.valid,'the held group became invalid')
  if not q.holding then
    check(q,tick-q.commanded<3600,'the walk to the staging point did not complete in 3600 ticks')
    return
  end
  keep_holding(q,q.group,tick)
  -- Only the units held at the start count, so a recruit cannot hide a loss.
  local members=0
  for _,u in ipairs(q.group.members) do if q.held[u.unit_number] then members=members+1 end end
  q.m.min_members=math.min(q.m.min_members,members)
  if tick-q.holding>=HOLD_TICKS then
    q.m.final=snapshot(q.group)
    q.m.kept=round(members/q.m.held.members)
    q.m.held_ticks=tick-q.holding
    check(q,members>=0.95*q.m.held.members,'the held group kept fewer than 95 % of its members')
    pass(q)
  end
end

-- 4. add_member moves every unit of a vanilla group into a held one; both stay valid until the donor is empty.
local p0_merge={needs=2,limit=20000}
function p0_merge.taken(q,group,index,tick)
  q.m.renewals=q.m.renewals or {}
  if index==1 then
    -- The host leaves the gathering point, so the next group gathers apart from it.
    q.host=group
    go_to(group,at(group.position,-32,0),4)
    q.m.host=snapshot(group)
    return
  end
  q.donor=group
  command(group,{type=defines.command.stop,ticks_to_wait=WAIT,distraction=defines.distraction.by_enemy})
  q.m.donor=snapshot(group)
  q.queue=by_unit_number(group.members)
  q.moved={}
  q.next=1
  q.merging=tick
end
function p0_merge.completed(q,event)
  if not q.host.valid or event.unit_number~=q.host.unique_id then return end
  if not q.holding then
    check(q,event.result==defines.behavior_result.success,'the host walk to the staging point did not succeed')
    q.holding=event.tick
  end
  hold(q,q.host,'completed')
end
function p0_merge.update(q,tick)
  check(q,q.host.valid,'the host group became invalid')
  -- The donor waits until the host is held at its staging point.
  if not q.holding then
    check(q,tick-q.merging<3600,'the host walk to the staging point did not complete in 3600 ticks')
    return
  end
  keep_holding(q,q.host,tick)
  if tick==q.merging then return end
  if q.next<=#q.queue then
    if q.next==1 then q.m.host_before_merge=snapshot(q.host) end
    check(q,q.donor.valid,'the donor group became invalid before it was empty')
    local unit=q.queue[q.next]
    check(q,unit.valid,'a donor unit died before its move')
    q.host.add_member(unit)
    local parent=unit.commandable.parent_group
    check(q,parent and parent.unique_id==q.host.unique_id,'a moved unit did not join the host group')
    q.moved[#q.moved+1]=unit.unit_number
    q.next=q.next+1
    return
  end
  local in_host={}
  for _,u in ipairs(q.host.members) do in_host[u.unit_number]=true end
  local missing=0
  for _,number in ipairs(q.moved) do if not in_host[number] then missing=missing+1 end end
  q.m.moved=#q.moved
  q.m.missing_in_host=missing
  q.m.host_final=snapshot(q.host)
  q.m.donor_valid_when_empty=q.donor.valid
  q.m.donor_members_left=q.donor.valid and #q.donor.members or 0
  check(q,q.m.donor_members_left==0,'the donor still has members')
  check(q,missing==0,'a moved unit is not a member of the host group')
  check(q,#q.host.members>=q.m.host_before_merge.members+#q.moved,'the host group did not grow by every moved unit')
  pass(q)
end

-- 5. compound return_last (go_to_location, then attack_area) raises exactly one completion, after real damage.
local p0_compound={needs=1,limit=20000,quiet=true}
function p0_compound.setup(q)
  q.wall_center=at(q.origin,-40,15)
  q.walls={}
  for dy=-1,1 do q.walls[#q.walls+1]=build(q.surface,'stone-wall',at(q.wall_center,0,dy)) end
  q.wall_health=0
  for _,w in ipairs(q.walls) do q.wall_health=q.wall_health+w.health end
end
local function wall_damage(q)
  local left=0
  for _,w in ipairs(q.walls) do if w.valid then left=left+w.health end end
  return q.wall_health-left
end
function p0_compound.taken(q,group,_,tick)
  q.group=group
  command(group,{type=defines.command.compound,structure_type=defines.compound_command.return_last,commands={
    {type=defines.command.go_to_location,destination=at(q.wall_center,10,0),radius=8,distraction=defines.distraction.by_damage},
    {type=defines.command.attack_area,destination=q.wall_center,radius=16,distraction=defines.distraction.by_enemy}}})
  q.m.after_command=snapshot(group)
  q.m.wall_health=q.wall_health
  q.m.completions={}
  q.commanded=tick
end
function p0_compound.completed(q,event)
  q.m.completions[#q.m.completions+1]={tick=event.tick-q.commanded,result=result_names[event.result],
    was_distracted=event.was_distracted,damage=wall_damage(q)}
end
function p0_compound.update(q,tick)
  local damage=wall_damage(q)
  if damage>0 and not q.m.first_damage then q.m.first_damage=tick-q.commanded end
  local first=q.m.completions[1]
  if first and not q.group.valid and not q.m.invalid_after_completion then
    q.m.invalid_after_completion=tick-q.commanded-first.tick
  end
  if not first then
    check(q,q.group.valid,'the group became invalid before its command completed')
    check(q,tick-q.commanded<12000,'the compound command did not complete in 12000 ticks')
    return
  end
  -- Any second completion would arrive within the observation window.
  if tick-q.commanded<first.tick+WAIT then return end
  q.m.damage=damage
  q.m.final=q.group.valid and snapshot(q.group) or 'invalid'
  check(q,#q.m.completions==1,'the compound command raised '..#q.m.completions..' completions')
  check(q,first.damage>0,'the compound command completed before the wall took damage')
  pass(q)
end

-- 6'. All members killed by script damage. The wave is tracked by unique_id
-- and its members by unit number; on_entity_died removes each dead member, and
-- the 15-tick member check marks the wave dead once none is left, within 15
-- ticks of the last death. on_object_destroyed later arrives with the
-- registration number.
local p0_destroyed={needs=1,limit=8000,quiet=true}
function p0_destroyed.taken(q,group,_,tick)
  q.group=group
  q.wave=group.unique_id
  command(group,{type=defines.command.stop,ticks_to_wait=WAIT,distraction=defines.distraction.none})
  q.registration=script.register_on_object_destroyed(group)
  q.m.group=snapshot(group)
  q.m.registration=q.registration
  q.roster,q.tracked={},0
  for _,u in ipairs(group.members) do q.roster[u.unit_number]=true q.tracked=q.tracked+1 end
  q.m.tracked=q.tracked
  q.m.deaths=0
  q.kill_at=tick+60
end
function p0_destroyed.died(q,event)
  local number=event.entity.unit_number
  if not (q.roster and q.roster[number]) then return end
  q.roster[number]=nil
  q.tracked=q.tracked-1
  q.m.deaths=q.m.deaths+1
  q.last_death=event.tick
end
function p0_destroyed.destroyed(q,event)
  if event.registration_number~=q.registration then return end
  q.m.event={after_last_death=q.last_death and event.tick-q.last_death,useful_id=event.useful_id,
    commandable=event.type==defines.target_type.commandable}
end
function p0_destroyed.update(q,tick)
  if tick==q.kill_at then
    check(q,q.group.valid,'the group became invalid before the kill')
    local members=by_unit_number(q.group.members)
    q.m.killed=#members
    for _,u in ipairs(members) do u.damage(1000,'player','physical') end
    return
  end
  if not q.last_death then return end
  -- The Director's member check: the wave is dead when no tracked member is left.
  if tick%15==0 and not q.m.dead_after and q.tracked==0 then
    q.m.dead_after=tick-q.last_death
    q.m.group_at_mark=q.group.valid and #q.group.members or 'invalid'
    check(q,not q.group.valid or #q.group.members==0,'no tracked member is left but the group still has members')
    check(q,q.m.deaths==q.m.killed,'the deaths seen by on_entity_died differ from the members killed')
  end
  if not q.m.dead_after then
    check(q,tick-q.last_death<=15,'the member check did not mark the wave dead within 15 ticks of the last death')
    return
  end
  local event=q.m.event
  if not event then
    check(q,tick-q.last_death<1200,'on_object_destroyed did not arrive within 1200 ticks of the last death')
    return
  end
  check(q,event.useful_id==q.wave and event.commandable,'on_object_destroyed named another object')
  pass(q)
end

-- Next order rule: a commanded group that gets its next command inside
-- on_ai_command_completed stays valid for as long as that goes on, here for at
-- least 600 ticks from the first completion, longer than any disband delay
-- measured without a new order; the same group then left without a new command
-- is disbanded within 600 ticks. The legs alternate between two points 48 tiles
-- apart, so the group stays on the cleared ground and every leg is a real walk:
-- a go_to_location with radius 4 completes when the group is about 10 tiles
-- short (measured), so points 16 tiles apart would complete without a step.
local p0_next_order={needs=1,limit=12000,quiet=true}
local function leg(q)
  q.legs=q.legs+1
  go_to(q.group,q.legs%2==1 and q.near or q.far,4)
end
function p0_next_order.taken(q,group,_,tick)
  q.group=group
  q.near=at(group.position,-16,0)
  q.far=at(group.position,-64,0)
  q.legs=0
  q.m.completions={}
  leg(q)
  q.commanded=tick
end
function p0_next_order.completed(q,event)
  check(q,event.result==defines.behavior_result.success,'a leg did not succeed')
  q.m.completions[#q.m.completions+1]=event.tick-q.commanded
  q.first=q.first or event.tick
  if event.tick-q.first<WAIT then
    leg(q)
    return
  end
  q.left=event.tick
  q.m.legs=q.legs
  q.m.renewals=#q.m.completions-1
  q.m.renewed_span=event.tick-q.first
end
function p0_next_order.update(q,tick)
  if not q.left then
    check(q,q.group.valid,'the group became invalid while it was renewed in the completion event')
    check(q,tick-q.commanded<8000,'the legs did not complete in 8000 ticks')
    return
  end
  if q.group.valid then
    check(q,tick-q.left<WAIT,'the group left without a new command was not disbanded within 600 ticks')
    return
  end
  q.m.disbanded_after=tick-q.left
  pass(q)
end

-- 7. attack on T1 with distraction none while T2 fires at the group: T1 dies
-- first, no member attacks T2 before, and the command completes with success.
local p0_focus={needs=1,limit=12000,quiet=true}
function p0_focus.setup(q)
  -- Far enough west that T2's reach (18) misses the gathering ground.
  q.t1=build(q.surface,'gun-turret',at(q.origin,-72,15))
  q.t2=build(q.surface,'gun-turret',at(q.origin,-72,27))
  q.t2.insert{name='firearm-magazine',count=50}
  -- T2 must fire at the group without wiping it before it reaches T1: a
  -- twentieth of the bullet damage keeps the group alive long enough to finish
  -- the attack (at full and at a fifth of the damage T2 wiped out the group).
  game.forces.player.set_ammo_damage_modifier('bullet',-0.95)
  q.t1_number,q.t2_number=q.t1.unit_number,q.t2.unit_number
end
function p0_focus.taken(q,group,_,tick)
  check(q,q.t1.valid and q.t2.valid,'a turret fell before the group was taken')
  q.group=group
  q.roster={}
  for _,u in ipairs(group.members) do q.roster[u.unit_number]=true end
  command(group,{type=defines.command.attack,target=q.t1,distraction=defines.distraction.none})
  q.m.after_command=snapshot(group)
  q.m.t2_hits_on_group=0
  q.commanded=tick
end
function p0_focus.damaged(q,event)
  if not q.roster then return end
  local entity,cause=event.entity,event.cause
  if entity.unit_number==q.t2_number and cause and cause.valid and q.roster[cause.unit_number] and not q.m.member_hit_t2 then
    q.m.member_hit_t2=event.tick-q.commanded
  elseif cause and cause.valid and cause.unit_number==q.t2_number and q.roster[entity.unit_number] then
    q.m.t2_hits_on_group=q.m.t2_hits_on_group+1
  end
end
function p0_focus.died(q,event)
  if not q.roster then return end
  local number=event.entity.unit_number
  if number==q.t1_number then
    q.m.t1_died=event.tick-q.commanded
    q.m.t2_alive_at_t1_death=q.t2.valid
    q.m.t2_hits_before_t1_death=q.m.t2_hits_on_group
    q.m.members_at_t1_death=q.group.valid and #q.group.members or 0
  elseif number==q.t2_number then
    q.m.t2_died=event.tick-q.commanded
  end
end
function p0_focus.completed(q,event)
  if q.m.completion then return end
  q.m.completion={tick=event.tick-q.commanded,result=result_names[event.result],was_distracted=event.was_distracted}
end
function p0_focus.update(q,tick)
  local done=q.m.completion
  if not done then
    q.m.t1_health=q.t1.valid and round(q.t1.health) or 0
    q.m.members=q.group.valid and #q.group.members or 0
    check(q,q.group.valid,'the group was wiped out before its attack completed')
    check(q,tick-q.commanded<6000,'the attack did not complete in 6000 ticks')
    return
  end
  check(q,q.m.t1_died~=nil,'the attack completed while T1 still stands')
  check(q,q.m.t2_died==nil or q.m.t2_died>q.m.t1_died,'T2 died before T1')
  check(q,q.m.member_hit_t2==nil or q.m.member_hit_t2>q.m.t1_died,'a member attacked T2 before T1 died')
  check(q,q.m.t2_hits_before_t1_death>0,'T2 never hit the group before T1 died')
  check(q,done.tick>=q.m.t1_died,'the attack completed before T1 died')
  check(q,done.result=='success','the attack completed with '..tostring(done.result))
  pass(q)
end

local variants={
  ['p0-command']=p0_command,
  ['p0-release']=p0_release,
  ['p0-release-in-place']=p0_release_in_place,
  ['p0-release-home']=p0_release_home,
  ['p0-hold']=p0_hold,
  ['p0-merge']=p0_merge,
  ['p0-compound']=p0_compound,
  ['p0-destroyed']=p0_destroyed,
  ['p0-next-order']=p0_next_order,
  ['p0-focus']=p0_focus,
}

local function current()
  local q=storage.qa_takeover
  if q and not q.done then return q,variants[q.variant] end
end

local function group_of(q,number)
  for _,group in ipairs(q.groups) do
    if group.valid and group.unique_id==number then return group end
  end
end

-- The engine's own pollution groups are taken when they finish gathering.
script.on_event(defines.events.on_unit_group_finished_gathering,function(event)
  local q,row=current()
  local group=event.group
  if not q or #q.groups>=row.needs or not group.valid then return end
  q.m.ignored=q.m.ignored or 0
  if group.is_script_driven or #group.members==0 then
    q.m.ignored=q.m.ignored+1
    return
  end
  q.groups[#q.groups+1]=group
  q.m.taken=q.m.taken or {}
  q.m.taken[#q.groups]={tick=event.tick-q.start,group=snapshot(group)}
  row.taken(q,group,#q.groups,event.tick)
  if #q.groups==row.needs and row.quiet then
    local taken={}
    for _,g in ipairs(q.groups) do taken[g.unique_id]=true end
    quiet(q,taken)
  end
end)

script.on_event(defines.events.on_ai_command_completed,function(event)
  local q,row=current()
  if q and row.completed and group_of(q,event.unit_number) then row.completed(q,event) end
end)

script.on_event(defines.events.on_object_destroyed,function(event)
  local q,row=current()
  if q and row.destroyed then row.destroyed(q,event) end
end)

script.on_event(defines.events.on_entity_damaged,function(event)
  local q,row=current()
  if q and row.damaged then row.damaged(q,event) end
end)

script.on_event(defines.events.on_entity_died,function(event)
  local q,row=current()
  if q and row.died then row.died(q,event) end
end)

script.on_nth_tick(1,function(event)
  local name=variant()
  if not name or event.tick<60 then return end
  local tick=event.tick
  local q=storage.qa_takeover
  if not q then
    local row=variants[name]
    assert(row,NAME..': unknown variant '..tostring(name))
    q={variant=name,start=tick,groups={},m={}}
    storage.qa_takeover=q
    fixture(q)
    if row.setup then row.setup(q) end
  end
  if q.done then return end
  local row=variants[q.variant]
  if tick%60==0 then stoke(q) end
  if #q.groups<row.needs then
    if tick%600==0 then
      local boilers=0
      for _,b in ipairs(q.boilers) do if b.valid then boilers=boilers+1 end end
      local taken={}
      for i,g in ipairs(q.groups) do taken[i]=g.valid and snapshot(g) or 'invalid' end
      q.m.waiting={tick=tick-q.start,boilers=boilers,taken=taken,
        pollution=round(q.surface.get_pollution(at(q.origin,8,16))+q.surface.get_pollution(at(q.origin,8,80)))}
    end
    check(q,tick-q.start<row.limit,'only '..#q.groups..' of '..row.needs..' vanilla groups finished gathering')
    return
  end
  row.update(q,tick)
  if q.done then return end
  check(q,tick-q.start<row.limit,'timed out')
end)
