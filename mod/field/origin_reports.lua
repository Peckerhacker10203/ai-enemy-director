local contacts=require('field.contact_map')
local weapons=require('compat.weapons')
local reports={}

-- Reserve at most one of four planning slots for a nest with a recent
-- firsthand industrial contact. The other slots keep rotating on large maps.
function reports.inspect(s,entry,tick)
  if not entry or not contacts.is_nest(entry.nest) or not entry.nest.active or
      tick<(entry.next_industry_look or 0) then return end
  entry.next_industry_look=tick+300
  local nest=entry.nest
  local nearby=nest.surface.find_entities_filtered{position=nest.position,radius=36,type=weapons.facilities,limit=4}
  for _,target in ipairs(nearby) do
    if target.unit_number and contacts.at_nest(nest,target) then
      local queue=s.origin_reports or {}
      s.origin_reports=queue
      for _,row in ipairs(queue) do
        if row.id==entry.id then row.goal,row.seen=target,tick;return end
      end
      if #queue>=8 then table.remove(queue,1) end
      queue[#queue+1]={id=entry.id,goal=target,seen=tick}
      return
    end
  end
end

function reports.take(s,tick)
  local queue=s.origin_reports
  while queue and #queue>0 do
    local row=table.remove(queue,1)
    local entry=s.nests[s.index[row.id] or 0]
    if entry and contacts.is_nest(entry.nest) and entry.nest.active and tick>=row.seen and tick-row.seen<=1200 and
        contacts.at_nest(entry.nest,row.goal) then return entry end
  end
end

return reports
