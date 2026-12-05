-- Compile final prototype relations into a portable positive supply graph.
-- Unknown scripted effects and production loops without a source grant no reach.
local catalog={}
local function product(p) return (p.type=='fluid' and 'fluid:' or 'item:')..p.name end
local function yields(o)
  local result={}
  if o and o.result then result[1]='item:'..o.result end
  for _,p in ipairs(o and o.results or {}) do
    local chance=p.independent_probability or p.probability or 1
    local shared=p.shared_probability
    if p.name and chance>0 and (not shared or shared.min<shared.max) and (p.amount or p.amount_max or 1)>0 then
      result[#result+1]=product(p)
    end
  end
  return result
end
local function fuel(e)
  if not e or e.type=='void' then return {false} end
  if e.type=='electric' then return {'power'} end
  if e.type=='burner' then
    local options={}
    for _,name in ipairs(e.fuel_categories or {e.fuel_category or 'chemical'}) do options[#options+1]='fuel:'..name end
    return options
  end
  return {}
end
local function keys(t)
  local sorted={}
  for name in pairs(t or {}) do sorted[#sorted+1]=name end
  table.sort(sorted)
  return sorted
end
-- A counter must have a positive damage path to ground units. In particular,
-- negative healing, decorative entities and unknown script triggers do not qualify.
local function hits(mask,ground)
  for _,name in ipairs(mask or {}) do if ground[name] then return true end end
  return false
end
local function damage_reach(raw,node,resist,depth,ground)
  if type(node)~='table' or depth>15 then return 0 end
  local best=0
  if node[1] then
    for _,n in ipairs(node) do best=math.max(best,damage_reach(raw,n,resist,depth+1,ground)) end
    return best
  end
  if node.force=='same' or node.force=='ally' or node.force=='friend' or (node.probability or 1)<=0 then return 0 end
  if node.trigger_target_mask and not hits(node.trigger_target_mask,ground) then return 0 end
  if node.type=='damage' then
    local d=node.damage
    return d and d.amount>0 and (resist[d.type] or 0)<100 and 1000000 or 0
  end
  for _,field in ipairs{'action','action_delivery','target_effects','actions'} do
    if node[field] then best=math.max(best,damage_reach(raw,node[field],resist,depth+1,ground)) end
  end
  for _,t in ipairs{'beam','projectile','stream'} do
    local p=node[t] and (raw[t] or {})[node[t]]
    if p then
      best=math.max(best,damage_reach(raw,p.action,resist,depth+1,ground),damage_reach(raw,p.initial_action,resist,depth+1,ground))
    end
  end
  return math.min(best,node.max_range or 1000000,node.max_length or 1000000,node.type=='line' and node.range or 1000000)
end
local function usable_round(raw,mode,resist,ground,target)
  if not mode then return end
  if mode.target_filter then
    local suitable=false
    for _,name in ipairs(mode.target_filter) do if name==target then suitable=true end end
    if not suitable then return end
  end
  local limit=damage_reach(raw,mode.action,resist,0,ground)
  if limit>0 then return {factor=mode.range_modifier or 1,limit=limit} end
end

-- Drop production branches which can never lead to any candidate counter.
local function prune(graph)
  local producers,needs,kept,queue={},{},{},{}
  for name in pairs(graph.counters) do queue[#queue+1]='counter:'..name end
  for i,r in ipairs(graph.rules) do
    for _,o in ipairs(r.yields) do producers[o]=producers[o] or {};table.insert(producers[o],i) end
  end
  local n=1
  while n<=#queue do
    local key=queue[n];n=n+1
    if not needs[key] then
      needs[key]=true
      for _,i in ipairs(producers[key] or {}) do
        if not kept[i] then
          kept[i]=true
          for _,v in ipairs(graph.rules[i].requires) do if not needs[v] then queue[#queue+1]=v end end
        end
      end
    end
  end
  local retained={}
  for i,r in ipairs(graph.rules) do if kept[i] then retained[#retained+1]=r end end
  graph.rules=retained
end
-- Derive each projectile, turret mask and range from the species that must
-- actually be hittable. A magazine restricted to one artillery spitter tier
-- proves nothing about another role or a worm standing at the same distance.
local function compile_counters(raw,target,prototype,graph,add,building)
  local resist,ground={},{}
  for _,r in ipairs(prototype.resistances or {}) do resist[r.type]=r.percent or 0 end
  for _,flag in ipairs(prototype.trigger_target_mask or {}) do ground[flag]=true end
  local rounds={}
  for _,name in ipairs(keys(raw.ammo)) do
    local ammo=raw.ammo[name]
    local modes=ammo.ammo_type and (ammo.ammo_type[1] and ammo.ammo_type or {ammo.ammo_type}) or {}
    local selected
    for _,mode in ipairs(modes) do
      if mode.source_type=='turret' then selected=mode;break end
      if not mode.source_type or mode.source_type=='default' then selected=mode end
    end
    local round=usable_round(raw,selected,resist,ground,target)
    local cat=ammo.ammo_category
    if round and cat then
      round.requirement='round:'..target..':'..cat..':'..round.factor..':'..round.limit
      rounds[cat]=rounds[cat] or {}
      rounds[cat][round.requirement]=round
      add({'item:'..name},{round.requirement})
    end
  end
  for _,kind in ipairs{'ammo-turret','electric-turret','fluid-turret'} do
    for _,name in ipairs(keys(raw[kind])) do
      local p=raw[kind][name];local a=p.attack_parameters
      if a and a.range and a.range>(a.min_range or 0) and (a.turn_range or 1)>0 and
          (not p.attack_target_mask or hits(p.attack_target_mask,ground)) and not hits(p.ignore_target_mask,ground) then
        local function register(round,input)
          local range=math.min(a.range*round.factor,round.limit)
          if range<=(a.min_range or 0) then return end
          local key=target..':'..name..':'..range
          graph.counters[key]={target=target,range=range,min=a.min_range or 0}
          building(p,input,{'counter:'..key})
        end
        if kind=='ammo-turret' then
          for _,cat in ipairs(a.ammo_categories or {a.ammo_category}) do
            for _,key in ipairs(keys(rounds[cat])) do register(rounds[cat][key],{key}) end
          end
        else
          local round=usable_round(raw,a.ammo_type,resist,ground,target)
          if round then
            if kind=='fluid-turret' then
              for _,fluid in ipairs(a.fluids or {}) do register(round,{'fluid:'..fluid.type}) end
            else register(round,{}) end
          end
        end
      end
    end
  end
end

function catalog.build(raw)
  local graph={schema=2,rules={},counters={}}
  local rules=graph.rules
  local function add(input,output,extra)
    if #output==0 then return end
    local r=extra or {};r.requires=input;r.yields=output;rules[#rules+1]=r
  end
  local planet=(raw.planet or {}).nauvis or {}
  local autoplace=(planet.map_gen_settings or {}).autoplace_settings or {}
  local on_nauvis=(autoplace.entity or {}).settings or {}
  for _,name in ipairs(keys(on_nauvis)) do
    local p=(raw.resource or {})[name] or (raw['simple-entity'] or {})[name]
    if p and p.minable then
      local req={}
      if p.type=='resource' then req={'mining:'..(p.category or 'basic-solid')} end
      if p.minable.required_fluid then req[#req+1]='fluid:'..p.minable.required_fluid end
      add(req,yields(p.minable),{source=(p.autoplace and p.autoplace.control) or name,prototype=name})
    end
  end
  -- Vanilla Nauvis creates trees from the trees control even where the planet
  -- prototype leaves its entity list implicit.
  if (raw.tree or {})['tree-01'] then add({},yields(raw.tree['tree-01'].minable),{source='trees',prototype='tree-01'}) end
  local character=(raw.character or {}).character or {}
  for _,k in ipairs(character.crafting_categories or {}) do add({},{'craft:'..k}) end
  for _,k in ipairs(character.mining_categories or {}) do add({},{'mining:'..k}) end
  for _,name in ipairs(keys(raw.recipe)) do
    local r=raw.recipe[name]
    -- 2.1 lists a recipe's categories; 2.0 names one.
    for _,category in ipairs(r.categories or {r.category or 'crafting'}) do
      local ingredients={'craft:'..category}
      for _,i in ipairs(r.ingredients or {}) do ingredients[#ingredients+1]=product(i) end
      add(ingredients,yields(r),{recipe=name,conditions=r.surface_conditions})
    end
  end
  for _,kind in ipairs(keys(raw)) do
    for _,name in ipairs(keys(raw[kind])) do
      local item=raw[kind][name]
      if item.stack_size then
        if item.place_result then add({'item:'..name},{'place:'..item.place_result}) end
        if item.fuel_value then
          for _,category in ipairs(item.fuel_categories or {item.fuel_category}) do
            add({'item:'..name},{'fuel:'..category})
          end
        end
      end
    end
  end
  local function building(p,inputs,outputs)
    for _,energy in ipairs(fuel(p.energy_source)) do
      local req={'place:'..p.name}
      if energy then req[#req+1]=energy end
      for _,input in ipairs(inputs) do req[#req+1]=input end
      add(req,outputs,{conditions=p.surface_conditions})
    end
  end
  for _,kind in ipairs{'assembling-machine','furnace','mining-drill','offshore-pump','boiler','solar-panel','generator','electric-pole'} do
    for _,name in ipairs(keys(raw[kind])) do
      local p=raw[kind][name]
      if kind=='solar-panel' then add({'place:'..name},{'generation'},{conditions=p.surface_conditions})
      elseif kind=='electric-pole' then add({'place:'..name},{'wire'},{conditions=p.surface_conditions})
      elseif kind=='generator' then
        local input=p.fluid_box and p.fluid_box.filter
        if input then add({'place:'..name,'hot:'..input},{'generation'},{conditions=p.surface_conditions}) end
      elseif kind=='boiler' then
        local input,output=p.fluid_box and p.fluid_box.filter,p.output_fluid_box and p.output_fluid_box.filter
        if input and output and p.target_temperature and p.target_temperature>=100 then building(p,{'fluid:'..input},{'hot:'..output,'fluid:'..output}) end
      elseif kind=='offshore-pump' then
        for _,tile in ipairs(keys((autoplace.tile or {}).settings)) do
          local fluid=raw.tile and raw.tile[tile] and raw.tile[tile].fluid
          if fluid and (not p.fluid or p.fluid==fluid) then
            add({'place:'..name},{'fluid:'..fluid},{source='water',layer='tile',prototype=tile,conditions=p.surface_conditions})
          end
        end
      elseif kind=='mining-drill' then
        for _,cat in ipairs(p.resource_categories or {}) do building(p,{},{'mining:'..cat}) end
      elseif not p.fixed_recipe then
        for _,cat in ipairs(p.crafting_categories or {}) do building(p,{},{'craft:'..cat}) end
      end
    end
  end
  add({'wire','generation'},{'power'})
  -- Every unit that fights in a Director clutch needs a human counter, the normal
  -- spitter's vanilla tiers too. Scouts deal no damage, and the vanilla biter is in
  -- no clutch but the nests' mix, which hatches as in the base game.
  local units,roles=require('campaign.brood_units'),require('campaign.roles')
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name=role~='scout' and role~='biter' and roles.name(role,tier)
      local target=name and (raw.unit or {})[name]
      if target then compile_counters(raw,name,target,graph,add,building) end
    end
  end
  for _,worm in ipairs(units.fortifications) do
    local target=(raw.turret or {})[worm.name]
    if target then compile_counters(raw,worm.name,target,graph,add,building) end
  end
  prune(graph)
  return graph
end
return catalog
