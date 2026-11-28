# Testing AI Enemy Director

Use a separate mod directory and a disposable save. The native fixtures create these under `out`. The game, the installed inference runtime and the downloaded model weights are local test dependencies.

## Reproduce a release check

Use Python 3.12 or later on Linux or WSL. For Factorio 2.1.25, pass the original Wube headless archive and the released game ZIP to the scenario runner. Omit `--case` to run the whole suite. The runner prints the report directory.

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.9.21.zip --case mass-fronts
```

For Factorio 2.0.77 use `qa/compat20_scenarios.py --help` for the private-server and compatible player-save inputs. The optional-mod matrix also exercises required third-party dependencies: removing Bob's Library or Quality from a combination that requires it must produce the game's dependency error. A separate save migration check carried wave credits, a marked structure and its inventory from 0.8.2 on 2.0.77 through save and reload on 2.1.25, with and without Rampant Arsenal (Fork).

## Compare decisions on the same map

`qa/engine_policy_arena.py` starts a private Windows Factorio 2.0.77 server. Each run uses the same seed, initial forces, structures and observation period. The fixed controller chooses from the same legal menu as the models. The vanilla run uses the game's own enemies. The ordinary starting units remain active in every run, so structure damage measures the whole encounter.

In one 1,500-tick encounter on seed 104729, vanilla and the fixed controller dealt zero radar damage. The earlier Liquid-only Compact mode and Dual each dealt 275 radar damage and lost 13 of the 24 starting animals. All four destroyed the gun turret. The separate controlled strategic endpoint changed Liquid's raid target, increased wall damage and dealt zero radar damage. The real Qwen endpoint had a plan pending at cutoff. This encounter demonstrated that a plan can change an order. Ranking the models for play would require repeated runs on different maps and defenses. The results record the exact prerelease ZIP used for all six arms. [Paired observations](policy-trials.json)

For example, in PowerShell, set `$factorio` to the game executable, `$mod` to the game ZIP, `$hostDll` to the release's `EnemyDirector.Host.dll` and `$assets` to the active installation's bundle directory. Your host's `active.json` identifies that directory. Use the device identifier recorded there.

```powershell
python qa/engine_policy_arena.py --mode vanilla --factorio $factorio --zip $mod
python qa/engine_policy_arena.py --mode fixed --factorio $factorio --zip $mod
python qa/engine_policy_arena.py --mode compact --factorio $factorio --zip $mod --host $hostDll --assets $assets --device CUDA0
python qa/engine_policy_arena.py --mode dual --factorio $factorio --zip $mod --host $hostDll --assets $assets --device CUDA0
```

Use `--mode brain` with the same host arguments for the controlled strategy endpoint. To measure your own service, also supply `--profiles` and `--alias` for a host profile you own. The host reads its credential through Windows Credential Manager. Keep the synthetic map, input settings and tick window the same when comparing runs. The result collector rejects mismatched seeds, archive hashes, arena definitions and opening states. [Arena runner](../../qa/engine_policy_arena.py) · [Compare runs](../../qa/compare_policy_arena.py)

## Test what the brood learns

Run the real game engine against each of the five layouts. Every layout contains an open approach and a water approach. Six controlled waves and nine adaptive waves visit each front. The controlled groups spend eight animals every time. The files named `comparisons.jsonl` retain the damage, losses and cost for each mix. The exporter assigns a preference only when two controlled blocks agree by a sufficient margin.

```powershell
foreach ($layout in 'reference','narrow-bank','covered-bank','offset-gun','long-bank') {
    python qa/compat20_matched_waves.py --package $mod --exe $factorio --layout $layout
    if ($LASTEXITCODE -ne 0) { break }
}
```

The entire offset-gun and long-bank layouts are held back for evaluation. Keep all waves from either layout together when evaluating a change. Across five layouts the engine played 150 waves. Seven of ten fronts had a repeatable preference by the scoring rule. Three yielded insufficient evidence. The shipped GGUFs use their original weights. The game supplies Factorio-specific observations, action descriptions and front history. A LoRA adapter would require a separate training set, fresh evaluation maps and a result that beats these baselines. [Controlled wave data and held-out layouts](brood-comparisons.jsonl)

## Check campaign behavior and timing

Use `qa/engine_model_run.py --normal-damage` with `--zip`, `--factorio`, `--host-exe` and `--installed-host` to test two real workers on a map with destructible objectives. Add `--model-mode compact` to repeat with one. The server records consumed choices, real group commands, observed hits and paid departures. The `mass-fronts/concentrated-order` and `mass-fronts/concentrated-plan` scenarios exercise a single factory objective. Both use allowlisted replies to isolate the game logic. They require physical hits by each of three groups of 60, unique recruited animals and exactly 180 spent credits. The strategic variant also requires all three groups to carry the same Mother Brain plan reference. Both variants passed in Factorio 2.0.77 and 2.1.25. A three-front capacity check and a normal-damage fight answer different questions. Look for one consumed joint order, three distinct targets, the concurrent roster and a hit at each target before claiming a coordinated attack.

In the fortified scenario, three outposts each contain four radars behind ordinary stone walls. On the final 0.8.0 package, Liquid chose the coordinated attack at tick 37215. It could also have chosen a single raid, reconnaissance or waiting. At tick 37830 the game counted 180 living animals across the three paid groups. Members of the original groups hit their respective radars at ticks 37946, 37943 and 38240. The server saved the map and exited cleanly. In a separate 9,000-tick run, two groups hit their assigned radars. The other group destroyed a wall and retreated, so that run missed the three-radar criterion. Its save passed the same integrity check. To reproduce, use `--normal-damage --require-joint-combat --fortified-fronts`.

In a separate authenticated Qwen session, Qwen chose to hold a reserve and Factorio protected 75 credits. At tick 39780 two raid options were capped at six animals each. One would otherwise have allowed 24. Liquid chose the other raid and sent four animals. Its group hit the objective at tick 40517 and recorded a partial result. The lowest of ten balance readings during the reservation was 81 credits. Three strategic responses took 9.9, 13.0 and 13.8 seconds with a 28-second test profile. After-action reviews stored two scout lessons in the test world's database. [Recorded reserve order](gallery/reserve-trace.json)

The controlled focus test selected a particular radar at tick 37215. Liquid dispatched 21 paid animals against that radar at tick 37230, and their group hit it at tick 37414. Run `qa/engine_brain_check.py --directive focus` or `--directive reserve` with the same executable, host and archive paths to check these mechanisms separately. Another final-package test used a Windows server and a graphical Linux client with all five combat integrations enabled. After disconnecting and rejoining a live wave, both peers saw the same group of 24 animals in three successive observations. Only the Windows host ran inference.

On one Windows CUDA host in Laya-only Compact mode, we replayed 122 bursts with one colony decision and three group decisions per burst over 61 seconds. All 488 replies matched the expected options for those scenarios. Median / 95th-percentile round-trip times were 125 / 235 ms for colony operations and 63 / 171 ms for group tactics, including queueing. On the mirrored factory-versus-radar test, the worker chose the exposed target in all eight comparisons and all eight controls with swapped entity IDs. These timings describe this workload on this machine. [Compact measurement and inputs](compact-decisions.json)

For an earlier burst test with the pinned Liquid model, we replayed four simultaneous group requests over twelve rounds on a local Vulkan GPU. All 36 tactical and 12 operational replies arrived in time. Tactical p50/p95 were 31.4/52.9 ms, operational p50/p95 were 62.0/70.1 ms. Liquid matched 23 tactical and 12 operational reference choices. These are warm request timings on one machine. Actual game responses also depend on tick scheduling and host load.

A separate test captured the real Lua prompts for twelve field situations and presented the available choices in both orders. Laya matched 14 of 16 tactical references and Liquid matched all eight operational references. Both tactical misses favored waiting at a breach. The slowest tactical reply took 6.3 seconds with other local tests running. A late choice still goes through the game's deadline and eligibility checks. [Field-choice runner](../../qa/probe_field_choices.py)

The Lua gameplay and replicated-session checks run under Python with `lupa.lua52`. The host's contract and mission-review checks use the .NET 10 SDK. Run from the repository root.

```powershell
python qa/lua/check_swarm.py
python qa/lua/test_replicas.py
dotnet run --project qa/BrainChecks/BrainChecks.csproj
dotnet run --project qa/ReflectionChecks/ReflectionChecks.csproj
python qa/publication_archives.py
```
