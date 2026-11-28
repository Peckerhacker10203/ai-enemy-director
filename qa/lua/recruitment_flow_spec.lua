local flow=require("field.recruitment_flow")
local groups=require("field.recruitment")
local calls=0
local native={valid=true,unit_number=7}
local ai={spawner=native}
local u={valid=true,type="unit",unit_number=22,commandable=ai}
local s={}
local old=groups.eligible
groups.eligible=function(entity,nest)
  assert(entity==u and nest==native)
  calls=calls+1
  return ai.spawner==nest
end
local function birth(tick) flow.birth(s,u,native,tick) end
birth(0)
ai.spawner=nil
for i=1,39 do birth(i) end
local window=s.recruitment_flow[1]
assert(window.births==40 and window.bound_at_birth==1 and window.detached_at_birth==39)
assert(calls==8 and window.sampled==8 and window.eligible_at_birth==1)
local group={valid=true,members={u}}
local roster={[u.unit_number]=true}
u.health,ai.parent_group=100,group
flow.command_lost(s,50,group,{})
u.health=0
flow.command_lost(s,50,group,roster)
u.health=100
assert(window.changed_orders==0,'empty or dead paid roster counted as a takeover')
flow.command_lost(s,50,group,roster)
assert(window.changed_orders==1)
birth(60)
assert(calls==9)
for i=1,12 do birth(i*600) end
assert(#s.recruitment_flow==6 and s.recruitment_flow[1].start_tick==4200)
groups.eligible=old
return true
