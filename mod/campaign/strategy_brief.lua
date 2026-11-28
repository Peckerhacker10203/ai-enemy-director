local trials=require('campaign.brood_trials')
local contacts=require('field.contact_map')
local industry=require('field.industry_survey')
local intelligence=require('field.intelligence')
local compatibility=require('compat.rules')
local brief={}

-- The host reads history by observed origin and layout, matching bridge.record.
-- IDs F1..F3 describe the same offers in a joint order and in the planning menu.
function brief.fronts(candidates)
  local keys,names,labels,descriptions,reps={},{},{},{},{}
  local candidates_by_key={}
  local function key_of(v)
    local area=v.area or (v.nest and v.nest.valid and contacts.sector(v.nest.position))
    if not area then return end
    return compatibility.memory_sector(area,v.front),area
  end
  local function consider(v,joint)
    local key,area=key_of(v)
    if not key then return end
    local target=v.target and v.target.valid and v.target or v.report
    local rank=joint and 1 or target and 2 or 3
    local nest_id=v.nest and v.nest.valid and v.nest.unit_number or 0
    local id=target and target.unit_number or nest_id
    local old=candidates_by_key[key]
    local value=v.purpose_rank or 0
    if not old or rank<old.rank or (rank==old.rank and (value>old.value or value==old.value and
        (id<old.id or id==old.id and nest_id<old.nest_id))) then
      candidates_by_key[key]={key=key,rank=rank,value=value,id=id,nest_id=nest_id,v=v,area=area,target=target}
    end
  end
  for _,v in ipairs(candidates) do
    if v.legs then for _,leg in ipairs(v.legs) do consider(leg,true) end
    elseif v.nest then consider(v,false) end
  end
  local ranked={}
  for _,row in pairs(candidates_by_key) do ranked[#ranked+1]=row end
  table.sort(ranked,function(a,b) return a.rank<b.rank or (a.rank==b.rank and a.key<b.key) end)
  for i=1,math.min(3,#ranked) do
    local row=ranked[i]
    local v,target,name=row.v,row.target,'F'..i
    keys[i],names[row.key],reps[i]=row.key,name,v
    descriptions[i]=string.format('%s @%s %s, %d ready, %s',name,row.area:sub(8),
      target and ((v.purpose and v.purpose..' ' or '')..target.name:sub(1,24)) or v.kind or 'mission',v.count or v.capacity or v.limit or 0,
      v.front and contacts.brief(v.front) or 'defenses unknown')
  end
  -- All legs of a joint choice must get first opportunity to supply their history.
  for _,v in ipairs(candidates) do
    if v.legs then
      local included={}
      for _,leg in ipairs(v.legs) do
        local name=names[key_of(leg)]
        if name then included[#included+1]=name end
      end
      labels[v.id]=table.concat(included,'/')
    end
  end
  for _,v in ipairs(candidates) do
    if v.nest and not v.legs then labels[v.id]=names[key_of(v)] end
  end
  return #keys>0 and keys or nil,labels,descriptions,reps
end

function brief.loss_pattern(sector,front,tick)
  local effects=trials.effects(sector,front,tick)
  if effects.clustered_losses and effects.mixed_finish then return 'Close losses; a different damage type finished a wounded member. Test spacing.' end
  if effects.clustered_losses then return 'Nearby members died close together. Test spacing on this approach.' end
  if effects.mixed_finish then return 'A different damage type finished a wounded member; the last hit alone is weak evidence.' end
end

function brief.for_target(op,tick,enabled)
  if not enabled or not op.front then return end
  local target=op.target and op.target.valid and op.target or op.report or (op.lead and op.lead.report)
  if not target then return end
  local sector=contacts.sector(target.position)
  local row=trials.evidence(sector,op.front,tick,target)
  local losses=brief.loss_pattern(sector,op.front,tick)
  if row.samples>0 then
    return (losses and (losses..' ') or '')..string.format('%s here: %d witnessed trials, %d comparable pairs. Wins: %d melee-heavy, %d balanced, %d ranged-heavy. Current preference: %d%% ranged. Next trial: %d%% ranged.',
      target.name,row.samples,row.comparisons,row.melee_wins,row.balanced_wins,row.ranged_wins,
      row.preferred_ranged*100,row.ranged*100)
  end
  return losses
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
  local effect=industry.brief(book,tick)
  if effect then table.insert(lines,1,effect) end
  return lines
end

-- Preserve the identity of each panel even when a distant target has no local
-- sketch. Missing terrain cannot be filled from another nest's observations.
function brief.compare(reps,s,tick,learn,images)
  local notes,panels,names={}, {}, {}
  local facts={}
  for i,v in ipairs(reps) do
    local target=v.target and v.target.valid and v.target or v.report or (v.lead and v.lead.report)
    local position=target and target.position or v.position or v.destination
    local entry=v.nest and s.nests[s.index[v.nest.unit_number]]
    local book=entry and entry.notebook
    local local_facts=brief.for_nest(book,tick,learn)
    local opening=learn and intelligence.opening_history(book,position,tick)
    if opening then table.insert(local_facts,1,opening) end
    local comparison=brief.for_target(v,tick,learn)
    if comparison then table.insert(local_facts,1,comparison) end
    facts[i]=local_facts
    if images and v.target and v.target.valid and v.nest and v.nest.valid and contacts.at_nest(v.nest,v.target) then
      local panel=contacts.grid(v.nest,position)
      if panel then
        names[#names+1]='F'..i
        for y=1,5 do panels[y]=(panels[y] or '')..panel[y] end
      end
    end
  end
  for round=1,5 do
    for i,rows in ipairs(facts) do
      if rows[round] then notes[#notes+1]='F'..i..' '..rows[round] end
    end
  end
  return notes,panels[1] and panels or nil,#names>0 and table.concat(names,'/') or nil
end

return brief
