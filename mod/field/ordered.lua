-- The keys of a table in ascending order, for walks whose order can decide
-- an outcome: the order of pairs is no contract.
local ordered={}

function ordered.keys(t)
  local keys={}
  for key in pairs(t or {}) do keys[#keys+1]=key end
  table.sort(keys)
  return keys
end

return ordered
