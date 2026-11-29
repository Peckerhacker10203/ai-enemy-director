# AI Enemy Director (WIP)

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="AI Enemy Director emblem showing a rust-red armored alien with an amber eye">

A scout makes it home from your outpost. The next wave can head for the power pole it saw, and a later scout can check whether the machines went dark. AI Enemy Director gives the enemy colonies on **Nauvis** local AI models to choose where to scout, what to attack and how to react under fire. Nests spend wave credits and supply the animals. The Director also works on Nauvis with Space Age enabled.

## What to watch for

- **Pale scouts follow your pollution.** Scout biters are fast and fragile, deal no damage and see 40 tiles, farther than most turrets reach. From Medium difficulty, a nest that measures pollution can send one along the rising trail in 32-tile legs, up to about 380 tiles out. It keeps clear of every turret it has seen and returns along its own trail.
- **A defended line gets searched for a weak point.** A scout that cannot get past a line walks along it, outside the reach of the turrets it sees. It reports a stretch of at least 24 tiles between two seen turrets where no turret's reach comes within 8 tiles, or a building no seen turret covers. A raid on a target seen through that gap marches through it, and turns back if a turret covers the gap by the time it arrives.
- **Deny the scouts what they want to see.** A complete defense hides what lies behind it: a scout keeps at least 8 tiles (16 after losses on every heading) beyond turret reach, so it sees about 14 tiles past a gun turret, 8 past a laser turret, 2 past a flamethrower and nothing past rocket turrets. Mobile defenses such as combat robots, vehicles, spidertrons or you can kill scouts, and a killed scout reports nothing. A base that loses scouts on one heading avoids it for a while, and after two such losses it can send the next scout with up to four ordinary escorts.
- **New in 0.11.** On Medium and above, an outgoing scout can spot a building beyond its nest's view while moving toward its waypoint. A surviving scout can take that observation home even if the waypoint later becomes unreachable. Intercepting the carrier prevents the report.
- **A hole in the wall can expose the factory behind it.** From Medium difficulty, a group that sees a gap and a target beyond it can push through. On Hard and Nightmare, a second group can join the attack. Rebuild the gap or cover the route from the inside.
- **The next wave can have a different mix.** With **Use past experience** enabled, the colony weighs damage and losses from comparable attacks at the same front. Across water, spitters may reach a target the biters cannot surround. Watch for incoming groups on radar or wire a powered **Swarm sensor** to your circuit network.
- **Nests can breed new variants.** A nest short of ranged attackers can hatch four green **reserve spitters**. They have a medium spitter’s reach, so a basic gun turret can fire first. Amber **runner biters** are faster and more fragile than big biters. Blue **armored biters** are slower and tougher. Violet **siege spitters** come later and attack from farther away. Before the colony can research them, every hostile player force must be able to field a stationary turret that outranges them by at least two tiles. The siege warning gives you their range and time to cover the approach.

<details>
<summary>How does a sighting become a group order?</summary>

[![Factorio offers affordable missions, Liquid chooses one, and Laya can react when a group finds a way through the wall.](docs/publication/diagrams/decision-path.svg)](docs/publication/diagrams/decision-path.svg)

