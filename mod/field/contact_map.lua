local observations = {}
local weapons=require('compat.weapons')
local purpose=require('field.target_purpose')
local units=require('campaign.brood_units')
local origin_sight = 36
local families=require("compat.enemy_families")

local function distance2(a,b)
  local x, y = a.x-b.x, a.y-b.y
  return x*x+y*y
end

function observations.sector(position)
  return "nauvis/"..math.floor(position.x/32)..","..math.floor(position.y/32)
end

function observations.is_nest(n)
  return n and n.valid and families.is_nest(n.name) and n.force == game.forces.enemy and
    n.surface.name == "nauvis"
end

function observations.hostile(observer, target)
  if not (target and target.valid and target.surface == observer.surface and target.destructible
      and target.health and target.health > 0) then return false end
  local own, other = observer.force, target.force
  return own ~= other and other ~= game.forces.neutral and
    not own.get_friend(other) and not own.get_cease_fire(other)
end

function observations.at_nest(nest, target)
  return observations.hostile(nest, target) and distance2(nest.position,target.position) <= origin_sight^2
end

-- A saturated circular query returns the first native matches. Sample each
-- quarter of the same view before ranking, with a fixed extra read budget.
local function visible_entities(observer,radius,types,limit,forces)
  local origin=observer.position
  local surface=observer.surface
  local first=surface.find_entities_filtered{position=origin,radius=radius,type=types,force=forces,limit=limit}
  if #first<limit then return first end
  local united,seen={},{}
  local function add(found)
    for _,entity in ipairs(found) do
      local id=entity.unit_number
      if id and not seen[id] and distance2(origin,entity.position)<=radius^2 then
        seen[id]=true
        united[#united+1]=entity
      end
    end
  end
  for x=-1,1,2 do
    for y=-1,1,2 do
      local corner={x=origin.x+x*radius,y=origin.y+y*radius}
      local area={{math.min(origin.x,corner.x),math.min(origin.y,corner.y)},
        {math.max(origin.x,corner.x),math.max(origin.y,corner.y)}}
      add(surface.find_entities_filtered{area=area,type=types,force=forces,limit=math.ceil(limit/4)})
    end
  end
  add(first)
  united.saturated=true
  return united
end

function observations.structures(nest, tick)
  local targets = {}
  for _, e in ipairs(visible_entities(nest,origin_sight,"radar",12)) do
    if observations.at_nest(nest,e) then
      targets[#targets+1] = {id=e.unit_number, entity=e, position=e.position, seen=tick}
    end
  end
  table.sort(targets, function(a,b)
    local da, db = distance2(nest.position,a.position), distance2(nest.position,b.position)
    return da < db or (da == db and a.id < b.id)
  end)
  return targets
end

local industries=weapons.facilities
local defenses=weapons.defenses
local weapon_class={["ammo-turret"]="G",["electric-turret"]="L",["fluid-turret"]="F"}
local cover_code={G=1,L=2,F=3,W=4}

-- Estimate nominal coverage from a direct sighting. Magazine contents, power
-- and targets beyond the observer's view are not queried.
local in_fire_arc=weapons.covers
local cardinal={'N','NNE','NE','ENE','E','ESE','SE','SSE','S','SSW','SW','WSW','W','WNW','NW','NNW'}
function observations.has(front,class)
  return type(front)=='string' and front:find('|'..class..'=',1,true)~=nil
end
function observations.brief(front)
  if not front or front=='unknown' then return 'unknown defenses' end
  local parts={}
  for class,n,hex in front:gmatch('|([%w-]+)=(%d+)@?(%x*)') do
    local dirs={}
    local mask=tonumber(hex,16) or 0
    for i,label in ipairs(cardinal) do if math.floor(mask/2^(i-1))%2==1 then dirs[#dirs+1]=label end end
    parts[#parts+1]=n..' '..class..(#dirs>0 and ' facing '..table.concat(dirs,'/') or '')
  end
  local g,l,f,w=front:match('^G(%d+)L(%d+)F(%d+)W(%d+)')
  local water=front:match('T(%d+)')
  local detail=#parts>0 and ('Seen '..table.concat(parts,', ')..'. ') or ''
  return detail..'Cover MG/laser/flame/wall '..table.concat({g or '?',l or '?',f or '?',w or '?'},'/')..
    (water and ('. Water samples '..water..'/3') or '')..(front:sub(-1)=='+' and ' (partial)' or '')..
    '. Firing/loading unknown.'
end

-- Route samples change with the observer's direction of travel. A scout
-- approaching a reported plant can still identify the defenses at the plant.
function observations.same_destination(a,b)
  if a==b then return true end
  if not a or not b then return false end
  local function destination(front) return (front:gsub('T%d+',''):gsub('R%x+','')) end
  return destination(a)==destination(b)
end

function observations.front_key(observer,target,visible)
  if not (observer and observer.valid and target and target.valid and observer.surface==target.surface) then
    return 'unknown',0
  end
  local sight=observer.type=='unit' and observer.prototype and units.sight(observer) or origin_sight
  if distance2(observer.position,target.position)>sight^2 then return 'unknown',0 end
  visible=visible or visible_entities(observer,sight,defenses,48)
  local counts={G=0,L=0,F=0,W=0}
  local layout,route_layout,extra,guns,approach_guns=0,0,0,0,0
  local approach={}
  for i=1,3 do
    local a,b=observer.position,target.position
    approach[i]={x=a.x+(b.x-a.x)*i/4,y=a.y+(b.y-a.y)*i/4}
  end
  local seen,details={},{}
  local function record(e)
    local id=e.unit_number or e
    if seen[id] then return end
    seen[id]=true
    if e==target or (observations.hostile(observer,e) and distance2(observer.position,e.position)<=sight^2) then
      local p=weapons.of(e)
      local wall=e.type=='wall' or e.type=='gate'
      if not p.stationary and not wall then return end
      local detailed=p.class~='gun' and p.class~='laser' and p.class~='flame' and p.class~='wall' and p.class~='gate'
      -- A foreign emplacement with an unknown weapon is named only by its
      -- delivery platform. Never interpret its supply as a firing mechanism.
      if detailed then
        local row=details[p.class] or {count=0,mask=0}
        details[p.class]=row
        row.count=row.count+1
        if p.turn_range<1 then
          local bit=2^(e.direction or 0)
          if math.floor(row.mask/bit)%2==0 then row.mask=row.mask+bit end
        end
      end
      local source,facing,quality=e.position,e.direction,e.quality and e.quality.range_multiplier
      local goal_covered=p.offensive and weapons.arc(p,source,facing,target.position,quality)
      local class
      if wall and distance2(e.position,target.position)<=8^2 then class='W'
      elseif goal_covered then
        guns=guns+1
        if detailed and (p.known or not weapon_class[e.type]) then extra=extra+1
        else class=weapon_class[e.type] end
      end
      local covers_route=false
      if p.offensive and not goal_covered then
        for _,sample in ipairs(approach) do
          if weapons.arc(p,source,facing,sample,quality) then
            approach_guns=approach_guns+1
            covers_route=true
            break
          end
        end
      end
      if class then
        counts[class]=class=='W' and 1 or math.min(3,counts[class]+1)
      end
      if e~=target and (class or detailed or covers_route) then
        -- Coarse relative positions allow a repaired replacement in the same
        -- layout to be compared. Moving a covering turret can start a new trial.
        local x=math.floor((e.position.x-target.position.x)/6+.5)+16
        local y=math.floor((e.position.y-target.position.y)/6+.5)+16
        local facing=p.turn_range<1 and e.direction or 0
        local code=cover_code[class] or (not detailed and cover_code[weapon_class[e.type]]) or 5
        if detailed then for i=1,#p.class do code=(code*31+p.class:byte(i))%251 end end
        local cell=((code*32+x)*32+y)*16+(facing or 0)
        if class or detailed then layout=(layout+cell*cell)%16777213 end
        if covers_route then route_layout=(route_layout+cell*cell)%16777213 end
      end
    end
  end
  record(target)
  for _,e in ipairs(visible) do record(e) end
  local partial=visible.saturated or #visible>=48
  local tags={}
  for class,row in pairs(details) do
    tags[#tags+1]='|'..class..'='..row.count..(row.mask~=0 and string.format('@%x',row.mask) or '')
  end
  table.sort(tags)
  local terrain,wet='',0
  if observer.surface.get_tile then
    for i=1,3 do
      local a,b=observer.position,target.position
      local tile=observer.surface.get_tile(math.floor(a.x+(b.x-a.x)*i/4),math.floor(a.y+(b.y-a.y)*i/4))
      if tile and tile.collides_with and tile.collides_with('water_tile') then wet=wet+1 end
    end
    terrain='T'..wet
  end
  return string.format('G%dL%dF%dW%d%s%s%s%s%s',counts.G,counts.L,counts.F,counts.W,terrain,
      route_layout>0 and string.format('R%x',route_layout) or '',
      layout>0 and string.format('P%x',layout) or '',table.concat(tags),partial and '+' or ''),
    counts.G+counts.L+counts.F+counts.W+extra+wet+math.min(3,approach_guns)+(partial and 1 or 0),guns,approach_guns
end
local objectives={radar=true}
for _,types in ipairs{industries,defenses} do
  for _,kind in ipairs(types) do objectives[kind]=true end
end

function observations.is_objective(entity)
  return entity and entity.valid and entity.unit_number and
    (objectives[entity.type] or (entity.prototype and entity.prototype.is_building))
end

function observations.role(kind)
  if kind=='radar' then return 'surveillance' end
  if weapons.facility_roles[kind] then return weapons.facility_roles[kind] end
  return objectives[kind] and 'defense' or 'infrastructure'
end

local function hostile_forces(observer)
  local forces={}
  for _,force in pairs(game.forces) do
    if force~=observer.force and force~=game.forces.neutral and not observer.force.get_friend(force) and
        not observer.force.get_cease_fire(force) then forces[#forces+1]=force end
  end
  return forces
end

function observations.infrastructure(observer,radius)
  local types=weapons.other_building_types()
  if #types==0 then return {} end
  local forces=hostile_forces(observer)
  if #forces==0 then return {} end
  return visible_entities(observer,radius,types,12,forces)
end

-- Turrets are read by their own query of hostile turrets, so a view crowded
-- with walls, poles and machines cannot hide them. A query that fills its
-- limit is blind: it cannot show that no other turret stands in view.
function observations.turrets(observer,radius,limit)
  local forces=hostile_forces(observer)
  if #forces==0 then return {} end
  local found=observer.surface.find_entities_filtered{position=observer.position,radius=radius,
    type=weapons.turrets,force=forces,limit=limit}
  found.blind=#found>=limit or nil
  return found
end

function observations.scout_contacts(unit,sight)
  local seen=visible_entities(unit,sight,weapons.targets,48)
  local infrastructure=observations.infrastructure(unit,sight)
  for _,e in ipairs(infrastructure) do seen[#seen+1]=e end
  seen.saturated=seen.saturated or infrastructure.saturated
  return seen
end

local sight=units.sight
function observations.covered(scout,point,seen)
  if distance2(scout.position,point)>sight(scout)^2 then return true end
  seen=seen or scout.surface.find_entities_filtered{position=scout.position,radius=sight(scout),type=defenses,limit=48}
  -- Saturated scans cannot prove that a path is clear.
  if #seen>=48 then return true end
  for _,e in ipairs(seen) do
    if e.type~='artillery-turret' and observations.hostile(scout,e) and distance2(scout.position,e.position)<=sight(scout)^2
      and in_fire_arc(e,point) then return true end
  end
  return false
end

function observations.safe_leg(scout,point,seen,terrain_from)
  local a=scout.position
  local dx,dy=point.x-a.x,point.y-a.y
  local length=math.sqrt(dx*dx+dy*dy)
  if length>sight(scout) or length<1 then return false end
  seen=seen or scout.surface.find_entities_filtered{position=a,radius=sight(scout),type=defenses,limit=48}
  if observations.covered(scout,point,seen) then return false,"changed" end
  -- Inside a gun's arc a withdrawal may exit that arc. Never enter a new
  -- firing sector or re-enter one after clearing it on the same leg.
  local entered={}
  for _,e in ipairs(seen) do
    if e.type~='artillery-turret' and observations.hostile(scout,e) and weapons.of(e).offensive then
      entered[#entered+1]={gun=e,inside=in_fire_arc(e,a)}
    end
  end
  if terrain_from==nil then terrain_from=4 end
  if not terrain_from and #entered==0 then return true end
  local steps=math.ceil(length*2)
  for i=1,steps do
    local q={x=a.x+dx*i/steps,y=a.y+dy*i/steps}
    if terrain_from and i>=terrain_from and scout.surface.entity_prototype_collides(scout.name,q,false) then return false end
    for _,row in ipairs(entered) do
      local inside=in_fire_arc(row.gun,q)
      if inside and not row.inside then return false,"changed" end
      row.inside=inside
    end
  end
  return true
end

-- Clip the sighted line segment against the observed collision box. Checking
-- wall centers alone misses oblique shots at corners and invents blocked gaps.
local function intersect(a,b,box)
  local lo,hi=0,1
  for _,axis in ipairs{'x','y'} do
    local v=b[axis]-a[axis]
    local min,max=box.left_top[axis],box.right_bottom[axis]
    if v==0 then
      if a[axis]<min or a[axis]>max then return end
    else
      local x,y=(min-a[axis])/v,(max-a[axis])/v
      lo,hi=math.max(lo,math.min(x,y)),math.min(hi,math.max(x,y))
      if lo>hi then return end
    end
  end
  if lo>0 and lo<1 then return lo end
end
function observations.blocking_wall(shooter,target)
  if not weapons.active('combat-mechanics-overhaul') or not shooter.valid or not target.valid or
    shooter.surface~=target.surface or distance2(shooter.position,target.position)>sight(shooter)^2 then return end
  local worm=shooter.type=='turret' and shooter.name:find('worm',1,true)
  if not worm and not (shooter.type=='unit' and shooter.name:find('spitter',1,true)) then return end
  local enabled=settings.startup[worm and 'worm-spit-blockable' or 'spitter-spit-blockable']
  if not enabled or not enabled.value or not weapons.of(shooter).projectile then return end
  local best,first
  for _,wall in ipairs(shooter.surface.find_entities_filtered{position=shooter.position,radius=sight(shooter),type={'wall','gate'},limit=48}) do
    local mask=wall.prototype and wall.prototype.collision_mask
    if wall~=target and observations.hostile(shooter,wall) and wall.bounding_box and
        ((not mask and wall.type=='wall') or (mask and mask.layers and mask.layers.projectile)) and
        (wall.type~='gate' or not wall.is_opened()) then
      local t=intersect(shooter.position,target.position,wall.bounding_box)
      if t and (not first or t<first or (t==first and wall.unit_number<best.unit_number)) then first,best=t,wall end
    end
  end
  return best
end
function observations.can_strike(unit,target)
  local p=weapons.of(unit)
  local d=distance2(unit.position,target.position)
  local reach=math.min(p.range,p.flight_range or p.range)
  return reach>0 and d<=reach^2 and d>=p.min_range^2 and not observations.blocking_wall(unit,target)
end

-- A nest confirms only what it sees itself. Reports from beyond its sight
-- become leads, which confirm their goal on arrival.
function observations.confirmed(nest,target)
  return observations.is_objective(target) and observations.at_nest(nest,target)
end

-- Every sighting is ordered the same way: observed risk, then purpose, then
-- squared distance from the viewpoint, then id. A card without observed risk
-- (a reported hit, an old save, a changed ruleset) follows the observed ones.
function observations.rank_sighting(a,b)
  if (a.risk==nil)~=(b.risk==nil) then return b.risk==nil end
  if a.risk~=b.risk then return a.risk<b.risk end
  if a.purpose_rank~=b.purpose_rank then return a.purpose_rank>b.purpose_rank end
  if a.distance~=b.distance then return a.distance<b.distance end
  return a.id<b.id
end

-- Separate bounded queries keep dense infrastructure from hiding industry.
function observations.model_targets(nest,tick)
  local sections={observations.structures(nest,tick)}
  local visible_defenses
  for _,types in ipairs{industries,defenses} do
    local visible={}
    local found=visible_entities(nest,origin_sight,types,types==defenses and 48 or 12)
    if types==defenses then visible_defenses=found end
    for _,e in ipairs(found) do
      if observations.is_objective(e) and observations.at_nest(nest,e) then
        visible[#visible+1]={id=e.unit_number,entity=e,seen=tick}
      end
    end
    sections[#sections+1]=visible
  end
  local infrastructure={}
  for _,e in ipairs(observations.infrastructure(nest,origin_sight)) do
    if observations.is_objective(e) and observations.at_nest(nest,e) then
      infrastructure[#infrastructure+1]={id=e.unit_number,entity=e,seen=tick}
    end
  end
  sections[#sections+1]=infrastructure
  local ranked={}
  for _,section in ipairs(sections) do
    for _,v in ipairs(section) do
      v.front,v.risk,v.guns,v.approach_guns=observations.front_key(nest,v.entity,visible_defenses)
      v.purpose_rank,v.purpose=purpose.observe(v.entity,nest)
      v.distance=distance2(nest.position,v.entity.position)
      ranked[#ranked+1]=v
    end
  end
  table.sort(ranked,observations.rank_sighting)
  local result,seen={},{}
  for _,entry in ipairs(ranked) do
    if not seen[entry.id] then result[#result+1]=entry;seen[entry.id]=true end
  end
  return result
end

function observations.decoy(scout,op)
  local sight=math.min(36,scout.prototype.vision_distance or 30)
  local best,nearest
  for _,radar in ipairs(scout.surface.find_entities_filtered{position=scout.position,
    radius=sight,type="radar",limit=8}) do
    if radar.unit_number~=op.objective_id and observations.hostile(scout,radar) and
      (op.phase~="feint" or op.target_id==radar.unit_number) then
      local distance=distance2(scout.position,radar.position)
      if distance>5^2 and (not nearest or distance<nearest or (distance==nearest and radar.unit_number<best.unit_number)) then
        best,nearest=radar,distance
      end
    end
  end
  return best
end

-- Restrict both obstacle sensing and the potential waypoint to the scout's
-- current view. The normal Factorio pathfinder executes the selected leg.
function observations.side_waypoint(scout, destination)
  local p = scout.position
  local dx,dy = destination.x-p.x,destination.y-p.y
  local span = math.sqrt(dx*dx+dy*dy)
  if span < 6 then return end
  local ux,uy = dx/span,dy/span
  local sight = math.min(36,scout.prototype.vision_distance or 30)
  local blockers = scout.surface.find_entities_filtered{
    position=p,radius=sight,type={"wall","cliff"},limit=48
  }
  -- Project each visible bounding box onto the route and its perpendicular.
  local bounds, first = {}, nil
  for _, obstacle in ipairs(blockers) do
    local box = obstacle.bounding_box
    local hx = (box.right_bottom.x-box.left_top.x)/2
    local hy = (box.right_bottom.y-box.left_top.y)/2
    local cx = box.left_top.x+hx-p.x
    local cy = box.left_top.y+hy-p.y
    local at = cx*ux+cy*uy
    local side = -cx*uy+cy*ux
    local width = math.abs(uy)*hx+math.abs(ux)*hy+0.6
    local b = {at=at,low=side-width,high=side+width}
    bounds[#bounds+1]=b
    if at > 2 and at < span-2 and b.low <= 0 and b.high >= 0 and
      (not first or at < first.at) then first=b end
  end
  if not first then return end
  local low,high = first.low,first.high
  for _, b in ipairs(bounds) do
    if math.abs(b.at-first.at) <= 4 then
      low=math.min(low,b.low)
      high=math.max(high,b.high)
    end
  end
  local offsets = {low-3,high+3}
  if math.abs(offsets[2]) < math.abs(offsets[1]) then offsets[1],offsets[2]=offsets[2],offsets[1] end
  for _,side in ipairs(offsets) do
    local q = {x=p.x+ux*first.at-uy*side,y=p.y+uy*first.at+ux*side}
    -- The first three tiles belong to the group's own assembly ring.
    if observations.safe_leg(scout,q,nil,6) then return q end
  end
end

local function in_corridor(position, op)
  local a,b = op.origin, op.destination
  local dx,dy = b.x-a.x,b.y-a.y
  local length2 = dx*dx+dy*dy
  local along = length2 == 0 and 0 or ((position.x-a.x)*dx+(position.y-a.y)*dy)/length2
  along = math.max(0,math.min(1,along))
  return distance2(position,{x=a.x+along*dx,y=a.y+along*dy}) <= 18^2
end

local function covered(position, defenses, scout)
  for _, defense in ipairs(defenses) do
    if observations.hostile(scout, defense) and in_fire_arc(defense,position) then return true end
  end
  return false
end

-- Solve |relative position + vehicle velocity * t| <= unit speed * t + reach.
local function intercept_time(rx, ry, vx, vy, speed)
  local reach = 2
  local a = vx*vx+vy*vy-speed*speed
  local b = 2*(rx*vx+ry*vy-reach*speed)
  local c = rx*rx+ry*ry-reach*reach
  if c <= 0 then return 0 end
  if math.abs(a) < 0.000001 then return b < 0 and -c/b or nil end
  local d = b*b-4*a*c
  if d < 0 then return end
  local t = (-b-math.sqrt(d))/(2*a)
  if t >= 0 then return t end
end

function observations.vehicles(op, scout, tick, chase_ticks)
  local p = scout.position
  local sight = math.min(36,scout.prototype.vision_distance or 30)
  local surface = scout.surface
  local extended=weapons.mobile_enabled()
  local cars = surface.find_entities_filtered{position=p,radius=sight,type=extended and weapons.carriers or "car",limit=8}
  local samples, options = {}, {}
  local defenses
  for _, car in ipairs(cars) do
    if observations.hostile(scout,car) and (extended or car.get_driver()) then
      local id, q = car.unit_number, car.position
      local dist = math.sqrt(distance2(p,q))
      local last = op.samples[id]
      samples[id] = {tick=tick,position=q,distance=dist}
      if last and tick > last.tick and tick-last.tick <= 60 then
        local dt = tick-last.tick
        local vx,vy = (q.x-last.position.x)/dt,(q.y-last.position.y)/dt
        local rx,ry = q.x-p.x,q.y-p.y
        if vx*vx+vy*vy >= 0.0004 and rx*vx+ry*vy < 0 and dist < last.distance then
          local t = intercept_time(rx,ry,vx,vy,scout.prototype.speed)
          if t and t <= chase_ticks then
            local point = {x=q.x+vx*t,y=q.y+vy*t}
            defenses = defenses or surface.find_entities_filtered{
              position=p,radius=sight,type={"ammo-turret","electric-turret","fluid-turret"},limit=12
            }
            if in_corridor(point,op) and not covered(point,defenses,scout) then
              options[#options+1]={phase="intercept",entity=car,id="intercept/"..id,time=t,
                label=extended and ('Intercept approaching observed '..car.name..' in '..math.ceil(t)..' ticks; armament unknown') or nil}
            end
          end
        end
      end
    end
  end
  op.samples = samples
  table.sort(options, function(a,b) return a.time < b.time or (a.time == b.time and a.id < b.id) end)
  return options
end

-- Sparse, relative sketch. Unknown cells stay unknown, including off-map cells.
function observations.grid(observer,target)
  local cells={}
  for y=1,5 do cells[y]={"?","?","?","?","?"} end
  local origin=observer.position
  local function mark(position,symbol)
    local x=3+math.floor((position.x-origin.x)/16+0.5)
    local y=3+math.floor((position.y-origin.y)/16+0.5)
    if cells[y] and cells[y][x] and (symbol~="#" or cells[y][x]=="?") then cells[y][x]=symbol end
  end
  for _,e in ipairs(observer.surface.find_entities_filtered{position=origin,radius=origin_sight,type=defenses,limit=32}) do
    if observations.at_nest(observer,e) then
      mark(e.position,(e.type=="wall" or e.type=="gate") and "#" or "!")
    end
  end
  mark(origin,"G")
  mark(target,"T")
  for i,row in ipairs(cells) do cells[i]=table.concat(row) end
  return cells
end

return observations
