-- The plan of the war map: one factory with two mining outposts, three kinds of
-- side, and four enemy bases around it. Everything that varies comes from one
-- random generator, so the map seed alone decides the plan. Positions are
-- relative to the middle of the factory.
local plan={}

-- Half the edge of a place, from its middle to its wall.
plan.MAIN,plan.OUTPOST=48,20
plan.ORDER={'north','east','south','west'}
plan.OUT={north={0,-1},east={1,0},south={0,1},west={-1,0}}

-- Gun and laser turrets of a side by the length of its wall, rows of wall, and
-- the tiles the road leaves open in its middle.
plan.SIDES={
  heavy={guns=10,lasers=6,walls=2,road=0},
  firm={guns=6,lasers=3,walls=1,road=0},
  light={guns=3,lasers=0,walls=1,road=6}
}
-- An outpost has the same kind on all four sides.
plan.OUTPOSTS={
  firm={guns=2,lasers=1,walls=1,road=0},
  light={guns=1,lasers=0,walls=0,road=0}
}

local SIZE={['gun-turret']=2,['laser-turret']=2,['big-electric-pole']=2,substation=2,accumulator=2,
  ['electric-mining-drill']=3,['electric-furnace']=3,['assembling-machine-2']=3,['solar-panel']=3,radar=3,
  roboport=4,boiler={3,2},['steam-engine']={3,5}}

local function shuffled(random,list)
  for i=#list,2,-1 do
    local j=random(i)
    list[i],list[j]=list[j],list[i]
  end
  return list
end

