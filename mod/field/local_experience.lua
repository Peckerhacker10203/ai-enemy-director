local contacts=require("field.contact_map")
local weapons=require("compat.weapons")
local units=require("campaign.brood_units")
local bases=require("field.bases")
local experience={}
local age=9600
local routes_kept,connections_kept=12,4

local function point(p) return {x=p.x,y=p.y} end
local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local sight=units.sight
local function signature(witness,p)
  if dist(witness.position,p)>(sight(witness)-8)^2 then return end
  local nearby=witness.surface.find_entities_filtered{position=p,radius=8,type={"wall","gate","cliff"},limit=13}
  if #nearby>12 then return end
  local parts={}
  for _,e in ipairs(nearby) do
    if e.valid then parts[#parts+1]=e.name.."@"..e.position.x..","..e.position.y end
  end
  table.sort(parts)
  return table.concat(parts,"|")
end

local function side(goal,p)
  local dx,dy=p.x-goal.x,p.y-goal.y
  if math.abs(dx)>=math.abs(dy) then return dx<0 and "west" or "east" end
  return dy<0 and "north" or "south"
end

function experience.witness_approach(unit,card,planned_side)
  local p=unit.position
  local direction=side(card.position,p)
  if direction~=planned_side then return end
  local shape=signature(unit,p)
  if shape then
    return {target=card.id,goal=point(card.position),position=point(p),seen=card.seen,side=direction,shape=shape}
  end
end

function experience.approved(book,target,tick)
  local a=book.approved
  if a and a.target==target and a.goal and a.side and a.shape and tick>=a.seen and tick-a.seen<=1800 then return a end
end

-- nil denotes terrain that the observer cannot check yet. false records a
-- local contradiction. Other units may occupy the immediate gathering ring.
function experience.check_approach(unit,a)
  if dist(unit.position,a.position)>(sight(unit)-8)^2 then return end
  local now=signature(unit,a.position)
  if not now then return false end
  if now~=a.shape then return false,"changed" end
  if dist(unit.position,a.position)<=3.5^2 then return true end
  return contacts.safe_leg(unit,a.position,nil,5)
end

function experience.sample(op,unit,tick)
  if not op.model or op.kind=="defend" or not unit or not unit.valid or not op.objective
    or not op.objective.valid or not contacts.is_objective(op.objective)
    or (op.terrain_tick and tick-op.terrain_tick<60) then return end
  op.terrain_tick=tick
  local target=op.objective
  local d=dist(unit.position,target.position)
  if d<6^2 or d>sight(unit)^2 or not contacts.hostile(unit,target) then return end
  op.terrain_note={target=target.unit_number,name=target.name,kind=target.type,goal=point(target.position),
    position=point(unit.position),side=side(target.position,unit.position),shape=signature(unit,unit.position),seen=tick}
end

function experience.outcome(book,op,tick,outcome)
  local note=op.terrain_note
  if not note or op.terrain_recorded or (outcome~="success" and outcome~="failure")
    or tick-note.seen>1800 then return end
  op.terrain_recorded=true
  local approved=experience.approved(book,note.target,tick)
  if approved and outcome=="failure" and note.side==approved.side and note.seen>=approved.seen
    and dist(note.position,approved.position)<=8^2 then book.approved=nil end
  book.routes=book.routes or {}
  local failures=0
  for i,old in ipairs(book.routes) do
    if old.target==note.target and old.side==note.side then
      if tick-old.seen<=age and dist(note.position,old.position)<=12^2 and old.shape==note.shape then
        failures=old.failures
      end
      table.remove(book.routes,i)
      break
    end
  end
  note.failures=outcome=="failure" and math.min(3,failures+1) or 0
  table.insert(book.routes,1,note)
  if #book.routes>routes_kept then table.remove(book.routes) end
end

function experience.resight(book,unit,tick)
  local changes={}
  for _,route in ipairs(book.routes or {}) do
    if route.failures>=2 and tick-route.seen<=age and route.shape then
      local now=signature(unit,route.position)
      if now and now~=route.shape then
        changes[#changes+1]={target=route.target,side=route.side,previous=route.seen,shape=now,seen=tick}
      end
    end
  end
  return changes
end

function experience.accept_changes(book,changes)
  for _,change in ipairs(changes or {}) do
    for _,route in ipairs(book.routes or {}) do
      if route.target==change.target and route.side==change.side and route.seen==change.previous then
        route.changed=change.seen
      end
    end
  end
end

function experience.problem(book,target,tick)
  for _,route in ipairs(book.routes or {}) do
    if (not target or route.target==target) and route.failures>=2 and tick-route.seen<=age
      and not experience.approved(book,route.target,tick) then return route end
  end
end

function experience.probe(book,tick)
  local failed=experience.problem(book,nil,tick)
  if not failed then return end
  if failed.changed or tick-failed.seen>age/2 then return failed end
  for _,other in ipairs(book.routes) do
    if other.target==failed.target and other.side~=failed.side and other.failures<2 and tick-other.seen<=age then
      return other
    end
  end
end

-- Routes, alarms and connections belong to the base's notebook. The cars a
-- nest sees and their departures are its own readings.
local function match_reactions(book,own)
  for _,alarm in ipairs(book.alarms) do
    for _,departure in ipairs(own.departures or {}) do
      if not alarm.matched and alarm.foreign and departure>=(own.last_match or -1)+1
        and departure>=alarm.seen and departure-alarm.seen<=600 then
        local connection
        for _,c in ipairs(book.connections) do if c.origin==alarm.origin then connection=c break end end
        if not connection then
          connection={origin=alarm.origin,count=0}
          table.insert(book.connections,1,connection)
          if #book.connections>connections_kept then table.remove(book.connections) end
        end
        connection.count=connection.last and departure-connection.last>age and 1 or math.min(4,connection.count+1)
        connection.last=departure
        alarm.matched=true
        own.last_match=departure
        break
      end
    end
  end
end

function experience.observe(book,own,n,tick)
  experience.accept_changes(book,experience.resight(book,n,tick))
  local before=own.cars or {}
  local samples={}
  local inner=false
  local departed=false
  local extended=weapons.mobile_enabled()
  for _,car in ipairs(n.surface.find_entities_filtered{position=n.position,radius=36,type=extended and weapons.carriers or "car",limit=8}) do
    if car.valid and weapons.carrier(car.type) and contacts.hostile(n,car) and (extended or car.get_driver()) then
      local d=dist(car.position,n.position)
      local id=car.unit_number
      if d<=18^2 then inner=true end
      if before[id] and tick-before[id].tick<=360 and before[id].d<=18^2 and d>=24^2 then departed=true end
      samples[id]={d=d,tick=tick}
    end
  end
  own.cars,own.inner=samples,inner
  if departed and not inner and (not own.last_departure or tick-own.last_departure>=180) then
    own.last_departure=tick
    own.departures=own.departures or {}
    table.insert(own.departures,1,tick)
    if #own.departures>4 then table.remove(own.departures) end
  end
  match_reactions(book,own)
end

function experience.open_front(book,own,tick,rules)
  if not rules or rules.difficulty~="nightmare" then return true end
  for _,connection in ipairs(book.connections) do
    if connection.count>=2 and tick-connection.last<=age then
      for _,alarm in ipairs(book.alarms) do
        if alarm.foreign and alarm.origin==connection.origin and tick>=alarm.seen and tick-alarm.seen<=900 then
          return not own.inner and own.last_departure and own.last_departure>=alarm.seen
            and tick-own.last_departure<=600 or false
        end
      end
    end
  end
  return true
end

-- A base's notebook takes over a member's routes and connections, newest first.
function experience.merge(book,old)
  if book.routes or old.routes then
    book.routes=bases.merge(book.routes,old.routes,routes_kept,'seen',function(row) return row.target..':'..row.side end)
  end
  book.connections=bases.merge(book.connections,old.connections,connections_kept,'last',function(row) return row.origin end)
end

return experience
