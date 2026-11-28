local director = require("__factorio-enemy-director__/campaign/wave_budget")

local function options(level, pauses)
  return {difficulty = level, dynamic_pauses = pauses, feints = true}
end

script.on_event(defines.events.on_tick, function(event)
  local tiers = {"easy", "medium", "hard", "nightmare"}
  for index, tier in ipairs(tiers) do
    local rules = director.rules(options(tier, true))
    assert(rules.front_limit == ({1, 1, 2, 3})[index], "wrong front limit: " .. tier)
    assert(rules.reserve == (index >= 3), "wrong nest reserve: " .. tier)
    assert(rules.alternate_route == (index >= 2), "wrong route permission: " .. tier)
    assert(rules.feint == (index == 4), "wrong feint permission: " .. tier)
  end

  local hard = director.rules(options("hard", true))
  local easy = director.rules(options("easy", true))
  local nightmare = director.rules(options("nightmare", true))
  local state = director.new(0)
  assert(not director.offer(state, hard, 0, 0, false), "wave during initial grace")
  local defense = director.offer(state, hard, 60, 0, true)
  assert(defense and defense.defense_only, "nest alarm should offer defense only")
  assert(not director.offer(state, easy, 60, 0, true), "easy has no early reserve")
  local first = director.offer(state, nightmare, 600, 0, false)
  assert(first and not first.defense_only and first.recruit_limit == 6)
  assert(director.book(state, 17, 4, 600, first), "ordinary wave must debit budget")
  local balance = state.credits
  assert(not director.book(state, 17, 4, 600, first), "double debit")
  assert(state.credits == balance, "duplicate changed credits")
  assert(not director.offer(state, nightmare, 601, 1, false), "second wave without cooldown")
  assert(not director.offer(state, easy, 1200, 1, false), "easy exceeded one active front")
  assert(state.credits == balance, "reconfiguration or elapsed sub-income interval created points")
  assert(not director.rules({difficulty="nightmare", dynamic_pauses=true, feints=false}).feint)
  director.pressure(state, 1300)
  director.pressure(state, 1360)
  director.pressure(state, 1420)
  assert(not director.offer(state, hard, 1500, 0, false), "no new offensive while recovering")
  assert(director.offer(state, director.rules(options("hard", false)), 1500, 0, false),
         "disabling dynamic pauses should allow normal planning")
  local cap = director.new(0)
  cap.credits = 2
  local budgeted = director.offer(cap, hard, 600, 0, false)
  assert(budgeted.recruit_limit == 2, "candidate can exceed stock of credits")
  assert(not director.book(cap, 77, 3, 600, budgeted) and cap.credits == 2)
  director.release_missing(state, {})
  assert(next(state.booked) == nil, "completed groups must leave active ledger")
  local status = remote.call("factorio-enemy-director", "status")
  assert(status.difficulty == "medium" and status.active_fronts == 0)
  assert(status.status == "waiting", "hostless default must not silently run reference combat")
  log("ENEMY-DIRECTOR-PASS difficulty")
  script.finish_test(true)
end)
