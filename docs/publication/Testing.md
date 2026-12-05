# Testing AI Enemy Director

A change goes through four layers: single Lua modules, small scenes in the real engine, whole wars against a test factory, and the Windows host with the real model. Each layer answers a different question.

Use a separate mod folder and a disposable save for every run. The runners write their reports under `out/`. Private saves, logs and host profiles stay on your machine.

## The war map: three ways to play the same game

This is the test behind the figures in the README. It asks what the mod changes for a player, and what the model adds.

![Bars for the base game, the mod alone and the mod with the model: runs in which the factory's line was broken, groups that followed, and the value destroyed inside and in all.](gallery/comparison.png)

**The game.** [`qa/scenarios/war-map`](../../qa/scenarios/war-map) builds a factory of 96 by 96 tiles with 48 drills, 15 boilers, 30 steam engines, 24 furnaces and 24 assemblers. Walls and turrets surround it, with two firm sides, one light and one heavy. It has two outposts, and four enemy bases lie 170 to 200 tiles away. The player has just reached chemical science, evolution starts at 0.7 and the difficulty is Medium. Pollution, evolution and attack groups are the game's own. A script plays the defender: it repairs, rebuilds and adds up to 12 gun turrets a side. A run lasts 60,000 ticks, about 17 minutes.

**The three arms.** For each seed, the base game alone makes the map and saves it. Then the base game, the mod alone and the mod with its model all start from this one save.

**The size.** 25 seeds on Factorio 2.0.77 and 2.1.25, which makes 50 runs of each arm. The base game and the mod alone played 25 more seeds on each engine, and the gains between these two use all 100 pairs. Every seed has its own layout: which side is weak, where the outposts and the enemy bases lie, and the ground.

**What is counted.** First whether an alien fought behind the line of the factory, and how many groups followed the first one. Then the value of the destroyed buildings, in the raw resources they cost: ore, coal, stone and wood.

|  | Base game | Mod alone | Mod with the model |
| --- | ---: | ---: | ---: |
| Runs in which the factory's line was broken | 34 of 50 | 30 of 50 | 29 of 50 |
| Groups that came in after the first one, all runs | 14 | 6 | 9 |
| Production and power destroyed inside the factory, per run | 78 | 123 | 78 |
| Destroyed inside the walls, outposts included, per run | 1,071 | 2,501 | 2,506 |
| Destroyed in all, walls and turrets included, per run | 3,702 | 4,826 | 4,832 |

The next table compares the arms in pairs of the same seed. Each field shows the gain of the second arm over the first, and in brackets the 95% interval of a bootstrap over the seeds. When the interval holds zero, the test cannot tell the two apart.

|  | Base game → mod alone | Base game → mod with the model | Mod alone → mod with the model |
| --- | --- | --- | --- |
| Runs with the main line broken | −13% (−28% to +4%) | −15% (−32% to +6%) | −3% (−21% to +14%) |
| Groups inside the main place after the first | −19% (−53% to +32%) | −36% (−74% to +42%) | +50% (−17% to +200%) |
| Value inside the main place | +307% (+73% to +1497%) | +35% (−53% to +692%) | −32% (−64% to +10%) |
| Production inside the main place | +214% (+13% to +1886%) | −43% (−89% to more than nothing) | −68% (−93% to −12%) |
| Power inside the main place | +161% (+17% to +1204%) | +43% (−28% to +1048%) | +2% (−31% to +57%) |
| Value inside all places | +140% (+99% to +194%) | +134% (+90% to +198%) | +0% (−12% to +14%) |
| Whole value | +27% (+17% to +39%) | +31% (+16% to +47%) | +0% (−9% to +10%) |

In one row the model stands out: less production was destroyed inside the factory with it. That row rests on the 8 runs of 50 in which the two arms differ there at all, so it is weak evidence. The value inside all walls and the whole value are equal.

**The model in these runs.** Waves asked it 72 times, and 70 answers came in time. A typical answer took 126 ms on our test PC. An earlier version of the question offered every target the base knew. The model then sent one wave in five to a better defended place, and the mod destroyed 12% less with it than alone (interval -23% to -2%, 25 other seeds on each engine). That is why it now chooses only among targets that are no better defended than the one of the rule.

**What the test does not show.** It is one kind of factory at one stage of the game and one difficulty. It says nothing about the first hours, megabases, Space Age weapons or games of many hours. A script is no human player. The figures are sums over many runs, and single runs differ a lot.

![A factory map from a test run: the line falls, and the buildings behind it fall in the order in which the waves reached them.](gallery/breakthrough.png)

The picture shows the run in which the mod alone destroyed the most inside the factory.

<details>
<summary>Run it yourself</summary>

Use Python 3.12 or later on Linux or WSL, with the official headless archive of the engine and the built game ZIP:

```sh
python3 qa/war_runs.py --engine factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.30.21.zip --output out/war-map --arm base --arm alone --seeds 25-74
```

[`qa/war_figures.py`](../../qa/war_figures.py) reads the results of the three arms and writes [results.json](results.json) and the recorded [breakthrough](gallery/breakthrough.json). [`draw_figures.py`](draw_figures.py) draws the images from them.

</details>

## Cost per tick

![Bars for the time of one update on a megabase, without and with the mod on two versions of Factorio, and the time of the Director's own script.](gallery/performance.png)

We measured it on a community megabase that makes about 3,000 science packs a minute, without the host. An update took 28.2 ms without the mod and 29.3 ms with it on Factorio 2.1, and 20.5 ms and 20.8 ms on Factorio 2.0 (means of four runs of 3,600 ticks each, taken by turns; the runs of one kind differ by 2 to 3 ms). The script of the Director takes 0.4 ms a tick on average. It works every 15 ticks, for about 6 ms then, and in one of twenty cases for more than 12 to 17 ms. The longest step in 30,000 ticks took 61 ms. Our test PC runs this factory below 60 UPS even without the mod.

[`qa/megabase_save.py`](../../qa/megabase_save.py) with `--paired` runs a supplied save by turns without and with the mod, and compares the time of a whole update. [`qa/work_phase_times.py`](../../qa/work_phase_times.py) measures the script time of the Director itself, slot by slot. Both run on a quiet machine:

```sh
python3 qa/megabase_save.py --engine factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.30.21.zip --save factory.zip --output out/update-time --paired --ticks 3600 --runs 4
python3 qa/work_phase_times.py --engine factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.30.21.zip --save factory.zip --output out/script-time --ticks 30000
```

## 1. Lua specs

The more than 80 specs in [`qa/lua`](../../qa/lua) load the modules from `mod/` into Lua 5.2 and drive them through game fixtures, without starting Factorio. They cover each rule on its own: waves, holes, traps, targets, role units, scouts, budgets and the saves of earlier releases. Install [`lupa`](https://pypi.org/project/lupa/) for Python, then run from the repository root:

```powershell
python qa/lua/check_swarm.py
python qa/lua/test_replicas.py
```

`test_replicas.py` runs a host and a guest in two separate Lua machines and checks that their game state stays the same. Multiplayer depends on it.

<details>
<summary>Which spec checks what</summary>

| Spec | Rule |
| --- | --- |
| `wave_adoption`, `waves_lifecycle`, `wave_cycle` | The Director takes over the game's attack groups, gathers them and fills them up. |
| `wave_targets`, `outpost`, `target_order` | Where a wave goes and what it attacks first. |
| `wave_staging`, `attack_chain`, `focus_fire` | The place before the defense, front and support, one turret after another. |
| `breach`, `line_crossing` | The hole, the call, and the way inside. |
| `traps`, `probe` | What a base avoids, and how it looks again. |
| `composition`, `role_table`, `role_fairness`, `role_spawners` | The optional role units, their mixes, their limits and the startup setting. |
| `wave_questions`, `nest_defense` | What the model is asked, and the rule when no answer comes. |
| `trail`, `perimeter`, `way_home`, `lost_routes`, `lure` | The scout on the pollution trail, along a line, on its way home, and after losses. |
| `recon_ledger`, `scout_stock`, `wave_economy` | Budgets for scouting, scouts and waves. |
| `migration_011`, `migration_020` | Saves from 0.11 and 0.20. |

</details>

## 2. Scenes in both engines

The scenes in [`qa/scenarios`](../../qa/scenarios) build a small situation on a real Nauvis map and run it in Wube's headless engines, 2.0.77 and 2.1.25. A fixture answers in place of the Windows host where a scene needs one. A scene passes only when every assertion holds.

```sh
python3 qa/compat21_scenarios.py --headless-archive factorio-headless_linux_2.1.25.tar.xz --package factorio-enemy-director_0.30.21.zip --previous-package factorio-enemy-director_0.20.21.zip --previous-package factorio-enemy-director_0.11.21.zip
python3 qa/compat20_scenarios.py --engine factorio-headless_linux_2.0.77.tar.xz --package factorio-enemy-director_0.30.20.zip --previous-package factorio-enemy-director_0.20.20.zip --previous-package factorio-enemy-director_0.11.20.zip
```

Add `--case scout-loop` to run one scene. The two `--previous-package` files are older releases of the same edition: `migration-030` writes a save with 0.20 and `scout-loop` one with 0.11, and the new version loads it.

<details>
<summary>Examples</summary>

| Scene | What it shows |
| --- | --- |
| `engine-calls` | The engine's commands do what the wave rules expect of them. |
| `takeover-probe` | Taking over a native attack group works as the mod needs it. |
| `scout-loop` | A scout follows the trail, searches a line, finds a gap of 30 tiles, goes round a new turret on its way home and reports. |
| `nest`, `wounded-escort` | Groups defend a nest and bring the wounded home. |
| `target-choice`, `purpose-targets` | Which building a group attacks first. |
| `tech-progression`, `roles` | Role units hatch only when they are on, and only when your force can build a turret against them. |
| `migration-030`, `mod-removed` | A 0.20 save goes on in 0.30, and a save goes on without the mod. |
| `pacing`, `settings`, `live-difficulty` | The settings do what they say, also during play. |

</details>

## 3. The Windows host and the real model

[`qa/engine_model_run.py`](../../qa/engine_model_run.py) runs the game ZIP against the packaged host with Liquid d1-2B on a private headless server. [`qa/megabase_live.py`](../../qa/megabase_live.py) runs the same host on a private copy of an existing world.

```powershell
python qa/engine_model_run.py --factorio $factorioExe --zip $gameZip --host-exe $hostDll --installed-host $modelInstall --normal-damage --output $privateOutput
```

`qa/HostChecks/check_models.py` checks the host and its model server without the game. The scripts in [`qa/model-value`](../../qa/model-value) compare the model's answers with the rules on recorded situations.

The host has its own .NET 10 checks for the connection to the game, the watchdog, setup and recovery after a broken installation:

```powershell
dotnet run --project qa/HostChecks/Bridge/BridgeChecks.csproj
dotnet run --project qa/SetupChecks/SetupChecks.csproj
```

## 4. Texts and release archives

`python -B -m unittest discover -s qa -p "test_*.py"` runs the checks of the tools, the incompatible mods, the changelog format and these documents: links, images and the length of the portal summary.

`python -B qa/publication_archives.py --factorio-series 2.1` checks a staged release: archive names, checksums, the game ZIP inside the host download, the host's files and the gallery. The release workflow runs it for both editions.
