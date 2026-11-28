local diagnostics = {}
local filename = 'enemy-director-support.json'

function diagnostics.export(player)
  local status = remote.call('factorio-enemy-director', 'status')
  local report = {
    schema_version = 1,
    mod_version = script.active_mods[script.mod_name],
    factorio_version = script.active_mods.base,
    map_mode = status.status,
    difficulty = status.difficulty,
    pacing_stage = (status.status == 'reference' or status.status=='ready' or status.status=='degraded')
      and status.pacing or 'inactive',
    counts = {
      active_fronts = status.active_fronts,
      operation_count = status.operation_count or 0,
      units_committed = status.units_committed or 0,
      active_units = status.active_units or 0,
      nest_alarm_hits = status.combat and status.combat.alarms or 0
    }
  }
  if status.host then report.host=status.host end
  if status.decision_counts or status.host then
    report.decision_counts={}
    for _,role in ipairs{'operation','tactic','plan'} do
      local row=status.decision_counts and status.decision_counts[role] or {}
      local counts={}
      for _,field in ipairs{'requested','received','taken','applied','expired','cancelled','rejected_reply',
          'not_ready','pending_collision','too_large'} do
        counts[field]=row[field] or 0
      end
      report.decision_counts[role]=counts
    end
  end
  report.turret_reaction=status.turret_reaction
  report.economy={credits=status.credits,capacity=status.credit_cap,recent_income=status.last_income,
    local_pollution=status.local_pollution,witnessed_losses=status.recent_nest_losses}
  report.brood=status.brood
  report.local_model_mode=storage.fed_link and storage.fed_link.model_mode
  report.campaign_orders=storage.fed_campaign_orders
  report.compatibility=status.compatibility
  if status.recent_decisions and #status.recent_decisions>0 then
    report.recent_decisions=status.recent_decisions
    report.colonies=status.colonies
  end
  helpers.write_file(filename, helpers.table_to_json(report), false, player.index)
  player.print({'enemy-director.support-exported', filename})
end

return diagnostics
