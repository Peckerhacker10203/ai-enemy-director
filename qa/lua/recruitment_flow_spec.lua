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

-- Ruling T16-R1: fairness (tech.allowed) gates only the units the Director
-- creates. A role biter a nest hatched on its own is recruitable before any
-- turret exists: recruitment never consults the fairness gate for it. A
-- stocked unit of the Director's brood of the same branch still waits. The
-- role unit is named through the brood_units lookups, whatever the role
-- names are.
do
  local born=require("campaign.brood_units")
  local tech=require("campaign.brood_technology")
  local role,branch,allowed=born.role,born.branch,tech.allowed
  born.role=function(name) if name=="role-biter" then return "melee" end return role(name) end
  born.branch=function(name) if name=="role-biter" then return "runner" end return branch(name) end
  tech.allowed=function() error("recruitment consulted the fairness gate for a nest-hatched unit") end
  storage={}
  local surface={}
  local nest={valid=true,unit_number=70,force="enemy",surface=surface,position={x=0,y=0}}
  local biter={valid=true,type="unit",name="role-biter",unit_number=71,force="enemy",active=true,position={x=3,y=0},
    ai_settings={join_attacks=true,allow_try_return_to_spawner=true},commandable={spawner=nest}}
  surface.find_entities_filtered=function() return {biter} end
  surface.create_unit_group=function()
    local g={members={}}
    g.add_member=function(u) u.commandable.parent_group=g g.members[#g.members+1]=u end
    g.destroy=function() end
    return g
  end
  assert(groups.eligible(biter,nest),"a nest-hatched role biter was not eligible before any turret")
  assert(#groups.free_units(nest)==1,"a nest-hatched role biter was not free before any turret")
  local group,first,count=groups.recruit(nest,1,0)
  assert(group and first==biter and count==1,"a nest-hatched role biter was not recruited before any turret")
  local stocked={valid=true,type="unit",name="role-biter",unit_number=72,force="enemy",active=true,position={x=3,y=0},
    ai_settings={join_attacks=true,allow_try_return_to_spawner=true},commandable={}}
  storage={fed_brood={stock={[72]={unit=stocked,origin=70}}}}
  tech.allowed=function() return {} end
  assert(not groups.eligible(stocked,nest),"a stocked unit of an unfair branch was recruited")
  tech.allowed=function() return {runner=true} end
  assert(groups.eligible(stocked,nest),"a stocked unit of a fair branch waited")
  born.role,born.branch,tech.allowed=role,branch,allowed
end
return true
