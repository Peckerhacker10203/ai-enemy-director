# Testing AI Enemy Director

Use a separate mod directory and a disposable save. The native fixtures create these under `out`. The game, the installed inference runtime and the downloaded model weights are local test dependencies.

## Measurements on the public releases

The freeplay comparison uses the game and Windows host ZIPs published for 0.10.20 and 0.10.21. It measures native attacks, Director activity and simulation cost separately. The older rally and model comparisons below are controlled development trials. [Gameplay and performance on matched saves](Freeplay-comparison.md)

The `unknown-warehouse` scenario loads a test-only 96-slot storage prototype on each released game ZIP. A legal raid selected by the fixture recruited six biters. They dealt 14 damage in two hits on Factorio 2.0.77 and seven damage in one hit on 2.1.25. The visible hostile warehouse counted as ordinary infrastructure even with 100 magazines inside. Distant, neutral, allied and indestructible controls were excluded. [Scenario](../../qa/scenarios/unknown-warehouse)

## Reproduce a release check

Use Python 3.12 or later on Linux or WSL. For Factorio 2.1.25, pass the original Wube headless archive and the released game ZIP to the scenario runner. Omit `--case` to run the whole suite. The runner prints the report directory.

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.10.21.zip --case mass-fronts
```

For Factorio 2.0.77 use `qa/compat20_scenarios.py --help` for the private-server and compatible player-save inputs. The optional-mod matrix also exercises required third-party dependencies. Removing Bob's Library or Quality from a combination that requires it must produce the game's dependency error.

## Reproduce a factory breach and verify its witnesses

During 0.10 development, both editions passed all 69 native gameplay variants on their respective engines. Factorio 2.0.77 also passed six edition-selection cases. Both editions also carried a 0.8.2 save's marked chest, 17 iron plates and nine wave credits through upgrade and reload, with and without Rampant Arsenal. A separate matrix passed 96 mod, settings and dependency cases per edition, including the expected rejections for missing dependencies.

The `purpose-targets`, `factory-opening` and `loss-witness` gameplay scenarios exercise the new colony logic. The production scene runs working assemblers, a refinery and a pumpjack; it inspects the choices in a funded menu. The power-window scene compares a solar-powered site with a working control over multiple nights. The opening scenes distinguish a paid recruit damaging the interior objective from a group reaching a waypoint. They include crossing, independent reinforcement, keeping the previous assignment, fresh crossfire, rebuilding and foreign ownership. The loss scenes apply native damage to real animals and compare a paid witness with an unpaid bystander, a detached scout and an altered defense layout. These scenarios choose known replies to exercise the game mechanics reproducibly.

In the live-fire opening case, four paid animals had to reach an assembler while a supplied gun turret fired on the group. At the first credited hit on the assembler, the turret still had 374.86 of 400 HP on 2.0.77 and 333.22 HP on 2.1.25. The group had last taken fire four and six ticks earlier, respectively. A separate case starts with an intact wall and requires an actual wall loss before a credited hit on the factory. [Scenario and assertions](../../qa/scenarios/factory-opening/control.lua)

With two entrances ten tiles apart, Liquid's operational menu offered splitting, concentrating and keeping the original mission. The tests selected each option deliberately. In both engines two paid groups reached the same assembler via separate gaps, while rebuilding the second entrance invalidated a pending choice. The engineer-on-foot scenario used real pistol fire. A paid group moved toward the last witnessed shot and subsequently damaged its original factory again. A takeover case verified that a late answer could not overwrite an intervening command.

Run `python3 qa/native_economy_probe.py --package GAME.zip --headless-archive FACTORIO.tar.xz` for the five hatching presets and four live settings. The probe keeps spawn slots open and measures both vanilla nest types over 7,200 ticks at evolution zero. Both engines produced median intervals of 451, 361, 289 and 217 ticks (Easy through Nightmare), and 361 at map default. Separate runtime checks read the actual attack pollution cost and both expansion cooldown settings, then restore the map values. The probe does not measure how many complete attacks or new colonies a playing factory will see.

At 0.95 evolution, different species impose different waits before the next birth. Run the same probe with `--evolution 0.95 --ticks 24000`. Across five presets on both final packages, the nests produced 645 completed intervals. After a big biter or spitter, the median wait was 602, 482, 386 and 289 ticks on Easy through Nightmare. After a behemoth it was 2,408, 1,927, 1,541 and 1,156. The default and Medium produced identical birth ticks and species sequences within each edition. [Wube's spawning time modifier](https://lua-api.factorio.com/latest/prototypes/UnitPrototype.html#spawning_time_modifier)

A graphical Linux player joined a private server on each edition, was promoted and enabled native pacing on Nightmare through the in-game checkbox. After saving and rejoining as a guest, the control was disabled and the game retained the adjusted values. After promotion, switching it off restored each save's own settings. On 2.0.77 the minimum expansion cooldown went from 14,400 to 8,640 ticks and back. On 2.1.25 it went from 36,000 to 21,600 and back. The attack pollution cost multiplier went from 1.0 to 0.6 and back on both.

Run `python qa/brood_families_native.py --help` to test the selected turret's manual filter against Director brood on a real map. Add verified combat content with `--extra`. The turret must hit the chosen brood while ignoring a nearer unlisted unit. [Gameplay fixture](../../qa/compat_mods_scenes/enemy_families.lua)

A 2.1.25 CUDA control with all five combat integrations recorded Liquid selecting a nest defense from the available options. Five paid units were dispatched and one hit the observed attacker for 7 damage. In a separate real turret engagement, Laya selected `continue` in 23 ms. In the broader free run Liquid predominantly sent scouts and the combined test missed its requirement for a tactical reply. Separate controls help distinguish role readiness from an opportunity for a role to act.

## Check an existing factory

On a private copy of the 3k SPM factory, 2.0.77 loaded and executed 600 ticks. A 3,600-tick Nightmare run on 2.1.25 used both CUDA workers and original defenses. A deliberately placed eight-spitter contact at a powered laser produced a real Laya choice in 25 ms. Liquid applied four operational choices (median 28 ms, maximum 39 ms). That contact measured reaction latency and produced no paid objective hit. Larger paid-wave tests are described separately below.

Use a copy of the save. The Linux or WSL runner can migrate the copy with the original Wube headless archive. A paired run loads the same world in vanilla and with the release ZIP, reverses their order in the next round and records native whole-update percentiles. The local model host stays off during this timing test.

```sh
python3 qa/megabase_save.py --engine factorio-headless_linux_2.0.77.tar.xz --save old-world.zip --output migration --convert
python3 qa/megabase_save.py --engine factorio-headless_linux_2.0.77.tar.xz --save migration/converted.zip --package factorio-enemy-director_0.10.20.zip --output paired-20 --paired --runs 2 --ticks 600
```

Use `qa/megabase_live.py --help` on Windows to run the actual Dual host on a separate copy. The default observes the unchanged layout on Medium. For a controlled encounter, `--encounter` adds a nest and recruits beside an existing production building. A separate `--turret-contact` places an autonomous group near an existing powered turret. Both fixtures leave the model free to choose. An operational reply, a paid scout, a paid raid and a hit attributed to that group are distinct observations. Keep private saves and their detailed logs local.

For an endgame comparison, point these PowerShell variables at a native Factorio executable, the game ZIP for that engine, the packaged `EnemyDirector.Host.dll`, and a compatible community save. Each run needs a new output directory.

```powershell
$common = @('--factorio', $factorioExe, '--package', $gameZip, '--host', $hostDll,
  '--installation', "$env:LOCALAPPDATA/FactorioEnemyDirector", '--save', $communitySave, '--ticks', '3600')
