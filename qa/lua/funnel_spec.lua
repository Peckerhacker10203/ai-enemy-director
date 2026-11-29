-- Support counts of the scouting and raid funnel, and their admin-only export.
storage={}
local funnel=require("field.funnel")
local keys={"recon_launched","recon_returned","recon_lost","recon_timeout","cards_delivered",
  "leads_offered","leads_chosen","leads_mustered","leads_departed","leads_confirmed","paid_objective_hits",
  "command_failures","command_reissues","lost_routes","escorts_offered","escorts_launched",
  "scouts_hatched_auto","scouts_hatched_model"}

local fresh=funnel.status()
local listed=0
for _ in pairs(fresh) do listed=listed+1 end
assert(listed==#keys,"The funnel must report exactly the allowed counts")
for _,key in ipairs(keys) do assert(fresh[key]==0,key.." must start at zero") end
assert(storage.fed_funnel==nil,"Reading the funnel created storage")

funnel.count("recon_launched")
funnel.count("recon_launched")
assert(funnel.status().recon_launched==2,"Counting twice did not yield 2")
funnel.count("cards_delivered",3)
assert(funnel.status().cards_delivered==3,"An explicit amount was not added")
for _,key in ipairs(keys) do funnel.count(key) end

local ok,message=pcall(funnel.count,"recon_lanched")
assert(not ok and tostring(message):find("recon_lanched",1,true),"An unknown count was accepted")
assert(storage.fed_funnel.recon_lanched==nil,"An unknown count reached storage")

local copy=funnel.status()
copy.recon_launched=99
copy.unlisted=1
assert(storage.fed_funnel.recon_launched==3 and funnel.status().recon_launched==3 and funnel.status().unlisted==nil,
  "Mutating the status changed storage")

-- A save from before the funnel existed gains it on its first count.
storage={fed_combat={alarms=4}}
funnel.count("paid_objective_hits")
assert(storage.fed_funnel.paid_objective_hits==1 and storage.fed_combat.alarms==4,"A legacy save did not gain the funnel")

local exported
remote={call=function() return {status="ready",funnel=funnel.status()} end}
script={active_mods={base="2.1.25",director="0.11.0"},mod_name="director"}
helpers={table_to_json=function(value) exported=value return "{}" end,write_file=function() end}
local report=require("interface.support_report")
local viewer={index=1,admin=false,print=function() end}
report.export(viewer)
assert(exported.funnel==nil,"The funnel was disclosed to an ordinary player")
viewer.admin=true
report.export(viewer)
assert(exported.funnel and exported.funnel.paid_objective_hits==1 and exported.funnel.recon_launched==0,
  "The admin support report lost the funnel")
print("PASS funnel counts, unknown keys, status copies, legacy saves and admin-only export")
