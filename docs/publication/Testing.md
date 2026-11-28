# Testing AI Enemy Director

Use a separate mod directory and a disposable save. The native fixtures create these under `out`. The game, the installed inference runtime and the downloaded model weights are local test dependencies.

## Reproduce a release check

Use Python 3.12 or later on Linux or WSL. For Factorio 2.1.25, pass the original Wube headless archive and the released game ZIP to the scenario runner. Omit `--case` to run the whole suite. The runner prints the report directory.

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.10.21.zip --case mass-fronts
```

For Factorio 2.0.77 use `qa/compat20_scenarios.py --help` for the private-server and compatible player-save inputs. The optional-mod matrix also exercises required third-party dependencies: removing Bob's Library or Quality from a combination that requires it must produce the game's dependency error. A separate save migration check carried wave credits, a marked structure and its inventory from 0.8.2 on 2.0.77 through save and reload on 2.1.25, with and without Rampant Arsenal (Fork).

## Check an existing factory

Use a copy of the save. The Linux or WSL runner can migrate the copy with the original Wube headless archive. A paired run loads the same world in vanilla and with the release ZIP, reverses their order in the next round and records native whole-update percentiles. The local model host stays off during this timing test.

```sh
python3 qa/megabase_save.py --engine factorio-headless_linux_2.0.77.tar.xz --save old-world.zip --output migration --convert
python3 qa/megabase_save.py --engine factorio-headless_linux_2.0.77.tar.xz --save migration/converted.zip --package factorio-enemy-director_0.10.20.zip --output paired-20 --paired --runs 2 --ticks 600
```

Use `qa/megabase_live.py --help` on Windows to run the actual Dual host on a separate copy. The default observes the unchanged layout on Medium. For a controlled encounter, `--encounter` adds a nest and recruits beside an existing production building. A separate `--turret-contact` places an autonomous group near an existing powered turret. Both fixtures leave the model free to choose. An operational reply, a paid scout, a paid raid and a hit attributed to that group are distinct observations. Keep private saves and their detailed logs local.

## Compare decisions on the same map

`qa/engine_policy_arena.py` starts a private Factorio 2.0.77 or 2.1.25+ server. Each matched case uses the same map seed, buildings, gun ammunition, wall positions, starting health and 24 starting animals. The fixed controller chooses from the same legal menu as the models. The vanilla run uses the game's own enemies. The ordinary starting units remain active in every run, so structure damage measures the whole encounter. Linux and WSL can run the vanilla, reference and fixed controls using the matching official archive with `--headless-archive` in place of `--factorio`.

In one 1,500-tick encounter on seed 104729, vanilla and the fixed controller dealt zero radar damage. The earlier Liquid-only Compact mode and Dual each dealt 275 radar damage and lost 13 of the 24 starting animals. All four destroyed the gun turret. The separate controlled strategic endpoint changed Liquid's raid target, increased wall damage and dealt zero radar damage. The real Qwen endpoint had a plan pending at cutoff. This encounter demonstrated that a plan can change an order. Ranking the models for play would require repeated runs on different maps and defenses. The results record the exact prerelease ZIP used for all six arms. [Paired observations](policy-trials.json)

For example, in PowerShell, set `$factorio` to the game executable, `$mod` to the game ZIP, `$hostDll` to the release's `EnemyDirector.Host.dll` and `$assets` to the active installation's bundle directory. Your host's `active.json` identifies that directory. Use the device identifier recorded there.

```powershell
python qa/engine_policy_arena.py --mode vanilla --factorio $factorio --zip $mod
python qa/engine_policy_arena.py --mode fixed --factorio $factorio --zip $mod
python qa/engine_policy_arena.py --mode compact --factorio $factorio --zip $mod --host $hostDll --assets $assets --device CUDA0
python qa/engine_policy_arena.py --mode dual --factorio $factorio --zip $mod --host $hostDll --assets $assets --device CUDA0
```

Use `--mode brain` with the same host arguments for the controlled strategy endpoint. To measure your own service, also supply `--profiles` and `--alias` for a host profile you own. The host reads its credential through Windows Credential Manager. Keep the synthetic map, input settings and tick window the same when comparing runs. The result collector rejects mismatched seeds, archive hashes, arena definitions and opening states. [Arena runner](../../qa/engine_policy_arena.py) · [Compare runs](../../qa/compare_policy_arena.py)

To run one complete matched case, pass `--mode vanilla fixed compact dual brain --family offset-factory --rotation 1` with the executable, archive, host and assets. The runner copies the game ZIP and host into the test directory, warms the required models in an empty session, and releases each host before starting the next arm. It writes `comparison.json` beside the individual results. Use `--output-dir` to choose a drive with room for the disposable saves and `--expected-zip-sha256` to pin a candidate. The host reports wall-clock p50 and p95 for replies it sent and counts expired jobs separately. The game records which choices it consumed and how many paid animals departed.

Use `--family reference` or `--family smelter` while developing a policy. Keep the entire `offset-factory` and `offset-lab` families for evaluation. Each has three predefined seeds and orientations (`--rotation 0`, `1`, `2`). The roster and defenses transform together. For each engine version, run the same five arms on all six maps: vanilla, fixed, Compact (Laya in both roles), Dual (Laya and Liquid), and Dual with Mother Brain. The optional `reference` arm exercises the game's model-free combat-test setting. Use a separate output set for each game version and keep the same host build and device throughout a comparison.

`python qa/compare_policy_arena.py --held-out REPORTS...` checks that every arm finished every map with the declared opening. It reports matched changes from Dual in objective HP fraction and animals lost, including the number of maps that improved, tied or declined. Check the individual rows for exposed and guarded objectives, animal losses, actual paid orders and the decisions consumed before the cutoff. A deterministic HTTP endpoint tests that a strategic choice can influence play. To measure model quality, include a separately named real endpoint across the same six maps. Six related encounters can reveal a regression, but do not establish a general ranking.

Six native control runs exercised these maps during 0.10 development. On the mirrored 2.0.77 lab map, both vanilla and the fixed controller destroyed the exposed lab and lost 12 of 24 animals. On the rotated 2.1.25 factory map, both destroyed the turret and neither damaged an assembler. The fixed controller spent two recruits and caused 14.4 additional wall damage. Vanilla and the model-free reference recorded identical damage on the development smelter map. These runs verify reproducible openings and scoring. The full five-policy comparison needs 30 engine runs per track. [Control results and exact candidate ZIP hashes](arena-controls-010.json)

## Test what the brood learns

Run the real game engine against each of the five layouts. Every layout contains an open approach and a water approach. Six controlled waves and nine adaptive waves visit each front. The controlled groups spend eight animals every time. The files named `comparisons.jsonl` retain the damage, losses and cost for each mix. The exporter assigns a preference only when two controlled blocks agree by a sufficient margin.

```powershell
foreach ($layout in 'reference','narrow-bank','covered-bank','offset-gun','long-bank') {
    python qa/compat20_matched_waves.py --package $mod --exe $factorio --layout $layout
    if ($LASTEXITCODE -ne 0) { break }
}
```

The entire offset-gun and long-bank layouts are held back for evaluation. Keep all waves from either layout together when evaluating a change. Across five layouts the engine played 150 waves. Seven of ten fronts had a repeatable preference by the scoring rule. Three yielded insufficient evidence. The shipped GGUFs use their original weights. The game supplies Factorio-specific observations, action descriptions and front history. Before shipping a LoRA adapter, train on separate map families, freeze the candidate and its prompts, and compare it against the original weights on fresh unseen families with the same action menus, host, device and budgets. Record timeouts and p95 latency alongside paid losses and objective damage. Once a holdout has informed tuning, reserve new layouts for the next evaluation. [Controlled wave data and held-out layouts](brood-comparisons.jsonl)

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
