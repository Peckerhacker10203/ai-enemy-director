local final={}
local ancestors={
  ["fed-reserve-spitter"]="medium-spitter", ["fed-runner-biter"]="big-biter",
  ["fed-armored-biter"]="big-biter", ["fed-siege-spitter"]="big-spitter",
  ["fed-siege-ii-spitter"]="big-spitter"
}

local function ore(entries)
  for _,entry in ipairs(entries or {}) do
    if (entry.name or entry.item)=="artifact-ore" then return entry end
  end
end

function final.complete(raw,active)
  local siege,extended=raw.unit["fed-siege-spitter"],raw.unit["fed-siege-ii-spitter"]
  if extended and siege then extended.attack_parameters.range=siege.attack_parameters.range+2 end
  if not active["alien-module"] then return end
  for name,base in pairs(ancestors) do
    local unit,parent=raw.unit[name],raw.unit[base]
    if unit and parent and not ore(unit.loot) then
      local entry=ore(parent.loot)
      if entry then
        unit.loot=unit.loot or {}
        unit.loot[#unit.loot+1]=table.deepcopy(entry)
      end
    end
  end
end
return final
