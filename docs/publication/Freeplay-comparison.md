# Freeplay with and without AI Enemy Director

The baseline for this study is AI Enemy Director 0.10.20 on Factorio 2.0.77 and 0.10.21 on Factorio 2.1.25, using the game ZIPs and Windows companions from those releases. Within each engine, the arms start from identical save bytes. Vanilla loaded only `base`. The Director ran on Medium with the default Dual workers, native enemy pacing and Mother Brain off. The longer megabase study also includes the scouting change tested for 0.11. These are unattended Windows sessions on Nauvis.

## The first three minutes on each map

Default and Death world used Factorio’s actual map presets and seed 113811. To give a short raid a chance to develop, each preset received the same outpost design beside a natural nest, 20 magazines in the gun turret and 1,000 units of pollution at the nest. The paired arms inherited the prepared outpost. On the community megabase we left the existing industry, defenders and nests in place. No fixture chose an attack or a target during these comparisons.

In the megabase runs, the base game and Dual lost 32 and 30 buildings on 2.0.77, and 31 and 28 on 2.1.25. On 2.0.77 the 267.6 HP gap was 195.6 HP of rail damage and 72 HP of signal damage. Damage to walls and the large power pole matched exactly. No paid group recorded a hit on its assigned objective in these windows. The result does not show an increase in difficulty on this factory.

The level script counted enemy damage to player buildings anywhere on Nauvis over 10,800 ticks, three minutes of simulated time. Damage is the sum of Factorio’s reported damage events before repair. It includes the ordinary enemies that remain active alongside the Director. A model reply, a paid scout, an attack order and a hit by the dispatched group are separate events. One seed and one encounter per pair cannot establish a difficulty multiplier or predict survival over a campaign. [Machine-readable results](freeplay-comparison.json) · [Observer](../../qa/paired-campaign-observer.lua)

### Why was the Default outpost untouched after three minutes?

In the original 2.0.77 run, Liquid chose a one-animal scout on all six operations. On two menus it could have raided the outpost. At tick 3,315 it passed up a solar panel, a power pole and a furnace. At tick 6,975 it passed up targets including the mining drill. Four scouts returned a report, one timed out and one still had an open mission. These scouts explored other sectors.

On 2.1.25 the six original menus each offered three scouting options and waiting. Liquid sent four scouts and waited twice. Sending a raid was never a choice in those six menus. In a longer observation of the base game, a native group near the same outpost was still gathering at the three-minute mark. We counted 104 animals in the 2.0.77 group and 106 on 2.1.25. Factorio's map settings allow a pollution-triggered group to gather for one to ten minutes before departure. The opening window caught recruitment and scouting before a firefight. [Factorio Wiki on how pollution funds native attacks](https://wiki.factorio.com/Pollution#Native_life)

We then followed each Default pair for 30 minutes of game time at 8× speed. On 2.0.77 the first enemy hit on a building came at 9:25 in vanilla and 3:49 with Dual. On 2.1.25 both came at about 5:19. Those are simulation times. Speeding up the game gives asynchronous models less real time per tick and can change their menus and choices. After those 30 simulated minutes the base game and Dual had destroyed eight and seven of the eight buildings on 2.0.77. They destroyed eight and six on 2.1.25. An earlier first hit did not predict the final losses in these pairs. [First-hit timings, orders and follow-up outcomes](standard-follow-up.json)

## What changed over 30,000 ticks at the megabase?

Each version starts four runs from the same existing factory, with its original pollution, buildings, nests and enemies. The host-offline control keeps the Director scripts and prototypes loaded and receives zero model commands. The fourth arm tests the 0.11 scouting change on the original 0.10 packages. An outgoing scout can notice a building within its own sight before reaching its waypoint. The nest receives the report only if the scout survives and returns. The diagnostic observer can inspect the map for measurement. The models receive their usual in-game observations. [Long-run results](megabase-30000.json)

![Difference in cumulative building damage between the public Dual release and vanilla, sampled every 600 ticks on each engine.](figures/megabase-timeline.png)

### Did the most intense fighting hurt the factory more?

![Enemy damage per ten seconds in base Factorio and with the published Dual release, across the full megabase observation on both game versions.](figures/megabase-episodes.png)