[Follow a raid from the first sighting to the order in the field](docs/How-the-director-works.md#from-sightings-to-orders)

</details>

<details>
<summary>Why did two identical radars draw different raid groups?</summary>

[![In eight-animal trials, six spitters dealt 72 damage across a water channel. On open ground, six biters dealt 192 damage to the same radar design.](docs/publication/diagrams/front-memory.svg)](docs/publication/diagrams/front-memory.svg)

[See how the colony uses each front’s results to choose its next group](docs/How-the-director-works.md#what-the-colony-remembers)

</details>

## Install and play

| Your Factorio version | Matching release |
| --- | --- |
| 2.0.77 (Legacy) | [AI Enemy Director 0.11.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.11.20) |
| 2.1.25 and later 2.1 patches | [AI Enemy Director 0.11.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.11.21) |

**Joining on Windows or Linux?** Install **AI Enemy Director** from Factorio’s Mods menu and sync with the host. For a manual install, put the smaller game ZIP from the matching release in your mods folder and leave it zipped. The host runs the models for everyone. [Factorio Mod Portal](https://mods.factorio.com/mod/factorio-enemy-director)

**Hosting or playing solo on Windows x64?** Keep a separate save backup before adding, updating or removing the mod. Close Factorio, extract the entire matching `-host_` ZIP and run `Start.cmd`. The launcher needs the .NET 10 Desktop Runtime x64. It installs the included game mod and launches Factorio through Steam. The default **Dual** setup downloads about 1.55 GB of model weights. **Compact** uses 449 MB. Both download the inference runtime. Load the map, open **AI Enemy Director** and look for **Decision models ready**. [Windows host guide](packaging/Windows-Host-Guide.txt) · [Setup and troubleshooting](docs/publication/Portal-FAQ.md)

## Map settings and difficulty

Start with active nests on Nauvis, peaceful mode off and recruitment enabled. The save records its recruitment rule when it first loads the Director. You can change **Difficulty** during play. On Nightmare a developed colony can fund up to three groups of 60 under the default limits if it has the credits, recruits and observed targets.

Factorio’s **Death world** has larger, more frequent enemy bases and faster evolution than its **Default** (standard) map. The Director starts on Medium with either preset. [Factorio map presets](https://wiki.factorio.com/Map_generator#Death_world)

On one 2.0.77 seed, we placed the same eight-building outpost beside a natural nest on each preset and added 1,000 pollution at that nest. Each pair started from the same save. Over 10,800 ticks, the Standard outpost stayed intact both times. On Death World, only the radar survived with base-game enemies. All eight buildings fell with the Director enabled. The game credited no hits on assigned targets to Director recruits in that run. In a longer, accelerated replay of the Standard save, the first building hit came after 9 min 25 s of game time with base-game enemies and 3 min 49 s with Dual. [Vanilla and Director freeplay comparison](docs/publication/Freeplay-comparison.md)

On a working megabase, the strongest 30 seconds of fighting dealt more building damage in the Dual runs on both game versions. Over the observed fights the factory lost eleven more buildings with Dual on 2.0.77 and eight fewer on 2.1.25. Native groups already present in the save caused over 97% of the damage in every one of these runs. Director recruits recorded zero hits on their assigned objectives there. [Damage by building type, group and encounter](docs/publication/Freeplay-comparison.md#did-the-most-intense-fighting-hurt-the-factory-more)

![Damage per ten seconds throughout the megabase test, including the original game's attacking groups, with vanilla and Dual shown side by side.](docs/publication/figures/megabase-episodes.png)

<details>
<summary>How fast did freeplay run with the local models active?</summary>

![Measured freeplay performance with base-game enemies and with both Director models running on the Windows host.](docs/publication/figures/freeplay-dual.png)

[Hardware, timing method and results](docs/publication/Freeplay-comparison.md)

</details>

The Director preserves the map’s native enemy pacing by default. Admins can opt in to scaling native attack pollution cost and expansion cooldowns across the save. A separate startup setting changes native hatching intervals. Tests measured time between births at nests with room to hatch. Wave frequency also depends on recruits, targets and the colony’s decisions. [Difficulty settings and measurements](docs/publication/Portal-FAQ.md#how-do-the-difficulty-settings-affect-native-enemies)

## Inside the Director

In Dual mode, Liquid d1-2B chooses colony operations and Laya 421M handles groups in the field. In Compact mode, Laya handles both jobs. Factorio checks each choice before applying it. **Mother Brain** is off by default. If the host enables it, a separately configured endpoint receives observations and can propose a strategy across fronts. [How the Director works](docs/How-the-director-works.md) · [Mother Brain setup and privacy](docs/publication/Portal-FAQ.md#how-do-i-enable-mother-brain)

**Rampant Arsenal (Fork)** is the recommended combat integration. With a supported combat mod, Hard and Nightmare can unlock an extended siege spitter with two more tiles of reach. [Combat mod compatibility](docs/publication/Portal-description.md#compatibility)

<details>
<summary>See the model roles and a recorded Mother Brain decision</summary>

![Diagram showing Liquid choosing a colony operation and Laya handling combat, with one Laya worker taking both roles in Compact mode. Factorio checks their choices.](docs/publication/gallery/decision-roles.png)

![In a recorded campaign, Mother Brain reserved 75 credits. Each of two raids could then use at most six animals. Liquid sent four and the group damaged its target.](docs/publication/gallery/reserve-order.png)

[Recorded order, raid and outcome](docs/publication/gallery/reserve-trace.json)

</details>

<details>
<summary>See what happened at two radars and a fortified megabase</summary>

![In controlled trials against identical radars, a spitter-heavy group dealt the most damage across water. A biter-heavy group dealt the most on dry ground.](docs/publication/gallery/learning-from-a-front.png)

In separate trials where the colony chose its own mix, seven of ten fronts showed a repeatable preference. The other three yielded too little evidence. [Radar trials](docs/publication/gallery/front-trials.json) · [Five-layout comparison](docs/publication/Testing.md#test-what-the-brood-learns)

![After the colony checked for visible turrets before assembly, peak attackers alive together rose from 72 to 102 on Factorio 2.0.77 and from 81 to 89 on 2.1.25.](docs/publication/gallery/megabase-waves.png)

The megabase test supplied recruits and scheduled three raids of 60. All 180 attackers died in each run, and none hit its assigned laser turret. In a separate 2.1.25 run with naturally hatched recruits and enough animals for a raid of 60, Liquid chose one scout. [Megabase trials and conditions](docs/publication/Testing.md#three-groups-of-60-on-the-community-megabase)

</details>

## Feedback and development

If a group surprises you, select **Save support report** on the affected map. Include your Factorio version, mod list and what you saw when filing an issue. Ideas and pull requests are welcome. I used AI assistance to develop, document and test this mod. [Open an issue](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/issues/new) · [Pull requests](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/pulls)

<details>
<summary>Build and verify the release archives on Windows</summary>

Use PowerShell 7 and the .NET 10 SDK. The game ZIP build uses Windows PowerShell 5.1 to match the release compression. This example builds the 2.1 edition. Set `$series = '2.0'` for the legacy edition.

```powershell
$series = '2.1'
. ./packaging/Windows-Payload.ps1
$version = Get-DirectorReleaseVersion (Get-Location).Path $series
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -FactorioSeries $series -OutputDirectory "out/publication/$version/portal"
./packaging/Build-Windows.ps1 -FactorioSeries $series
./packaging/Build-PublicWindows.ps1 -FactorioSeries $series
python -B qa/publication_archives.py --factorio-series $series
```

The archive check verifies the game ZIP included in the host download. [Gameplay checks](docs/publication/Testing.md) · [Release workflow](.github/workflows/release.yml)

</details>

AI Enemy Director is a free, unofficial community mod. The project’s original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt) · [Player notice](mod/Player-notice.txt)
