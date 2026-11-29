-- Called on a directly observed objective. Only its own current work and the
-- public properties of its outputs are evidence of what this facility makes.
local weapons=require('compat.weapons')
local units=require('campaign.brood_units')
local purpose={}
local turrets={turret=true,['ammo-turret']=true,['electric-turret']=true,['fluid-turret']=true,['artillery-turret']=true}
local crafting={['assembling-machine']=true,furnace=true,['rocket-silo']=true}
local fluids
local function turret_fluid(name)
  if not fluids then
    fluids={}
    if prototypes and prototypes.get_entity_filtered then
      for _,proto in pairs(prototypes.get_entity_filtered{{filter='type',type='fluid-turret'}}) do
        for _,fluid in ipairs(proto.attack_parameters and proto.attack_parameters.fluids or {}) do
          fluids[fluid.type]=true
        end
      end
    end
  end
  return fluids[name]
end

local function product_use(product)
  if product.type=='fluid' then
    if turret_fluid(product.name) then return 'turret fuel' end
  else
    local item=prototypes and prototypes.item and prototypes.item[product.name]
    if item then
      if item.type=='ammo' then return 'ammunition' end
      if item.type=='gun' then return 'weapon' end
      if item.place_result and turrets[item.place_result.type] then return 'turret' end
    end
  end
end

function purpose.observe(e,observer)
  local kind,role=e.type,weapons.facility_roles[e.type]
  local working=e.status~=nil and e.status==defines.entity_status.working
  -- A pole distributes power but produces none. It ranks with idle production.
  if kind=='electric-pole' then return 2,'power distribution' end
  if role=='power' or kind=='electric-energy-interface' and e.power_production>0 then
    return 5,kind=='accumulator' and 'power storage' or 'power supply'
  end
  if working and crafting[kind] and e.get_recipe then
    local recipe=e.get_recipe()
    for _,product in ipairs(recipe and recipe.products or {}) do
      local use=product_use(product)
      if use then return 4,use..' production ('..product.name..')' end
    end
  elseif working and kind=='mining-drill' and observer then
    local resource=e.mining_target
    if resource and resource.valid then
      local radius=observer.type=='unit' and units.sight(observer) or 36
      local x,y=resource.position.x-observer.position.x,resource.position.y-observer.position.y
      if x*x+y*y<=radius*radius then
        for _,product in ipairs(resource.prototype.mineable_properties.products or {}) do
          if product.type=='fluid' and (product.name=='crude-oil' or turret_fluid(product.name)) then
            return 4,'fuel extraction ('..product.name..')'
          end
        end
      end
    end
  end
  if role then return working and 3 or 2,role end
  if kind=='radar' then return 1,'surveillance' end
  if turrets[kind] or kind=='wall' or kind=='gate' then return 1,'defense' end
  return 0,'infrastructure'
end

return purpose