python qa/megabase_live.py @common --mass free --fronts 3 --observe-only --output endgame-free
python qa/megabase_live.py @common --mass controlled --fronts 3 --observe-only --output endgame-controlled
python qa/megabase_live.py @common --mass controlled --fronts 3 --rear-rally --output endgame-rear-rally
```

Free mode stocks three visible opportunities and lets Liquid choose. Controlled mode books the real groups at the normal wave intervals. The optional rear-rally stress test positions recruits farther outside the perimeter and orders them to assemble there. The report lists paid departures, same-tick living unit IDs, losses, damage to original buildings, and measured model timings. `--observe-only` records a smaller peak or an absent full-strength menu as a measured shortfall. Checks for legal stock, powered original defenses and unique physical members still run.

The free-mode check requires a reply to a menu containing the full-strength option. `full_strength_menu_answered` records that reply and `full_strength_selected` records whether Liquid selected the option. In both modes `full_formation_measured` and `formation_goal_met` require all requested animals to be alive in distinct paid groups in a single tick.

### Three groups of 60 on the community megabase

The matched trials kept the original powered defenses, normal combat damage and the same booking ticks within each engine. Each trial supplied budget and nearby recruits, then booked three raids of 60 at 300-tick intervals. A unique paid unit counted as alive only while its group still owned it. Hits and damage below came from those groups against buildings that already existed in the save.

| Engine and assembly rule | Peak living paid animals | Hits on original buildings | Damage to those buildings | Buildings destroyed |
| --- | ---: | ---: | ---: | ---: |
| 2.0.77, assembly towards the target | 72 | 7 | 132.0 | 0 |
| 2.0.77, assembly considering visible turrets | 102 | 3 | 208.8 | 0 |
| 2.1.25, assembly towards the target | 81 | 71 | 1,140 | 1 |
| 2.1.25, assembly considering visible turrets | 89 | 112 | 1,776 | 2 |

On the 2.0.77 development build, a repeat produced the same paid group IDs, booking ticks, peak of 102, three hits and 208.8 damage. All four matched trials lost their 180 animals. None of the booked groups hit its assigned laser turret. In the 2.0.77 comparison, fewer hits did more damage. These are single matched encounters per edition. The 2.1.25 development build, including the check for the different unit sizes along a candidate rally route, reproduced the same peak, hits, damage and losses. In that repeat the host recorded four Liquid replies (median 80 ms, p95 85 ms) and two Laya replies (35 ms and 40 ms). The controlled fixture chose the three bookings. These timings cover additional model requests during the same encounter.

In a separate 2.0.77 stress control, the fixture ordered a rear rally while later cohorts assembled. The engine recorded three groups of 60 distinct paid animals alive together for 281 ticks. The groups dealt 213.6 damage to original structures, hit one assigned laser and eventually lost all 180 animals. This run demonstrates physical formation capacity under a specified order. Free-choice trials record separately whether Liquid received such an option, selected it and actually dispatched the cohorts.

In the free three-front fixture run before the final mixed-unit clearance and native settings fixes, Liquid could choose among six operations on the copied megabase. On both editions it chose the offered three-front attack of 60 per front at tick 171190515. Neither run recorded a paid departure to those fronts or a hit there within 3,600 ticks. Seven individual scouts departed elsewhere in each run. Liquid returned nine responses on 2.0.77 (median 18 ms, p95 83 ms) and twelve on 2.1.25 (median 18 ms, p95 48 ms). Laya was GPU-ready in both games and received no tactical work at those fronts.

A separate small-map control compared five naturally hatched guards and six script-placed adults. All eleven were initially eligible. One tick later the six detached adults had a wander command and lacked a home spawner; the five natural guards retained their nest and remained eligible at ticks 15 and 60. Both engines actually recruited two of the natural guards and retained three. This reproduces a way the artificial supply in the megabase fixture can expire while a model is answering. The megabase traces did not identify the precise admission check that rejected those orders. The native `mass-fronts` scenarios separately exercise three groups of 60 from naturally hatched animals on purpose-built maps with supplied model replies.

On another copy, the fixture incubated 31 nearby nests during a temporary ceasefire. At 2,520 ticks, 109 adults had hatched. Keeping the nests' guards left 20 eligible animals. The fixture restored hostility before asking Liquid. With the original laser still powered and at full health, Liquid chose a one-animal scouting mission over three possible 20-animal raids. The game booked that scout. A longer test on the 2.1.25 development build reached 172 living nest-born animals after 4,080 incubation ticks, including 79 surplus after guards. With hostility restored and the original laser powered, Liquid received three 60-animal raid options, a scout and a wait option. It selected the local scout 15 ticks later. One scout departed from the staged nest and its failure was recorded 120 ticks later. Over the full 8,400 ticks, eight individual scouts departed across the map and no paid raid hit this perimeter. The host timed 16 Liquid responses at a median of 80 ms and p95 of 100 ms.

Two 5,400-tick development runs on the same factory save illustrate the difference. On 2.1.25 with Dual, Nightmare and the added encounter, the first build examined 28 origins and logged zero local objectives. With priority for a recent industrial sighting, a later build examined 40 origins, recorded 41 objective evaluations and rejected all 41 for insufficient recruitable surplus. Both runs lost the added nest to artillery 1,469 ticks after placement. Neither recorded a paid objective hit. Seven and nine operational replies respectively had host-side p95 times of 71 and 75 ms on this machine. The added nest never fielded a paid raid during either observation window.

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

An earlier 0.10.21 development build compared all five policies on the same held-out map for 1,500 ticks. All five destroyed the turret, lost 19 of 24 starting animals and dealt zero damage to either assembler. Compact sent two recruits on a raid. Dual sent one scout. With the controlled strategic endpoint, Factorio accepted a focus order 15 ticks into the encounter and Liquid chose a scout 15 ticks later. An accepted plan can therefore coexist with a different immediate operation. Damage totals include the original 24 animals and any further recruits. [Matched model trials](arena-models-010.json)

On the 0.10.20 Windows lab map, the same five policies all destroyed the exposed lab and turret, left the guarded lab intact and lost 12 animals. With Compact, three animals departed on a raid and total wall damage reached 261.6. With Dual, one scout departed and total wall damage reached 240, both with and without the controlled focus order. Each of the three model-backed arms returned two tactical decisions and one operational decision during the window. The controlled endpoint added one strategic decision. Across those three arms, the longest local tactical reply took 30 ms and the longest local operational reply took 29 ms. The two maps exercised both Windows transports and role assignments. A claim about stronger play needs repeated trials across more layouts and a real strategic model.

### Compare the operations question through the host

Run `python qa/HostChecks/check_models.py --help` for the required installed host, assets and device arguments. With `--purpose-menus --mod-zip`, the harness replays choices from the Lua planner over the host's real UDP interface. The specialized question applies to ordinary funded menus with competing direct raids and an exposed choice. Focus, emergency defense, reserves, joint orders and immediate group reactions retain their existing instructions.

In a matched comparison of compiled hosts, Liquid chose the reference target on six of eight held-out industrial comparisons, up from zero. Compact Laya chose it on three of eight, up from one. Across all fourteen held-out menus per worker, including cautious choices, Liquid went from four matches to ten and Compact from three to five. Each worker made the same selection before and after on eleven protected control menus. In the passing-car control, the tactical worker kept choosing pursuit even when the reference called for keeping its mission. All 100 responses across both modes and both builds were legal. Over 25 requests per updated host, median / p95 warm UDP round trips measured 24.93 / 42.16 ms for Dual's operations worker and 18.26 / 34.07 ms for Compact. These checks measure menu choices and communication. Physical damage is measured separately in the game. [Scores, latency and build hashes](industry-choices-010.json)

In a separate 2.0.77 game with normal damage and a 24-second test profile, a real Qwen Mother Brain's pressure plan arrived after 893 simulation ticks. Liquid dispatched 24 paid animals, whose group dealt 78.4 damage to its objective. An earlier run with an 8-second profile received service errors or timed out while the local workers continued. This sequence demonstrates a strategic order reaching a real group. Measuring its effect on damage needs repeated, matched encounters.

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

For a Windows game with both local model workers and the five supported combat integrations, add `--normal-damage --combat-mods DIRECTORY` to the `qa/engine_model_run.py` command. Supply the matching combat archives and Bob's Library. The fixture verifies the loaded versions, an operational and tactical reply, and damage to an assigned objective. Use an isolated mod directory for every run.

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
