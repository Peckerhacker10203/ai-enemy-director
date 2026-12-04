-- The scripted player of the war map. He has the same hands in every arm: his
-- belts keep the turrets loaded, his trains carry ore and coal, his robots
-- repair and put up again what fell, and a minute after an attack on a side he
-- comes himself.
local plan=require('plan')
local player={}

-- Ticks between the attack on a side and the player's visit, the turrets he
-- adds on one visit, and the most he adds to a side.
local REACTION,ADDED,MOST=3600,2,12
local MAGAZINE,LOADED='piercing-rounds-magazine',10
local ROBOTS=10
-- What the chests of the furnaces and boilers are filled to.
local FULL=200

-- The reserve is what the factory holds when the run begins.
function player.new()
  return {reserve={['iron-ore']=20000,['copper-ore']=20000,coal=8000},visits={},added={},placed=0}
end

local function stock(chest)
  for name,n in pairs(plan.STOCK) do
    local short=n-chest.get_item_count(name)
    if short>0 then chest.insert{name=name,count=short} end
  end
end

-- Robots up to ten for every port of the network, those in the air counted.
local function crew(port)
  local network=port.logistic_network
  local short=network and ROBOTS*#network.cells-network.all_construction_robots or ROBOTS
  if short>0 then port.insert{name='construction-robot',count=math.min(short,ROBOTS)} end
  local packs=50-port.get_item_count('repair-pack')
  if packs>0 then port.insert{name='repair-pack',count=packs} end
end

-- The player's own work on a building once it stands.
function player.equip(s,e,row)
  if e.type=='ammo-turret' then e.insert{name=MAGAZINE,count=LOADED}
  elseif e.name=='roboport' then crew(e)
  -- The inserters of the boilers need power themselves.
  elseif row and row.module then e.get_module_inventory().insert{name=row.module,count=3}
  elseif e.name=='boiler' then e.insert{name='coal',count=20}
  elseif row and row.role=='stock' then stock(e)
  elseif row and row.role=='coal' then e.insert{name='coal',count=FULL}
  elseif row and row.role=='ore' then e.insert{name=row.ore,count=FULL} end
end

function player.load(s)
  for _,turret in ipairs(s.find_entities_filtered{type='ammo-turret',force='player'}) do
    local short=LOADED-turret.get_item_count(MAGAZINE)
    if short>0 then turret.insert{name=MAGAZINE,count=short} end
  end
end

-- The trains: everything the mines brought up goes to the reserve, and from
-- there to the furnaces and the boilers. What the factory made is used up.
function player.trains(q,s)
  local reserve=q.player.reserve
  for _,row in ipairs(q.chests) do
    local chest=s.find_entity('steel-chest',row.at)
    if chest and row.role=='mined' then
      for _,item in ipairs(chest.get_inventory(defines.inventory.chest).get_contents()) do
        reserve[item.name]=(reserve[item.name] or 0)+item.count
      end
      chest.clear_items_inside()
    elseif chest and row.role=='goods' then chest.clear_items_inside()
    elseif chest then
      local item=row.role=='coal' and 'coal' or row.ore
      local n=math.min(reserve[item] or 0,FULL-chest.get_item_count(item))
      if n>0 then reserve[item]=reserve[item]-chest.insert{name=item,count=n} end
    end
  end
  for _,at in ipairs(q.stocks) do
    local chest=s.find_entity('storage-chest',at)
    if chest then stock(chest) end
  end
end

-- A side was hit: the player comes a minute later, once for all hits until then.
function player.attacked(q,tick,place,side,position)
  local key=place.name..'-'..side
  if not q.player.visits[key] then
    q.player.visits[key]={due=tick+REACTION,place=place.name,side=side,at={x=position.x,y=position.y}}
  end
end

local function quiet(s,at,radius)
  return s.count_entities_filtered{position=at,radius=radius,force='enemy',type='unit',limit=1}==0
end

-- Two more gun turrets behind the spot that was hit.
local function strengthen(q,s,visit,place)
  local key=place.name..'-'..visit.side
  local out=plan.OUT[visit.side]
  local depth=place.half-4
  local middle={x=q.origin.x+place.x,y=q.origin.y+place.y}
  local along=math.max(-depth,math.min(depth,(visit.at.x-middle.x)*-out[2]+(visit.at.y-middle.y)*out[1]))
  local spot={x=middle.x+out[1]*depth-out[2]*along,y=middle.y+out[2]*depth+out[1]*along}
  for _=1,ADDED do
    if (q.player.added[key] or 0)>=MOST then return end
    local p=s.find_non_colliding_position('gun-turret',spot,16,1,true)
    local turret=p and s.create_entity{name='gun-turret',position=p,force='player',raise_built=true}
    if not turret then return end
    player.equip(s,turret)
    q.player.added[key]=(q.player.added[key] or 0)+1
    q.player.placed=q.player.placed+1
  end
end

-- What the robots cannot reach or have no port for, the player puts up himself.
local function restore(q,s,place)
  local at={x=q.origin.x+place.x,y=q.origin.y+place.y}
  local reach=place.half+8
  for _,ghost in ipairs(s.find_entities_filtered{area={{at.x-reach,at.y-reach},{at.x+reach,at.y+reach}},
      type='entity-ghost',force='player'}) do
    -- Putting up one building can take away the ghost of another.
    local _,e
    if ghost.valid then _,e=ghost.revive{raise_revive=true} end
    if e then player.equip(s,e,q.roles[e.position.x..','..e.position.y]) end
  end
  for _,port in ipairs(s.find_entities_filtered{position=at,radius=place.half*1.5,name='roboport',force='player'}) do crew(port) end
end

function player.visit(q,s,tick)
  for _,place in ipairs(q.places) do
    for _,side in ipairs(plan.ORDER) do
      local key=place.name..'-'..side
      local visit=q.player.visits[key]
      if visit and tick>=visit.due and quiet(s,visit.at,48) then
        q.player.visits[key]=nil
        strengthen(q,s,visit,place)
        restore(q,s,place)
      end
    end
  end
end

-- The line to the outposts runs outside the reach of the robots.
function player.walk_line(q,s)
  for _,at in ipairs(q.line) do
    local ghost=s.find_entities_filtered{ghost_name='big-electric-pole',position=at,radius=1,limit=1}[1]
    if ghost and quiet(s,at,32) then ghost.revive{raise_revive=true} end
  end
end

return player
