-- The check of the war map itself, for the scenario suites of both engines: the
-- factory runs, the robots and the player do their work, and the measure counts
-- what the enemy destroyed and nothing else.
local plan=require('plan')
local check={}

local RUNNING,HIT,SEEN=3000,3600,9000

local function expect(value,message)
  if not value then error('war-map: '..message,2) end
end

local function statuses(s,types)
  local wrong,n={},0
  local names={}
  for name,id in pairs(defines.entity_status) do names[id]=name end
  for _,e in ipairs(s.find_entities_filtered{force='player',type=types}) do
    n=n+1
    if e.status~=defines.entity_status.working then wrong[#wrong+1]=e.name..' '..names[e.status] end
  end
  return n,wrong
end

local function running(q,s)
  -- A drill may wait a moment for room on the belt.
  local drills,waiting=statuses(s,'mining-drill')
  expect(drills==48 and #waiting<=4,drills..' drills, not working: '..serpent.line(waiting))
  for _,row in ipairs{{'furnace',24},{'boiler',15},{'generator',30},{'roboport',6},{'radar',4}} do
    local n,wrong=statuses(s,row[1])
    expect(n==row[2] and #wrong==0,n..' of '..row[2]..' '..row[1]..' stand, not working: '..serpent.line(wrong))
  end
  for _,turret in ipairs(s.find_entities_filtered{type='ammo-turret',force='player'}) do
    expect(turret.get_item_count('piercing-rounds-magazine')>0,'an empty turret')
  end
  for _,turret in ipairs(s.find_entities_filtered{type='electric-turret',force='player'}) do
    expect(turret.energy>0.9*turret.electric_buffer_size,'a laser turret without power')
  end
  for _,port in ipairs(s.find_entities_filtered{name='roboport',force='player'}) do
    local network=port.logistic_network
    expect(network.all_construction_robots==10*#network.cells,'a network with '..network.all_construction_robots..' robots')
  end
  for name,n in pairs{['iron-ore']=20000,['copper-ore']=20000,coal=8000} do
    expect(q.player.reserve[name]>0.9*n,'the trains bring too little '..name)
  end
  expect(s.count_entities_filtered{type='unit-spawner',force='enemy'}==24,'four bases of six nests')
end

-- The middle of the wall of the main place's heavy side, which has no road.
local function heavy_wall(q,s)
  local main=q.places[1]
  for _,side in ipairs(plan.ORDER) do
    if main.kinds[side]=='heavy' then
      local out=plan.OUT[side]
      local p={x=q.origin.x+out[1]*(main.half+.5),y=q.origin.y+out[2]*(main.half+.5)}
      return s.find_entities_filtered{position=p,radius=2,name='stone-wall',limit=2},side
    end
  end
end

local function guns(s) return s.count_entities_filtered{name='gun-turret',force='player'} end

local function hit(q,s,state)
  local r=q.record
  local walls,side=heavy_wall(q,s)
  local count,value=r.destroyed.total,r.value.total
  walls[1].damage(1,'enemy')
  state.key,state.guns,state.added='main-'..side,guns(s),q.player.placed
  expect(q.player.visits[state.key],'the player does not hear of the attack')
  state.at=walls[1].position
  walls[1].die('enemy')
  expect(r.destroyed.total==count+1 and r.value.total==value+10,'a wall the enemy destroyed is not counted as ten stones')
  expect(r.inside.buildings==0 and not r.inside.first,'a wall counts as a building behind the line')
  local middle={x=q.origin.x,y=q.origin.y}
  s.create_entity{name='small-biter',position=s.find_non_colliding_position('small-biter',middle,16,1),force='enemy'}.die('player')
  expect(r.inside.units==1 and r.inside.first.place=='main','a unit that died in the factory did not break the line')
  walls[2].die('player')
  expect(r.destroyed.total==count+1 and r.other_deaths['stone-wall']==1,'a wall the enemy did not destroy is counted')
end

local function answered(q,s,state)
  expect(q.player.placed>=state.added+2 and guns(s)>=state.guns+2,'the player added no turrets')
  expect(s.find_entity('stone-wall',state.at),'the robots did not put up the wall again')
end

function check.update(q,s,tick)
  local state=q.check or {}
  q.check=state
  local t=tick-q.record.start
  if t==RUNNING then running(q,s)
  elseif t==HIT then hit(q,s,state)
  elseif t==SEEN then
    answered(q,s,state)
    return true
  end
end

return check
