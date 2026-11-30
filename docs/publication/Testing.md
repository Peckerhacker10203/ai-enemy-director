# Testing AI Enemy Director

Every change goes through four layers, from single Lua modules to live games with the real models. Each layer answers a different question, and the bar is the same throughout: a group the colony actually paid for has to hit the objective it was sent against. A group that only reached a waypoint does not count.

Use a separate mod directory and a disposable save for every run. The runners write their reports under `out/`. Private saves, logs and host profiles stay on your machine.

## 1. Lua specs

The 50 specs in [`qa/lua`](../../qa/lua) load the production modules from `mod/` into a Lua 5.2 runtime and drive them through game fixtures, without starting Factorio. They run in seconds and cover each rule on its own: budgets, menus, missions, sightings and save migration. Install [`lupa`](https://pypi.org/project/lupa/) for Python, then run from the repository root:

```powershell
python qa/lua/check_swarm.py
python qa/lua/test_replicas.py
```

`test_replicas.py` runs a host and a guest in two separate Lua VMs and checks that their game state stays identical, which multiplayer lockstep depends on.

<details>
<summary>What the scouting-loop specs check</summary>

| Spec | Rule |
| --- | --- |
| `recon_ledger`, `menu_pools` | Reconnaissance books its own slots and credits and never blocks a raid. |
| `scout_unit`, `scout_stock` | The scout prototype, the minimum stock and the scouts Liquid can breed. |
| `scent_origin`, `open_ground`, `trail` | Polluted nests whose ground leads away take turns as origins; legs follow rising pollution and keep reach + 8 from seen turrets. |
| `perimeter` | A defended line is followed and its weak points are filed. |
| `sightings`, `bases`, `leads` | Ranking and limits of sightings, the shared base notebook, the 60-second lead window and the muster before seen fire. |
| `assault` | Assaults gather at the weakest seen approach, as large as the bank allows, and keep coming. |
| `lost_routes` | Lost headings are avoided and escorts are offered after two losses. |
| `arrival`, `command_retry`, `deadlines` | Parties arrive, failed orders are re-issued, and deadlines follow the planned route. |
| `nest_registry`, `funnel`, `migration_011` | Nest memory on large maps, the support-report counts, and saves from 0.11. |

</details>

## 2. Engine scenarios on both engines

The 29 scenarios in [`qa/scenarios`](../../qa/scenarios) build a fixture on a real Nauvis map and run it in Wube's headless engines, 2.0.77 and 2.1.25. The Director drafts its menus in the live update, and a fixture controller answers them through the same bridge the Windows host uses. That keeps the game mechanics reproducible without the models. A variant passes only when every assertion holds.

Use Python 3.12 or later on Linux or WSL with the official headless archive for each engine and the built game ZIP:

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.20.21.zip --previous-package factorio-enemy-director_0.11.21.zip --case scout-loop
python3 qa/compat20_scenarios.py --engine factorio-headless_linux_2.0.77.tar.xz --package factorio-enemy-director_0.20.20.zip --previous-package factorio-enemy-director_0.11.20.zip --case scout-loop
```

The scout-loop case and the whole suite require `--previous-package`: its `save-011` variant writes a save with the 0.11 game ZIP of the same edition and loads it with the new one. Omit `--case` to run the whole suite. On 2.0 the whole suite also runs scenarios that need a player save. If the headless archive does not contain `data/base/menu-simulations/menu-simulation-mining-defense.zip`, pass that file from a full Factorio installation with `--player-save` (the file from a 2.1.25 installation works on 2.0.77 too).

<details>
<summary>The scout-loop scenario</summary>

| Variant | What must happen |
| --- | --- |
| `recon-slot` | A scout uses a recon slot while a raid is still offered and launched. |
| `spawner-return` | A scout returning into a spawner cluster with worms delivers its report. |
| `two-sightings` | A turret-covered solar panel and an unguarded assembler are both delivered, the assembler ranked first and offered as a lead. |
| `trail-250` | A scout follows the trail from a polluted nest to a factory 250 tiles away, sees it and delivers. |
| `blocked-path` | A failed order is re-issued twice, then the scout returns. |
| `lost-routes` | After a loss the next offer avoids the heading; after the second, an escorted mission is offered. |
| `perimeter-gap` | A scout follows a turret line, reports its 30-tile undefended stretch and the target behind it, and sees no deeper behind each turret type than reach + 8 allows. |
| `trail-home` | On its way home along a defended line, the trail scout never stands inside any seen turret's reach + margin. A gun placed beside its way home makes it back out; put back behind its finished group, it leaves that spot, never comes closer to the gun and delivers before its deadline. |
| `gap-raid` | A lead through the scouted gap fights on its way to the gap only with an area that stays outside every seen turret's reach, attacks an unscouted turret that fires on it, and scores paid hits on the target behind the gap; no scout is lost. |
| `end-to-end` | A chosen lead musters, departs, confirms its target and scores paid hits on it. |
| `stock-starvation` | With no scouts in stock and every reconnaissance taken, the minimum stock still hatches and a trail follows. |
| `hatch-ground` | A scout clutch hatches in its nest's spawning area, never across a water channel beside the nest. |
| `assault` | With only a turret-covered target in sight, the base starts an assault at that approach, hatches its nests' own units beside the nests, gathers and gets ready; its lead launches and the assault follows it to the end of the fight. No scout is lost. |
| `save-011` | A 0.11 save with a scout in flight and booked fronts loads and continues. |

Other scenarios cover breaches, turret reactions, brood and counter-turret fairness, native pacing, recruitment, multi-front raids and settings. `qa/compat_mods_matrix.py` loads and reloads saves with every supported combat-mod combination, including the expected errors for missing dependencies.

</details>

## 3. Live games with the two local models

On Windows, [`qa/engine_model_run.py`](../../qa/engine_model_run.py) runs the release game ZIP against the packaged host and an installed model cache, with Liquid and Laya on a private headless server. Add `--model-mode compact` to repeat with one Laya worker. The server records every choice the game consumed, the group commands it issued, paid departures and hits on assigned objectives. `--normal-damage` uses ordinary combat damage and destructible targets, and `--combat-mods` adds the verified combat-mod archives.

[`qa/megabase_live.py`](../../qa/megabase_live.py) runs the same host on a private copy of an existing world, where the model chooses freely. Keep those saves and their logs local.

<details>
<summary>Example command</summary>

```powershell
python qa/engine_model_run.py --factorio $factorioExe --zip $gameZip --host-exe $hostDll --installed-host $modelInstall --normal-damage --output $privateOutput
```

`qa/HostChecks/check_models.py` checks the host and its llama.cpp workers on their own, without the game.

</details>

## 4. Mother Brain through a mock endpoint

[`qa/engine_brain_check.py`](../../qa/engine_brain_check.py) starts the release game and both local models with a controlled Mother Brain: a small HTTP planner on the loopback interface that answers with a fixed **focus** or **reserve** order. The check passes only when the game consumes the plan and it shows in play: a paid group hits the focus target, or the reserved credits stay protected while raid sizes are capped. No external service or account is involved.

```powershell
python qa/engine_brain_check.py --zip $gameZip --factorio $factorioExe --host-exe $hostDll --installed-host $modelInstall --directive reserve
```

The host has its own .NET 10 checks for the Mother Brain contract, after-action reviews, profiles, setup and install recovery, one project each under `qa/*Checks`:

```powershell
dotnet run --project qa/BrainChecks/BrainChecks.csproj
dotnet run --project qa/ReflectionChecks/ReflectionChecks.csproj
```

## Release archives

`python -B qa/publication_archives.py --factorio-series 2.1` verifies a staged release: archive names, checksums, the game ZIP embedded in the host download, the host's runtime contract and each gallery panel with its link on the page that shows it. The release workflow runs it for both editions.

## Results: scouting loop

The release campaign measures the funnel on real maps with both engines and both local models: scouting missions launched, returned and lost, sightings per returning scout, leads offered, departed and confirmed, and hits by paid groups on their assigned objectives, along with the game mod's standing simulation cost. The final runs used release builds of 0.20.20 and 0.20.21 whose Lua and host are those of the release, on an otherwise idle machine. The map runs played in Dual mode on the GPU with Mother Brain off; the cost rounds ran without the host.

![Release measurements: paid objective hits on the Default map for 0.20 and 0.11 on Factorio 2.0.77 and 2.1.25, scouts and assaults on a fully defended megabase, and the game mod's standing cost per tick there without the host.](gallery/results.png)

- **Default map.** On Factorio 2.0.77, groups the colony paid for scored 173 hits on their assigned objectives in each of three identical runs. On 2.1.25 they scored 32 and 67; there the engine's own pollution group still gathers and attacks the outpost at tick 18,875 in both Director runs, because this version does not command vanilla groups, which is the next phase. The two 2.1 runs started from the same save, on which vanilla runs are identical; they differ in when model replies arrived. The previous release was not rerun for this comparison: 0.11.20 scored 139 in one earlier reference run on 2.0.77, and 0.11.21 scored 0 in the published 2.1.25 long replay, on the same map and settings. Those runs did not record whether the engine's own group attacked, which moves this count a lot, so they are a rough guide.
- **Megabase.** No scout was lost on either engine: 14 launched, 13 came home and 1 was still out at the end. Assaults launched at the weakest seen sector: two of 21 and 43 units on 2.1.25 and one of 37 on 2.0.77, still under way when the run ended. Against a fully defended megabase no damage is expected, and no paid hit was recorded; the two 2.1.25 assaults were repelled.
- **Performance.** In Factorio's benchmark mode on the 2.1.25 megabase, with the game mod alone and no Windows host, Director minus vanilla is −0.11 ± 0.93 ms per tick for 0.20.21 and +0.12 ± 0.18 ms for 0.11.21, whole update: within run-to-run noise. Without the host the models made no decisions, so this is the mod's standing cost, not the cost of a raid or assault in progress. The cost of play with active model decisions was not measured.
- **Mother Brain.** Off by default: in the mock check the endpoint received no request until the profile was switched on. Switched on, it got one plan request on 2.1.25, the game applied its focus order and a 24-unit raid hit the focus target.

<details>
<summary>Per-run numbers</summary>

Default map, seed 113811, 108,000 ticks at speed 8:

| Engine | Release | Paid objective hits (objective / lead) | Scouting trips launched / home / lost | Sightings delivered | Raids launched |
| --- | --- | ---: | ---: | ---: | ---: |
| 2.0.77 | 0.20.20, runs 1–3 | 173 each (137 / 36) | 51 / 51 / 0 | 13 | 9 |
| 2.0.77 | 0.11.20, one earlier reference run | 139 | | | |
| 2.1.25 | 0.20.21, run 1 | 32 (29 / 3) | 55 / 54 / 0, 1 timed out | 4 | 5 |
| 2.1.25 | 0.20.21, run 2 | 67 (37 / 30) | 55 / 55 / 0 | 1 | 5 |
| 2.1.25 | 0.11.21, published long replay | 0 | | | |

Fully defended megabase, 30,000 ticks:

| Engine | Scouting trips launched / home / lost | Sightings delivered | Leads offered / chosen | Assaults | Paid objective hits |
| --- | ---: | ---: | ---: | --- | ---: |
| 2.0.77 | 14 / 13 / 0, 1 still out | 59 | 19 / 1 | 37 units, under way at the end | 0 |
| 2.1.25 | 14 / 13 / 0, 1 still out | 84 | 22 / 2 | 21 and 43 units, both repelled | 0 |

![The final live 2.1.25 megabase run over time: scouting trips and delivered sightings growing through the run, two assaults gathering, getting ready and launching, and the engine's own attacks with and without the Director.](gallery/megabase-timeline.png)

Cost per tick on the 2.1.25 megabase in Factorio's benchmark mode, whole update with the game mod only and no host, four rounds of 1,200 ticks in one session per release:

| Release | Vanilla mean | Director mean | Director − vanilla per round | Mean ± sd |
| --- | ---: | ---: | --- | ---: |
| 0.20.21 | 22.51 ms | 22.41 ms | +0.75, +0.28, −0.03, −1.42 ms | −0.11 ± 0.93 ms |
| 0.11.21 | 22.06 ms | 22.18 ms | +0.20, +0.30, +0.11, −0.12 ms | +0.12 ± 0.18 ms |

Vanilla's own mean varies by up to 1.5 ms between rounds of one session. [Plotted data](gallery/results.json)

</details>
