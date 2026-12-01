-- Target order estimates (spec 5.2.14 points 1-4): before it attacks, a
-- wave estimates from witnessed data and prototypes which seen turrets it
-- must kill and whether killing them first pays. Seen turrets are the base
-- book's defense sightings that no survivor saw destroyed (targets.seen);
-- a sighting covers a point inside its reach, which holds the quality's
-- range. Every estimate is plain arithmetic over ordered lists, so every
-- peer computes the same numbers.
--
-- * Samples. A corridor is sampled every 4 tiles along its path from the
--   staging point (path[2]) to the objective (the last point), and on the
--   4-tile grid of the objective area (radius 8).
-- * Protection value (point 1). A seen turret is worth the purpose ranks of
--   the witnessed targets inside its reach, the objective twice. Once a
--   candidate corridor exists that no seen turret covers at any sample,
--   every turret is worth 0.
-- * Suppression set (point 2). The seen turrets covering any sample of the
--   corridor: killing them opens it, and no other turret matters (point 3:
--   a coverage gap, not a wall gap), so the set is every one of them, not
--   a smaller cover (decision 40). It is ordered by time to kill, the focus
--   order below; the list itself comes most covered samples first, ties to
--   the higher protection value, then the lower unit number.
-- * Wave damage (point 4). Each member deals its prototype's attack per
--   cooldown: the damage of its attack's instant effects and projectiles
--   times the damage modifier. A spitter of fed-roles (units.role ranged)
--   spits a stream, whose damage the runtime does not expose: its damage is
--   its damage modifier as acid, as the role table defines it. A unit of
--   another mod counts what its prototype exposes, and nothing more.
--   Against a turret each hit counts (damage - decrease) x (1 - percent)
--   of the turret prototype's resistance to its type, at least 0; a
--   prototype without one resists nothing.
-- * Time to kill: the turret's health as seen (entity.health while a member
--   sees it, else the prototype's maximum) over the wave's DPS less the
--   base's repair rate for the turret's class (book.repair, 0 when never
--   observed), in ticks rounded up. A turret whose repair reaches the DPS is
--   unkillable: it has no time to kill, and the estimate says killable=false
--   and holds no time under fire, damage taken or cost, so no infinite
--   number ever reaches storage. Focus order (the suppression set as it is
--   attacked): shortest time to kill, higher protection value, lower unit
--   number; unkillable turrets last. A wave with a member that cannot move
--   (speed 0) never walks a corridor that enters seen reach: its estimate
--   is killable=false as well; a walk outside every reach takes no time.
-- * Time under fire: the corridor path's length inside seen reach at the
--   wave's group pace, plus the time to kill of the set.
-- * Damage taken: each seen turret fires at its class's observed rate
--   (book.fire, health per second, once the base has one), else at the
--   prior from its prototype's attack with the first ammunition of its
--   category by name. It fires while the walk is inside its own reach, and
--   on, while it covers the corridor, until it dies in focus order (a turret
--   outside the set until the set is dead).
-- * Priors. A turret that carries its own ammunition (the laser's beam,
--   the flamethrower's stream, the Tesla's chain) takes its prior from the
--   fed-turret-priors mod-data, which the data stage builds from data.raw
--   (turret_priors), times the strongest damage bonus a force hostile to
--   the enemy holds for that turret and its ammo category (LuaForce turret
--   attack and ammo damage modifiers). Quality is ignored: the prior is the
--   normal quality's. Any other prior is known only when it comes from
--   instant, projectile or artillery damage of the turret's own
--   ammunition, or of the first magazine of an ammo turret: the runtime
--   does not expose a beam, stream or chain reliably, and the first
--   ammunition of a fluid or electric turret's category is a handheld
--   weapon's. A turret firing on the wave with an unknown prior and no
--   observed rate makes the estimate prior_known=false with a win chance of
--   0: an unknown never raises it.
-- * A sighting whose prototype a removed mod took away stands for nothing:
--   it dies at once and deals no damage.
-- * Win chance: the share of the wave's slots alive when the set is dead.
--   Members absorb the damage weakest first (effective health against the
--   turrets' damage types after their own resistances, ties to the lower
--   unit number); an unkillable set wins nothing. high from 0.6, medium
--   from 0.3, else low.
-- * Destroyed value: the witnessed targets in the objective area, the
--   objective twice, once the band is medium or high; 0 when low.
-- * Corridors: the direct, left and right approaches (wave_staging) and one
--   corridor per filed weak point leading to the target, each through its
--   weak point from the nearest staging point. The weak points are the one
--   the target card was seen through, then every scout-filed weak point of
--   the book (5.7.3) within 24 tiles of the walk from the anchor to the goal
--   that no seen turret covers (trail.covered), then every breach that
--   still counts as a weak point within those 24 tiles; one per section
--   (the position to a tile), at most 4. Killable corridors come first,
--   sorted by suppression cost: the time to kill of the set plus the walk
--   inside reach, which is the time under fire; ties to direct, left,
--   right, then the weak points in that order.
-- * A wave's corridors are worked out again at once for another target,
--   and for a changed set of seen turrets at most once per 120 ticks
--   (wave.planned); otherwise the plan stands. A wave already suppressing
--   keeps the corridor it chose (Task 20).
--
-- The walk inside seen reach (order.exposed_length) also measures any other
-- walk, such as a breach widening (Task 20).
--
-- A corridor is {kind="direct"|"left"|"right"|"weak", staging=, path=,
-- exposure=, weak_point={position, radius}, section=, protection=, set=,
-- estimate=, cost=}; weak_point and section only through a weak point.
local bases=require('field.bases')
local trail=require('field.trail')
local deadlines=require('field.deadlines')
local breach=require('field.breach')
local weapons=require('compat.weapons')
local units=require('campaign.brood_units')
local staging=require('campaign.wave_staging')
local targets=require('campaign.wave_targets')
local order={sample=4,objective_area=8,attack_radius=16,replan_ticks=120,high=0.6,medium=0.3,weak_corridors=4}

