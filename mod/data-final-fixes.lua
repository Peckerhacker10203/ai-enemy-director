require("campaign.native_economy").hatching(data.raw["unit-spawner"], settings.startup["fed-native-hatching"].value)
data:extend{
  {type="mod-data",name="fed-nauvis-counter-supply",data=require("campaign.brood_catalog").build(data.raw)},
  -- Read after every other mod's data stage, so slots and ranges are final.
  {type="mod-data",name="fed-roles",data=require("campaign.role_prototypes").catalog(data.raw)}
}
