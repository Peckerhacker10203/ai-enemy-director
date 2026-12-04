local map_rules = require("campaign.map_rules")
local native_economy = require("campaign.native_economy")
local compatibility=require('compat.rules')
local weapons=require('compat.weapons')
local priorities=require('compat.turret_priorities')
local technology=require('campaign.brood_technology')
local panel = require("interface.director_panel")
local player_notice = require("interface.player_notice")
local budget = require("campaign.wave_budget")
local directives = require("campaign.directives")
local brood = require("campaign.brood")
local planner = require("campaign.operation_planner")
local cycle = require("campaign.wave_cycle")
local waves = require("campaign.waves")
local wave_notes = require("campaign.wave_notes")
local engagements = require("field.engagements")
local session = require("inference.map_session")
local intelligence = require("field.intelligence")
local bases = require("field.bases")
local missions = require("field.missions")
local funnel = require("field.funnel")
local colonies = require("campaign.colonies")
local recovery = require("campaign.local_recovery")
local watch = require("interface.front_watch")
local recruitment = require("field.recruitment")
local battle = require("field.battle")
local retry = require("field.command_retry")
local turret_reaction = require("field.turret_reaction")
local ordered = require("field.ordered")
local work = require("campaign.work_phases")
local decisions = require("campaign.wave_decisions")

local function mode(world_options)
  if not world_options.enabled then return "disabled" end
  return world_options.reference and "reference" or (storage.fed_link and storage.fed_link.status or "waiting")
end

local function sync_players()
  local status = mode(map_rules.get())
  for _, player in pairs(game.connected_players) do panel.sync(player, status) end
end

local function initialize()
  local existing=storage.fed_director~=nil
  local options=map_rules.init()
  native_economy.sync(options)
  session.init()
  -- 0.20 raids, leads, joint operations and savings retire before the
  -- escorts are indexed.
  engagements.retire(storage.fed_combat,storage.fed_director)
  directives.migrate(storage.fed_link)
  funnel.migrate()
  battle.reindex_escorts(storage.fed_combat)
  missions.migrate(storage.fed_combat)
  battle.migrate(storage.fed_combat)
  engagements.migrate(storage.fed_combat)
  if not storage.fed_director then storage.fed_director = budget.new(game.tick,budget.rules(options)) end
  budget.migrate(storage.fed_director)
  brood.migrate()
  if not storage.fed_generation then storage.fed_generation = 1 end
  if technology.invalidate then technology.invalidate() end
  intelligence.migrate(storage.fed_combat)
  -- The bases stand now, so the old brood joins theirs.
  cycle.migrate()
  waves.migrate()
  storage.fed_reference_active=nil
  local profile=compatibility.describe(script.active_mods,settings.startup)
  profile.profiles,profile.turrets=weapons.summary(),compatibility.turrets()
  if compatibility.install(profile,existing) then session.reset(false) end
  if not storage.fed_sensor_unlocked then
    for _,force in pairs(game.forces or {}) do
      local tech=force.technologies and force.technologies['circuit-network']
      if tech and tech.researched and force.recipes['fed-motion-sensor'] then force.recipes['fed-motion-sensor'].enabled=true end
    end
    storage.fed_sensor_unlocked=true
  end
  sync_players()
  for _, player in pairs(game.connected_players) do player_notice.show(player) end
end

script.on_init(initialize)
script.on_configuration_changed(initialize)
for _,event_name in ipairs{'on_research_finished','on_research_reversed','on_technology_effects_reset','on_forces_merged'} do
  local event=defines.events[event_name]
  if event then script.on_event(event,function()
    if technology.invalidate then technology.invalidate() end
  end) end
end

-- Factorio raises this synchronized event when hosting a loaded map. Client
-- joins use on_player_joined_game and never invalidate a running host session.
script.on_event(defines.events.on_multiplayer_init,function()
  session.init()
  session.reset(false)
end)

local function model_enabled(options)
  return options and options.enabled and not options.reference and not game.simulation
end

script.on_event(defines.events.on_tick,function(event)
  local options=map_rules.get()
  if not model_enabled(options) then return end
  local before=storage.fed_link.status
  session.tick(event.tick,options)
  if before~=storage.fed_link.status or event.tick%120==0 then sync_players() end
end)

