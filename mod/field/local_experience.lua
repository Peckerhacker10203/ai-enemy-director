local contacts=require("field.contact_map")
local bases=require("field.bases")
-- What a base learns from its nests' cars: an alarm of another nest that a
-- departing car follows again and again connects the two places.
local experience={}
local age=9600
local connections_kept=4

local function dist(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end

-- Alarms and connections belong to the base's notebook. The cars a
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
  local before=own.cars or {}
  local samples={}
  local inner=false
  local departed=false
  for _,car in ipairs(n.surface.find_entities_filtered{position=n.position,radius=36,type="car",limit=8}) do
    if car.valid and contacts.hostile(n,car) and car.get_driver() then
      local d=dist(car.position,n.position)
      local id=car.unit_number
      if d<=18^2 then inner=true end
      if before[id] and tick-before[id].tick<=360 and before[id].d<=18^2 and d>=24^2 then departed=true end
      samples[id]={d=d,tick=tick}
    end
  end
  own.cars=samples
  if departed and not inner and (not own.last_departure or tick-own.last_departure>=180) then
    own.last_departure=tick
    own.departures=own.departures or {}
    table.insert(own.departures,1,tick)
    if #own.departures>4 then table.remove(own.departures) end
  end
  match_reactions(book,own)
end

-- A base's notebook takes over a member's connections, newest first.
function experience.merge(book,old)
  book.connections=bases.merge(book.connections,old.connections,connections_kept,'last',function(row) return row.origin end)
end

return experience
