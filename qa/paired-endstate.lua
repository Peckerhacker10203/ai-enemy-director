-- Inspect the last stored choices on a private copy, before another model session opens.
do
  local before = script.get_event_handler(defines.events.on_tick)
  script.on_event(defines.events.on_tick, function(event)
    if before then before(event) end
    if storage.paired_endstate_dumped then return end
    local state = remote.call("factorio-enemy-director", "status")
    local result = {
      tick = event.tick, trace = state.recent_decisions, reviews = state.raid_reviews,
      flow = state.recruitment_flow, counts = state.decision_counts, combat = state.combat,
      credits = state.credits, credit_cap = state.credit_cap, last_income = state.last_income,
      local_pollution = state.local_pollution, active_units = state.active_units,
      operations = state.operation_count, committed = state.units_committed, pacing = state.pacing,
      funnel = state.funnel
    }
    local json = helpers.table_to_json(result)
    helpers.write_file("paired-endstate.json", json, false)
    log("PAIRED-ENDSTATE " .. json)
    storage.paired_endstate_dumped = true
  end)
end