local function model_input(event,from_console)
  if not model_enabled(map_rules.get()) then return end
  local before=storage.fed_link.status
  session.receive(event,from_console)
  if before~=storage.fed_link.status then sync_players() end
end

script.on_event(defines.events.on_udp_packet_received,function(event)
  model_input(event,false)
end)
commands.add_command("enemy-director-input",nil,function(command)
  if command.player_index~=nil or not session.console_input() then return end
  model_input({payload=command.parameter,tick=command.tick},true)
end)

script.on_event("fed-expand-target-families",priorities.request)
commands.add_command("enemy-director-target-families",{"fed-target-family.command"},function(event)
  if event.player_index then priorities.request(event) end
end)

local function sync_player(event)
  local player = game.get_player(event.player_index)
  if player then panel.sync(player, mode(map_rules.get())) end
end

script.on_event({defines.events.on_player_created, defines.events.on_player_joined_game}, function(event)
  sync_player(event)
  player_notice.show(game.get_player(event.player_index))
end)
script.on_event({defines.events.on_player_promoted, defines.events.on_player_demoted}, sync_player)

script.on_event(defines.events.on_gui_click, function(event) panel.click(event, mode(map_rules.get())) end)
script.on_event(defines.events.on_gui_closed, function(event) panel.closed(event) end)
script.on_event({defines.events.on_player_left_game,defines.events.on_player_changed_force,defines.events.on_player_removed},function(e)
  watch.leave(e.player_index)
  if e.name == defines.events.on_player_removed then player_notice.forget(e.player_index) end
end)
script.on_event({
  defines.events.on_gui_checked_state_changed, defines.events.on_gui_selection_state_changed
}, function(event) panel.changed(event, mode(map_rules.get())) end)

local live_settings = {
  ["fed-native-map-pacing"] = true,
  ["fed-difficulty"] = true, ["fed-dynamic-pauses"] = true,
  ["fed-experience"] = true, ["fed-reference-mode"] = true,
  ["fed-brain-profile"] = true, ["fed-brain-images"] = true,
  ["fed-host-port"]=true,["fed-game-port"]=true
}
script.on_event(defines.events.on_runtime_mod_setting_changed, function(event)
  if not (live_settings[event.setting] or map_rules.economy_setting[event.setting]) or not storage.fed_director then return end
  if not map_rules.accept_change(event.setting,event.player_index) then return end
  if event.setting == "fed-difficulty" or event.setting == "fed-native-map-pacing" then
    native_economy.sync(map_rules.get())
  end
  storage.fed_generation = storage.fed_generation + 1
  if event.setting == "fed-reference-mode" then
    waves.switch(map_rules.get())
    turret_reaction.suspend()
    brood.suspend()
    missions.suspend(storage.fed_combat,game.tick)
    colonies.suspend()
    engagements.suspend()
    budget.release_missing(storage.fed_director, {})
    session.reset(true)
  elseif event.setting=="fed-host-port" or event.setting=="fed-game-port" then
    session.reset(true)
    session.init()
  elseif event.setting=="fed-brain-profile" or event.setting=="fed-brain-images" or event.setting=="fed-experience" then
    session.reset(false)
  else
    if map_rules.economy_setting[event.setting] then
      budget.advance(storage.fed_director,budget.rules(map_rules.get()),game.tick,storage.fed_combat)
    end
    session.rules_changed()
  end
  sync_players()
end)

-- Dedicated/listen server console or server RCON. Public Lua API has no
-- reliable multiplayer "host player" index. Normal player commands always
-- carry a player_index, including commands issued by an admin.
commands.add_command("enemy-director-profile",{"enemy-director.profile-command"},function(command)
  if command.player_index~=nil or not storage.fed_link then return end
  local selected=command.parameter
  if map_rules.advertised_profile(selected) then settings.global["fed-brain-profile"]={value=selected} end
end)

local function registration(event)
  local o=map_rules.get()
  watch.built(event.destination or event.entity)
  if o and o.enabled and o.recruitment=="free-units" and not game.simulation then
    if event.name==defines.events.on_biter_base_built and not o.reference then colonies.on_built(event) end
    engagements.on_spawned(event)
  end
end
script.on_event({defines.events.on_entity_spawned,defines.events.on_biter_base_built,defines.events.script_raised_built,
  defines.events.script_raised_revive},registration)
