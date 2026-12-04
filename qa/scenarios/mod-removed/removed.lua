-- The part of mod-removed that runs without the mod (design 5.10.2, item 15).
-- It is a mod of its own: the Director is gone from the game it loads, and
-- this reads what the removal left. Every enemy unit that stands in a group at
-- the first tick is a former member of a commanded group. Within 600 ticks of
-- its group's last order completing, each that lives must be idle and in no
-- stuck group, and vanilla groups, a former one that was still gathering or a new
-- one from smoke, must finish gathering. A member the engine
-- removed meanwhile is no finding: units whose command fails (a closed wall
-- before the target) are destroyed by the engine, with no death.
local NAME='mod-removed'
local WINDOW=600
-- The ground of the fixture, where its six nests and four boilers stand.
local FIXTURE={{3936,3936},{4064,4064}}
-- Long enough for a group that still takes down a boiler to end its order.
local RUN=27000

local state_names={}
for name,value in pairs(defines.group_state) do state_names[value]=name end
local command_names={}
for name,value in pairs(defines.command) do command_names[value]=name end

local function note(label,value)
  log('MOD-REMOVED '..label..' '..helpers.table_to_json(value))
end

local function command_of(commandable)
  local command=commandable.has_command and commandable.command
  return command and command_names[command.type] or 'none'
end

