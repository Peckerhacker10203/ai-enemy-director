-- The fixture chooses the colony order and seeds a funded nest. Factorio moves
-- the scouts, builders and convoy. Production owns every construction and exit.
local colonies=require("campaign.colonies")
local recruitment=require("field.recruitment")
local budget=require("campaign.wave_budget")
local policy=require("campaign.map_rules")
local planner=require("campaign.operation_planner")

local function distance(a,b)
  return ((a.x-b.x)^2+(a.y-b.y)^2)^.5
end

local function travel(unit,p)
  unit.commandable.set_command{type=defines.command.go_to_location,destination=p,radius=2,distraction=defines.distraction.none}
end

local function setup(tick)
  local map=game.surfaces.nauvis
  local home={x=352,y=112}
  local clearing={x=464,y=112}
  map.request_to_generate_chunks({400,112},4)
  map.force_generate_chunk_requests()
  for _,e in ipairs(map.find_entities_filtered{area={{320,88},{486,136}}}) do
    if e.type~="character" then e.destroy() end
  end
  local tiles={}
  for x=320,486 do for y=88,136 do tiles[#tiles+1]={name="grass-1",position={x,y}} end end
  map.set_tiles(tiles)
  map.peaceful_mode=false
  game.map_settings.enemy_expansion.enabled=true
  local nest=assert(map.create_entity{name="biter-spawner",position=home,force="enemy",raise_built=true})
  local scout=assert(map.create_entity{name="small-biter",position={360,112},force="enemy"})
  local drill=assert(map.create_entity{name="electric-mining-drill",position=clearing,force="player"})
  travel(scout,clearing)
  storage.qa_colony={nest=nest,scout=scout,drill=drill,point=drill.position,started=tick,stage="see-mine"}
  storage.fed_director.credits=30
  -- Code now decides the colony jobs of the running game. The fixture orders
  -- them here, so that no job of the planner takes a front or an offer from it.
  planner.launch=function() end
end

-- The director's offer while a front is open. Colony jobs are fronts: a
-- gated front offer serves reconnaissance only.
local function front(tick)
  local rules=budget.rules(policy.get())
  rules.model_missions=true
  local available=budget.offer(storage.fed_director,rules,tick,table_size(storage.fed_director.booked),false)
  if available and not available.front_gate then return available end
end

local function offer(q,tick,kind,origin)
  local available=front(tick)
  if not available then return end
  for _,candidate in ipairs(colonies.propose(nil,origin or q.nest,tick,available)) do
    if candidate.job==kind then return candidate,available end
  end
end

-- A gated tick refuses every colony job, so a refusal is evidence only
-- while a front is open.
local function refused(q,tick,kind,origin)
  assert(front(tick),'front gated while checking that '..kind..' is refused')
  return not offer(q,tick,kind,origin)
end

local function launch(q,tick,kind,origin)
  local candidate,rules=offer(q,tick,kind,origin)
  assert(candidate,"missing colony offer "..kind)
  local id,count=colonies.launch(candidate,rules,tick)
  assert(id and budget.book(storage.fed_director,id,count,tick,rules),"could not recruit and fund "..kind)
  return storage.fed_colonies.missions[id]
end

local function add_units(nest,count)
  for i=1,count do
    local p=assert(nest.surface.find_non_colliding_position('small-biter',{nest.position.x+5,nest.position.y+i%3},8,.5))
    assert(nest.surface.create_entity{name='small-biter',force='enemy',position=p})
  end
end

local function relief(q,tick)
  local record=storage.fed_colonies.sites[q.daughter.unit_number]
  assert(record.parent==q.nest.unit_number,'relief changed the founding nest')
  -- Staff the middle nest with a single reserve. Extra native spawns join
  -- another physical group and cannot be committed as Director carriers.
  if q.empty then
    local free=recruitment.free_units(q.empty)
    if #free>1 then
      if not (q.patrol and q.patrol.valid) then
        q.patrol=q.empty.surface.create_unit_group{position=q.empty.position,force='enemy'}
      end
      for i=2,#free do q.patrol.add_member(free[i]) end
      q.patrol.set_command{type=defines.command.stop,distraction=defines.distraction.none}
    end
  end
  if q.stage=='relief-cutoff' then
    if not offer(q,tick,'supply') then return end
    local party=launch(q,tick,'supply')
    q.relief_spent=q.relief_spent+party.cost
    for _,unit in ipairs(party.group.members) do unit.die(game.forces.player) end
    q.lost=(q.lost or 0)+1
    if q.lost==2 then q.stage='relief-first' end
  elseif q.stage=='relief-first' or q.stage=='relief-empty' or q.stage=='relief-next' then
    local first=q.stage=='relief-first'
    local candidate=offer(q,tick,'seek-supply',q.daughter)
    if not candidate then return end
    local donor=first and q.near or (q.stage=='relief-empty' and q.empty or q.far)
    assert(candidate.other==donor.unit_number,'wrong donor selected after lost messenger')
    assert(not colonies.raid_allowed(q.daughter,tick) and refused(q,tick,'supply',donor))
    local messenger=launch(q,tick,'seek-supply',q.daughter)
    assert(messenger.cost==1)
    q.relief_spent=q.relief_spent+1
    if first then
      messenger.group.members[1].die(game.forces.player)
      q.stage='relief-empty'
    elseif donor==q.empty then
      q.empty_messenger=messenger.group.members[1]
      q.empty_job=messenger.id
      q.stage='relief-rejected'
    else
      q.messenger=messenger.group.members[1]
      q.stage='relief-arrival'
    end
  elseif q.stage=='relief-rejected' then
    if storage.fed_colonies.missions[q.empty_job] then return end
    assert(not record.supplier and q.empty_messenger.valid and distance(q.empty_messenger.position,q.empty.position)<=10.5)
    q.stage='relief-next'
  elseif q.stage=='relief-arrival' then
    if not record.supplier then return end
    assert(q.messenger.valid and distance(q.messenger.position,q.far.position)<=10.5)
    assert(record.supplier==q.far.unit_number and not colonies.raid_allowed(q.daughter,tick))
    -- This stage polls across gated ticks. Check the refusals on an open one.
    if not front(tick) then return end
    assert(refused(q,tick,'supply',q.nest) and refused(q,tick,'supply',q.near))
    if not offer(q,tick,'supply',q.far) then return end
    local convoy=launch(q,tick,'supply',q.far)
    q.relief_spent=q.relief_spent+convoy.cost
    q.carriers={}
    for _,unit in ipairs(convoy.group.members) do q.carriers[#q.carriers+1]=unit end
    q.stage='relief-delivery'
  elseif q.stage=='relief-delivery' then
    if not colonies.raid_allowed(q.daughter,tick) then return end
    local arrived=false
    for _,unit in ipairs(q.carriers) do
      if unit.valid and distance(unit.position,q.daughter.position)<=10.5 then arrived=true end
    end
    assert(arrived and colonies.status().delivered==1 and colonies.status().failed==2)
    assert(storage.fed_director.spent==q.paid+q.relief_spent)
    log('COLONY-RELIEF '..helpers.table_to_json{failed_convoys=q.lost,messengers=3,empty_donor_rejected=true,relief_carriers=#q.carriers,
      credited=colonies.status().delivered,spent=storage.fed_director.spent,founder=record.parent,supplier=record.supplier})
    log('ENEMY-DIRECTOR-PASS colony-cycle')
    script.finish_test(true)
  end
end

script.on_nth_tick(1,function(event)
  local tick=event.tick
  if not game.get_player(1) or tick<600 then return end
  if not storage.qa_colony then setup(tick) end
  local q=storage.qa_colony
  assert(tick-q.started<9000,"timed out during "..q.stage)
  if tick%15~=1 then return end
  if q.stage:sub(1,7)=='relief-' then relief(q,tick);return end
  local home=q.nest.position
  if q.stage=="see-mine" or q.stage=="see-clearing" then
    if distance(q.scout.position,q.point)>7 then return end
    q.report=assert(colonies.observe(q.nest,q.scout,tick))
    assert(#(q.stage=="see-mine" and q.report.mines or q.report.cleared)==1)
    assert(refused(q,tick,"settle"),"unreturned sighting offered a colony")
    q.stage=q.stage=="see-mine" and "return-mine" or "return-clearing"
    travel(q.scout,{x=home.x+4,y=home.y})
  elseif q.stage=="return-mine" or q.stage=="return-clearing" then
    if distance(q.scout.position,home)>7 then return end
    colonies.deliver(q.nest,q.report,tick)
    if q.stage=="return-mine" then
      assert(refused(q,tick,"settle"),"occupied mine offered for settlement")
      q.drill.destroy()
      q.stage="see-clearing"
      travel(q.scout,q.point)
      return
    end
    local map=q.nest.surface
    for i=1,12 do
      assert(map.create_entity{name="small-biter",position={home.x-6-math.floor(i/4),home.y+i%4},force="enemy"})
    end
    local party=launch(q,tick,"settle")
    q.paid=party.cost
    q.builders={}
    for _,u in ipairs(party.group.members) do q.builders[#q.builders+1]=u end
    q.party=party.id
    q.stage="building"
  elseif q.stage=="building" then
    local party=storage.fed_colonies.missions[q.party]
    if party and party.work_tick then q.work_begin=q.work_begin or party.work_tick end
    local result=colonies.status()
    if tick%450==1 then
      local units={}
      for _,u in ipairs(q.builders) do
        units[#units+1]=u.valid and {p=u.position,group=u.commandable.parent_group and u.commandable.parent_group.unique_id} or false
      end
      log("COLONY-ARRIVAL "..helpers.table_to_json{units=units,colony=result,phase=party and party.phase,
        work=q.work_begin,booked=storage.fed_director.booked[q.party]})
    end
    if result.built==0 then return end
    assert(q.work_begin and tick-q.work_begin>=600,"construction finished before its warning")
    q.build_observed=tick
    local sites=q.nest.surface.find_entities_filtered{position=q.point,radius=8,type="unit-spawner",force="enemy"}
    assert(#sites==1 and result.daughters==1 and result.delivered==0)
    q.daughter=sites[1]
    assert(not colonies.raid_allowed(q.daughter,tick),"daughter raided before first supply")
    local dead=0
    for _,u in ipairs(q.builders) do if not u.valid then dead=dead+1 end end
    assert(dead==3,"settlement must consume exactly three arriving builders")
    q.consumed=dead
    if script.test_arg=='relief' then
      local map=q.daughter.surface
      local p=q.daughter.position
      q.near=assert(map.create_entity{name='biter-spawner',position={p.x,p.y-18},force='enemy'})
      q.empty=assert(map.create_entity{name='biter-spawner',position={p.x+25,p.y},force='enemy'})
      q.far=assert(map.create_entity{name='biter-spawner',position={p.x,p.y+30},force='enemy'})
      add_units(q.nest,5);add_units(q.daughter,6);add_units(q.far,6)
      q.stage,q.relief_spent='relief-cutoff',0
    else q.stage="await-supply" end
  elseif q.stage=="await-supply" then
    if not offer(q,tick,"supply") then return end
    local party=launch(q,tick,"supply")
    q.convoy,q.convoy_count=party.id,party.cost
    q.carriers={}
    for _,u in ipairs(party.group.members) do q.carriers[#q.carriers+1]=u end
    q.stage="convoy"
  elseif q.stage=="convoy" then
    local result=colonies.status()
    if result.delivered==0 then
      assert(not colonies.raid_allowed(q.daughter,tick))
      return
    end
    local delivered=false
    for _,u in ipairs(q.carriers) do
      if u.valid and distance(u.position,q.daughter.position)<=10.5 then delivered=true end
    end
    assert(delivered and result.delivered==1 and result.supplied==1 and colonies.raid_allowed(q.daughter,tick))
    assert(not storage.fed_director.booked[q.convoy] and storage.fed_director.spent==q.paid+q.convoy_count)
    log("COLONY-CYCLE "..helpers.table_to_json{distance=distance(home,q.daughter.position),
      work_to_build=q.build_observed-q.work_begin,build_to_supply=tick-q.build_observed,
      consumed=q.consumed,builders=q.paid,carriers=q.convoy_count,credited=result.delivered})
    log("ENEMY-DIRECTOR-PASS colony-cycle")
    script.finish_test(true)
  end
end)
