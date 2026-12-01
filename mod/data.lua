data:extend{{type="custom-input",name="fed-expand-target-families",key_sequence="",consuming="none"}}

-- Powered arithmetic combinator with a script-owned output. The native
-- circuit connectors and electric network handle signal transmission.
local prototype='arithmetic-combinator'
local name='fed-motion-sensor'
local sensor=table.deepcopy(data.raw[prototype][prototype])
local item=table.deepcopy(data.raw.item[prototype])
local count=table.deepcopy(data.raw['virtual-signal']['signal-I'])
sensor.name=name
sensor.minable={mining_time=0.2,result=name}
sensor.fast_replaceable_group=nil
sensor.allow_copy_paste=false
sensor.next_upgrade=nil
sensor.placeable_by={item=name,count=1}
item.name=name
item.place_result=name
item.order=(item.order or '')..'-motion'
count.name='signal-fed-motion'
count.order=(count.order or '')..'-motion'
local tint={r=0.65,g=1,b=0.48,a=1}
for _,p in ipairs{sensor,item,count} do
  if p.icon then
    p.icons={{icon=p.icon,icon_size=p.icon_size or 64,tint=tint}}
    p.icon=nil
  end
end
data:extend{sensor,item,count,{
  type='recipe',name=name,enabled=false,energy_required=1,
  ingredients={{type='item',name=prototype,amount=1},{type='item',name='radar',amount=1}},
  results={{type='item',name=name,amount=1}}
}}
table.insert(data.raw.technology['circuit-network'].effects,{type='unlock-recipe',recipe=name})

-- The role units and their tinted corpses, built from the role table.
-- Normal nests hatch them only through spawner entries; vanilla units keep
-- their prototypes.
data:extend(require("campaign.role_prototypes").units(data.raw))