local SAMPLE,AREA,ATTACK_RADIUS,REPLAN=order.sample,order.objective_area,order.attack_radius,order.replan_ticks
local HIGH,MEDIUM,WEAK_CORRIDORS=order.high,order.medium,order.weak_corridors
local INF=math.huge
local KINDS={direct=1,left=2,right=3,weak=4}
-- The prototype types whose final attack result the runtime reads.
local FINAL={projectile=true,['artillery-projectile']=true}
-- The deliveries whose damage the runtime exposes reliably.
local EXPOSED={instant=true,projectile=true,artillery=true}

local function dist2(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function point(p) return {x=p.x,y=p.y} end
local function section(p) return string.format('%d,%d',math.floor(p.x+.5),math.floor(p.y+.5)) end

local services
-- The wave services: slots_of(name).
function order.bind(given) services=given end

local function wave_services()
  return assert(services,'campaign.waves binds the target order services when it loads; require it first')
end

-- The wave's largest tracked member by collision box (ties to the lower unit
-- number): the unit a staging point must have room for.
function order.largest(wave)
  local best,area
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] then
      local box=unit.prototype.collision_box
      local a=(box.right_bottom.x-box.left_top.x)*(box.right_bottom.y-box.left_top.y)
      if not best or a>area or (a==area and unit.unit_number<best.unit_number) then best,area=unit,a end
    end
  end
  return best and best.name
end

-- R86: on the way through a weak point the wave attacks only within an
-- area that never reaches into a seen turret's reach (at most 16 tiles, at
-- least 1).
function order.through_radius(p,seen)
  local radius=ATTACK_RADIUS
  for _,t in ipairs(seen) do radius=math.min(radius,math.sqrt(dist2(t.position,p))-t.reach) end
  return math.max(1,math.floor(radius))
end

