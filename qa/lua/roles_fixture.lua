-- The fed-roles mod-data as data-final-fixes writes it on 2.1.25, derived
-- from the role table, for specs that run runtime code on role units.
-- install(prototypes) adds it to a prototypes fixture and returns that fixture.
local roles=require("campaign.roles")
local fixture={}

-- 2.1.25 size_in_group of the vanilla small, medium, big and behemoth units.
local SLOTS={1,1,2,3,3}

function fixture.units()
  local units={}
  for _,role in ipairs(roles.ROLES) do
    for tier=1,5 do
      local name=roles.name(role,tier)
      if name then
        units[name]={role=role,tier=tier,chassis=roles.chassis(role),slots=SLOTS[tier]*(roles.FACTOR[role] or 1),
          price=roles.price(role,tier),evolution=roles.UNLOCK[tier],nightmare=tier==5,range=roles.row(role,tier).range,
          strong=roles.strong(role,tier),weak=roles.weak(role,tier)}
      end
    end
  end
  return units
end

function fixture.install(prototypes)
  prototypes.mod_data=prototypes.mod_data or {}
  prototypes.mod_data["fed-roles"]={data={units=fixture.units()}}
  return prototypes
end

return fixture
