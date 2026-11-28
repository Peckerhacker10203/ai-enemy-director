local groups=require("field.recruitment")
local flow={}

-- Keep six active ten-second windows. These counts are for support only.
local function window(s,tick)
  local rows=s.recruitment_flow or {}
  s.recruitment_flow=rows
  local start=tick-tick%600
  local row=rows[#rows]
  if not row or row.start_tick~=start then
    row={start_tick=start,births=0,bound_at_birth=0,detached_at_birth=0,
      sampled=0,eligible_at_birth=0,changed_orders=0}
    if #rows>=6 then table.remove(rows,1) end
    rows[#rows+1]=row
  end
  return row
end

function flow.birth(s,unit,nest,tick)
  if not (unit and unit.valid and unit.type=="unit" and unit.commandable) then return end
  local row=window(s,tick)
  row.births=row.births+1
  if unit.commandable.spawner==nest then row.bound_at_birth=row.bound_at_birth+1
  else row.detached_at_birth=row.detached_at_birth+1 end
  -- Full eligibility checks inspect reservations. Sample at most eight births
  -- per simulation second, including on a map with thousands of active nests.
  local second=math.floor(tick/60)
  if s.recruit_sample_second~=second then
    s.recruit_sample_second,s.recruit_samples=second,0
  end
  if s.recruit_samples<8 then
    s.recruit_samples=s.recruit_samples+1
    row.sampled=row.sampled+1
    if groups.eligible(unit,nest) then row.eligible_at_birth=row.eligible_at_birth+1 end
  end
end

function flow.command_lost(s,tick,group,roster)
  if not s or not roster or not group.valid then return end
  for _,unit in ipairs(group.members) do
    if unit.valid and (unit.health or 0)>0 and roster[unit.unit_number] and
        unit.commandable and unit.commandable.parent_group==group then
      local row=window(s,tick)
      row.changed_orders=row.changed_orders+1
      return
    end
  end
end

return flow