The strongest **30 seconds** did more damage in the Dual runs on both engines. On 2.0.77 the highest rolling 30-second window dealt **3,249.6 HP with Dual** and **3,009.6 HP in vanilla**. On 2.1.25 it dealt **3,526.8 HP with Dual** and **2,839.2 HP in vanilla**. The peaks occurred at different times in each arm. Using windows of 10 or 60 seconds gave the same ordering in these runs. [Every damage interval, encounter and peak window](megabase-episodes.json)

We also grouped the 10-second samples into combat episodes, with two consecutive damage-free intervals marking a break. The 2.0 pair each had a brief opening contact and one sustained engagement. During the observed part of the sustained engagement the Dual run lost **159 buildings** and vanilla lost **148**. On 2.1.25 there was one sustained engagement in each run. Dual lost **142 buildings** and vanilla lost **150** despite Dual's higher peak. The main engagement was still in progress at the recording boundary on both editions. Breaks of 10 or 30 seconds yielded the same episode counts. Several groups can be fighting during one episode.

Matching group IDs to the original save changed the interpretation. Native groups already present at the beginning caused **97.4% of vanilla damage and 99.4% of Dual damage on 2.0.77**, and **97.6% and 97.7% on 2.1.25**. Both public Dual runs recorded zero hits on the assigned objective by Director recruits. The plots show a heavier burst in the runs where the mod was active. The command records attribute the overwhelming majority of the damage to ongoing native battles. For an example with demonstrable Director participation, the separate 30-minute Default test on 2.0.77 recorded **139 paid objective hits**. [Default replay](standard-follow-up.json)

Rails and signals accounted for 90–92% of the damage in the vanilla and 0.10 Dual arms. The host-offline control exactly reproduced all 51 vanilla damage samples on 2.0.77. On 2.1.25 it dealt 21,417.6 HP and destroyed 154 buildings, with zero model commands. The 0.11 scout trial matched the 0.10 Dual damage series on 2.0.77. It added 234.0 HP on 2.1.25, all from two groups already in the original save. The trial fixed a measurable sighting defect. This factory yielded no evidence that the correction increased damage by the Director's own attackers.

### How far could the scouts actually see?

At the start of each edition, none of the 8,206 active nests had an eligible player building within 36 tiles. None had one even within 78 tiles, the first 48-tile scouting leg plus 30 tiles of sight. The first paid scout on 2.0.77 started 256 tiles from the nearest wall and headed away from it. On 2.1.25 it started 261 tiles from a wall and headed roughly toward it. The game measured zero pollution at both origin nests. A model choosing among short scouting trips cannot order a strike on a building the colony has yet to find.

A wider census on 2.1.25 found five nests within 110 tiles of a building, the outer limit of an existing conditional second leg plus sight. None had a recruit to spare after keeping two guards. At 190 tiles, nine nests were close enough and two had a spare recruit. At 270 tiles, 145 were close enough and 63 had a spare recruit. These counts describe distance in a straight line. A real scout still has to start at a suitable nest, pick a direction, find a path, see a building and survive the return.

We also isolated a separate fault on a small test map in both engines. The 0.10 scouts passed about 12 tiles from a machine on the way to an obstructed waypoint and brought back no report. The 0.11 scouts came within about 26 tiles, noticed the machine at tick 60 and delivered the report at tick 180. Killing the witness on its way home prevented delivery. The megabase comparison tests how much that specific correction helps when the factory is much farther away.

### Which change is worth testing next?

One returning 2.1 scout came within 7.0 tiles of home yet missed the six-tile arrival threshold. Its mission timed out 3,026 ticks after that position was sampled. With the default single active front on Medium, a scout that stalls can occupy the slot for most of a minute. A reachable handoff point at the edge of the spawner would address this case. The carrier must still be alive and physically present to deliver what it saw.

The other candidate lets a scout follow pollution it measures along its route while reserving time for the trip home. With simulated straight-line movement, a scout reached a waypoint 240 tiles out and delivered a report on a machine 260 tiles from its nest. We repeated the test with real Factorio pathfinding, an undefended assembler 250 tiles out and a prepared pollution trail. The release scouts traveled about 45 tiles. The experimental scouts traveled 140 tiles on 2.0.77 and 173 on 2.1.25. All returned alive. None saw the assembler. The time budget for getting home ruled out another leg. This makes a longer scouting route a promising way to cover ground, with further work needed before it can support a raid on this layout. [Simulated and native test results](scout-follow-up.json)

