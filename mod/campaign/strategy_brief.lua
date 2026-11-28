local trials=require('campaign.brood_trials')
local contacts=require('field.contact_map')
local compatibility=require('compat.rules')
local brief={}

-- The host reads history by observed origin and layout, matching bridge.record.
-- IDs F1..F3 describe the same offers in a joint order and in the planning menu.
function brief.fronts(candidates)
  local keys,names,labels,descriptions={},{},{},{}
  local function add(v)
    local area=v.area or (v.nest and v.nest.valid and contacts.sector(v.nest.position))
    if not area then return end
    local key=compatibility.memory_sector(area,v.front)
    local name=names[key]
    if name then return name end
    if #keys>=3 then return end
    keys[#keys+1]=key
    name='F'..#keys
    names[key]=name
    local target=v.target and v.target.valid and v.target or v.report
    descriptions[#descriptions+1]=string.format('%s @%s %s, %d ready, %s',name,area:sub(8),
      target and target.name:sub(1,24) or v.kind or 'mission',v.count or v.capacity or v.limit or 0,
      v.front and contacts.brief(v.front) or 'defenses unknown')
    return name
  end
  -- All legs of a joint choice must get first opportunity to supply their history.
  for _,v in ipairs(candidates) do
    if v.legs then
      local included={}
      for _,leg in ipairs(v.legs) do
        local name=add(leg)
        if name then included[#included+1]=name end
      end
      labels[v.id]=table.concat(included,'/')
    end
  end
  for _,v in ipairs(candidates) do
    if v.nest and not v.legs then labels[v.id]=add(v) end
  end
  return #keys>0 and keys or nil,labels,descriptions
end

function brief.for_target(op,tick,enabled)
  if not enabled or not op.front then return end
  local target=op.target and op.target.valid and op.target or op.report or (op.lead and op.lead.report)
  if not target then return end
  local row=trials.evidence(contacts.sector(target.position),op.front,tick,target)
  if row.samples>0 then
    return string.format('%s here: %d witnessed trials, %d comparable pairs. Wins: %d melee-heavy, %d balanced, %d ranged-heavy. Current preference: %d%% ranged. Next trial: %d%% ranged.',
      target.name,row.samples,row.comparisons,row.melee_wins,row.balanced_wins,row.ranged_wins,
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
