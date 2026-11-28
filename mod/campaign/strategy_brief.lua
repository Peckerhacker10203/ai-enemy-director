local trials=require('campaign.brood_trials')
local contacts=require('field.contact_map')
local brief={}

function brief.for_target(op,tick,enabled)
  if not enabled or not op.front or not op.target or not op.target.valid then return end
  local row=trials.evidence(contacts.sector(op.target.position),op.front,tick,op.target)
  if row.samples>0 then
    return string.format('%s here: %d witnessed trials, %d comparable pairs. Wins: %d melee-heavy, %d balanced, %d ranged-heavy. Current preference: %d%% ranged. Next trial: %d%% ranged.',
      op.target.name,row.samples,row.comparisons,row.melee_wins,row.balanced_wins,row.ranged_wins,
      row.preferred_ranged*100,row.ranged*100)
  end
end

-- Read only the chosen nest's dated evidence from the current save. This text
-- augments the host's own branch-scoped context; it cannot unlock an option.
function brief.for_nest(book,tick,enabled)
  local lines={}
  if not enabled or not book then return lines end
  local function fresh(seen)
    return seen and seen<=tick and tick-seen<=9600
  end
  local failed
  for _,route in ipairs(book.routes or {}) do
    if route.failures>=2 and fresh(route.seen) then
      failed=route
      lines[#lines+1]=string.format('At tick %d, %d failed trips on the %s approach to goal %d.',
        route.seen,route.failures,route.side,route.target)
      break
    end
  end
  for _,connection in ipairs(book.connections or {}) do
    if connection.count>=2 and fresh(connection.last) then
      lines[#lines+1]=string.format('Alarm from nest %d preceded a locally seen departure %d times; last tick %d.',
        connection.origin,connection.count,connection.last)
      break
    end
  end
  for _,radar in ipairs(book.radars or {}) do
    if radar.count>=2 and fresh(radar.seen) then
      lines[#lines+1]=string.format('Sector %s: %d isolated radar sightings, last tick %d.',radar.id,radar.count,radar.seen)
      break
    end
  end
  if failed then
    for _,route in ipairs(book.routes) do
      if route.target==failed.target and route.failures==0 and route.side~=failed.side and fresh(route.seen) then
        table.insert(lines,2,string.format('Counterexample at tick %d: successful %s approach to the same goal.',route.seen,route.side))
        break
      end
    end
  end
  return lines
end

return brief