local function take(tick)
  local s=game.surfaces.nauvis
  -- Turrets would kill members while the group is watched; this is no fight.
  for _,turret in ipairs(s.find_entities_filtered{type='ammo-turret'}) do turret.destroy() end
  local q={start=tick,groups={},ids={},formed={},judged=0,survivors=0}
  local units=s.find_entities_filtered{force='enemy',type='unit'}
  table.sort(units,function(a,b) return a.unit_number<b.unit_number end)
  for _,unit in ipairs(units) do
    local group=unit.commandable.parent_group
    if group then
      local row=q.groups[group.unique_id]
      if not row then
        row={id=group.unique_id,handle=group,script=group.is_script_driven,state=state_names[group.state],
          command=command_of(group),members={},names={}}
        q.groups[row.id]=row
      end
      row.members[#row.members+1]=unit
      row.names[unit.name]=(row.names[unit.name] or 0)+1
    end
  end
  local snapshot={}
  for id,row in pairs(q.groups) do
    q.ids[#q.ids+1]=id
    snapshot[#snapshot+1]={id=id,script=row.script,state=row.state,command=row.command,members=#row.members,names=row.names}
  end
  table.sort(q.ids)
  table.sort(snapshot,function(a,b) return a.id<b.id end)
  note('taken',snapshot)
  return q
end

local function fail(q,message,detail)
  q.done=true
  note('failed',{message=message,detail=detail,formed=q.formed})
  error(NAME..': '..message..' '..helpers.table_to_json(detail))
end

-- The one known limit (ruling REM-1, left in the mod for this release): a
-- script-driven support group stands where its last order ended, its members
-- alive and of the force enemy, because the engine never ends a finished script
-- group. Every other group that stands, or whose member stays in it, is a
-- finding.
local function support_at_rest(row)
  local group=row.handle
  if not (group.valid and group.is_script_driven
    and state_names[group.state]=='finished' and command_of(group)=='none') then return false end
  for _,unit in ipairs(row.members) do
    if not (unit.valid and unit.force.name=='enemy') then return false end
  end
  return true
end

-- One former group, 600 ticks after its last order completed or it was
-- dissolved: its members that live are idle and in no stuck group.
local function judge(q,row,tick)
  local problems={}
  local function problem(text) problems[#problems+1]=text end
  local at_rest=support_at_rest(row)
  if row.handle.valid and not at_rest then
    problem('the group stands '..(row.handle.is_script_driven and 'script-driven, ' or '')..state_names[row.handle.state]
      ..' with command '..command_of(row.handle))
  end
  local gone=0
  for _,unit in ipairs(row.members) do
    if not unit.valid then
      gone=gone+1
    else
      q.survivors=q.survivors+1
      local commandable=unit.commandable
      local group=commandable.parent_group
      if group then
        if group.unique_id==row.id then
          if not at_rest then problem('a member is still in the group') end
        elseif group.is_script_driven then problem('a member is in the script group '..group.unique_id) end
      else
        local command=command_of(commandable)
        -- What the engine gives a unit without a group: nothing, a wander, or its
        -- own compound of the two.
        if command~='none' and command~='wander' and command~='compound' then
          problem('a member is not idle: '..command..' for '..(commandable.command.ticks_to_wait or 0)..' ticks')
        end
      end
    end
  end
  row.judged=tick
  q.judged=q.judged+1
  if #problems>0 then
    fail(q,'group '..row.id..' ('..(row.script and 'script' or 'vanilla')..', first '..row.command..')',problems)
  end
  note('judged',{id=row.id,members=#row.members,gone=gone,support_at_rest=at_rest,last_order=row.running,completed=row.completed and row.completed-q.start,
    dissolved=row.gone and row.gone-q.start,tick=tick-q.start})
end

local function trace(q,tick)
  local gathering,idle=0,0
  for _,unit in ipairs(game.surfaces.nauvis.find_entities_filtered{force='enemy',type='unit'}) do
    local group=unit.commandable.parent_group
    if group and group.state==defines.group_state.gathering then gathering=gathering+1 end
    if not group then idle=idle+1 end
  end
  local former={}
  for _,id in ipairs(q.ids) do
    local row=q.groups[id]
    if not row.judged and row.handle.valid then
      former[#former+1]={id=id,command=command_of(row.handle),state=state_names[row.handle.state],members=#row.handle.members,
        x=math.floor(row.handle.position.x),y=math.floor(row.handle.position.y)}
    end
  end
  local boilers=game.surfaces.nauvis.find_entities_filtered{name='boiler'}
  note('trace',{tick=tick-q.start,former=former,gathering_units=gathering,idle_units=idle,boilers=#boilers,
    pollution=boilers[1] and boilers[1].surface.get_pollution(boilers[1].position)})
end

-- The boilers burn wood the scene puts in, and the fixture's nests take a further
-- 100 of smoke each second, so that a group forms soon.
local function smoke(s,tick)
  if tick%600==0 then
    for _,boiler in ipairs(s.find_entities_filtered{name='boiler'}) do
      local fuel=boiler.get_fuel_inventory()
      local missing=50-fuel.get_item_count('wood')
      if missing>0 then fuel.insert{name='wood',count=missing} end
    end
  end
  if tick%60==0 then
    for _,nest in ipairs(s.find_entities_filtered{type='unit-spawner',area=FIXTURE}) do s.pollute(nest.position,100) end
  end
end

script.on_event(defines.events.on_ai_command_completed,function(event)
  local q=storage.qa_mod_removed
  local row=q and q.groups[event.unit_number]
  if row and not row.judged then row.completed=event.tick end
end)

script.on_event(defines.events.on_unit_group_finished_gathering,function(event)
  local q=storage.qa_mod_removed
  local group=event.group
  if q then
    q.formed[#q.formed+1]={id=group.unique_id,former=q.groups[group.unique_id]~=nil,tick=event.tick-q.start,
      script=group.is_script_driven,members=#group.members}
  end
end)

script.on_nth_tick(15,function(event)
  if script.test_arg~='removed' or event.tick<60 then return end
  local tick=event.tick
  local q=storage.qa_mod_removed
  if not q then
    if game.is_multiplayer() then game.speed=32 end
    q=take(tick)
    storage.qa_mod_removed=q
    return
  end
  if q.done then return end
  smoke(game.surfaces.nauvis,tick)
  if tick%600==0 then trace(q,tick) end
  local pending=0
  for _,id in ipairs(q.ids) do
    local row=q.groups[id]
    if not row.judged then
      if not row.handle.valid and not row.gone and not row.completed then row.gone=tick end
      local last=row.completed or row.gone
      if row.handle.valid and command_of(row.handle)~='none' then row.running=command_of(row.handle) end
      -- A group that still runs an order has not completed its last.
      local running=row.handle.valid and command_of(row.handle)~='none'
      if last and tick>=last+WINDOW and not running then judge(q,row,tick) else pending=pending+1 end
    end
  end
  if pending==0 and #q.formed>0 then
    q.done=true
    if q.survivors==0 then fail(q,'no member of any group lives',{}) end
    note('evidence',{ticks=tick-q.start,groups=q.judged,survivors=q.survivors,formed=q.formed})
    log('ENEMY-DIRECTOR-PASS '..NAME)
    script.finish_test(true)
  elseif tick-q.start>RUN then
    local waiting={}
    for _,id in ipairs(q.ids) do
      local row=q.groups[id]
      if not row.judged then
        waiting[#waiting+1]={id=id,valid=row.handle.valid,command=row.handle.valid and command_of(row.handle),
          script=row.script,first=row.command}
      end
    end
    fail(q,'no end after '..RUN..' ticks',{waiting=waiting,formed=#q.formed})
  end
end)
