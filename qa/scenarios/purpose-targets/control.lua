-- Real crafting, extraction and bounded scout reports on Nauvis.
local contacts=require('field.contact_map')
local intel=require('field.intelligence')
local survey=require('field.industry_survey')
local arrival=require('field.arrival')
local bases=require('field.bases')
local registry=require('field.nest_registry')
local combat=require('field.engagements')
local planner=require('campaign.operation_planner')
local budget=require('campaign.wave_budget')
local rules={experience=true,alternate_route=true}
local function place(map,name,x,y,force)
  return assert(map.create_entity{name=name,position={320+x,320+y},force=force or 'player'})
end
local function assembly(map,x,y,recipe)
  local e=place(map,'assembling-machine-2',x,y)
  game.forces.player.recipes[recipe].enabled=true
  e.set_recipe(recipe)
  for _,ingredient in ipairs(e.get_recipe().ingredients) do
    assert(e.get_inventory(defines.inventory.crafter_input).insert{name=ingredient.name,count=100}>0)
  end
  return e
end
local function setup(map,tick)
  map.request_to_generate_chunks({320,320},3)
  map.force_generate_chunk_requests()
  local area={{255,275},{385,365}}
  for _,e in ipairs(map.find_entities_filtered{area=area}) do if e.type~='character' then e.destroy() end end
  local tiles={}
  for x=255,385 do for y=275,365 do tiles[#tiles+1]={name='grass-1',position={x,y}} end end
  map.set_tiles(tiles)
  local s={start=tick}
  if script.test_arg=='production' then
    local bob=script.active_mods.bobwarfare
    s.ammo=assembly(map,18,0,bob and 'bob-bullet-magazine' or 'firearm-magazine')
    s.gun=assembly(map,12,0,'submachine-gun')
    s.turret=assembly(map,12,6,bob and 'bob-gun-turret-2' or 'gun-turret')
    s.civil=assembly(map,9,6,'copper-cable')
    s.idle=assembly(map,-12,0,'firearm-magazine')
    s.sub=place(map,'substation',16,3)
    s.source=place(map,'electric-energy-interface',20,7)
    s.source.power_production=10000000
    place(map,'crude-oil',18,-5,'neutral')
    s.pump=place(map,'pumpjack',18,-5)
    s.refinery=place(map,'oil-refinery',14,11)
    game.forces.player.recipes['advanced-oil-processing'].enabled=true
    s.refinery.set_recipe('advanced-oil-processing')
    assert(s.refinery.insert_fluid{name='crude-oil',amount=1000}>0)
    assert(s.refinery.insert_fluid{name='water',amount=1000}>0)
    s.hidden=assembly(map,48,0,'gun-turret')
  else
    map.ticks_per_day=1200
    map.daytime=0
    s.sites={}
    for _,side in ipairs{-1,1} do
      local x=side*42
      local plant=assembly(map,x,0,'copper-cable')
      place(map,'substation',x,4)
      for i=1,4 do place(map,'solar-panel',x+(i-2)*3,8) end
      if side==1 then
        local acc=place(map,'accumulator',x+6,0)
        acc.energy=5000000
        local gun=place(map,'gun-turret',x,-8)
        assert(gun.insert{name='firearm-magazine',count=100}>0)
      end
      s.sites[#s.sites+1]=plant
    end
    s.nest=place(map,'biter-spawner',0,0,'enemy')
    s.scout=place(map,'small-biter',0,4,'enemy')
    -- The sampling animal is protected from the fixture's supplied gun while
    -- the scenario drives its position through the real inspection/return path.
    s.scout.destructible=false
    -- A registered nest belongs to a base; the base holds the notebook.
    s.state={nests={},index={}}
    assert(registry.remember(s.state,s.nest,tick))
    s.nights=0
  end
  return s
end

local function production(map,s,tick)
  local nest=place(map,'biter-spawner',0,0,'enemy')
  local rows,positions={},{}
  for i,v in ipairs(contacts.model_targets(nest,tick)) do rows[v.id]=v;positions[v.id]=i end
  local function row(e) return assert(rows[e.unit_number],e.name) end
  assert(not rows[s.hidden.unit_number])
  assert(row(s.source).purpose_rank==5 and row(s.sub).purpose_rank==2)
  for _,pair in ipairs{{s.ammo,'ammunition'},{s.gun,'weapon'},{s.turret,'turret'},{s.pump,'fuel extraction'},
      {s.refinery,'turret fuel'}} do
    local e,label=pair[1],pair[2]
    assert(row(e).purpose_rank==4 and row(e).purpose:find(label,1,true),e.name..' '..tostring(e.status)..' '..row(e).purpose)
    assert(positions[s.source.unit_number]<positions[e.unit_number] and positions[e.unit_number]<positions[s.civil.unit_number])
  end
  assert(row(s.idle).purpose_rank<4 and row(s.civil).purpose_rank<4 and positions[s.civil.unit_number]<positions[s.sub.unit_number])
  storage.fed_combat=nil
  combat.on_spawned{spawner=nest}
  for i=1,12 do place(map,'small-biter',i%4-2,5+math.floor(i/4),'enemy') end
  local opts={brain='off',difficulty='nightmare',experience=true,economy={start_credits=90,credit_cap=90,recruit_max=6}}
  local r=budget.rules(opts)
  r.model_missions=true
  storage.fed_director=budget.new(0,r)
  storage.fed_director.maturity=100
  local link=storage.fed_link
  link.roles,link.world,link.session,link.pending={operation='ready',tactic='ready',brain='off'},'qa','purpose',{}
  planner.model_operation(assert(budget.offer(storage.fed_director,r,tick,0,false)),tick,opts)
  local offered=assert(link.pending['operation:front']).options
  local power,military=false,false
  for id in pairs(offered) do
    local goal=tonumber(id:match('^raid:%d+:(%d+)$'))
    if goal then
      power=power or rows[goal].purpose_rank==5
      military=military or rows[goal].purpose_rank==4
    end
  end
  assert(power and military,'power and defense-production comparison missing from the funded menu')
  log('ED-PURPOSE '..helpers.table_to_json{power=row(s.sub).purpose,ammo=row(s.ammo).purpose,weapon=row(s.gun).purpose,
    turret=row(s.turret).purpose,pump=row(s.pump).purpose,refinery=row(s.refinery).purpose,idle=row(s.idle).purpose})
  return true
end
local function observe(s,e,tick)
  local u,n=s.scout,s.nest
  local trip={nest=n,spec={kind='scout',position=e.position},origin=n.position,scout=u}
  intel.begin(s.state,trip,tick)
  assert(u.teleport{e.position.x+2,e.position.y})
  local result=intel.step(s.state,trip,u,tick,true,rules)
  assert(result and result.position and trip.field_notes.shift and trip.field_notes.shift.id==e.unit_number,'missing local power sighting')
  local note=trip.field_notes.shift
  trip.destination=arrival.home_point(n,u)
  assert(u.teleport(trip.destination))
  assert(intel.step(s.state,trip,u,tick,true,rules).outcome=='success')
  return note.state
end
local function window(map,s,tick)
  local night=map.daytime>=.48 and map.daytime<=.53
  local day=map.daytime>=.01 and map.daytime<=.06
  local book=bases.book(s.state,s.nest)
  for _,plant in ipairs(s.sites) do plant.remove_item{name='copper-cable',count=100} end
  if (not night and not day) or s.last and tick-s.last<300 then return end
  if night and s.nights==2 then
    local v
    for _,offer in ipairs(intel.propose(s.state,s.nest,tick,rules)) do if offer.shift_goal then v=offer end end
    assert(v and v.limit==1 and v.shift_goal==s.sites[1].unit_number,'missing or wrong one-scout time-window option')
    local x=s.sites[1].position.x-320
    local acc=place(map,'accumulator',x+7,0)
    acc.energy=5000000
    s.recheck=tick+30
    s.last=tick
    return
  end
  local a,b=observe(s,s.sites[1],tick),observe(s,s.sites[2],tick)
  s.last=tick
  assert(b=='working','backed-up control should keep operating')
  if day then assert(a=='working','missing recovery between outages')
  else
    assert(a=='outage','solar-only site still running at midnight')
    s.nights=s.nights+1
    assert(not survey.shift_prediction(book,map,tick),'paid repeat scout offered in same window')
  end
  log('ED-WINDOW '..helpers.table_to_json{tick=tick,daytime=map.daytime,solar=a,backup=b})
end
script.on_nth_tick(30,function(event)
  if not script.test_arg then return end
  if script.test_arg=='production' and event.tick<540 then return end
  local map=game.surfaces.nauvis
  local s=storage.qa_purpose
  if not s then storage.qa_purpose=setup(map,event.tick);return end
  local done
  if script.test_arg=='production' then
    if event.tick-s.start<60 then return end
    done=production(map,s,event.tick)
  elseif s.recheck and event.tick>=s.recheck then
    assert(observe(s,s.sites[1],event.tick)=='working','night supply counterexample missing')
    local book=bases.book(s.state,s.nest)
    assert(not survey.shift_prediction(book,map,event.tick+1200),'repaired site retained its hypothesis')
    done=true
  else done=window(map,s,event.tick) end
  if done then log('ENEMY-DIRECTOR-PASS purpose-targets');script.finish_test(true) end
end)
