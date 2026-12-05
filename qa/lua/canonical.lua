-- Renders a table of saved state as one string, for specs that compare two
-- states: keys sorted, numbers in full, engine objects by their ids. A cycle
-- or a function in the state is an error, as in a save.
local function canonical(v,open)
  local kind=type(v)
  if kind=='string' then return string.format('%q',v) end
  if kind=='number' then return string.format('%.17g',v) end
  if kind~='table' then return tostring(v) end
  if v.valid==false then return '<invalid>' end
  if v.valid~=nil and v.unit_number then return '<entity '..v.unit_number..'>' end
  if v.valid~=nil and v.unique_id then return '<group '..v.unique_id..'>' end
  if v.create_unit_group then return '<surface>' end
  assert(not open[v],'storage holds a cycle')
  open[v]=true
  local rows={}
  for key,value in pairs(v) do
    if type(value)=='function' then error('storage holds a function at '..tostring(key)) end
    rows[#rows+1]=canonical(key,open)..'='..canonical(value,open)
  end
  open[v]=nil
  table.sort(rows)
  return '{'..table.concat(rows,',')..'}'
end

return function(state) return canonical(state,{}) end
