-- What the enemy does to the player's buildings, read from engine events alone,
-- so the same code measures the base game and every arm with the mod. Buildings
-- the scripted player puts up or takes away are not counted, only those that
-- the enemy force destroyed.
local plan=require('plan')
local measure={}

local CLASS={['ammo-turret']='turrets',['electric-turret']='turrets',['fluid-turret']='turrets',['artillery-turret']='turrets',
  wall='walls',gate='walls',
  ['assembling-machine']='production',furnace='production',['mining-drill']='production',lab='production',
  ['rocket-silo']='production',
  boiler='power',generator='power',['solar-panel']='power',accumulator='power',['electric-pole']='power',
  ['offshore-pump']='power',reactor='power'}

-- Solid raw resources (ore, coal, stone, wood) in one item, by the recipes of
-- the running engine. An item without a recipe of its own name is raw itself.
-- Fluids count nothing.
local costs={}
local function raw(name)
  if costs[name] then return costs[name] end
  local recipe=prototypes.recipe[name]
  if not recipe then
    costs[name]=1
    return 1
  end
  local sum,made=0,0
  for _,part in ipairs(recipe.ingredients) do
    if part.type=='item' then sum=sum+part.amount*raw(part.name) end
  end
  for _,product in ipairs(recipe.products) do
    if product.name==name then made=made+(product.amount or (product.amount_min+product.amount_max)/2) end
  end
  costs[name]=sum/made
  return costs[name]
end

local function value(e)
  local items=e.prototype.items_to_place_this
  return items and items[1] and raw(items[1].name)*items[1].count or 0
end

local function count(counts,key,n) counts[key]=(counts[key] or 0)+(n or 1) end

-- The side of a place, with the ground in front of it.
local FRONT=32
local function zone(q,position)
  for _,place in ipairs(q.places) do
    local dx,dy=position.x-q.origin.x-place.x,position.y-q.origin.y-place.y
    if math.max(math.abs(dx),math.abs(dy))<place.half+FRONT then
      local side=math.abs(dx)>math.abs(dy) and (dx>0 and 'east' or 'west') or (dy>0 and 'south' or 'north')
      return place,side
    end
  end
end

local function nest_of(q,position)
  local best,near
  for i,nest in ipairs(q.nests) do
    local far=math.sqrt((position.x-q.origin.x-nest.x)^2+(position.y-q.origin.y-nest.y)^2)
    if not near or far<near then best,near=i,far end
  end
  return best,near
end

-- The place whose line an enemy unit has behind it: it stands deeper than the
-- last row of turrets. Within the wall is every building of a place.
local LINE=9
local function within(q,position,depth)
  for _,place in ipairs(q.places) do
    local dx,dy=position.x-q.origin.x-place.x,position.y-q.origin.y-place.y
    if math.max(math.abs(dx),math.abs(dy))<place.half-depth then return place end
  end
end

local function where(q,position)
  local place,side=zone(q,position)
  if place then return place.name..'-'..side end
  local _,near=nest_of(q,position)
  return near<48 and 'nest' or 'field'
end

function measure.new(s,q,tick,ticks)
  local kinds={}
  for _,place in ipairs(q.places) do
    for _,side in ipairs(plan.ORDER) do kinds[place.name..'-'..side]=place.kinds[side] end
  end
  return {seed=s.map_gen_settings.seed,start=tick,ticks=ticks,mods=script.active_mods,sides=kinds,
    places=q.places,nests=q.nests,
    destroyed={total=0,class={},name={},place={}},value={total=0,class={}},other_deaths={},
    inside={units=0,places={},buildings=0,value=0,class={},
      main={buildings=0,value=0,class={}},outposts={buildings=0,value=0,class={}}},
    hits={damage=0},aliens={lost=0,health=0,name={},by={},where={},nests=0,worms=0},
    groups={},member={},behind={},losses={},samples={}}
end

local function working(s)
  local n=0
  for _,e in ipairs(s.find_entities_filtered{force='player',type={'mining-drill','furnace','assembling-machine'}}) do
    if e.status==defines.entity_status.working then n=n+1 end
  end
  return n
end

-- One row every 600 ticks. Nothing is added up here that an event did not count.
function measure.sample(r,s,tick)
  if r.finished then return end
  r.samples[#r.samples+1]={tick=tick-r.start,destroyed=r.destroyed.total,value=r.value.total,aliens=r.aliens.lost,
    units=s.count_entities_filtered{force='enemy',type='unit'},
    nests=s.count_entities_filtered{force='enemy',type='unit-spawner'},
    turrets=s.count_entities_filtered{force='player',type={'ammo-turret','electric-turret'}},
    working=working(s),evolution=game.forces.enemy.get_evolution_factor(s),pollution=s.get_total_pollution()}
end

