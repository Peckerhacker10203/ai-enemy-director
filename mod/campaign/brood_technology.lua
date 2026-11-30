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

local function counter_reach(force,refresh)
  local prototype=prototypes and prototypes.mod_data and prototypes.mod_data["fed-nauvis-counter-supply"]
  local surface=game.surfaces and game.surfaces.nauvis
  if not prototype or not surface then return end
  graph=graph or prototype.data
  local cache=storage.fed_counter_supply
  if not cache or cache.schema~=2 then
    cache={schema=2,forces={}}
    storage.fed_counter_supply=cache
  end
  local old=cache.forces[force.index]
  if old and old.expires and game.tick<old.expires and
      ((not refresh and old.checked==game.tick) or supply.valid(graph,old.proof,force,surface)) then
    old.checked=game.tick
    return old.result
  end
  local ranges={}
  local function register(key,name)
    local e=prototypes.entity[name]
    if e and e.attack_parameters then ranges[name]={branch=key,distance=e.attack_parameters.range} end
  end
  for key,node in pairs(units.nodes) do register(key,node.name) end
  for _,worm in ipairs(units.fortifications) do register(worm.name,worm.name) end
  local _,known=supply.maximum(graph,force,surface)
  local result={armed=false,piercing=known["item:piercing-rounds-magazine"]~=nil}
  local targets={}
  if result.piercing then targets.piercing="item:piercing-rounds-magazine" end
  for name,c in pairs(graph.counters) do
    local proof_key="counter:"..name
    local target=c.target and ranges[c.target]
    if target and known[proof_key] then
      local key,d=target.branch,target.distance
      if units.nodes[key] then
        result.armed=true
        if not targets.armed or proof_key<targets.armed then targets.armed=proof_key end
      end
      local mobile_melee=key=="armored" or key=="runner"
      if c.range>=d+2 and (mobile_melee or c.min<=d) then
        result[key]=true
        if not targets[key] or proof_key<targets[key] then targets[key]=proof_key end
      end
    end
  end
  cache.forces[force.index]={result=result,proof=supply.proof(graph,known,targets),checked=game.tick,expires=game.tick+300}
  return result
end

local function enabled(force,name)
  local recipe=force.recipes and force.recipes[name]
  return recipe and recipe.enabled
end

local function reach(name)
  local prototype=prototypes and prototypes.entity and prototypes.entity[name]
  return prototype and prototype.attack_parameters and prototype.attack_parameters.range
end

-- Scouts deal no damage, so they need no human counter and stay allowed.
function tech.allowed(enemy,refresh)
  local stages={scout=true,ranged=true,runner=true,armored=true,siege=true,["siege-ii"]=true,stagger=true,["breach-reserve"]=true}
  for _,worm in ipairs(units.fortifications) do stages[worm.name]=true end
  local reserve,siege=reach(units.nodes.ranged.name),reach(units.nodes.siege.name)
  local gun,laser,flame=reach("gun-turret"),reach("laser-turret"),reach("flamethrower-turret")
  local checked,has_players,hostile={},false,false
  local function consider(force)
    if not force or force==enemy or force==game.forces.neutral or checked[force.index]
      or enemy.get_friend(force) or enemy.get_cease_fire(force) then return end
    checked[force.index]=true
    hostile=true
    local supplied=counter_reach(force,refresh)
    if supplied then
      stages.runner=stages.runner and supplied.runner
      stages.armored=stages.armored and supplied.armored and (supplied.piercing or supplied.siege)
      for _,worm in ipairs(units.fortifications) do stages[worm.name]=stages[worm.name] and supplied[worm.name] end
      for _,branch in ipairs{"ranged","siege","siege-ii"} do stages[branch]=stages[branch] and supplied[branch] end
      stages.stagger=stages.stagger and supplied.armed
      stages["breach-reserve"]=stages["breach-reserve"] and supplied.armed
      return
    end
    stages["siege-ii"],stages.stagger,stages["breach-reserve"]=nil,nil,nil
    for _,worm in ipairs(units.fortifications) do stages[worm.name]=nil end
    local gun_ready=gun and enabled(force,"gun-turret")
    local longer=math.max(enabled(force,"laser-turret") and laser or 0,
      enabled(force,"flamethrower-turret") and flame or 0)
    stages.runner=stages.runner and gun_ready
    stages.ranged=stages.ranged and gun_ready and reserve and math.max(gun,longer)>=reserve+2
    local counter=gun_ready and siege and longer>=siege+2
    stages.armored=stages.armored and gun_ready and (enabled(force,"piercing-rounds-magazine") or counter)
    stages.siege=stages.siege and counter
  end
  if game and game.forces and enemy then
    for _,player in pairs(game.players or {}) do
      has_players=true
      consider(player.force)
    end
    if not has_players then consider(game.forces.player) end
  end
  return hostile and stages or {scout=true}
end

return tech