script.on_event({defines.events.on_built_entity,defines.events.on_robot_built_entity,defines.events.on_entity_cloned},
  function(e) watch.built(e.destination or e.entity) end)
script.on_event(defines.events.on_build_base_arrived,function(e)
  local o=map_rules.get()
  if o and o.enabled and not o.reference and o.recruitment=="free-units" and not game.simulation then colonies.on_build_arrived(e) end
end)

local damage_filters={{filter='type',type='unit-spawner'},{filter='type',type='radar'},{filter='vehicle'},
  {filter='turret'},{filter='type',type='character'},{filter='type',type='combat-robot'},
  {filter='type',type='wall'},{filter='type',type='gate'},{filter='type',type='unit'},{filter='type',type='inserter'}}
for _,kind in ipairs(weapons.facilities) do damage_filters[#damage_filters+1]={filter='type',type=kind} end
for _,kind in ipairs(weapons.other_building_types()) do damage_filters[#damage_filters+1]={filter='type',type=kind} end
script.on_event(defines.events.on_entity_damaged, function(event)
  local o=map_rules.get()
  if not o or not o.enabled or o.recruitment~="free-units" or game.simulation or event.final_damage_amount <= 0 then return end
  local s=storage.fed_combat
  if not o.reference then
    engagements.battle_damage(event)
    turret_reaction.hit(event)
    colonies.on_damage(event)
  end
  if event.entity.type == "unit-spawner" then
    if engagements.on_damage(event) and not o.reference then
      intelligence.alarm(engagements.state(),event.entity,event.tick,o)
    end
  else
    if event.entity.type=='unit' then
      missions.wounded(s,event.entity)
      wave_notes.hit(event)
    else waves.hit(event) end
    local trip=missions.attacker(s,event.cause)
    if not trip then
      if not o.reference then engagements.report_contact(event) end
      engagements.hit(event.cause,event.entity,event.final_damage_amount,event.final_health)
    end
    -- The Director's own attacks bring the rest after a heavy attack.
    if cycle.strikes(event.cause,event.entity) then
      budget.pressure(storage.fed_director,event.tick,budget.rules(o),
        recovery.impact(event.entity,event.final_damage_amount,event.final_health))
    end
  end
end, damage_filters)

script.on_event(defines.events.on_entity_died,function(event)
  missions.defense_died(storage.fed_combat,event)
  if event.entity.type=="unit-spawner" then
    bases.remove(storage.fed_combat,event.entity.unit_number)
    local o=map_rules.get()
    if o and o.enabled and o.recruitment=="free-units" and not game.simulation then
      budget.nest_lost(storage.fed_director,storage.fed_combat,event.entity,event.tick,budget.rules(o))
    end
  else
    -- A unit may be a wave member; a turret, wall or gate may be a breach.
    waves.entity_died(event)
    if event.entity.type=="unit" then engagements.death(event.entity) end
  end
end,{{filter="type",type="unit"},{filter="type",type="unit-spawner"},{filter="type",type="turret"},
  {filter="type",type="ammo-turret"},{filter="type",type="electric-turret"},{filter="type",type="fluid-turret"},
  {filter="type",type="wall"},{filter="type",type="gate"}})

script.on_event(defines.events.on_ai_command_completed,function(event)
  if waves.on_command_completed(event) then return end
  retry.on_completed(event)
  brood.command_completed(event)
end)
script.on_event(defines.events.on_unit_group_finished_gathering,waves.on_gathered)
script.on_event(defines.events.on_object_destroyed,waves.on_destroyed)
script.on_event(defines.events.on_unit_added_to_group,waves.unit_added)
script.on_event(defines.events.on_unit_removed_from_group,waves.unit_removed)

local function paid_party_size(job,roster)
  local count=0
  if job.group.valid then
    for _,u in ipairs(job.group.members) do
      if u.valid and (not roster or roster[u.unit_number]) and u.commandable and u.commandable.parent_group==job.group then
        count=count+1
      end
    end
  end
  return count
end

-- At most 32 watched fronts are looked at per cycle, as many as quiet nests;
-- with more the fronts take turns. Up to 320 fronts each have their turn
-- within the 600 ticks a front stays watched without a confirming look.
local FRONT_LOOKS = 32
-- At most 16 commanded waves and their support groups are looked at by the front
-- watch per cycle, in turns: all 256 within 960 ticks, about half the time a contact
-- lasts.
local WAVE_LOOKS = 16

-- One 15-tick slot: the polls of every slot, and the 60-tick work of its
-- phase (campaign.work_phases).
local function update(event)
  local options = map_rules.get()
  local phase = work.phase(event.tick)
  -- Factorio exposes no event for admin edits to peaceful mode or map settings.
  if options and phase==0 and (options.native_map_pacing or storage.fed_native_map_pacing) then
    native_economy.sync(options)
  end
  -- Switching the map off, reference mode or peaceful mode dissolves every wave in place.
  local commanding=waves.switch(options)
  if not options or not options.enabled or options.recruitment~="free-units" or game.simulation then return end
  local state = storage.fed_director
  if not options.reference then turret_reaction.update(event.tick,options) end
  if phase==1 and not options.reference then
    local all=colonies.active_groups()
    local s=storage.fed_combat
    for _,op in pairs(s and s.operations or {}) do
      if recruitment.owned(op) then all[#all+1]=op.group end
      local rescue=op.battle and op.battle.rescue
      if rescue and recruitment.owned(rescue) then all[#all+1]=rescue.group end
    end
    for _,op in pairs(s and s.missions or {}) do all[#all+1]=op.group end
    local commanded=waves.state()
    local share
    share,commanded.watched=work.share(ordered.keys(commanded.records),WAVE_LOOKS,commanded.watched or 0)
    for _,id in ipairs(share) do
      local wave=commanded.records[id]
      all[#all+1]=wave.group
      if wave.support then all[#all+1]=wave.support.group end
    end
    watch.tick(event.tick,all,true)
  elseif phase==1 then watch.tick(event.tick,{},false) end
  local rules = budget.rules(options)
  rules.model_missions=not options.reference
  -- The bank earns whether or not a host is there to ask for an offer.
  if phase==0 then budget.advance(state,rules,event.tick,storage.fed_combat) end
  -- The wave layer decides under the budget's pause (defense_only).
  local wave_rules=commanding and budget.wave_rules(state,rules,event.tick)
  if commanding then
    local polled,followed=waves.poll(event.tick,wave_rules)
    work.count('waves_polled',polled)
    work.count('follow_steps',followed)
    if phase==2 then waves.decide(event.tick,wave_rules) end
    if phase==3 then
      local done=waves.field(event.tick,wave_rules)
      work.count('breach_entries',done.breach)
      work.count('follow_steps',done.follow)
    end
  end
  if phase==0 and (rules.model_missions or storage.fed_brood) then
    brood.update(event.tick,rules,planner.scout_nursery(event.tick))
  end
  -- Ready Director clutches leave their nests after the brood's work.
  if commanding and phase==0 then cycle.update(engagements.state(),event.tick,wave_rules) end
  if not options.reference and not storage.fed_link.roles and next(state.booked)==nil and next(state.recon_booked)==nil then
    return
  end
  local live,live_recon = engagements.update(event.tick, rules),{}
  if rules.model_missions then
    local s=engagements.state()
    for id in pairs(missions.update(s,event.tick,rules)) do
      local trip=s.missions[id]
      live_recon[id]=paid_party_size(trip,trip.recruits)
    end
    for id in pairs(colonies.update(event.tick,rules)) do
      local job=storage.fed_colonies.missions[id]
      live[id]=paid_party_size(job,job.members)
    end
    if #s.nests>0 then
      s.watch_nests=s.watch_nests or {}
      local looks=0
      local function see(nest)
        if nest and nest.valid and nest.active and not nest.surface.peaceful_mode and not nest.surface.no_enemies_mode then
          looks=looks+1
          intelligence.observe(s,nest,event.tick,rules)
          colonies.sample(nest,event.tick)
          local slot=s.index[nest.unit_number]
          local own=slot and s.nests[slot].readings
          if own and (next(own.cars or {}) or (own.last_alarm and event.tick-own.last_alarm<=900)) then
            s.watch_nests[nest.unit_number]=event.tick
          end
        end
      end
      -- Prioritize the few currently observed fronts. Even with the registry's
      -- 512 nests the background cursor revisits a nest within 960 ticks.
      -- Base members share alarms, so the order of the looks decides which
      -- member claims one: nests are looked at by unit number.
      if phase==1 then
        for _,id in ipairs(ordered.keys(s.operations)) do see(s.operations[id].nest) end
        local fronts={}
        for _,id in ipairs(ordered.keys(s.watch_nests)) do
          if event.tick-s.watch_nests[id]>600 or not s.index[id] then s.watch_nests[id]=nil
          else fronts[#fronts+1]=id end
        end
        local share
        share,s.front_cursor=work.share(fronts,FRONT_LOOKS,s.front_cursor or 0)
        for _,id in ipairs(share) do see(s.nests[s.index[id]].nest) end
      end
      for _=1,math.min(8,#s.nests) do
        local i=math.min(s.ecology_cursor or 1,#s.nests)
        s.ecology_cursor=i%#s.nests+1
        see(s.nests[i].nest)
      end
      work.count('nests_observed',looks)
    end
  end
  budget.release_missing(state, live, live_recon)
  if options.reference and phase~=2 then return end
  local offer, gate = budget.offer(state, rules, event.tick, table_size(live), engagements.has_alarm(event.tick),
    table_size(live_recon), brood.scout_reserve(rules,planner.scout_nursery(event.tick)))
  local id,count,class
  if options.reference then
    -- Reference play has no reconnaissance. It only defends its nests.
    if offer and not offer.front_gate then id,count=planner.try_operation(offer,event.tick) class="front" end
  else
    id,count,class=planner.model_operation(offer,event.tick,options,gate)
  end
  if not id then return end
  local booked
  if class=="recon" then
    -- The scout pays from recon credits; the rest of the party are escorts paid from the bank.
    booked=budget.book_recon(state,id,1,offer,count-1)
    if booked then missions.booked(engagements.state(),id) else missions.refused(engagements.state(),id,event.tick) end
  else
    -- A front the ledger refuses after launch keeps running; the refusal is counted.
    booked=budget.book(state,id,count,event.tick,offer)
    if not booked then funnel.count("bookings_refused",1,class) end
  end
  if booked and not options.reference then session.booked(id,count,event.tick) end
end
script.on_nth_tick(15, function(event) work.run(update,event) end)

remote.add_interface("factorio-enemy-director", {
  status = function()
    local result = map_rules.get()
    local state = storage.fed_director
    if not result or not state then return {status="initializing",active_fronts=0} end
    result.status = mode(result)
    result.generation = storage.fed_generation
    result.active_fronts = table_size(state.booked)
    result.operation_count = state.operations
    result.units_committed = state.spent
    result.active_units = budget.active_units(state)
    result.credit_cap = budget.cap(state,budget.rules(result))
    result.last_income = state.last_income
    result.local_pollution = state.local_pollution
    result.recent_nest_losses = state.recent_losses
    result.brood_spent = state.brood_spent or 0
    result.credits = state.credits
    -- Reconnaissance waits for its own credits and slots.
    local rules = budget.rules(result)
    result.recon_credits = state.recon_credits
    result.recon_cap = rules.recon_cap
    result.recon_limit = rules.recon_limit
    result.active_recon = table_size(state.recon_booked)
    result.scent_origins = #state.scent
    result.pacing = budget.phase(state, budget.rules(result), game.tick)
    result.combat = engagements.status()
    result.turret_reaction = turret_reaction.status()
    result.colonies=colonies.status()
    result.brood=brood.status(nil,nil,game.tick)
    result.waves=waves.status()
    result.questions=decisions.status()
    result.work=work.status()
    local profile=storage.fed_compatibility
    if profile then
      result.compatibility={signature=profile.signature,profiles=profile.profiles}
    end
    result.recent_decisions=storage.fed_recent_decisions
    result.raid_reviews=storage.fed_combat and storage.fed_combat.raid_reviews
    result.recruitment_flow=storage.fed_combat and storage.fed_combat.recruitment_flow
    result.decision_counts=storage.fed_decision_counts
    result.funnel=funnel.status()
    local link=storage.fed_link
    if link and link.roles then
      result.host={roles=link.roles,brain_status=link.brainStatus,brain_detail=link.brainDetail,last_reply=link.last_reply,
        pending=table_size(link.pending),episodes=#link.outbox}
    end
    return result
  end,
  -- For performance runs: the script time of each slot goes to the log while
  -- enabled. Nothing reads it.
  profile_phases = function(enabled) work.profile(enabled) end
})