For the next gameplay release, count how often a scout finds an original factory asset, a report comes home, Liquid chooses a funded raid and a registered recruit actually hits it. Track rail, wall, power and production damage separately. Repeat across other factories and report the same preselected endpoints on every arm, including quiet runs. This would distinguish better reconnaissance from a genuinely stronger attack.

## How fast did the game run with Dual active?

![Achieved updates per second on the community megabase in base Factorio and with the full local Dual host active.](figures/freeplay-dual.png)

On a Core i7-9700K with an RTX 5080, vanilla and Dual averaged 53.1 and 49.2 updates per second on 2.0.77, and 57.8 and 53.5 on 2.1.25. We timed one game at a time after warm-up, with two 1,200-tick windows per arm in alternating order. Both models were ready. Liquid answered six times across the timed windows and Laya received no tactical requests. These figures describe freeplay under that load. [Eight live runs and model activity](live-dual-measurements.json)

## How much simulation time does the game mod use?

![Uncapped engine time per simulation update in the base game and with the Director mod loaded on unchanged Default, Death world and megabase saves.](figures/freeplay-performance.png)

For this separate measurement Factorio ran its native `wholeUpdate` benchmark with the external inference host off. We used the unaltered freeplay saves, including the fresh Default and Death world starts before an outpost was added. The chart averages four rounds per arm after warm-up. Elapsed times varied between rounds even when the end checksum matched. On 2.0.77, for example, the vanilla megabase averaged 33.66 ms per update and the mod-loaded run averaged 29.67 ms. The live test above measures what players are more likely to experience with the models running. Each row of the engine chart shares a scale across versions. An update budget of 16.67 ms corresponds to 60 UPS.

The data include the round means, tick percentiles, checksums and active mod lists for each arm. Model reply time is measured in the host process and can overlap many simulation ticks. These runs measure simulation speed on one Windows system with a Core i7-9700K and RTX 5080. Rendering, multiplayer latency and other machines need their own measurements. [Recorded values and sample counts](freeplay-comparison.json)

## Reproduce a pair

Use a disposable save, separate local directories, a matching Factorio executable and the game and host ZIPs for that edition. A Windows host with the Dual model cache installed is needed for live play. These PowerShell examples use paths you supply for `$exe`, `$gameZip`, `$hostZip` and `$modelInstall`.

```powershell
python -B qa/paired_campaign.py prepare --factorio $exe --case death-world --seed 113811 --ticks 10800 --output world-dw
python -B qa/paired_campaign.py run --factorio $exe --prepared world-dw --arm vanilla --output vanilla-dw
python -B qa/paired_campaign.py run --factorio $exe --prepared world-dw --arm director --output dual-dw --package $gameZip --host-zip $hostZip --installation $modelInstall
python -B qa/freeplay_performance.py --factorio $exe --case death-world --save world-dw/source.zip --package $gameZip --rounds 4 --ticks 1200 --output engine-dw
```

Use `--case default` for the standard preset. For an existing factory use `--case megabase --save YOUR_COPY.zip` with the preparation command. Use a save already converted to the engine version before installing the level observer. Close the model host and any other running games before taking the uncapped engine measurement. Keep the save files private. The public data use hashes so recordings can be matched without redistributing a player's factory.

For the longer factory comparison, prepare the diagnostic save once, then replay it from the beginning for every arm. The offline control binds its own silent loopback listener and verifies that the game applied zero model decisions.

```powershell
python -B qa/paired_campaign.py prepare --factorio $exe --case megabase --save $privateSave --output factory
python -B qa/paired_campaign.py extend-megabase --prepared factory --ticks 30000 --output factory-measured
python -B qa/paired_campaign.py run --factorio $exe --prepared factory-measured --arm vanilla --output factory-base
python -B qa/paired_campaign.py run --factorio $exe --prepared factory-measured --arm director-offline --package $gameZip --output factory-offline
python -B qa/paired_campaign.py run --factorio $exe --prepared factory-measured --arm director --package $gameZip --host-zip $hostZip --installation $modelInstall --output factory-dual
```
