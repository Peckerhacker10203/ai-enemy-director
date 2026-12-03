-- Support counts of the scouting, defense and wave funnel, and their admin-only export.
storage={}
local funnel=require("field.funnel")
-- Every attack is a commanded wave (spec 5.2.12): the lead counts became wave
-- counts and the assault counts left with the assaults.
local keys={"recon_launched","recon_returned","recon_lost","recon_timeout","recon_failed","recon_unlaunched","cards_delivered",
  "waves_adopted","waves_dispatched","waves_merged","waves_released","clutches_bought","clutch_waves",
  "raids_launched","raids_ended","paid_objective_hits",
  "command_failures","command_reissues","lost_routes","escorts_offered","escorts_launched",
  "scouts_hatched_auto","scouts_hatched_model","bookings_refused","look_extensions",
  "trail_end_budget","trail_end_no_gain","trail_end_blocked","trail_end_perimeter_done","trail_end_unguarded_target","trail_end_hit",
  "trail_end_water","trail_end_lure_continue","trail_end_lost","trail_end_timeout"}
local kinds={"scout","trail","escort","relay","search","probe","survey","defend","front","wave"}

local fresh=funnel.status()
local listed=0
for key in pairs(fresh) do if key~="by_kind" then listed=listed+1 end end
assert(listed==#keys,"The funnel must report exactly the allowed counts")
for _,key in ipairs(keys) do assert(fresh[key]==0,key.." must start at zero") end
assert(next(fresh.by_kind)==nil,"A fresh funnel reported per-kind counts")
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

-- A mission kind adds a sub-count beside the unchanged total.
funnel.count("recon_launched",nil,"scout")
funnel.count("recon_launched",2,"escort")
local counted=funnel.status()
assert(counted.recon_launched==6 and counted.by_kind.recon_launched.scout==1 and counted.by_kind.recon_launched.escort==2,
  "A kind did not update both the total and its sub-count")
assert(counted.by_kind.recon_returned==nil,"A count without a kind gained a sub-count")
ok,message=pcall(funnel.count,"recon_launched",1,"raid")
assert(not ok and tostring(message):find("raid",1,true),"An unknown kind was accepted")
assert(storage.fed_funnel.recon_launched==6 and storage.fed_funnel.by_kind.recon_launched.raid==nil,
  "An unknown kind reached storage")

-- Per-kind counts follow the fixed key and kind lists, whatever the counting history.
local function fill(order)
  storage={}
  for _,kind in ipairs(order) do funnel.count("escorts_offered",1,kind) end
  funnel.count("escorts_launched",0,"escort")
  storage.fed_funnel.by_kind.escorts_offered.unlisted=5
  return funnel.status().by_kind
end
local reversed={}
for i=#kinds,1,-1 do reversed[#reversed+1]=kinds[i] end
local forward=fill(kinds)
local backward=fill(reversed)
for _,kind in ipairs(kinds) do
  assert(forward.escorts_offered[kind]==1 and backward.escorts_offered[kind]==1,kind.." sub-count missing")
end
assert(forward.escorts_offered.unlisted==nil and forward.escorts_launched==nil,"An unlisted or zero sub-count was reported")
local view=funnel.status()
view.by_kind.escorts_offered.scout=99
view.by_kind.cards_delivered={scout=1}
assert(storage.fed_funnel.by_kind.escorts_offered.scout==1 and funnel.status().by_kind.escorts_offered.scout==1 and
  funnel.status().by_kind.cards_delivered==nil,"Mutating the per-kind status changed storage")

-- A save from before the funnel existed gains it on its first count.
storage={fed_combat={alarms=4}}
assert(not pcall(funnel.count,"paid_objective_hits",1,"raid") and storage.fed_funnel==nil,
  "An unknown kind touched storage")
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
print("PASS funnel counts, mission kinds, unknown keys and kinds, status copies, legacy saves and admin-only export")

-- The released host reviews scouting episodes by the mission name scout. A
-- trail or an escort episode goes out as scout; the game's own record keeps
-- the trip's kind.
storage={fed_generation=1,fed_link={world="w",checkpoint="root",seq=0,outbox={},pending={},episode_namespace="ns"}}
local bridge=require("inference.map_session")
bridge.record("nauvis/1,0","failure",100,"trail. 1 committed. carrier lost",nil,nil,7,"trail")
bridge.record("nauvis/1,0","success",110,"escort. 3 committed.",nil,nil,8,"escort")
bridge.record("nauvis/1,0","success",120,"relay. 1 committed.",nil,nil,9,"relay")
local sent={}
for i,episode in ipairs(storage.fed_link.outbox) do sent[i]=episode.mission end
assert(table.concat(sent,",")=="scout,scout,relay","trail and escort episodes did not go out as scout: "..table.concat(sent,","))
local kept={}
for _,event in ipairs(storage.fed_recent_decisions or {}) do
  if event.event=="outcome" then kept[#kept+1]=event.mission end
end
assert(table.concat(kept,",")=="trail,escort,relay","the game's record lost the trip kinds: "..table.concat(kept,","))
assert(storage.fed_link.outbox[1].summary:find("^trail%."),"the summary lost the trip kind")
print("PASS trail and escort episodes go out to the host as scout")

-- The host drops a question with more than eight options unanswered, so the
-- game never sends one: it counts the refusal, and the support report lists it.
storage.fed_link.roles,storage.fed_link.session={operation="ready"},"s"
local nine={}
for i=1,9 do nine[i]={id="option-"..i,label="Option "..i} end
assert(not bridge.request("operation","front",1,200,150,"state",nine,"nauvis/0,0"),"a nine-option menu was sent")
assert(storage.fed_decision_counts.operation.too_many==1 and not storage.fed_link.pending["operation:front"],
  "a nine-option menu was not counted as too many")
remote={call=function() return {status="ready",decision_counts=storage.fed_decision_counts,
  recon_credits=3,recon_cap=6,recon_limit=2,active_recon=1,scent_origins=4} end}
report.export({index=1,admin=true,print=function() end})
assert(exported.decision_counts.operation.too_many==1,"the support report lost the too-many count")
local economy=exported.economy
assert(economy.recon_credits==3 and economy.recon_cap==6 and economy.recon_limit==2 and economy.active_recon==1
  and economy.scent_origins==4,"the support report lacks the reconnaissance ledger")
print("PASS a menu of more than eight options is refused and counted")
