-- Use the machine's real Factorio status before and after an actual line loss.
-- A second, independent supply path must prevent a false outage report.
local intel=require('field.intelligence')
local survey=require('field.industry_survey')
local arrival=require('field.arrival')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local rules={experience=true,alternate_route=true}

script.on_nth_tick(30,function(event)
  if not script.test_arg then return end
  local tick=event.tick
  local state=storage.qa_power_outpost
  if not state then
    local map=game.surfaces.nauvis
    map.request_to_generate_chunks({320,320},2)
    map.force_generate_chunk_requests()
    for _,e in ipairs(map.find_entities_filtered{area={{278,278},{362,362}}}) do
      if e.type~='character' then e.destroy() end
    end
    local tiles={}
    for x=280,360 do for y=280,360 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
    map.set_tiles(tiles)
    local function place(name,x,y,force)
      return assert(map.create_entity{name=name,position={320+x,320+y},force=force or 'player'})
    end
    local n=place('biter-spawner',0,0,'enemy')
    local u=place('small-biter',1,3,'enemy')
    local pole=place('substation',20,0)
    local plant=place('assembling-machine-2',21,5)
    game.forces.player.recipes['copper-cable'].enabled=true
    plant.set_recipe('copper-cable')
    assert(plant.get_inventory(defines.inventory.crafter_input).insert{name='copper-plate',count=80}>0)
    local source=place('electric-energy-interface',16,-4)
    source.power_production=10000000
    if script.test_arg=='redundant-supply' then place('substation',17,2) end
    -- A registered nest belongs to a base; the base holds the notebook.
    local s={nests={},index={}}
    assert(registry.remember(s,n,tick))
    storage.qa_power_outpost={campaign=s,nest=n,scout=u,pole=pole,plant=plant,stage='working',start=tick}
    return
  end
  local n,u,plant=state.nest,state.scout,state.plant
  plant.remove_item{name='copper-cable',count=100}
  if state.stage=='working' and tick-state.start>=120 then
    local status
    for key,value in pairs(defines.entity_status) do if value==plant.status then status=key end end
    assert(plant.status==defines.entity_status.working,'test setup must power an active machine: '..tostring(status))
    local raid={id=7,nest=n,kind='objective',model=true,objective=state.pole,objective_id=state.pole.unit_number}
    intel.observe_industry(raid,tick)
    assert(raid.industry_before and raid.industry_before.id==plant.unit_number,'no witnessed working baseline')
    assert(state.pole.destroy())
    raid.lethal_hit=true
    intel.outcome(state.campaign,raid,tick,'success')
    state.stage,state.since='cut',tick
  elseif state.stage=='cut' and tick-state.since>=180 then
    local candidate
    for _,v in ipairs(intel.propose(state.campaign,n,tick,rules)) do if v.kind=='survey' then candidate=v end end
    local trip={id=8,nest=n,origin=n.position,scout=u,spec=assert(candidate,'missing physical verification')}
    intel.begin(state.campaign,trip,tick)
    assert(u.teleport{plant.position.x+3,plant.position.y})
    local returning=intel.step(state.campaign,trip,u,tick,true,rules)
    assert(returning and returning.position and not trip.confirmed_supply_goal)
    local book=assert(bases.book(state.campaign,n),'registered nest has no base notebook')
    assert(not survey.brief(book,tick),'survey reached home early')
    trip.destination=arrival.home_point(n,u)
    local verdict=trip.field_notes.verdict
    local expected=script.test_arg=='single-supply' and 'interrupted' or 'working'
    assert(verdict==expected,'machine status '..plant.status..' survey '..verdict..' expected '..expected)
    assert(u.teleport(trip.destination))
    local delivered=intel.step(state.campaign,trip,u,tick+1,true,rules)
    assert(delivered and delivered.outcome=='success')
    assert((trip.confirmed_supply_goal==plant.unit_number)==(expected=='interrupted'))
    log('ED-SUPPLY '..helpers.table_to_json{variant=script.test_arg,status=plant.status,verdict=verdict})
    log('ENEMY-DIRECTOR-PASS power-outpost')
    script.finish_test(true)
  end
end)