function measure.finish(r,s)
  r.finished=true
  r.member,r.behind=nil,nil
  r.values={}
  for name in pairs(r.destroyed.name) do r.values[name]=raw(prototypes.entity[name].items_to_place_this[1].name) end
  local groups={}
  for id,g in pairs(r.groups) do
    if g.sent or g.destroyed or g.damage or g.inside then
      g.id=id
      groups[#groups+1]=g
    end
  end
  table.sort(groups,function(a,b) return a.id<b.id end)
  r.groups=groups
  r.added=storage.war.player.placed
  local director=remote.interfaces['factorio-enemy-director']
  if director then r.director=remote.call('factorio-enemy-director','status') end
  helpers.write_file('war.json',helpers.table_to_json(r),false,0)
  log('WAR-RUN-FINISHED '..r.start+r.ticks)
end

-- The group an enemy unit marched in last, also after the engine dissolved it.
local function group_of(r,unit)
  local id=unit and unit.valid and unit.unit_number and r.member[unit.unit_number]
  return id and r.groups[id],id
end

-- An enemy unit that bites or dies behind the line has broken through. A wave
-- that a script divided counts as the one group it was.
local function broken(q,r,unit,tick)
  if not unit or not unit.valid or unit.type~='unit' or unit.force.name~='enemy' then return end
  local place=within(q,unit.position,LINE)
  local last=r.behind[unit.unit_number]
  if not place or last==place.name then return end
  r.behind[unit.unit_number]=place.name
  local inside,name=r.inside,place.name
  if not last then inside.units=inside.units+1 end
  inside.places[name]=inside.places[name] or tick-r.start
  local g=group_of(r,unit)
  g=g and (r.groups[g.part_of] or g)
  if g then
    g.inside=g.inside or {}
    g.inside[name]=g.inside[name] or tick-r.start
  end
end

local function damaged(q,r,event,attacked)
  local target=event.entity
  if target.force.name~='player' or not target.prototype.is_building then return end
  if not event.force or event.force.name~='enemy' or event.final_damage_amount<=0 then return end
  r.hits.damage=r.hits.damage+event.final_damage_amount
  r.hits.first=r.hits.first or event.tick-r.start
  broken(q,r,event.cause,event.tick)
  local g=group_of(r,event.cause)
  local place,side=zone(q,target.position)
  if g then
    g.damage=(g.damage or 0)+event.final_damage_amount
    g.hit=g.hit or {tick=event.tick-r.start,at=where(q,target.position)}
  end
  if place then attacked(q,event.tick,place,side,target.position) end
end

local function building_died(q,r,event,target)
  if not event.force or event.force.name~='enemy' then return count(r.other_deaths,target.name) end
  local class,worth,at=CLASS[target.type] or 'other',value(target),where(q,target.position)
  r.destroyed.total=r.destroyed.total+1
  r.destroyed.first=r.destroyed.first or event.tick-r.start
  count(r.destroyed.class,class)
  count(r.destroyed.name,target.name)
  count(r.destroyed.place,at)
  r.value.total=r.value.total+worth
  count(r.value.class,class,worth)
  local place=class~='turrets' and class~='walls' and within(q,target.position,0)
  if place then
    -- The same loss, in the total of all places and in that of its own kind of place.
    for _,inside in ipairs{r.inside,place.name=='main' and r.inside.main or r.inside.outposts} do
      inside.buildings=inside.buildings+1
      inside.value=inside.value+worth
      count(inside.class,class,worth)
    end
  end
  local g,id=group_of(r,event.cause)
  if g then
    g.destroyed=(g.destroyed or 0)+1
    g.value=(g.value or 0)+worth
  end
  r.losses[#r.losses+1]={event.tick-r.start,target.name,math.floor(target.position.x-q.origin.x),
    math.floor(target.position.y-q.origin.y),id or 0}
end

local function alien_died(q,r,event,target)
  if target.type=='unit-spawner' then r.aliens.nests=r.aliens.nests+1 return end
  if target.type=='turret' then r.aliens.worms=r.aliens.worms+1 return end
  if target.type~='unit' then return end
  r.aliens.lost=r.aliens.lost+1
  r.aliens.health=r.aliens.health+target.max_health
  count(r.aliens.name,target.name)
  count(r.aliens.by,event.cause and event.cause.name or event.force and event.force.name or 'none')
  local at=where(q,target.position)
  count(r.aliens.where,at)
  broken(q,r,target,event.tick)
  local g=group_of(r,target)
  if g then
    g.dead=g.dead or {}
    count(g.dead,at)
    g.last=event.tick-r.start
  end
  r.member[target.unit_number]=nil
end

-- run gives the state of the scene, whose record is nil until the run begins;
-- attacked hears of every hit on a building of a place.
function measure.listen(run,attacked)
  local function on(id,handle,filters)
    script.on_event(defines.events[id],function(event)
      local q=run()
      local r=q and q.record
      if r and not r.finished then handle(q,r,event) end
    end,filters)
  end
  on('on_unit_group_created',function(q,r,event)
    r.groups[event.group.unique_id]={made=event.tick-r.start,script=event.group.is_script_driven,
      nest=(nest_of(q,event.group.position))}
  end)
  on('on_unit_added_to_group',function(_,r,event)
    local id,unit=event.group.unique_id,event.unit.unit_number
    local before=r.member[unit]
    r.member[unit]=id
    local g=r.groups[id]
    if g and g.script and not g.filled and before and before~=id and r.groups[before] then
      g.part_of=r.groups[before].part_of or before
    end
    if g then g.filled=true end
    if g and g.sent then g.joined=(g.joined or 0)+1 end
  end)
  on('on_unit_group_finished_gathering',function(_,r,event)
    local g=event.group.valid and r.groups[event.group.unique_id]
    if not g or g.sent then return end
    g.sent,g.kinds=event.tick-r.start,{}
    for _,unit in ipairs(event.group.members) do count(g.kinds,unit.name) end
  end)
  on('on_entity_damaged',function(q,r,event) damaged(q,r,event,attacked) end,{{filter='type',type='unit',invert=true}})
  on('on_entity_died',function(q,r,event)
    local target=event.entity
    if target.force.name=='enemy' then alien_died(q,r,event,target)
    elseif target.force.name=='player' and target.prototype.is_building then building_died(q,r,event,target) end
  end)
end

return measure
