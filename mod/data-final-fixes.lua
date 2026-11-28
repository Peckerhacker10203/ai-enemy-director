require("campaign.brood_final").complete(data.raw,mods)
require("campaign.native_economy").hatching(data.raw["unit-spawner"], settings.startup["fed-native-hatching"].value)
if data.raw.unit["fed-siege-spitter"] then
  local graph=require("campaign.brood_catalog").build(data.raw)
  data:extend{{type="mod-data",name="fed-nauvis-counter-supply",data=graph}}
end
