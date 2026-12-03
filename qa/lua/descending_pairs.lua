-- A pairs that walks number and string keys from the highest to the lowest. Two
-- VMs walk integer keys almost alike whatever their memory layout, so only an
-- order turned round exposes a decision that depends on it. As with the real
-- one, a key removed during the walk is not visited.
local native=pairs
function pairs(t)
  local ranked,rest={},{}
  for key in native(t) do
    local kind=type(key)
    if kind=='number' or kind=='string' then ranked[#ranked+1]=key else rest[#rest+1]=key end
  end
  table.sort(ranked,function(a,b)
    if type(a)~=type(b) then return type(a)>type(b) end
    return a>b
  end)
  for _,key in ipairs(rest) do ranked[#ranked+1]=key end
  local i=0
  return function()
    repeat i=i+1 until ranked[i]==nil or t[ranked[i]]~=nil
    return ranked[i],t[ranked[i]]
  end
end
