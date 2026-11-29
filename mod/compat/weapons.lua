-- A profile describes what a loaded device can do. It carries no information
-- about a particular entity's magazines, equipment grid, energy or target.
local weapons={}
local verified={
  RampantArsenalFork={['2.0']='1.1.1',['2.1']='1.2.0'},
  ['combat-mechanics-overhaul']={['2.0']='0.7.2',['2.1']='0.8.0'},
  bobwarfare={['2.0']='2.1.0',['2.1']='3.0.3'},
  bobvehicleequipment={['2.0']='2.1.1',['2.1']='3.0.1'},
  ['alien-module']={['2.0']='2.1.8',['2.1']='3.0.5'}
}
local stationary={turret=true,['ammo-turret']=true,['electric-turret']=true,['fluid-turret']=true,['artillery-turret']=true}
local mobile={car=true,locomotive=true,['spider-vehicle']=true,['cargo-wagon']=true,
  ['fluid-wagon']=true,['artillery-wagon']=true}
weapons.turrets={'ammo-turret','electric-turret','fluid-turret','artillery-turret','turret'}
weapons.defenses={'ammo-turret','electric-turret','fluid-turret','artillery-turret','turret','wall','gate'}
weapons.carriers={'car','spider-vehicle','locomotive','cargo-wagon','fluid-wagon','artillery-wagon'}
-- Entity types also cover modded machines such as oil refineries and chemical plants.
weapons.facility_roles={['mining-drill']='production',['assembling-machine']='production',furnace='production',
  lab='research',['rocket-silo']='launch',boiler='power',generator='power',['burner-generator']='power',
  reactor='power',['solar-panel']='power',accumulator='power',['electric-pole']='power',roboport='logistics'}
