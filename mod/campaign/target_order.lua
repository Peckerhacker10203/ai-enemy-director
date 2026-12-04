-- Target order estimates and the plan menu (spec 5.2.14): before it
-- attacks, a wave estimates from witnessed data and prototypes which seen
-- turrets it must kill and whether killing them first pays, and builds its
-- plan options. Seen turrets are the base book's defense sightings that
-- count as standing (targets.seen), less those the wave's own notes saw
-- destroyed or gone, plus those its notes alone hold standing (order.seen); a
-- sighting covers a point inside its reach, which holds the quality's range.
-- Every estimate is plain arithmetic over ordered lists, so every peer computes
-- the same numbers. The module gives no command: the plan steps come from
-- the bound steps service (wave_orders).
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
-- * Wave damage (point 4). Each member, a chain's support group included
--   (wave_roster), deals its prototype's attack per cooldown: the damage of
--   its attack's instant effects and projectiles times the damage modifier.
--   A spitter of fed-roles (units.role ranged) spits a stream, whose damage
--   the runtime does not expose: its damage is its damage modifier as acid,
--   as the role table defines it. A unit of another mod counts what its
--   prototype exposes, and nothing more.
--   Against a turret each hit counts (damage - decrease) x (1 - percent)
--   of the turret prototype's resistance to its type, at least 0; a
--   prototype without one resists nothing.
-- * Time to kill: the turret's health as seen (entity.health while a member
--   sees it, else the prototype's maximum at the quality it was seen with)
--   over the wave's DPS less the repair rate for the turret's class, in ticks
--   rounded up: the higher of the base's (book.repair) and the wave's own,
--   filed in its notes and not delivered yet, 0 when never observed or not for
--   36,000 ticks. A turret whose repair reaches the DPS is unkillable: it has
--   no time to kill, and the estimate says killable=false and holds no time
--   under fire, damage taken or cost, so no infinite number ever reaches
--   storage. Focus order (the suppression set as it is attacked): shortest time to kill, higher
--   protection value, lower unit number; unkillable turrets last. A wave
--   with a member that cannot move (speed 0) never walks a corridor that
--   enters seen reach: its estimate is killable=false as well; a walk
--   outside every reach takes no time.
-- * Time under fire: the corridor path's length inside seen reach at the
--   wave's group pace, plus the time to kill of the set.
-- * Damage taken: each seen turret fires at its class's observed rate
--   (book.fire, damage per second before its victims' resistances, while the
--   base has one of the last 36,000 ticks), else at the prior from its
--   prototype's attack with the first ammunition of its category by name. It
--   fires while the walk is inside its own reach, and on, while it covers the
--   corridor, until it dies in focus order (a turret outside the set until the
--   set is dead).
-- * Priors. A turret that carries its own ammunition (the laser's beam,
--   the flamethrower's stream, the Tesla's chain) takes its prior from the
--   fed-turret-priors mod-data, which the data stage builds from data.raw
--   (turret_priors). It is known unless the table marks it uncertain (its
--   walk missed part of the damage). Every prior counts the strongest damage
--   bonus a force hostile to the enemy holds for that turret and its ammo
--   category (LuaForce turret attack and ammo damage modifiers). Quality is
--   ignored: the prior is the normal quality's. Any other prior is known
--   only when it comes from instant, projectile or artillery damage of the
--   turret's own ammunition, or of the first magazine of an ammo turret:
--   the runtime does not expose a beam, stream or chain reliably, and the
--   first ammunition of a fluid or electric turret's category is a handheld
--   weapon's; nor is one known whose damage lies deeper than the walk
--   reads. A turret firing on the wave with an unknown prior and no observed
--   rate makes the estimate prior_known=false with a win chance of 0: an
--   unknown never raises it.
-- * A sighting whose prototype a removed mod took away stands for nothing:
--   it dies at once and deals no damage.
-- * Win chance: the share of the wave's slots alive when the set is dead.
--   Members absorb the damage weakest first (effective health against the
--   turrets' damage types after their own resistances, ties to the lower
--   unit number); an unkillable set wins nothing. high from 0.6, medium
--   from 0.3, else low.
-- * Traps of the base (ruling T37-12), for a wave that is not inside: the walk in one
--   counts as time under fire, and the share of the slots lost there is gone from the
--   win chance. What fires there nobody may have seen.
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
--   or changed repair rates in its notes, and for a changed set of seen
--   turrets at most once per 120 ticks (wave.planned); otherwise the plan
--   stands. A merge or a split drops it, since it counts the wave's units.
--   A wave already attacking keeps the corridor it chose: its re-plan
--   (point 6, order.refresh) works out only that corridor's protection, set
--   and estimate again.
-- * The plan menu (point 7, order.options) and its default: see there. Two
--   readings shape the default. The destroyed value counts the targets at
--   the objective, the same for every way to it, so among a target's
--   options with a medium or high win chance it never differs, and the
--   default is the one with the least time under fire. The direct strike
--   has the same time under fire as the suppression on its approach: it
--   kills the same set in the same time, only unfocused, so it takes more
--   damage, and a tie goes to the suppression, first in the menu.
--
-- A corridor is {kind="direct"|"left"|"right"|"weak"|"peripheral",
-- staging=, path=, exposure=, weak_point={position, radius}, section=,
-- objective=, protection=, set=, estimate=, cost=}; weak_point and section
-- only through a weak point, objective (the card) only for a peripheral
-- strike, whose path runs straight from where the wave stands.
local bases=require('field.bases')
local ordered=require('field.ordered')
local trail=require('field.trail')
local exposure=require('field.walk_exposure')
local seen_turret=require('field.seen_turret')
local deadlines=require('field.deadlines')
local traps=require('field.traps')
local breach=require('field.breach')
local intel=require('field.intelligence')
local weapons=require('compat.weapons')
local units=require('campaign.brood_units')
local roster=require('campaign.wave_roster')
local staging=require('campaign.wave_staging')
local targets=require('campaign.wave_targets')
local order={sample=4,objective_area=8,attack_radius=16,replan_ticks=120,high=0.6,medium=0.3,weak_corridors=4,
  peripheral_targets=3,further_places=6,further_turrets=48}

