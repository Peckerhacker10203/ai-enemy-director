local startup=settings.startup
local hatching=startup["fed-native-hatching"].value
require("campaign.native_economy").hatching(data.raw["unit-spawner"], hatching)
-- Normal nests hatch role units where the player turns them on; tier 5 only with
-- Nightmare hatching.
require("campaign.role_spawners").apply(data.raw["unit-spawner"], startup["fed-native-roles"].value, hatching)
data:extend{
  {type="mod-data",name="fed-nauvis-counter-supply",data=require("campaign.brood_catalog").build(data.raw)},
  -- Read after every other mod's data stage, so slots and ranges are final.
  {type="mod-data",name="fed-roles",data=require("campaign.role_prototypes").catalog(data.raw)},
  -- The damage of turrets that carry their own ammunition, for the target
  -- order's estimates (5.2.14).
  {type="mod-data",name="fed-turret-priors",data=require("campaign.turret_priors").build(data.raw)}
}
