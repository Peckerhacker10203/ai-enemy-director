-- A global swarm shares the least advanced hostile human faction's limits.
-- This is only a fairness check. No private research or map data is sent to a model.
local units=require("campaign.brood_units")
local supply=require("campaign.brood_supply")
local tech={}
local graph

function tech.invalidate()
  graph=nil
  storage.fed_counter_supply=nil
end

-- What one force can field against the swarm: a damage path to any fighting
-- role unit (armed) and, per role branch and worm, a turret that outranges it
-- by 2 tiles. A melee unit closes in, so a turret's minimum range cannot
-- shield it; a ranged unit fires from its own range, which must lie at or
-- beyond the turret's minimum range.
local function counter_reach(force,refresh)
  local surface=game.surfaces.nauvis
  graph=graph or prototypes.mod_data["fed-nauvis-counter-supply"].data
  local cache=storage.fed_counter_supply
  if not cache or cache.schema~=3 then
    cache={schema=3,forces={}}
    storage.fed_counter_supply=cache
  end
  local old=cache.forces[force.index]
  if old and old.expires and game.tick<old.expires and
      ((not refresh and old.checked==game.tick) or supply.valid(graph,old.proof,force,surface)) then
    old.checked=game.tick
    return old.result
  end
  local reach={}
  for _,name in ipairs(units.names()) do
    local branch,row=units.branch(name),units.row(name)
    if branch then reach[name]={key=branch,distance=row.range,melee=row.chassis=="biter",fights=true} end
  end
  for _,worm in ipairs(units.fortifications) do
    local e=prototypes.entity[worm.name]
    if e and e.attack_parameters then reach[worm.name]={key=worm.name,distance=e.attack_parameters.range} end
  end
  local known=supply.known(graph,force,surface)
  local result,targets={armed=false},{}
  for name,c in pairs(graph.counters) do
    local proof_key="counter:"..name
    local target=reach[c.target]
    if target and known[proof_key] then
      local key,d=target.key,target.distance
      if target.fights then
        result.armed=true
        if not targets.armed or proof_key<targets.armed then targets.armed=proof_key end
      end
      if c.range>=d+2 and (target.melee or c.min<=d) then
        result[key]=true
        if not targets[key] or proof_key<targets[key] then targets[key]=proof_key end
      end
    end
  end
  cache.forces[force.index]={result=result,proof=supply.proof(graph,known,targets),checked=game.tick,expires=game.tick+300}
  return result
end

-- The manoeuvres need a defender that can hurt the swarm at all.
local needs={stagger="armed",["breach-reserve"]="armed"}

-- A role-tier is fielded once the given evolution unlocks it, tier 5 only on
-- the Nightmare difficulty, and only while every hostile force can field a
-- turret that outranges it by 2 tiles. Scouts deal no damage, need no human
-- counter and have no branch. Without a hostile force nothing is fielded.
local function fielded(enemy,refresh,evolution)
  local stages={stagger=true,["breach-reserve"]=true}
  for _,worm in ipairs(units.fortifications) do stages[worm.name]=true end
  local nightmare=settings.global["fed-difficulty"].value=="nightmare"
  for _,name in ipairs(units.names()) do
    local branch,row=units.branch(name),units.row(name)
    if branch then stages[branch]=evolution>=row.evolution and (nightmare or not row.nightmare) end
  end
  local checked,has_players,hostile={},false,false
  local function consider(force)
    if not force or force==enemy or force==game.forces.neutral or checked[force.index]
      or enemy.get_friend(force) or enemy.get_cease_fire(force) then return end
    checked[force.index]=true
    hostile=true
    local supplied=counter_reach(force,refresh)
    for key,open in pairs(stages) do stages[key]=open and supplied[needs[key] or key] or false end
  end
  for _,player in pairs(game.players) do
    has_players=true
    consider(player.force)
  end
  if not has_players then consider(game.forces.player) end
  return hostile and stages or {}
end

-- What the swarm may hatch now: the role-tiers its evolution has unlocked.
function tech.allowed(enemy,refresh)
  return fielded(enemy,refresh,enemy.get_evolution_factor(game.surfaces.nauvis))
end

-- What a unit already in the field may stay as. Evolution only rises, so its
-- unlock gates hatching alone: a 0.20 siege-ii unit, artillery tier 4 now
-- (unlock 0.9), stays in a save between evolution 0.8 and 0.9. Evolution 1
-- unlocks every tier.
function tech.kept(enemy,refresh)
  return fielded(enemy,refresh,1)
end

return tech