local SAMPLE,AREA,ATTACK_RADIUS,REPLAN=order.sample,order.objective_area,order.attack_radius,order.replan_ticks
local HIGH,MEDIUM,WEAK_CORRIDORS,PERIPHERAL=order.high,order.medium,order.weak_corridors,order.peripheral_targets
local FURTHER,CROWD=order.further_places,order.further_turrets
-- The win chances, best first.
local BANDS={high=1,medium=2,low=3}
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
-- The wave services: slots_of(name); coming(wave), true while another wave
-- of the base walks to a staging point the wave would merge at;
-- steps(wave, option), a plan option's steps.
function order.bind(given) services=given end

local function wave_services()
  return assert(services,'campaign.waves binds the target order services when it loads; require it first')
end

-- True while another wave of the base walks to a staging point the wave
-- would merge at.
function order.coming(wave) return wave_services().coming(wave) end

-- The wave's largest tracked member by collision box (ties to the lower unit
-- number): the unit a staging point must have room for.
function order.largest(wave)
  local best,area
  for _,unit in ipairs(roster.units(wave)) do
    local box=unit.prototype.collision_box
    local a=(box.right_bottom.x-box.left_top.x)*(box.right_bottom.y-box.left_top.y)
    if not best or a>area then best,area=unit,a end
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

-- How many of the points the turret covers.
local function covered(t,points)
  local x,y,limit,n=t.position.x,t.position.y,trail.reach2(t),0
  for _,p in ipairs(points) do
    if (p.x-x)^2+(p.y-y)^2<limit then n=n+1 end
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

-- The purpose ranks of the cards inside the turret's reach.
local function worth(t,cards)
  local x,y,limit,value=t.position.x,t.position.y,trail.reach2(t),0
  for _,card in ipairs(cards) do
    local p=card.position
    if (p.x-x)^2+(p.y-y)^2<limit then value=value+(card.purpose_rank or 0) end
  end
  return value
end

-- The card of the list that is the objective, as a list.
local function among(list,objective)
  for _,card in ipairs(list) do
    if objective and card.id==objective.id then return {card} end
  end
  return {}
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
  local twice=among(list,objective)
  for _,t in ipairs(turrets) do values[t.id]=worth(t,list)+worth(t,twice) end
  return values
end

