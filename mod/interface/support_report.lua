local diagnostics = {}
local filename = 'enemy-director-support.json'

-- The funnel's raid totals also count the retired 0.20 raids; the defenses are
-- the live part of them, and the per-kind counts hold only live kinds.
local defense_stages = {raids_launched = 'defenses_launched', raids_ended = 'defenses_ended'}

local function live_funnel(funnel)
  if not funnel then return end
  local live, by_kind = {}, {}
  for key, count in pairs(funnel) do
    if key ~= 'by_kind' and not defense_stages[key] then live[key] = count end
  end
  for key, kinds in pairs(funnel.by_kind or {}) do
    if defense_stages[key] then live[defense_stages[key]] = kinds.defend or 0 else by_kind[key] = kinds end
  end
  for _, name in pairs(defense_stages) do live[name] = live[name] or 0 end
  live.by_kind = by_kind
  return live
end

-- The model decided what it answered in time; every other question took its default.
local function question_counts(questions)
  if not questions then return end
  local answered, defaulted = 0, 0
  for _, count in pairs(questions.answered or {}) do answered = answered + count end
  for _, count in pairs(questions.defaulted or {}) do defaulted = defaulted + count end
  return {asked = questions.asked, answered = questions.answered, late = questions.late, defaulted = questions.defaulted,
    latency = questions.latency, model_decided_share = answered + defaulted > 0 and answered / (answered + defaulted) or nil}
end

function diagnostics.export(player)
  local status = remote.call('factorio-enemy-director', 'status')
  local report = {
    schema_version = 3,
    mod_version = script.active_mods[script.mod_name],
    factorio_version = script.active_mods.base,
    map_mode = status.status,
    difficulty = status.difficulty,
    local_model_mode = storage.fed_link and storage.fed_link.model_mode
  }
  if status.host then
    local host=status.host
    report.host={roles=host.roles,brain_status=host.brain_status,brain_detail=host.brain_detail,
      last_reply=host.last_reply,pending=host.pending}
  end
  if status.decision_counts or status.host then
    report.decision_counts={}
    for _,role in ipairs{'operation','tactic','plan'} do
      local row=status.decision_counts and status.decision_counts[role] or {}
      local counts={}
      for _,field in ipairs{'requested','received','taken','applied','expired','cancelled','rejected_reply',
          'not_ready','pending_collision','too_many','too_large','short_labels','omitted_sketch'} do
        counts[field]=row[field] or 0
      end
      counts.round_trip_ticks={}
      local samples=row.round_trip_ticks or {}
      for i=math.max(1,#samples-31),#samples do
        if type(samples[i])=='number' then counts.round_trip_ticks[#counts.round_trip_ticks+1]=samples[i] end
      end
      report.decision_counts[role]=counts
    end
  end
  if player.admin then
    report.pacing_stage=status.pacing
    report.counts={active_fronts=status.active_fronts,operation_count=status.operation_count or 0,
      units_committed=status.units_committed or 0,active_units=status.active_units or 0,
      nest_alarm_hits=status.combat and status.combat.alarms or 0,
      paid_objective_hits=status.combat and status.combat.paid_objective_hits or 0}
    report.turret_reaction=status.turret_reaction
    report.economy={credits=status.credits,capacity=status.credit_cap,recent_income=status.last_income,
      local_pollution=status.local_pollution,witnessed_losses=status.recent_nest_losses,
      recon_credits=status.recon_credits,recon_cap=status.recon_cap,recon_limit=status.recon_limit,
      active_recon=status.active_recon,scent_origins=status.scent_origins}
    report.brood=status.brood
    report.campaign_orders=storage.fed_campaign_orders
    report.compatibility=status.compatibility
    report.recent_decisions=status.recent_decisions
    report.planner_reviews=status.raid_reviews
    report.recruitment_flow=status.recruitment_flow
    report.funnel=live_funnel(status.funnel)
    report.waves=status.waves
    report.questions=question_counts(status.questions)
    report.work=status.work
    report.colonies=status.colonies
  end
  helpers.write_file(filename, helpers.table_to_json(report), false, player.index)
  player.print({'enemy-director.support-exported', filename})
end

return diagnostics
