-- Whether a scout can walk away from a nest. The search reads terrain only,
-- as frontier scouting does: static terrain reveals no player information.
-- From the nest's tile it walks over ground tiles, always on from the one
-- farthest from the nest (ties: the lower row, then the lower column), until
-- it stands three legs, 96 tiles, out. Ground that ends sooner, an island or
-- a shore that water closes, keeps every walk of the nest's scouts near home.
-- Every tile the search stands on lies within 96 tiles, so open ground costs
-- a few hundred looks and closed ground at most its own tiles.
local units=require('campaign.brood_units')
local open_ground={}

local reach=96
local span=reach+1
local steps={{1,0},{-1,0},{0,1},{0,-1}}

local function before(a,b)
  if a.d2~=b.d2 then return a.d2>b.d2 end
  if a.y~=b.y then return a.y<b.y end
  return a.x<b.x
end

local function push(heap,row)
  local i=#heap+1
  heap[i]=row
  while i>1 do
    local parent=math.floor(i/2)
    if not before(heap[i],heap[parent]) then break end
    heap[i],heap[parent]=heap[parent],heap[i]
    i=parent
  end
end

local function pop(heap)
  local top,last=heap[1],heap[#heap]
  heap[#heap]=nil
  if #heap>0 then
    heap[1]=last
    local i=1
    while true do
      local left,right,best=2*i,2*i+1,i
      if left<=#heap and before(heap[left],heap[best]) then best=left end
      if right<=#heap and before(heap[right],heap[best]) then best=right end
      if best==i then break end
      heap[i],heap[best]=heap[best],heap[i]
      i=best
    end
  end
  return top
end

-- A generated tile is ground when it shares no collision layer with the
-- scout. A search reads each chunk's state and each tile kind's layers once;
-- its chunks lie within four chunks of the nest's.
local function reader(surface,layers,ox,oy)
  local chunks,kinds={},{}
  local hx,hy=math.floor(ox/32),math.floor(oy/32)
  return function(x,y)
    local cx,cy=math.floor(x/32),math.floor(y/32)
    local k=(cx-hx)*16+cy-hy
    local generated=chunks[k]
    if generated==nil then
      generated=surface.is_chunk_generated{x=cx,y=cy}
      chunks[k]=generated
    end
    if not generated then return false end
    local tile=surface.get_tile(x,y)
    local name=tile.name
    local open=kinds[name]
    if open==nil then
      open=true
      for layer in pairs(layers) do
        if tile.collides_with(layer) then open=false break end
      end
      kinds[name]=open
    end
    return open
  end
end

-- True when ground leads from the nest's tile 96 tiles out. Every scout tier
-- shares the biter collision mask, so the first tier's stands for all.
function open_ground.leaves(nest)
  local ox,oy=math.floor(nest.position.x),math.floor(nest.position.y)
  local ground=reader(nest.surface,prototypes.entity[units.scout_name(0)].collision_mask.layers,ox,oy)
  local seen={}
  local function key(dx,dy) return (dx+span)*(2*span+1)+dy+span end
  local heap={{d2=0,x=0,y=0}}
  seen[key(0,0)]=true
  while #heap>0 do
    local here=pop(heap)
    if here.d2>=reach*reach then return true end
    for _,step in ipairs(steps) do
      local x,y=here.x+step[1],here.y+step[2]
      local k=key(x,y)
      if not seen[k] then
        seen[k]=true
        if ground(ox+x,oy+y) then push(heap,{d2=x*x+y*y,x=x,y=y}) end
      end
    end
  end
  return false
end

return open_ground