-- Point 2: the seen turrets covering the corridor, which the wave attacks
-- ordered by time to kill (order.estimate's focus); listed most covered
-- samples first, ties by the corridor's protection values. counted holds the number of
-- samples by the turret's id where the caller has it (way_of).
function order.suppression_set(turrets,corridor,counted)
  local list=not counted and samples(corridor)
  local protection=corridor.protection or {}
  local rows={}
  for _,t in ipairs(turrets) do
    local n=counted and counted[t.id] or covered(t,list)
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
-- does not expose reliably, or an action deeper than that, marks the walk
-- uncertain.
local function damages(actions,walk,depth)
  if not actions then return end
  if depth>4 then
    walk.uncertain=true
    return
  end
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

-- A prototype's attack: {hits={{amount, type}}, cooldown, category,
-- uncertain} with its own ammunition, else the first of its category by
-- name, times its damage modifier; nil without attack parameters. Prototypes
-- never change while a map runs, so each is read once.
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
    local category=a.ammo_categories and a.ammo_categories[1]
    local first=not own and category and weapons.ammo(category)[1]
    if first then
      local typ=prototypes.item[first.name].get_ammo_type('turret')
      damages(typ and typ.action,walk,0)
    end
    for _,hit in ipairs(walk.hits) do hit.amount=hit.amount*(a.damage_modifier or 1) end
    result={hits=walk.hits,cooldown=a.cooldown,category=category,
      uncertain=#walk.hits==0 or walk.uncertain or not (own or proto.type=='ammo-turret')}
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

-- A seen turret's attack, its data-stage prior or else its prototype's,
-- times the hostile bonus; nil without attack parameters.
local function turret_attack(name,proto)
  local row=prior_row(name) or attack_of(name,proto)
  if not row then return end
  local factor=bonus(name,row.category)
  local hits={}
  for i,hit in ipairs(row.hits) do hits[i]={amount=hit.amount*factor,type=hit.type} end
  return {hits=hits,cooldown=row.cooldown,prior_known=not row.uncertain}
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

-- The rate the book or notes hold for the class in the field, or nil: none, or
-- one that expired (ruling T37-5).
local function rate(held,field,class,tick)
  local row=held[field] and held[field][class]
  return row and tick-row.tick<=bases.memory_ticks and row.rate or nil
end

-- What one piece of work reads of the wave once, and no longer than that: the seen
-- turrets, the current cards of its base, its members by prototype name, and for each
-- turret name what it deals and takes (gun_of).
local function view_of(s,wave,tick)
  local base=bases.get(s,wave.base)
  local view={tick=tick,base=base,book=base and base.book or {},own=wave.notes or {},seen=order.seen(s,wave),
    members=roster.units(wave),kinds={},slots=0,cards={},guns={},health={},ways={},worth={}}
  view.pace=deadlines.pace(view.members)
  for _,card in ipairs(view.book.cards or {}) do
    if card.seen<=tick and tick-card.seen<=targets.card_ticks then view.cards[#view.cards+1]=card end
  end
  local kinds,slots_of={},wave_services().slots_of
  for _,unit in ipairs(view.members) do
    local name=unit.name
    local kind=kinds[name]
    if not kind then
      kind={name=name,attack=member_attack(unit),resistances=unit.prototype.resistances,slots=slots_of(name),units={}}
      kinds[name]=kind
      view.kinds[#view.kinds+1]=kind
    end
    kind.units[#kind.units+1]={health=unit.health,number=unit.unit_number}
    view.slots=view.slots+kind.slots
  end
  for _,kind in ipairs(view.kinds) do
    table.sort(kind.units,function(a,b) return a.health<b.health or a.health==b.health and a.number<b.number end)
  end
  return view
end

-- The corridor as the seen turrets meet it: those that fire on the walk or the objective
-- area (seen), and how many of its samples each covers, by id (covered). With a limit nil
-- where more than so many do.
local function way_of(view,corridor,limit)
  local way=view.ways[corridor.path]
  if way then return way end
  local seen=trail.near_walk(view.seen,corridor.path,AREA,limit)
  if not seen then return end
  way={seen=seen,covered={},open=true}
  local points=samples(corridor)
  for _,t in ipairs(seen) do
    way.covered[t.id]=covered(t,points)
    way.open=way.open and way.covered[t.id]==0
  end
  view.ways[corridor.path]=way
  return way
end

-- The protection values against the one corridor (order.protection).
local function protection_of(view,way,objective)
  local values,twice={},among(view.cards,objective)
  for _,t in ipairs(way.open and {} or way.seen) do
    view.worth[t.id]=view.worth[t.id] or worth(t,view.cards)
    values[t.id]=view.worth[t.id]+worth(t,twice)
  end
  return values
end

-- The seen turret's kind: the damage per second the members deal to it after its
-- resistances, the repair observed, and its hits with their damage per second, observed
-- or prior. Empty for a name no loaded mod defines.
local function gun_of(view,t)
  local gun=view.guns[t.name]
  if gun then return gun end
  gun={taken={}}
  view.guns[t.name]=gun
  local proto=prototypes.entity[t.name]
  if not proto then return gun end
  gun.proto,gun.dps=proto,0
  for _,kind in ipairs(view.kinds) do
    local a=kind.attack
    if a and a.cooldown>0 then gun.dps=gun.dps+#kind.units*resisted(a.hits,proto.resistances)*60/a.cooldown end
  end
  local class=weapons.profile(proto,t.name,t.type).class
  gun.repair=math.max(rate(view.book,'repair',class,view.tick) or 0,rate(view.own,'repair',class,view.tick) or 0)
  local a=turret_attack(t.name,proto)
  gun.hits=a and a.hits or {}
  gun.raw=raw(gun.hits)
  local observed=rate(view.book,'fire',class,view.tick)
  gun.known=observed~=nil or a~=nil and a.prior_known
  gun.per_second=observed or (a and a.cooldown>0 and gun.raw*60/a.cooldown or 0)
  return gun
end

-- The share of the gun's damage that a unit of the kind takes after its resistances.
local function taken(gun,kind)
  local share=gun.taken[kind.name]
  if not share then
    share=gun.raw>0 and resisted(gun.hits,kind.resistances)/gun.raw or 1
    gun.taken[kind.name]=share
  end
  return share
end

-- The places the members see from and how far, and the box around all they see.
local function eyes(view)
  if view.eyes then return view.eyes end
  local list={left=INF,top=INF,right=-INF,bottom=-INF}
  view.eyes=list
  for i,unit in ipairs(view.members) do
    local p,sight=unit.position,units.sight(unit)
    list[i]={x=p.x,y=p.y,sight2=sight^2,unit=unit}
    list.left,list.right=math.min(list.left,p.x-sight),math.max(list.right,p.x+sight)
    list.top,list.bottom=math.min(list.top,p.y-sight),math.max(list.bottom,p.y+sight)
  end
  return list
end

-- The entity of the seen turret when a member sees its place, or nil.
local function in_sight(view,t)
  local list,p=eyes(view),t.position
  if p.x<list.left or p.x>list.right or p.y<list.top or p.y>list.bottom then return end
  for _,eye in ipairs(list) do
    if (p.x-eye.x)^2+(p.y-eye.y)^2<=eye.sight2 then
      return seen_turret.find(t.id,{name=t.name,position=p,surface=eye.unit.surface.name})
    end
  end
end

-- The turret's health as seen: the entity's while a member sees it, else
-- its prototype's maximum at the quality it was seen with. A quality whose
-- mod was removed counts as normal.
local function health(view,t,proto)
  local known=view.health[t.id]
  if known then return known end
  local e=in_sight(view,t)
  known=e and e.health or proto.get_max_health(t.quality and prototypes.quality[t.quality])
  view.health[t.id]=known
  return known
end

-- The share of the members' slots alive after the incoming damage, each
-- {amount, gun}: members absorb it weakest first.
local function survivors(view,incoming)
  if view.slots==0 then return 0 end
  local left,dead,rows=0,0,{}
  for _,row in ipairs(incoming) do left=left+row.amount end
  if left==0 then return 1 end
  for i,kind in ipairs(view.kinds) do
    local share=0
    for _,row in ipairs(incoming) do share=share+row.amount*taken(row.gun,kind) end
    rows[i]={kind=kind,factor=share/left,next=1}
  end
  while true do
    local best,least,number
    for _,row in ipairs(rows) do
      local unit=row.factor>0 and row.kind.units[row.next]
      local ehp=unit and unit.health/row.factor
      if ehp and (not best or ehp<least or ehp==least and unit.number<number) then best,least,number=row,ehp,unit.number end
    end
    if not best or left<least then return (view.slots-dead)/view.slots end
    left,dead,best.next=left-least,dead+best.kind.slots,best.next+1
  end
end

local function band(win)
  if win>=HIGH then return 'high' end
  if win>=MEDIUM then return 'medium' end
  return 'low'
end

-- The turrets the wave counts as standing: its base book's seen turrets,
-- less those its own notes (5.7.1, not delivered yet) saw destroyed or whose
-- spot they saw empty since, and the turrets only its notes hold, standing. A
-- turret the book knows is added from the notes only when the wave saw it
-- standing after another unit found its spot empty; a destroyed one never is:
-- a unit number does not come back.
function order.seen(s,wave)
  local base=bases.get(s,wave.base)
  local own,empty=wave.notes and wave.notes.defenses or {},wave.notes and wave.notes.gone or {}
  local gone,known={},{}
  for _,d in ipairs(own) do
    if d.destroyed then gone[d.id]=true end
  end
  for _,d in ipairs(base and base.book.defenses or {}) do known[d.id]=d end
  local list={}
  for _,d in ipairs(targets.seen(s,wave.base)) do
    if not gone[d.id] and not (empty[d.id] and d.seen<=empty[d.id]) then list[#list+1]=d end
  end
  for _,d in ipairs(own) do
    local held=known[d.id]
    if not d.destroyed and (not held or not held.destroyed and held.unconfirmed and d.seen>held.unconfirmed) then
      list[#list+1]=d
    end
  end
  return list
end

-- The ticks the wave needs to kill each turret of the set by its id, none for
-- one that repair keeps up: its health as seen over the members' damage less
-- the repair observed. Second whether it can kill them all.
local function times_to_kill(view,set)
  local ttk,killable={},true
  for _,t in ipairs(set) do
    local gun=gun_of(view,t)
    if not gun.proto then ttk[t.id]=0
    elseif gun.dps>gun.repair then ttk[t.id]=math.ceil(health(view,t,gun.proto)/(gun.dps-gun.repair)*60)
    else killable=false end
  end
  return ttk,killable
end

-- The turrets in focus order (point 5): the shortest time to kill first, one
-- the wave cannot kill last, ties to the higher protection value, then the
-- lower unit number.
local function in_focus_order(set,ttk,protection)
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
  return focus
end

-- The slots lost in the traps of the wave's base that the walk along the path enters,
-- and those traps. A wave that is inside has them behind it.
local function trapped(base,wave,path)
  if not base or wave.inside then return 0,{} end
  return (traps.exposure(base.book,path)),traps.circles(base.book)
end

-- Point 4: what suppressing the set on the corridor costs and gains. A
-- focused wave kills the set one by one, each turret firing until it dies;
-- an unfocused one (a direct strike) kills it in the same time, but every
-- turret of the set fires until the whole set is dead. The objective is
-- the corridor's (a peripheral strike's card), else the wave target's card.
function order.estimate(s,wave,corridor,set,tick,unfocused,view)
  view=view or view_of(s,wave,tick)
  local way,pace=way_of(view,corridor),view.pace
  local protection=corridor.protection or {}
  local ttk,killable=times_to_kill(view,set)
  local focus={}
  for i,t in ipairs(in_focus_order(set,ttk,protection)) do focus[i]=t.id end
  local hopeless={ttk=ttk,focus=focus,killable=false,win=0,band='low',destroyed_value=0}
  if not killable then return hopeless end
  local dies,killing={},0
  for _,id in ipairs(focus) do
    killing=killing+ttk[id]
    dies[id]=killing
  end
  if unfocused then
    for _,id in ipairs(focus) do dies[id]=killing end
  end
  local lost,shut=trapped(view.base,wave,corridor.path)
  for _,t in ipairs(way.seen) do shut[#shut+1]=t end
  local exposed=exposure.length(shut,corridor.path)
  -- A member that cannot move (speed 0) never walks a corridor in reach.
  if exposed>0 and not (pace>0) then return hopeless end
  local function walk(length) return length>0 and length/pace or 0 end
  local time_under_fire=walk(exposed)+killing
  local incoming,taken_all,prior_known={},0,true
  for _,t in ipairs(way.seen) do
    local gun=gun_of(view,t)
    if gun.proto then
      local fire=walk(exposure.within(t,corridor.path))+(dies[t.id] or (way.covered[t.id]>0 and killing or 0))
      if fire>0 and not gun.known then prior_known=false end
      if gun.per_second>0 and fire>0 then
        local amount=gun.per_second*fire/60
        incoming[#incoming+1]={amount=amount,gun=gun}
        taken_all=taken_all+amount
      end
    end
  end
  local win=prior_known and math.max(0,survivors(view,incoming)-(lost>0 and lost/wave.slots or 0)) or 0
  local value=0
  if band(win)~='low' then
    local goal=corridor.path[#corridor.path]
    local objective=corridor.objective or (wave.target and wave.target.card)
    for _,card in ipairs(view.cards) do
      if dist2(card.position,goal)<=AREA^2 then
        value=value+(card.purpose_rank or 0)*(objective and card.id==objective.id and 2 or 1)
      end
    end
  end
  return {ttk=ttk,focus=focus,killable=true,prior_known=prior_known,time_under_fire=time_under_fire,
    damage_taken=taken_all,win=win,band=band(win),destroyed_value=value}
end

-- The weak points of the base leading to the target, one per section, at most 4:
-- the one its card was seen through, the book's uncovered scout-filed weak
-- points near the walk, none of them a trap, then the breaches the book holds as weak
-- points near it, less those the wave saw closed.
function order.weak_points(base,wave,target,seen,tick)
  local list,taken={},{}
  local function add(p)
    local key=section(p)
    if not taken[key] and #list<WEAK_CORRIDORS and not traps.at(base.book,p) then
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
  for _,b in ipairs(breach.weak_points(book,base.anchor,target.goal,tick)) do
    if not intel.closed(wave.notes or {},b) then add(b.position) end
  end
  return list
end

-- The corridor through the weak point from the nearest staging point of the
-- first n corridors, the approaches (ties in their order).
local function through(list,n,base,p,goal,seen)
  local from,nearest
  for i=1,n do
    local c=list[i]
    local d=dist2(c.staging,p)
    if not from or d<nearest then from,nearest=c,d end
  end
  local path={point(base.anchor),from.staging,point(p),point(goal)}
  return {kind='weak',section=section(p),staging=from.staging,
    weak_point={position=point(p),radius=order.through_radius(p,seen)},path=path,exposure=(staging.exposure(base,path,seen))}
end

-- The weakest turret the wave's own members saw that it still counts as
-- standing: the first in focus order. nil without one.
function order.weakest(s,wave,tick)
  local own,set={},{}
  for _,d in ipairs(wave.notes and wave.notes.defenses or {}) do own[d.id]=true end
  for _,t in ipairs(order.seen(s,wave)) do
    if own[t.id] then set[#set+1]=t end
  end
  if not set[1] then return end
  local view=view_of(s,wave,tick)
  return in_focus_order(set,(times_to_kill(view,set)),order.protection(set,view.cards,{}))[1]
end

local function plan(s,wave,tick)
  local base=bases.get(s,wave.base)
  local target=wave.target
  if not (base and target and target.goal) then return {} end
  local view=view_of(s,wave,tick)
  local seen=view.seen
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
    for _,p in ipairs(order.weak_points(base,wave,target,seen,tick)) do list[#list+1]=through(list,approaches,base,p,target.goal,seen) end
  end
  local protection=order.protection(seen,view.cards,list,target.card)
  local rows={}
  for i,c in ipairs(list) do
    c.protection=protection
    local way=way_of(view,c)
    c.set=order.suppression_set(way.seen,c,way.covered)
    c.estimate=order.estimate(s,wave,c,c.set,tick,false,view)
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

-- The base's seen turrets as their ids in order, the holes the wave saw closed and the
-- traps of its base.
local function sightings(s,wave)
  local ids,shut={},ordered.keys(wave.notes and wave.notes.closed)
  for i,t in ipairs(order.seen(s,wave)) do ids[i]=t.id end
  table.sort(ids)
  local base=bases.get(s,wave.base)
  for _,row in ipairs(base and base.book.traps or {}) do shut[#shut+1]=section(row.position)..'='..row.lost end
  return table.concat(ids,',')..';'..table.concat(shut,' ')
end

-- The repair rates in the wave's own notes as their classes and ticks in
-- order.
local function repairs(wave)
  local rows=wave.notes and wave.notes.repair
  local list={}
  for i,class in ipairs(ordered.keys(rows)) do list[i]=class..'='..rows[class].tick end
  return table.concat(list,',')
end

-- The wave's candidate corridors to its target, killable first by
-- suppression cost: worked out again at once for another target or other
-- repair rates in its notes, and for a changed set of seen turrets once 120
-- ticks have passed.
function order.corridors(s,wave,tick)
  local planned=wave.planned
  local seen,repair=sightings(s,wave),repairs(wave)
  if planned and planned.target==wave.target and planned.repair==repair
      and (planned.seen==seen or tick-planned.tick<REPLAN) then
    return planned.corridors
  end
  local list=plan(s,wave,tick)
  wave.planned={tick=tick,target=wave.target,seen=seen,repair=repair,corridors=list}
  return list
end

-- Drops the wave's corridors when it counts other turrets now than they
-- do, so the next menu shows what it knows at this tick: the plan question
-- and its answer (wave_decisions) do not wait for the 120 ticks.
function order.renew(s,wave)
  if wave.planned and wave.planned.seen~=sightings(s,wave) then wave.planned=nil end
end

-- Point 6: the corridor worked out again for the turrets the wave counts
-- as standing now: protection values against that corridor alone, its
-- suppression set and estimate. Returns a new corridor on the same way; the
-- given one, which the plan cache and the other half of a split may share,
-- stays as it is.
function order.refresh(s,wave,corridor,tick,view)
  view=view or view_of(s,wave,tick)
  local way=way_of(view,corridor)
  local fresh={}
  for k,v in pairs(corridor) do fresh[k]=v end
  fresh.protection=protection_of(view,way,corridor.objective or (wave.target and wave.target.card))
  fresh.set=order.suppression_set(way.seen,fresh,way.covered)
  fresh.estimate=order.estimate(s,wave,fresh,fresh.set,tick,false,view)
  fresh.cost=fresh.estimate.time_under_fire
  return fresh
end

-- The repair a focused turret shows (5.2.14 repair abort): the health it was
-- given back over the ticks. Returns the turret's class and the rate per second.
function order.repair(entity,health,ticks)
  return weapons.profile(entity.prototype,entity.name,entity.type).class,health*60/ticks
end

-- The straight way to the target from where the wave stands.
local function straight(wave,target)
  local from=point(wave.group.position)
  return {kind='peripheral',staging=from,path={from,from,point(target.goal)},objective=target.card}
end

-- The peripheral strike (point 4): of the base's next candidates for the
-- wave's slots besides its own target (at most 3), the first whose
-- objective no seen turret covers and whose way enters no trap, else the first the wave
-- wins with at least a medium chance on the straight walk from where it stands. A lured
-- card, which the candidates hold last, only when it wins nowhere else, and a sector no
-- wave could walk to never. nil when none. Returns {target, corridor}.
function order.peripheral(s,wave,tick)
  local base=bases.get(s,wave.base)
  if not base then return end
  local view=view_of(s,wave,tick)
  local own=wave.target and wave.target.card
  local tried,beaten=0
  for _,t in ipairs(targets.candidates(s,wave.base,tick,wave.slots)) do
    if not (own and t.card.id==own.id) then
      tried=tried+1
      if tried>PERIPHERAL or t.last=='unreachable' or t.last and beaten then break end
      local c=order.refresh(s,wave,straight(wave,t),tick,view)
      if not trail.in_reach(view.seen,t.goal) and trapped(base,wave,c.path)==0 then return {target=t,corridor=c} end
      if not beaten and c.estimate.band~='low' then beaten={target=t,corridor=c} end
    end
  end
  return beaten
end

-- The next target of a wave that is done with its plan (point 5, rulings T37-10 and
-- T37-11), among the rows {target=, seen=, held=} in razing order, seen when a member
-- sees it now: the first whose straight way and surroundings no seen turret covers and
-- whose way enters no trap, else the one with the best win chance for the slots the wave
-- has left, at least medium. A wave that is inside takes one it sees with a low chance
-- too. Ties go to the first row. The rows marked held come only when none of the others
-- is taken. At most 6 places are estimated: a target within 16 tiles of one shares its
-- chance, and beyond them the chance counts as low. So it does where more than 48 seen
-- turrets stand on one way: they are not weighed one by one, and the plan is the strike.
-- Returns {target, corridor, held} or nil.
function order.further(s,wave,rows,inside,tick)
  local view=view_of(s,wave,tick)
  local function plan(row)
    local way=straight(wave,row.target)
    if way_of(view,way,CROWD) then way=order.refresh(s,wave,way,tick,view)
    else way.protection,way.set,way.estimate={},{},{ttk={},focus={},killable=false,win=0,band='low',destroyed_value=0} end
    return {target=row.target,held=row.held,corridor=way}
  end
  -- The turret that covers one way often covers the next, and one whose reach holds the
  -- target covers its way: both are the quickest no.
  local last
  local function open_way(row)
    local way=straight(wave,row.target)
    if trapped(view.base,wave,way.path)>0 then return false end
    local list=samples(way)
    if last and covered(last,list)>0 or trail.in_reach(view.seen,row.target.goal) then return false end
    for _,t in ipairs(trail.near_walk(view.seen,way.path,AREA)) do
      if covered(t,list)>0 then
        last=t
        return false
      end
    end
    return true
  end
  local places={}
  local function chance(row)
    for _,place in ipairs(places) do
      if dist2(place.target.goal,row.target.goal)<=ATTACK_RADIUS^2 then return place.corridor.estimate.band end
    end
    if #places>=FURTHER then return 'low' end
    places[#places+1]=plan(row)
    return places[#places].corridor.estimate.band
  end
  for _,held in ipairs{false,true} do
    local best,band
    for _,row in ipairs(rows) do
      if (row.held or false)==held and open_way(row) then return plan(row) end
    end
    for _,row in ipairs(rows) do
      if (row.held or false)==held then
        local b=BANDS[chance(row)]
        if (b<BANDS.low or inside and row.seen) and (not best or b<band) then best,band=row,b end
      end
    end
    if best then
      for _,place in ipairs(places) do
        if place.target==best.target then return place end
      end
      return plan(best)
    end
  end
end

local function seconds(ticks) return math.floor(ticks/60+.5) end
local function spoken(name) return (name:gsub('-',' ')) end

-- "2 gun turrets and 1 laser turret": the set's turrets by name, in the
-- focus order of their first appearance.
local function named(set,focus)
  local by_id,count,names={},{},{}
  for _,t in ipairs(set) do by_id[t.id]=t end
  for _,id in ipairs(focus) do
    local name=by_id[id].name
    if not count[name] then names[#names+1]=name end
    count[name]=(count[name] or 0)+1
  end
  local parts={}
  for i,name in ipairs(names) do parts[i]=count[name]..' '..spoken(name)..(count[name]>1 and 's' or '') end
  return table.concat(parts,' and ')
end

-- The estimate's part of a label: time under fire, value and win chance.
local function measured(e)
  if not e.killable then return ' · cannot kill · value 0 · win low' end
  return string.format(' · %d s under fire · value %d · win %s',seconds(e.time_under_fire),math.floor(e.destroyed_value),e.band)
end

local function option(wave,kind,suffix,label,corridor,e)
  return {id='plan:'..wave.id..':'..(suffix or kind),kind=kind,label=label..measured(e),corridor=corridor,estimate=e,
    time_under_fire=e.time_under_fire,destroyed_value=e.destroyed_value,band=e.band}
end

-- The default (point 7): the highest expected destroyed value among the
-- options with a medium or high win chance (ties to less time under fire,
-- then menu order); else wait and merge while it is offered. nil when
-- neither.
local function default(options)
  local best
  for _,o in ipairs(options) do
    if o.band=='medium' or o.band=='high' then
      if not best or o.destroyed_value>best.destroyed_value
          or (o.destroyed_value==best.destroyed_value and o.time_under_fire<best.time_under_fire) then best=o end
    end
  end
  if best then return best end
  for _,o in ipairs(options) do
    if o.kind=='merge' then return o end
  end
end

-- Point 7: the plan menu of a wave at its staging point with a fixed
-- target, at most four options, and the default's id:
-- * plan:<wave>:suppress: kill the suppression set of the best approach
--   (direct, left or right, by suppression cost) one by one, then the
--   objective; only while that set holds a turret;
-- * plan:<wave>:direct: strike the objective along that approach without
--   focus (the unfocused estimate);
-- * plan:<wave>:breach:<section>: the best corridor through a filed weak
--   point, its set killed one by one first;
-- * plan:<wave>:merge: hold for another wave of the base on its way to a
--   staging point it would merge at (coming), while the hold deadline is
--   ahead and the wave does not go now (leaving); no estimate;
-- * plan:<wave>:peripheral: only as the default, when no option has a
--   medium or high win chance, merging is not offered and the operation model
--   did not send the wave at its target (sent; ruling T37-6): a strike at the
--   peripheral target (order.peripheral);
-- * with none of these the default is the option with the best win
--   chance (ties in menu order): a wave never stops attacking (5.2.7).
-- Each option is {id, kind, label, steps, time_under_fire, destroyed_value,
-- band, corridor, estimate}, a peripheral strike's also target; an
-- unkillable estimate has no time under fire. The steps come from the
-- bound steps(wave, option). No corridor leads to the target: no
-- options and no default.
function order.options(s,wave,tick,leaving,sent)
  local list=order.corridors(s,wave,tick)
  local approach,weak
  for _,c in ipairs(list) do
    if c.kind=='weak' then weak=weak or c else approach=approach or c end
  end
  if not approach then return {} end
  local options={}
  if #approach.set>0 then
    options[#options+1]=option(wave,'suppress',nil,'Suppress '..named(approach.set,approach.estimate.focus)..', then the objective',
      approach,approach.estimate)
  end
  local unfocused=#approach.set>0 and order.estimate(s,wave,approach,approach.set,tick,true) or approach.estimate
  options[#options+1]=option(wave,'direct',nil,'Strike the objective directly',approach,unfocused)
  if weak then options[#options+1]=option(wave,'breach','breach:'..weak.section,'Breach at section '..weak.section,weak,weak.estimate) end
  local helpers=wave_services()
  if not leaving and wave.hold_deadline and tick<wave.hold_deadline and order.coming(wave) then
    options[#options+1]={id='plan:'..wave.id..':merge',kind='merge',time_under_fire=0,destroyed_value=0,
      label=string.format('Wait and merge · %d s left',seconds(wave.hold_deadline-tick))}
  end
  local chosen=default(options)
  if not chosen then
    local strike=not sent and order.peripheral(s,wave,tick)
    if strike then
      local card=strike.target.card
      chosen=option(wave,'peripheral',nil,string.format('Strike the %s at %d,%d',spoken(card.name),
        math.floor(card.position.x+.5),math.floor(card.position.y+.5)),strike.corridor,strike.corridor.estimate)
      chosen.target=strike.target
      options[#options+1]=chosen
    else
      for _,o in ipairs(options) do
        if not chosen or o.estimate.win>chosen.estimate.win then chosen=o end
      end
    end
  end
  for _,o in ipairs(options) do o.steps=helpers.steps(wave,o) end
  return options,chosen.id
end

return order
