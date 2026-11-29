-- All entries are facts carried home or witnessed by the originating nest.
-- Never keep a LuaEntity in these reports: looking up its later state would
-- disclose destruction or a status change before the next actual visit.
local contacts=require('field.contact_map')
local units=require('campaign.brood_units')
local bases=require('field.bases')
local survey={}
local producers={'mining-drill','assembling-machine','furnace','lab'}
local function point(p) return {x=p.x,y=p.y} end
local function distance(a,b) return (a.x-b.x)^2+(a.y-b.y)^2 end
local function fresh(time,tick,age) return time and time<=tick and tick-time<=age end
local function store(book)
  book.industry=book.industry or {checks={},effects={},sites={}}
  return book.industry
end
-- Each list keeps its newest rows within its limit.
local kept={checks=4,effects=8,sites=10,shifts=8}
local function prepend(list,row,limit)
  table.insert(list,1,row)
  if #list>limit then table.remove(list) end
end

function survey.before(nest,pole,tick)
  if not (pole and pole.valid and pole.type=='electric-pole' and contacts.at_nest(nest,pole)) then return end
  local best,nearest
  for _,machine in ipairs(nest.surface.find_entities_filtered{position=pole.position,radius=12,type=producers,force=pole.force,limit=12}) do
    local d=distance(machine.position,pole.position)
    if contacts.at_nest(nest,machine) and machine.status==defines.entity_status.working and machine.unit_number and
      (not nearest or d<nearest or d==nearest and machine.unit_number<best.unit_number) then best,nearest=machine,d end
  end
  if best then
    return {pole=pole.unit_number,id=best.unit_number,name=best.name,position=point(best.position),
      force_index=best.force.index,seen=tick}
  end
end

function survey.strike(book,observation,tick)
  if not observation or not fresh(observation.seen,tick,1800) then return end
  local checks=store(book).checks
  for _,check in ipairs(checks) do if check.pole==observation.pole then return end end
  observation.struck=tick
  prepend(checks,observation,kept.checks)
end

function survey.pending(book,tick)
  for _,row in ipairs(book.industry and book.industry.checks or {}) do
    if fresh(row.struck,tick,1800) then return row end
  end
end

function survey.verdict(subject,machine)
  if not (machine and machine.valid and machine.unit_number==subject.id and machine.name==subject.name
      and machine.force.index==subject.force_index and distance(subject.position,machine.position)<1) then return 'unknown' end
  if machine.status==defines.entity_status.working then return 'working' end
  local states=defines.entity_status
  if machine.status and (machine.status==states.no_power or machine.status==states.not_plugged_in_electric_network) then
    return 'interrupted'
  end
  return 'unknown'
end

function survey.returned(book,subject,verdict,tick)
  local state=store(book)
  for i,row in ipairs(state.checks) do
    if row.pole==subject.pole and row.struck==subject.struck and row.id==subject.id then
      table.remove(state.checks,i)
      if not fresh(row.struck,tick,1800) then return end
      prepend(state.effects,{position=point(row.position),force_index=row.force_index,
        machine=row.name,result=verdict,seen=tick},kept.effects)
      return true
    end
  end
end

local descriptions={interrupted='had no power',working='was still working',unknown='could not be verified'}
function survey.brief(book,tick)
  local row=book and book.industry and book.industry.effects[1]
  if row and fresh(row.seen,tick,9600) then
    return string.format('Scout report at %d: %s %s after the pole raid.',row.seen,row.machine,descriptions[row.result])
  end
end
function survey.history(book,pole,tick)
  if pole.type~='electric-pole' or not book or not book.industry then return end
  local interrupted,working=0,0
  for _,row in ipairs(book.industry.effects) do
    if row.force_index==pole.force.index and fresh(row.seen,tick,9600) and distance(row.position,pole.position)<=64^2 then
      if row.result=='interrupted' then interrupted=interrupted+1 elseif row.result=='working' then working=working+1 end
    end
  end
  if interrupted+working>0 then return string.format('Nearby post-raid checks: %d unpowered, %d working.',interrupted,working) end
end

-- A pole at an ore site can justify a future scout only after two distinct
-- earlier sites developed a working drill. Only a fully visible local
-- footprint with an unsaturated drill scan supports a negative observation.
function survey.landmark(unit)
  local sight=units.sight(unit)
  if sight<=12 then return end
  local best,nearest
  for _,pole in ipairs(unit.surface.find_entities_filtered{position=unit.position,radius=sight-12,type='electric-pole',limit=8}) do
    local d=distance(unit.position,pole.position)
    if pole.unit_number and contacts.hostile(unit,pole) and d<=(sight-12)^2 and
      (not nearest or d<nearest or d==nearest and pole.unit_number<best.unit_number) then best,nearest=pole,d end
  end
  if not best then return end
  local ore=unit.surface.find_entities_filtered{position=best.position,radius=12,type='resource',limit=1}
  if #ore==0 then return end
  local drills=unit.surface.find_entities_filtered{position=best.position,radius=12,type='mining-drill',force=best.force,limit=12}
  local running=false
  for _,drill in ipairs(drills) do
    if distance(drill.position,best.position)<=12^2 and drill.status==defines.entity_status.working then running=true;break end
  end
  if not running and #drills>0 then return end
  return {pole=best.unit_number,position=point(best.position),force_index=best.force.index,running=running}
