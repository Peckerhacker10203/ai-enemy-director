require("campaign.brood_final").complete(data.raw,mods)
if data.raw.unit["fed-siege-ii-spitter"] then
  local graph=require("campaign.brood_catalog").build(data.raw)
  data:extend{{type="mod-data",name="fed-nauvis-counter-supply",data=graph}}
end