-- The buildings in the order they are placed, and the tiles they stand on.
local function site()
  local rows,taken={},{}
  local function tiles(name,x,y)
    local size=SIZE[name] or 1
    local w,h=type(size)=='table' and size[1] or size,type(size)=='table' and size[2] or size
    local list={}
    for i=math.floor(x-w/2+.5),math.floor(x+w/2-.5) do
      for j=math.floor(y-h/2+.5),math.floor(y+h/2-.5) do list[#list+1]=i..','..j end
    end
    return list
  end
  local function free(name,x,y)
    for _,key in ipairs(tiles(name,x,y)) do
      if taken[key] then return false end
    end
    return true
  end
  local function add(name,x,y,extra)
    assert(free(name,x,y),'the plan puts '..name..' on another building at '..x..','..y)
    for _,key in ipairs(tiles(name,x,y)) do taken[key]=true end
    local row=extra or {}
    row.name,row.x,row.y=name,x,y
    rows[#rows+1]=row
  end
  return {rows=rows,free=free,add=add}
end

-- A mine: two rows of drills along a belt that ends between bulk inserters and
-- their chests. The ore lies under the drills, and speed modules drive them.
local function mine(s,x,y,drills,ore)
  for i=0,drills-1 do
    s.add('electric-mining-drill',x+1.5+3*i,y-2,{direction='south',ore=ore,module='speed-module'})
    s.add('electric-mining-drill',x+1.5+3*i,y+2,{direction='north',ore=ore,module='speed-module'})
  end
  local last=3*drills+4
  for i=0,last-1 do s.add('fast-transport-belt',x+.5+i,y,{direction='east'}) end
  for i=last-3,last-1 do
    for _,d in ipairs{-1,1} do
      -- An inserter faces the side it takes from.
      s.add('bulk-inserter',x+.5+i,y+d,{direction=d<0 and 'south' or 'north'})
      s.add('steel-chest',x+.5+i,y+2*d,{role='mined'})
    end
  end
end

-- Ore in, gears out: one furnace and one assembler, fed by inserters.
local function line(s,x,y,ore)
  s.add('steel-chest',x+.5,y,{role='ore',ore=ore})
  s.add('inserter',x+1.5,y,{direction='west'})
  s.add('electric-furnace',x+3.5,y)
  s.add('inserter',x+5.5,y,{direction='west'})
  s.add('assembling-machine-2',x+7.5,y,{recipe=ore=='iron-ore' and 'iron-gear-wheel' or 'copper-cable'})
  s.add('inserter',x+9.5,y,{direction='west'})
  s.add('steel-chest',x+10.5,y,{role='goods'})
end

-- Boilers in two rows of ten and five that pass the water on to each other, two
-- steam engines on each.
local function power(s,x,y)
  -- A pump faces its water.
  s.add('offshore-pump',x-2.5,y+.5,{direction='west'})
  s.add('pipe',x-1.5,y+.5)
  for i=0,4 do s.add('pipe',x+29.5+i,y+.5) end
  for i=0,14 do
    local bx=x+.5+3*i+(i>9 and 5 or 0)
    s.add('boiler',bx,y,{direction='north'})
    s.add('steam-engine',bx,y-3.5,{direction='north'})
    s.add('steam-engine',bx,y-8.5,{direction='north'})
    s.add('inserter',bx,y+1.5,{direction='south'})
    s.add('steel-chest',bx,y+2.5,{role='coal'})
  end
end

local function defend(s,cx,cy,half,side,kind)
  local out=plan.OUT[side]
  local function at(along,depth)
    return cx+out[1]*depth-out[2]*along,cy+out[2]*depth+out[1]*along
  end
  for row=0,kind.walls-1 do
    for t=-half-row,half+row-1 do
      if math.abs(t+.5)>kind.road/2 then
        local x,y=at(t+.5,half+row+.5)
        x,y=math.floor(x)+.5,math.floor(y)+.5
        if s.free('stone-wall',x,y) then s.add('stone-wall',x,y) end
      end
    end
  end
  -- The corners belong to the side that comes first.
  local function spread(name,n,depth)
    for i=1,n do
      local along=math.floor(-half+(i-.5)*2*half/n+.5)
      for step=0,8 do
        -- Beside the planned spot, right and left in turn, if something stands there.
        local x,y=at(along+(step%2==0 and step or -step-1),depth)
        if s.free(name,x,y) then s.add(name,x,y) break end
      end
    end
  end
  spread('gun-turret',kind.guns,half-4)
  spread('laser-turret',kind.lasers,half-7)
end

local function main_place(s,kinds)
  -- A substation every 18 tiles supplies all blocks and the turrets.
  for x=-36,36,18 do
    for y=-36,36,18 do s.add('substation',x,y) end
  end
  power(s,-32,-23)
  for x=0,3 do
    for y=0,1 do s.add('solar-panel',22.5+3*x,-32.5+3*y) end
  end
  for x=0,5 do
    for y=0,1 do s.add('accumulator',22+2*x,-26+2*y) end
  end
  for i,x in ipairs{-35,21,-35,-16,2,21} do
    local top=i<=2 and -15.5 or 2.5
    for y=0,3 do line(s,x+1,top+4*y,(i+y)%3==0 and 'copper-ore' or 'iron-ore') end
  end
  for i,p in ipairs{{-9,-9},{9,-9},{9,27},{27,27}} do
    s.add('roboport',p[1],p[2])
    s.add('storage-chest',p[1]+4.5,p[2]+.5,{role='stock'})
    if i>2 then s.add('radar',p[1]+.5,p[2]+5.5) end
  end
  mine(s,-35,27.5,10,'copper-ore')
  for _,side in ipairs(plan.ORDER) do defend(s,0,0,plan.MAIN,side,plan.SIDES[kinds[side]]) end
end

local function outpost(s,cx,cy,kind,ore)
  for _,p in ipairs{{-9,-9},{9,-9},{-9,9},{9,9}} do s.add('substation',cx+p[1],cy+p[2]) end
  mine(s,cx-13,cy+.5,7,ore)
  s.add('roboport',cx,cy+10)
  s.add('storage-chest',cx+4.5,cy+10.5,{role='stock'})
  s.add('radar',cx+.5,cy-9.5)
  for _,side in ipairs(plan.ORDER) do defend(s,cx,cy,plan.OUTPOST,side,kind) end
end

-- Enough for the robots to put up again what falls.
plan.STOCK={['gun-turret']=20,['laser-turret']=20,['stone-wall']=400,['big-electric-pole']=10,substation=10,
  accumulator=20,['electric-mining-drill']=20,['electric-furnace']=20,['assembling-machine-2']=20,['solar-panel']=20,
  radar=5,roboport=5,boiler=10,['steam-engine']=20,['speed-module']=60,['offshore-pump']=2,pipe=20,inserter=50,['bulk-inserter']=20,
  ['steel-chest']=50,['storage-chest']=5,['fast-transport-belt']=100,['repair-pack']=100}

-- The pond of the offshore pump.
plan.POND={{-40,-26},{-35,-19}}

-- The seed of the plan's generator. The engine gives close seeds the same numbers,
-- and all below 342 the same, so neighbouring map seeds are spread far apart.
function plan.seed(map_seed) return map_seed*2654435761%4294967296 end

function plan.draw(random)
  local kinds={}
  for i,kind in ipairs(shuffled(random,{'heavy','firm','firm','light'})) do kinds[plan.ORDER[i]]=kind end
  local s=site()
  local places={{name='main',x=0,y=0,half=plan.MAIN,kinds=kinds}}
  main_place(s,kinds)
  local ways=shuffled(random,{'north','east','south','west'})
  for i,kind in ipairs(shuffled(random,{'firm','light'})) do
    local out=plan.OUT[ways[i]]
    local far=118+2*random(10)
    local x,y=out[1]*far,out[2]*far
    places[#places+1]={name=i==1 and 'iron' or 'coal',x=x,y=y,half=plan.OUTPOST,
      kinds={north=kind,east=kind,south=kind,west=kind}}
    for d=39,far-plan.OUTPOST-3,28 do s.add('big-electric-pole',out[1]*d,out[2]*d,{line=true}) end
    s.add('big-electric-pole',out[1]*(far-plan.OUTPOST-2),out[2]*(far-plan.OUTPOST-2),{line=true})
    outpost(s,x,y,plan.OUTPOSTS[kind],i==1 and 'iron-ore' or 'coal')
  end
  local nests={}
  for i=0,3 do
    local angle=math.rad(45+90*i+random(-20,20))
    local far=random(170,200)
    nests[i+1]={x=math.floor(math.cos(angle)*far),y=math.floor(math.sin(angle)*far),turn=random(0,359)}
  end
  return {places=places,buildings=s.rows,nests=nests}
end

return plan