weapons.facilities={}
for kind in pairs(weapons.facility_roles) do weapons.facilities[#weapons.facilities+1]=kind end
table.sort(weapons.facilities)
weapons.targets={'radar'}
for _,list in ipairs{weapons.facilities,weapons.defenses} do
  for _,kind in ipairs(list) do weapons.targets[#weapons.targets+1]=kind end
end
local primary_types,other_buildings={},nil
for _,kind in ipairs(weapons.targets) do primary_types[kind]=true end
function weapons.other_building_types()
  if other_buildings then return other_buildings end
  if not prototypes or not prototypes.get_entity_filtered then return {} end
  local kinds={}
  for _,p in pairs(prototypes.get_entity_filtered{{filter='building'}}) do
    if p.is_building and not primary_types[p.type] then kinds[p.type]=true end
  end
  other_buildings={}
  for kind in pairs(kinds) do other_buildings[#other_buildings+1]=kind end
  table.sort(other_buildings)
  return other_buildings
end
function weapons.active(name)
  return script and script.active_mods and script.active_mods[name]~=nil or false
end
function weapons.carrier(kind) return mobile[kind] end
function weapons.mobile_enabled()
  return weapons.active('bobvehicleequipment') or weapons.active('bobwarfare') or weapons.active('RampantArsenalFork')
end

local arsenal={['rifle-ammo-turret']='rifle',['gun-ammo-turret']='gun',['shotgun-ammo-turret']='shotgun',
  ['cannon-ammo-turret']='cannon',['rapid-cannon-ammo-turret']='cannon',['rocket-ammo-turret']='rocket',
  ['rapid-rocket-ammo-turret']='rocket',['capsule-ammo-turret']='capsule',['medic-ammo-turret']='repair',
  ['suppression-cannon-fluid-turret']='flame',['acid-cannon']='acid',['advanced-laser-electric-turret']='pulse',
  ['lightning-electric-turret']='lightning',['advanced-beam-electric-turret']='beam',['lite-artillery-turret']='artillery',
  ['mending-wall']='mending-wall',['mending-gate']='mending-gate',['reinforced-wall']='fortified-wall',
  ['reinforced-gate']='fortified-gate',['acidProof-wall']='acid-wall',['electricProof-wall']='electric-wall',
  ['laserProof-wall']='laser-wall',['explosionProof-wall']='blast-wall'}
local base={['gun-turret']='gun',['laser-turret']='laser',['flamethrower-turret']='flame',
  ['artillery-turret']='artillery',['stone-wall']='wall',gate='gate'}
local bob={['sniper-turret']='sniper',['plasma-turret']='plasma',['gun-turret']='gun',
  ['laser-turret']='laser',['artillery-turret']='artillery'}
local shapes={railgun='line',plasma='area',pulse='area',lightning='line',repair='support',artillery='artillery',
  capsule='payload',rocket='payload',acid='pool',flame='stream',beam='beam',laser='beam',tesla='chain',
  gun='magazine',sniper='magazine',rifle='magazine',cannon='magazine',shotgun='magazine'}
local family={turret='emplacement',['ammo-turret']='ammo-emplacement',['electric-turret']='electric-emplacement',
  ['fluid-turret']='fluid-emplacement',['artillery-turret']='artillery',wall='wall',gate='gate',
  ['land-mine']='mine',['combat-robot']='drone'}
local function identify(name,kind)
  if base[name] then return base[name],true end
  if weapons.active('space-age') then
    if name=='railgun-turret' then return 'railgun',true end
    if name=='tesla-turret' then return 'tesla',true end
  end
  if weapons.active('RampantArsenalFork') then
    local stem=name:match('^(.*)%-rampant%-arsenal$')
    if stem and arsenal[stem] then return arsenal[stem],true end
  end
  if weapons.active('bobwarfare') then
    local stem=name:match('^bob%-(.+)%-[1-5]$')
    if stem and bob[stem] then return bob[stem],true end
    if name=='bob-reinforced-wall' then return 'fortified-wall',true end
    if name=='bob-reinforced-gate' then return 'fortified-gate',true end
    if kind=='unit' and name:match('^bob%-robot%-.+%-drone$') then return 'drone',true end
  end
  return family[kind] or (mobile[kind] and kind) or 'unknown',false
end

-- Inspect only public prototype actions. A projectile name can be shared by
-- several weapons. It cannot identify the shooter of a damage event.
local function inspect(actions,info,depth)
  if not actions or depth>4 then return end
  for _,action in ipairs(actions.type and {actions} or actions) do
    if action.type=='line' then
      info.line_length=math.max(info.line_length or 0,action.range or 0)
      info.line_width=math.max(info.line_width or 0,action.width or 0)
    elseif action.type=='area' then info.radius=math.max(info.radius or 0,action.radius or 0) end
    for _,delivery in ipairs(action.action_delivery or {}) do
      if delivery.type=='projectile' then
        if delivery.max_range and delivery.max_range>0 then
          info.flight_range=math.max(info.flight_range or 0,delivery.max_range)
        end
        local name=delivery.projectile
        if type(name)=='string' then
          info.projectile=name
          local proj=prototypes and prototypes.entity and prototypes.entity[name]
          if proj and not info.visited[name] then
            info.visited[name]=true
            inspect(proj.attack_result,info,depth+1)
            if proj.type=='projectile' then inspect(proj.final_attack_result,info,depth+1) end
          end
        end
      end
      for _,effect in ipairs(delivery.target_effects or {}) do
        if effect.type=='nested-result' then inspect(effect.action,info,depth+1) end
      end
    end
  end
end
local function attack_for(p,kind)
  if p.attack_parameters then return p.attack_parameters end
  if kind=='artillery-turret' or kind=='artillery-wagon' then
    -- These platforms reference a gun item instead of owning attack parameters.
    for _,gun in pairs(p.guns or {}) do return gun.attack_parameters end
  end
end
local profiles={}
local ammunition
local function ammo_index()
  if ammunition then return ammunition end
  local catalog={}
  if not prototypes or not prototypes.get_item_filtered then return catalog end
  for name,item in pairs(prototypes.get_item_filtered{{filter='type',type='ammo'}}) do
    local category=item.ammo_category
    local typ=item.get_ammo_type('turret')
    if category and typ then
      local profile={name=name,visited={},range_modifier=typ.range_modifier or 1}
      inspect(typ.action,profile,0)
      profile.visited=nil
      local row=catalog[category.name] or {}
      catalog[category.name]=row
      row[#row+1]=profile
    end
  end
  for _,row in pairs(catalog) do table.sort(row,function(a,b)return a.name<b.name end) end
  ammunition=catalog
  return catalog
end
function weapons.ammunition(category) return ammo_index()[category] or {} end
local function describe(p,name,kind)
  local class,known=identify(name,kind)
  local a=attack_for(p,kind)
  local result={class=class,kind=kind,known=known,standard=base[name]~=nil,stationary=stationary[kind] or false,
    mobile=mobile[kind] or class=='drone' or false,offensive=stationary[kind] and class~='repair' or false,
    effect=shapes[class] or 'unknown',range=a and a.range or 0,min_range=a and a.min_range or 0,
    turn_range=a and a.turn_range or 1,cooldown=a and a.cooldown,delivery=a and a.type,
    ammo_categories=a and a.ammo_categories or {},visited={}}
  local ammo=a and a.ammo_type
  if ammo then inspect(ammo.action,result,0) end
  -- For the known railgun the projectile geometry is defined by its cartridge.
  if class=='railgun' and prototypes and prototypes.item then
    local cartridge=prototypes.item['railgun-ammo']
    if cartridge then
      local typ=cartridge.get_ammo_type('turret')
      if typ then inspect(typ.action,result,0) end
    end
  end
  result.visited=nil
  return result
end
function weapons.profile(p,name,kind)
  if not p then return describe({},name or '',kind or '') end
  name=name or p.name or ''
  kind=kind or p.type or ''
  -- Real Lua prototypes are immutable until Factorio reloads the Lua VM. A
  -- local memo never survives into a changed mod configuration or save file.
  if prototypes and prototypes.entity and prototypes.entity[name]==p then
    if not profiles[name] then profiles[name]=describe(p,name,kind) end
    return profiles[name]
  end
  return describe(p,name,kind)
end
function weapons.of(e) return weapons.profile(e.prototype,e.name,e.type) end
function weapons.arc(profile,source,direction,point,quality)
  local dx,dy=point.x-source.x,point.y-source.y
  local r=profile.range*(quality or 1)
  local d=dx*dx+dy*dy
  if r<=0 or d>r*r or d<profile.min_range^2 then return false end
  local arc=profile.turn_range
  if not arc or arc>=1 or d==0 then return true end
  local angle=(direction or 0)*math.pi/8
  return dx*math.sin(angle)-dy*math.cos(angle)>=math.sqrt(d)*math.cos(arc*math.pi)
end
function weapons.covers(e,position)
  local p=weapons.of(e)
  return p.offensive and weapons.arc(p,e.position,e.direction,position,e.quality and e.quality.range_multiplier)
end
local published
function weapons.summary()
  if published then return published end
  local result={integrations={},known=0,generic=0,classes={},ammunition_categories={},mobile_weapons=0,
    mobile_platforms=0,mines=0,active_defense_equipment=0}
  local base_version=script and script.active_mods and script.active_mods.base or ''
  local series=base_version:match('^(%d+%.%d+)%.')
  for name,versions in pairs(verified) do
    if weapons.active(name) then
      local active=script.active_mods[name]
      result.integrations[name]={version=active,verified_version=active==versions[series]}
    end
  end
  if prototypes and prototypes.get_entity_filtered then
    local filters={}
    for _,kind in ipairs(weapons.defenses) do filters[#filters+1]={filter='type',type=kind} end
    for _,p in pairs(prototypes.get_entity_filtered(filters)) do
      local profile=weapons.profile(p)
      local status=profile.known and 'known' or 'generic'
      result[status]=result[status]+1
      result.classes[profile.class]=(result.classes[profile.class] or 0)+1
    end
    local platforms={}
    for _,kind in ipairs(weapons.carriers) do platforms[#platforms+1]={filter='type',type=kind} end
    for _,p in pairs(prototypes.get_entity_filtered(platforms)) do
      result.mobile_platforms=result.mobile_platforms+1
      for _ in pairs(p.guns or {}) do result.mobile_weapons=result.mobile_weapons+1 end
    end
    for _ in pairs(prototypes.get_entity_filtered{{filter='type',type='land-mine'}}) do result.mines=result.mines+1 end
    for category,row in pairs(ammo_index()) do result.ammunition_categories[category]=#row end
    if prototypes.get_equipment_filtered then
      for _,equipment in pairs(prototypes.get_equipment_filtered{{filter='type',type='active-defense-equipment'}}) do
        if equipment.attack_parameters then result.active_defense_equipment=result.active_defense_equipment+1 end
      end
    end
    published=result
  end
  return result
end
return weapons
