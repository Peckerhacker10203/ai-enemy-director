-- The supply graph only describes publicly available game rules. A node
-- needs an enabled recipe, usable infrastructure and every ingredient.
local supply={}
local indexed,dependents
local function index(graph)
  if indexed==graph then return dependents end
  local by_input={}
  for i,r in ipairs(graph.rules) do
    for _,input in ipairs(r.requires or {}) do
      by_input[input]=by_input[input] or {}
      table.insert(by_input[input],i)
    end
  end
  indexed,dependents=graph,by_input
  return by_input
end
local function admitted(rule,force,surface,map,properties)
  if rule.recipe and (not force.recipes[rule.recipe] or not force.recipes[rule.recipe].enabled) then return false end
  if rule.source then
    local settings=map.autoplace_settings and map.autoplace_settings[rule.layer or 'entity']
    if settings and settings.treat_missing_as_default==false and not (settings.settings or {})[rule.prototype or rule.source] then return false end
    local control=(map.autoplace_controls or {})[rule.source]
    if control and (control.size==0 or control.frequency==0 or control.richness==0) then return false end
  end
  for _,c in ipairs(rule.conditions or {}) do
    local value=properties[c.property]
    if value==nil then
      value=surface.get_property(c.property)
      properties[c.property]=value
    end
    if not value or (c.min and value<c.min) or (c.max and value>c.max) then return false end
  end
  return true
end
function supply.maximum(graph,force,surface,enemy_range)
  if not graph or not surface then return 0 end
  local deps=index(graph)
  local map=surface.map_gen_settings or {}
  local left,known,queue,properties={},{},{},{}
  local function apply(i)
    local r=graph.rules[i]
    if admitted(r,force,surface,map,properties) then
      for _,out in ipairs(r.yields) do
        if not known[out] then known[out]=i;queue[#queue+1]=out end
      end
    end
  end
  for i,r in ipairs(graph.rules) do
    left[i]=#r.requires
    if left[i]==0 then apply(i) end
  end
  local at=1
  while at<=#queue do
    for _,i in ipairs(deps[queue[at]] or {}) do
      left[i]=left[i]-1
      if left[i]==0 then apply(i) end
    end
    at=at+1
  end
  local max=0
  for name,c in pairs(graph.counters) do
    if known['counter:'..name] and c.min<c.range and (not enemy_range or c.min<=enemy_range) then max=math.max(max,c.range) end
  end
  return max,known
end

-- Retain only the successful derivations used to unlock a branch. A later
-- quote checks these same recipes and surface conditions without rebuilding
-- thousands of unrelated production paths. A new alternative can enter
-- after research changes or during the periodic full recomputation.
function supply.proof(graph,known,targets)
  local kept,proof={},{}
  local function trace(key)
    local i=known[key]
    if not i or kept[i] then return end
    kept[i]=true
    local rule=graph.rules[i]
    if rule.recipe or rule.source or rule.conditions then proof[#proof+1]=i end
    for _,req in ipairs(rule.requires) do trace(req) end
  end
  for _,key in pairs(targets) do trace(key) end
  table.sort(proof)
  return proof
end

function supply.valid(graph,proof,force,surface)
  local map,props=surface.map_gen_settings or {},{}
  for _,i in ipairs(proof) do
    if not graph.rules[i] or not admitted(graph.rules[i],force,surface,map,props) then return false end
  end
  return true
end
return supply