end

function survey.deliver_landmark(book,note,tick,prediction)
  if not note then return end
  local sites=store(book).sites
  for _,row in ipairs(sites) do
    if row.force_index==note.force_index and distance(row.position,note.position)<=24^2 then
      if note.pole~=row.pole or tick<=row.seen then return end
      if note.running and row.empty and not row.confirmed then row.confirmed=tick end
      if prediction==row.pole and not note.running then row.missed=tick end
      row.seen=tick
      return
    end
  end
  prepend(sites,{pole=note.pole,position=note.position,force_index=note.force_index,seen=tick,
    empty=not note.running},kept.sites)
end
function survey.depart(book,id,tick)
  for _,site in ipairs(book.industry and book.industry.sites or {}) do
    if site.pole==id then site.attempt=tick;return end
  end
end

function survey.prediction(book,tick)
  local sites=book.industry and book.industry.sites or {}
  local scores={}
  for _,site in ipairs(sites) do
    local score=scores[site.force_index] or 0
    if fresh(site.confirmed,tick,9600) then score=score+1 end
    if fresh(site.missed,tick,9600) then score=score-1 end
    scores[site.force_index]=score
  end
  for _,site in ipairs(sites) do
    if (scores[site.force_index] or 0)>=2 and site.empty and not site.confirmed and not site.missed
       and not fresh(site.attempt,tick,900) and fresh(site.seen,tick,9600) and tick-site.seen>=300 then return site end
  end
end

local shift_producers={['mining-drill']=true,['assembling-machine']=true,furnace=true,lab=true}
local phase_names={'midday','dusk','midnight','dawn'}
function survey.phase(surface)
  if surface.daytime and surface.ticks_per_day and not surface.freeze_daytime and not surface.always_day then
    return math.floor(surface.daytime*4+.5)%4+1
  end
end

function survey.shift_note(unit,seen,tick,wanted)
  local phase=survey.phase(unit.surface)
  if not phase then return end
  local chosen,state,nearest
  local sight=units.sight(unit)
  for _,e in ipairs(seen) do
    if shift_producers[e.type] and (not wanted or e.unit_number==wanted) and contacts.hostile(unit,e) then
      local status=e.status
      local working=status~=nil and status==defines.entity_status.working
      local outage=status~=nil and (status==defines.entity_status.no_power or status==defines.entity_status.not_plugged_in_electric_network)
      local d=distance(unit.position,e.position)
      if (working or outage) and d<=sight^2 and (not nearest or d<nearest or d==nearest and e.unit_number<chosen.unit_number) then
        chosen,state,nearest=e,working and 'working' or 'outage',d
      end
    end
  end
  if chosen then return {id=chosen.unit_number,name=chosen.name,position=point(chosen.position),force_index=chosen.force.index,
    seen=tick,phase=phase,day=unit.surface.ticks_per_day,state=state} end
end

-- Only homecoming can add a sample. Repeated readings during one outage
-- count once. A second outage needs a working sighting between the two.
function survey.deliver_shift(book,note)
  if not note then return end
  local industry=store(book)
  industry.shifts=industry.shifts or {}
  local sites=industry.shifts
  local site
  for i,row in ipairs(sites) do
    if row.id==note.id then
      if note.seen<=row.seen then return end
      if row.force_index==note.force_index and distance(row.position,note.position)<1 and row.day==note.day
          and fresh(row.seen,note.seen,3*note.day) then site=row end
      table.remove(sites,i)
      break
    end
  end
  site=site or {id=note.id,name=note.name,position=point(note.position),force_index=note.force_index,day=note.day,phases={}}
  site.seen=note.seen
  prepend(sites,site,kept.shifts)
  if note.state=='working' then
    site.working=note.seen
    site.phases[note.phase]=nil
    return
  end
  local row=site.phases[note.phase]
  if not row or not fresh(row.seen,note.seen,3*note.day) then
    row={}
    site.phases[note.phase]=row
  elseif note.seen-row.seen>=note.day*.75 and site.working and site.working>row.seen then
    row.confirmed=note.seen
  end
  row.seen=note.seen
end

function survey.shift_prediction(book,surface,tick)
  local phase=survey.phase(surface)
  if not phase then return end
  for _,site in ipairs(book.industry and book.industry.shifts or {}) do
    local row=site.phases[phase]
    if site.day==surface.ticks_per_day and row and fresh(row.confirmed,tick,3*site.day)
        and tick-row.seen>=site.day*.75 and not fresh(site.attempt,tick,site.day*.75) then
      return site,phase_names[phase]
    end
  end
end

function survey.depart_shift(book,id,tick)
  for _,site in ipairs(book.industry and book.industry.shifts or {}) do
    if site.id==id then site.attempt=tick;return end
  end
end
-- A base's notebook takes over a member's survey notes, newest first.
local merged={{'checks','struck','pole'},{'effects','seen'},{'sites','seen','pole'},{'shifts','seen','id'}}
function survey.merge(book,old)
  if not old.industry then return end
  local industry=store(book)
  for _,list in ipairs(merged) do
    local name,date,key=list[1],list[2],list[3]
    if industry[name] or old.industry[name] then
      industry[name]=bases.merge(industry[name],old.industry[name],kept[name],date,key and function(row) return row[key] end)
    end
  end
end

return survey

