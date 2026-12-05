-- A scout can walk away from a nest only over ground that leads 96 tiles out.
-- Terrain is read from tiles against the scout's own collision layers.
package.path='mod/?.lua;'..package.path
local open_ground=require('field.open_ground')

prototypes=dofile('qa/lua/roles_fixture.lua').install{entity={['fed-scout-biter-1']={collision_mask={layers={player=true,is_object=true}}}}}

-- Water collides with the scout's player layer; ground collides with nothing it has.
local water_tile={name='deepwater',collides_with=function(layer) return layer=='player' or layer=='water_tile' end}
local ground_tile={name='grass-1',collides_with=function(layer) return layer=='ground_tile' end}

local reads
local function counted(tile)
  return {name=tile.name,collides_with=function(layer) reads.layers=reads.layers+1 return tile.collides_with(layer) end}
end

local function world(water,generated)
  local looks=0
  local surface={get_tile=function(x,y)
    looks=looks+1
    return counted(water(x,y) and water_tile or ground_tile)
  end,is_chunk_generated=function(c)
    reads.chunks=reads.chunks+1
    return not generated or generated(c)
  end}
  local nest={surface=surface,position={x=0.5,y=0.5}}
  return nest,function() return looks end
end

local function within(x,y,r) return x*x+y*y<=r*r end

do
  reads={layers=0,chunks=0}
  local nest,looks=world(function() return false end)
  assert(open_ground.leaves(nest),'open ground did not lead the scout away')
  assert(looks()<1000,'the search on open ground did not head straight out: '..looks())
  -- One tile kind with two scout layers, and the chunks along the way, are read once each.
  assert(reads.layers==2 and reads.chunks<=9,'the search read a tile kind or a chunk again: '..reads.layers..' '..reads.chunks)
end
print('PASS open ground leads a scout away within a few hundred tiles')

-- The megabase trail nest: an island reaching 60 tiles out in a lake.
do
  reads={layers=0,chunks=0}
  local nest=world(function(x,y) return not within(x,y,60) end)
  assert(not open_ground.leaves(nest),'an island let a scout walk away')
  local shore=world(function(x,y) return x>-20 and not within(x,y,30) end)
  assert(open_ground.leaves(shore),'a nest on the shore of open land was closed')
end
print('PASS an island closes its nest; a shore with land behind it does not')

-- A one-tile causeway from the island to the mainland opens it.
do
  local function causeway(x,y)
    if within(x,y,60) then return false end
    if y==0 and x<0 then return false end
    return x>-120
  end
  assert(open_ground.leaves(world(causeway)),'a causeway did not open the island')
  local dead_end=function(x,y) return not within(x,y,60) and not (y==0 and x>0 and x<90) end
  assert(not open_ground.leaves(world(dead_end)),'a spit of land short of 96 tiles opened the island')
end
print('PASS a causeway opens an island; a spit that ends short does not')

-- Ground in chunks the map has not generated is no ground.
do
  local nest=world(function() return false end,function(c) return within(c.x*32,c.y*32,32) end)
  assert(not open_ground.leaves(nest),'ungenerated chunks counted as ground')
end
print('PASS ungenerated chunks close the ground')

-- The search is exact: ground closed anywhere within 96 tiles closes the
-- nest, and the search never stands outside that disc.
do
  local nest,looks=world(function(x,y) return not within(x,y,90) end)
  assert(not open_ground.leaves(nest),'a closed region of 90 tiles opened the nest')
  assert(looks()<=4*math.pi*91*91,'the search looked outside its disc: '..looks())
end
print('PASS ground closed within 96 tiles closes the nest')