-- The corridor's sample points: every 4 tiles from the staging point along
-- the path, then the 4-tile grid of the objective area.
local function samples(corridor)
  local list={}
  local path=corridor.path
  local d=0
  for i=2,#path-1 do
    local a,b=path[i],path[i+1]
    local length=math.sqrt(dist2(a,b))
    while d<length do
      list[#list+1]={x=a.x+(b.x-a.x)*d/length,y=a.y+(b.y-a.y)*d/length}
      d=d+SAMPLE
    end
    d=d-length
  end
  local goal=path[#path]
  for dx=-AREA,AREA,SAMPLE do
    for dy=-AREA,AREA,SAMPLE do
      if dx*dx+dy*dy<=AREA*AREA then list[#list+1]={x=goal.x+dx,y=goal.y+dy} end
    end
  end
  return list
end

-- How many of the points the turret covers (trail.in_reach).
local function covered(t,list)
  local one,n={t},0
  for _,p in ipairs(list) do
    if trail.in_reach(one,p) then n=n+1 end
  end
  return n
end

local function open(turrets,corridor)
  local list=samples(corridor)
  for _,t in ipairs(turrets) do
    if covered(t,list)>0 then return false end
  end
  return true
end

-- The length of the walk along the path inside any turret's reach, each
-- tile once.
function order.exposed_length(turrets,path)
  local total=0
  for i=1,#path-1 do
    local a,b=path[i],path[i+1]
    local dx,dy=b.x-a.x,b.y-a.y
    local square=dx*dx+dy*dy
    if square>0 then
      local spans={}
      for _,t in ipairs(turrets) do
        local fx,fy=a.x-t.position.x,a.y-t.position.y
        local half=fx*dx+fy*dy
        local disc=half*half-square*(fx*fx+fy*fy-t.reach^2)
        if disc>0 then
          local root=math.sqrt(disc)
          local from,to=math.max(0,(-half-root)/square),math.min(1,(-half+root)/square)
          if to>from then spans[#spans+1]={from,to} end
        end
      end
      table.sort(spans,function(p,q) return p[1]<q[1] or (p[1]==q[1] and p[2]<q[2]) end)
      local reached,length=0,0
      for _,span in ipairs(spans) do
        local from=math.max(span[1],reached)
        if span[2]>from then
          length=length+span[2]-from
          reached=span[2]
        end
      end
      total=total+length*math.sqrt(square)
    end
  end
  return total
end

-- Point 1: each turret's protection value for the targets, the objective
-- (a card, or nil) twice; 0 for all once one of the corridors is open.
function order.protection(turrets,list,corridors,objective)
  local values={}
  for _,corridor in ipairs(corridors) do
    if open(turrets,corridor) then
      for _,t in ipairs(turrets) do values[t.id]=0 end
      return values
    end
  end
  for _,t in ipairs(turrets) do
    local one,value={t},0
    for _,card in ipairs(list) do
      if trail.in_reach(one,card.position) then
        value=value+(card.purpose_rank or 0)*(objective and card.id==objective.id and 2 or 1)
      end
    end
    values[t.id]=value
  end
  return values
end

-- Point 2: the seen turrets covering the corridor, which the wave attacks
-- ordered by time to kill (order.estimate's focus); listed most covered
-- samples first, ties by the corridor's protection values.
function order.suppression_set(turrets,corridor)
  local list=samples(corridor)
  local protection=corridor.protection or {}
  local rows={}
  for _,t in ipairs(turrets) do
    local n=covered(t,list)
    if n>0 then rows[#rows+1]={turret=t,n=n,value=protection[t.id] or 0} end
  end
  table.sort(rows,function(a,b)
    if a.n~=b.n then return a.n>b.n end
    if a.value~=b.value then return a.value>b.value end
    return a.turret.id<b.turret.id
  end)
  local set={}
  for i,row in ipairs(rows) do set[i]=row.turret end
  return set
end

-- The damage of the TriggerItem arrays into list as {amount, type}:
-- direct effects, nested results, and the attack results of the
-- projectiles, beams and streams they deliver as far as the runtime exposes
-- them (a final attack result only on projectiles), at most 4 levels deep,
-- each carrier once, into walk.hits. A delivery whose damage the runtime
-- does not expose reliably marks the walk uncertain.
local function damages(actions,walk,depth)
  if not actions or depth>4 then return end
  for _,action in ipairs(actions) do
    for _,delivery in ipairs(action.action_delivery or {}) do
      if not EXPOSED[delivery.type] then walk.uncertain=true end
      for _,effect in ipairs(delivery.target_effects or {}) do
        if effect.type=='damage' and effect.damage then
          walk.hits[#walk.hits+1]={amount=effect.damage.amount,type=effect.damage.type}
        elseif effect.type=='nested-result' then damages(effect.action,walk,depth+1) end
      end
      local name=delivery.projectile or delivery.beam or delivery.stream
      local carrier=name and not walk.visited[name] and prototypes.entity[name]
      if carrier then
        walk.visited[name]=true
        damages(carrier.attack_result,walk,depth+1)
        if FINAL[carrier.type] then damages(carrier.final_attack_result,walk,depth+1) end
      end
    end
  end
end

-- A prototype's attack: {hits={{amount, type}}, cooldown, prior_known}
-- with its own ammunition, else the first of its category by name, times
-- its damage modifier; nil without attack parameters. Prototypes never
-- change while a map runs, so each is read once.
local attacks={}
local function attack_of(name,proto)
  local known=attacks[name]
  if known~=nil then return known or nil end
  local a=proto.attack_parameters
  local result=false
  if a then
    local walk={hits={},visited={},uncertain=false}
    damages(a.ammo_type and a.ammo_type.action,walk,0)
    local own=#walk.hits>0
    local category=not own and a.ammo_categories and a.ammo_categories[1]
    local first=category and weapons.ammo(category)[1]
    if first then
      local typ=prototypes.item[first.name].get_ammo_type('turret')
      damages(typ and typ.action,walk,0)
    end
    for _,hit in ipairs(walk.hits) do hit.amount=hit.amount*(a.damage_modifier or 1) end
    result={hits=walk.hits,cooldown=a.cooldown,
      prior_known=#walk.hits>0 and not walk.uncertain and (own or proto.type=='ammo-turret')}
  end
  attacks[name]=result
  return result or nil
end

-- The data-stage priors of turrets that carry their own ammunition, by
-- name; prototypes never change while a map runs, so the table is read once.
local table_priors
local function prior_row(name)
  if table_priors==nil then
    local entry=prototypes.mod_data['fed-turret-priors']
    table_priors=entry and entry.data.turrets or false
  end
  return table_priors and table_priors[name]
end

-- The strongest damage bonus a force hostile to the enemy holds for the
-- turret and the ammo category: (1 + ammo damage modifier) x (1 + turret
-- attack modifier); 1 without such a force.
local function bonus(name,category)
  local enemy,neutral=game.forces.enemy,game.forces.neutral
  local best
  for _,force in pairs(game.forces) do
    if force~=enemy and force~=neutral and not enemy.get_friend(force) and not enemy.get_cease_fire(force) then
      local f=(1+(category and force.get_ammo_damage_modifier(category) or 0))*(1+force.get_turret_attack_modifier(name))
      if not best or f>best then best=f end
    end
  end
  return best or 1
end

-- A seen turret's attack: its data-stage prior times the hostile bonus,
-- else its prototype's.
local function turret_attack(name,proto)
  local row=prior_row(name)
  if not row then return attack_of(name,proto) end
  local factor=bonus(name,row.category)
  local hits={}
  for i,hit in ipairs(row.hits) do hits[i]={amount=hit.amount*factor,type=hit.type} end
  return {hits=hits,cooldown=row.cooldown,prior_known=true}
end

-- A member's attack: a spitter's damage modifier as acid, else its
-- prototype's.
local function member_attack(unit)
  if units.role(unit.name)=='ranged' then
    local a=unit.prototype.attack_parameters
    return {hits={{amount=a.damage_modifier,type='acid'}},cooldown=a.cooldown}
  end
  return attack_of(unit.name,unit.prototype)
end

-- The damage the hits deal after the resistances, at least 0 per hit.
local function resisted(hits,resistances)
  local total=0
  for _,hit in ipairs(hits) do
    local r=resistances and resistances[hit.type]
    total=total+(r and math.max(0,(hit.amount-r.decrease)*(1-r.percent)) or hit.amount)
  end
  return total
end

local function raw(hits)
  local total=0
  for _,hit in ipairs(hits) do total=total+hit.amount end
  return total
end

local function rate(book,field,class)
  local row=book[field] and book[field][class]
  return row and row.rate
end

-- The wave's tracked members, by unit number.
local function tracked(wave)
  local list={}
  for _,unit in ipairs(wave.group.members) do
    if unit.valid and wave.members[unit.unit_number] then list[#list+1]=unit end
  end
  table.sort(list,function(a,b) return a.unit_number<b.unit_number end)
  return list
end

-- The turret's health as seen: the entity's while a member sees it, else
-- its prototype's maximum.
local function health(t,proto,members)
  local e=game.get_entity_by_unit_number(t.id)
  if e and e.valid then
    for _,unit in ipairs(members) do
      if dist2(unit.position,t.position)<=units.sight(unit)^2 then return e.health end
    end
  end
  return proto.get_max_health()
end

-- The share of the members' slots alive after the incoming damage, each
-- {amount, hits}: members absorb it weakest first.
local function survivors(members,incoming)
  local slots_of=wave_services().slots_of
  local total,slots=0,0
  for _,row in ipairs(incoming) do total=total+row.amount end
  local rows={}
  for i,unit in ipairs(members) do
    local share=0
    for _,row in ipairs(incoming) do
      local whole=raw(row.hits)
      share=share+row.amount*(whole>0 and resisted(row.hits,unit.prototype.resistances)/whole or 1)
    end
    local factor=total>0 and share/total or 0
    rows[i]={unit=unit,slots=slots_of(unit.name),ehp=factor>0 and unit.health/factor or INF}
    slots=slots+rows[i].slots
  end
  if slots==0 then return 0 end
  table.sort(rows,function(a,b) return a.ehp<b.ehp or (a.ehp==b.ehp and a.unit.unit_number<b.unit.unit_number) end)
  local left,alive=total,0
  for _,row in ipairs(rows) do
    if left>=row.ehp then left=left-row.ehp else alive=alive+row.slots end
  end
  return alive/slots
end

local function band(win)
  if win>=HIGH then return 'high' end
  if win>=MEDIUM then return 'medium' end
  return 'low'
end

-- The current cards of the base's book.
local function current(book,tick)
  local list={}
  for _,card in ipairs(book.cards or {}) do
    if card.seen<=tick and tick-card.seen<=targets.card_ticks then list[#list+1]=card end
  end
  return list
end

-- Point 4: what suppressing the set on the corridor costs and gains.
function order.estimate(s,wave,corridor,set,tick)
  local base=bases.get(s,wave.base)
  local book=base and base.book or {}
  local seen=targets.seen(s,wave.base)
  local members=tracked(wave)
  local protection=corridor.protection or {}
  local attacks_of={}
  for _,unit in ipairs(members) do attacks_of[#attacks_of+1]=member_attack(unit) end
  local ttk,killable={},true
  for _,t in ipairs(set) do
    local proto=prototypes.entity[t.name]
    if proto then
      local dps=0
      for _,a in ipairs(attacks_of) do
        if a.cooldown>0 then dps=dps+resisted(a.hits,proto.resistances)*60/a.cooldown end
      end
      local repair=rate(book,'repair',weapons.profile(proto,t.name,t.type).class) or 0
      if dps>repair then ttk[t.id]=math.ceil(health(t,proto,members)/(dps-repair)*60) else killable=false end
    else ttk[t.id]=0 end
  end
  local focus={}
  for i,t in ipairs(set) do focus[i]=t end
  table.sort(focus,function(a,b)
    local ka,kb=ttk[a.id],ttk[b.id]
    if (ka==nil)~=(kb==nil) then return ka~=nil end
    if ka~=kb then return ka<kb end
    local pa,pb=protection[a.id] or 0,protection[b.id] or 0
    if pa~=pb then return pa>pb end
    return a.id<b.id
  end)
  for i,t in ipairs(focus) do focus[i]=t.id end
  local hopeless={ttk=ttk,focus=focus,killable=false,win=0,band='low',destroyed_value=0}
  if not killable then return hopeless end
  local dies,killing={},0
  for _,id in ipairs(focus) do
    killing=killing+ttk[id]
    dies[id]=killing
  end
  local pace=deadlines.pace(members)
  local exposed=order.exposed_length(seen,corridor.path)
  -- A member that cannot move (speed 0) never walks a corridor in reach.
  if exposed>0 and not (pace>0) then return hopeless end
  local function walk(length) return length>0 and length/pace or 0 end
  local time_under_fire=walk(exposed)+killing
  local list=samples(corridor)
  local incoming,taken,prior_known={},0,true
  for _,t in ipairs(seen) do
    local proto=prototypes.entity[t.name]
    if proto then
      local a=turret_attack(t.name,proto)
      local hits=a and a.hits or {}
      local fire=walk(order.exposed_length({t},corridor.path))+(dies[t.id] or (covered(t,list)>0 and killing or 0))
      local observed=rate(book,'fire',weapons.profile(proto,t.name,t.type).class)
      if fire>0 and not observed and not (a and a.prior_known) then prior_known=false end
      local per_second=observed or (a and a.cooldown>0 and raw(hits)*60/a.cooldown or 0)
      if per_second>0 and fire>0 then
        local amount=per_second*fire/60
        incoming[#incoming+1]={amount=amount,hits=hits}
        taken=taken+amount
      end
    end
  end
  local win=prior_known and survivors(members,incoming) or 0
  local value=0
  if band(win)~='low' then
    local goal=corridor.path[#corridor.path]
    local objective=wave.target and wave.target.card
    for _,card in ipairs(current(book,tick)) do
      if dist2(card.position,goal)<=AREA^2 then
        value=value+(card.purpose_rank or 0)*(objective and card.id==objective.id and 2 or 1)
      end
    end
  end
  return {ttk=ttk,focus=focus,killable=true,prior_known=prior_known,time_under_fire=time_under_fire,
    damage_taken=taken,win=win,band=band(win),destroyed_value=value}
end

-- The filed weak points leading to the target, one per section, at most 4:
-- the one its card was seen through, the book's uncovered scout-filed weak
-- points near the walk, then the breaches the book holds as weak points
-- near it.
local function weak_points(base,target,seen,tick)
  local list,taken={},{}
  local function add(p)
    local key=section(p)
    if not taken[key] and #list<WEAK_CORRIDORS then
      taken[key]=true
      list[#list+1]=p
    end
  end
  local book,card=base.book,target.card
  local w=card and card.weak_point and trail.find_weak_point(book.weak_points or {},card.weak_point)
  if w then add(w.position) end
  for _,row in ipairs(book.weak_points or {}) do
    if breach.near_walk(row.position,base.anchor,target.goal) and not trail.covered(seen,row.position) then
      add(row.position)
    end
  end
  for _,b in ipairs(breach.weak_points(book,base.anchor,target.goal,tick)) do add(b.position) end
  return list
end

-- The corridor through the weak point from the nearest staging point of the
-- first n corridors, the approaches (ties in their order).
local function through(list,n,anchor,p,goal,seen)
  local from,nearest
  for i=1,n do
    local c=list[i]
    local d=dist2(c.staging,p)
    if not from or d<nearest then from,nearest=c,d end
  end
  local path={point(anchor),from.staging,point(p),point(goal)}
  return {kind='weak',section=section(p),staging=from.staging,
    weak_point={position=point(p),radius=order.through_radius(p,seen)},path=path,exposure=trail.exposure(seen,path)}
end

local function plan(s,wave,tick)
  local base=bases.get(s,wave.base)
  local target=wave.target
  if not (base and target and target.goal) then return {} end
  local seen=targets.seen(s,wave.base)
  local found=staging.corridors(s,wave.base,target.goal,order.largest(wave),seen)
  local list={}
  for _,kind in ipairs{'direct','left','right'} do
    local c=found[kind]
    if c then
      c.kind=kind
      list[#list+1]=c
    end
  end
  local approaches=#list
  if approaches>0 then
    for _,p in ipairs(weak_points(base,target,seen,tick)) do list[#list+1]=through(list,approaches,base.anchor,p,target.goal,seen) end
  end
  local protection=order.protection(seen,current(base.book,tick),list,target.card)
  local rows={}
  for i,c in ipairs(list) do
    c.protection=protection
    c.set=order.suppression_set(seen,c)
    c.estimate=order.estimate(s,wave,c,c.set,tick)
    c.cost=c.estimate.time_under_fire
    rows[i]={corridor=c,index=i}
  end
  table.sort(rows,function(a,b)
    local ka,kb=a.corridor.estimate.killable,b.corridor.estimate.killable
    if ka~=kb then return ka end
    if ka and a.corridor.cost~=b.corridor.cost then return a.corridor.cost<b.corridor.cost end
    if KINDS[a.corridor.kind]~=KINDS[b.corridor.kind] then return KINDS[a.corridor.kind]<KINDS[b.corridor.kind] end
    return a.index<b.index
  end)
  for i,row in ipairs(rows) do list[i]=row.corridor end
  return list
end

-- The base's seen turrets as their ids in order.
local function sightings(s,wave)
  local ids={}
  for i,t in ipairs(targets.seen(s,wave.base)) do ids[i]=t.id end
  table.sort(ids)
  return table.concat(ids,',')
end

-- The wave's candidate corridors to its target, killable first by
-- suppression cost: worked out again at once for another target, and for
-- a changed set of seen turrets once 120 ticks have passed.
function order.corridors(s,wave,tick)
  local planned=wave.planned
  local seen=sightings(s,wave)
  if planned and planned.target==wave.target and (planned.seen==seen or tick-planned.tick<REPLAN) then
    return planned.corridors
  end
  local list=plan(s,wave,tick)
  wave.planned={tick=tick,target=wave.target,seen=seen,corridors=list}
  return list
end

return order
