# AI Enemy Director (WIP)

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="AI Enemy Director emblem showing a rust-red armored alien with an amber eye">

**The biters on Nauvis start scouting.** Pale, harmless scouts follow your pollution back to the factory, walk along your turret line looking for a hole and carry what they saw home. The colony turns their reports into raids, and into mass assaults where it saw you weakest. Two local AI models decide what is worth attacking and how a group reacts under fire, and Factorio checks every choice before it is carried out.

Factorio 2.0 and 2.1 · Nauvis, with or without Space Age · models run locally on a Windows host · Mother Brain optional

## Why the game gets harder

- **Scouts find the factory.** On Medium and above, a nest that measures your pollution can send a scout up the rising trail, up to about 380 tiles out. It sees 40 tiles, keeps clear of every turret it has seen and walks home along its own trail.
- **Walls get searched.** A scout that reaches a defended line follows it outside turret reach and reports weak points: a stretch of at least 24 tiles between two seen turrets that lies at least 8 tiles outside every seen turret's reach, or a building no seen turret protects.
- **Sightings become raids.** A delivered sighting can draw a full-size raid if the group can reach the target within 60 seconds of the delivery. The group marches through the reported gap, if there is one, and confirms the target as soon as it sees it. If a turret covers the gap by then, it turns back. A raid that would walk into turrets the base has seen gathers first, at least seven strong and one for every seen turret on its way, or waits for the base's assault; it marches once three quarters of its units are present, or at the deadline that gives its farthest recruit time to arrive. Raids on scouted targets fight their way in like vanilla attack groups at their target; on the way through a scouted gap they fight only outside the turrets' reach.
- **Assaults keep coming.** When its scouts see only defended targets, a base breeds a mass assault from its bank, as large as it can fund, and sends it at the approach where they saw the fewest turrets. It gathers near its nests like a vanilla attack group and fights its way in. A sighting stays current for 160 seconds after the scout saw it: a smaller assault goes with the units it has when its sighting is about to run out, or after the longest gathering time; another sighting of the same area that still holds keeps it gathering, and if its target is gone it turns to another sighting of that area. Once the scouts deliver a fresh defended sighting the next one can start half a minute after the last, whether it broke through or not.
- **Losses teach the colony.** A base that loses a scout avoids that heading for five minutes. After two losses on similar headings, the next scout can come with up to four escorts that absorb fire.
- **Nests work as a base.** Nests close together share one notebook of sightings, turrets and weak points, and raid together.
- **Scouting never blocks a raid.** Reconnaissance has its own slots and its own recon credits, so the colony can look and attack at the same time.

<details>
<summary>Specialist brood</summary>

A nest short of ranged attackers can hatch green **reserve spitters** with a medium spitter's reach. Amber **runner biters** are faster and more fragile than big biters, blue **armored biters** slower and tougher. Violet **siege spitters** come late and attack from farther away. A variant unlocks only when every hostile player force can field a stationary turret that outranges it by at least two tiles, and a warning gives you the siege range before the first eggs hatch.

</details>

![A scout trip recorded on a test map: the scout follows the rising pollution to a turret line, walks along it outside the reach of every gun, flamethrower and laser turret, looks through a 30-tile gap at a solar panel and walks home. Its report ties the panel to the gap, so a raid on the panel goes through the gap.](docs/publication/gallery/scouting-loop.png)

## How to stop the scouts

Deny them information. A scout on the pollution trail plans every walk at least 8 tiles beyond the reach of every turret it has seen, so a complete line hides what lies behind it:

| Turret line | What a scout sees behind it |
| --- | --- |
| Gun turret | about 14 tiles |
| Laser turret | about 8 tiles |
| Flamethrower turret | about 2 tiles |
| Rocket turret (Space Age) | nothing |

Close every stretch of 24 tiles or more that lies at least 8 tiles outside turret reach, and keep outposts inside coverage. Combat robots, vehicles, spidertrons and you can still catch a scout, and a killed scout reports nothing. A powered **Swarm sensor** puts enemies within 12 tiles on your circuit network.

Assaults need a sighting too. A base sends its assault at the approach where its scouts saw the fewest turrets, after gathering near its nests, so strengthen your weakest side first and catch scouts before they get home.

<details>
<summary>Where these numbers come from</summary>

A scout sees 40 tiles. Base-game turret reach is 18 tiles for the gun turret, 24 for the laser, 30 for the flamethrower and 36 for the rocket turret, and 40 − (reach + 8) is how far a trail scout sees past the line. Modded turrets count with their own reach. When every heading a base could take has a recent loss, its trail scouts plan their walks 16 tiles beyond reach instead of 8. Shorter scouting trips, such as Easy's, keep the same margin from the turrets their base has seen and, with a pale scout, from the turrets they see on the way; they look at a target inside that margin from outside it. The scout has 15 health, deals no damage and never joins native attacks. A trail scout turns home the first time it is hit.

</details>

## Editions and requirements

| Your Factorio | Mod release |
| --- | --- |
| 2.0.77 | [AI Enemy Director 0.20.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.20.20) |
| 2.1.25 and later 2.1 patches | [AI Enemy Director 0.20.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.20.21) |

- **Every player** needs the game mod, on Windows or Linux. Multiplayer guests get it by syncing with the server.
- **The host** (a solo player or the multiplayer host) runs the models on **Windows x64** with the **.NET 10 Desktop Runtime x64**. Setup downloads about 1.55 GB of model weights for the default **Dual** mode or 449 MB for **Compact**, plus the inference runtime. The models run on a supported GPU or on the CPU.
- **The map** needs hostile nests on Nauvis and peaceful mode off. Base Factorio and Space Age both work.
- **Other mods.** Built for clean vanilla Factorio. There is no support for other mods for now; other enemy-AI mods are incompatible. Both editions declare 49 of them incompatible, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**. With one of them active, Factorio turns the Director off and the other mod keeps running. Mods that only add enemy types, such as **Bob's Enemies** or **Armoured Biters**, are not blocked.
- **Mother Brain** is optional and off by default. A host can connect an OpenAI-compatible endpoint that plans across fronts. That endpoint receives a compact game report and, only if enabled, a sketch of observed positions.

## Quick start

1. Back up your save.
2. Close Factorio, extract the whole matching `-host_` ZIP from the release and run `Start.cmd`. It installs the game mod, downloads the models and launches Factorio through Steam.
3. Load the map, open **AI Enemy Director** and wait for **Decision models ready**.

Joining someone else's game? Install **AI Enemy Director** from Factorio's Mods menu and sync with the host. The host runs the models for everyone.

[Mod Portal](https://mods.factorio.com/mod/factorio-enemy-director) · [Windows host guide](packaging/Windows-Host-Guide.txt) · [FAQ: setup, difficulty, privacy](docs/publication/Portal-FAQ.md)

<details>
<summary>Who decides: the models and the game</summary>

![Liquid d1-2B chooses colony operations and Laya 421M handles group tactics; in Compact mode one Laya worker takes both roles. Mother Brain is optional, and Factorio checks every order before it goes ahead.](docs/publication/gallery/decision-roles.png)

In **Dual** mode, Liquid d1-2B chooses colony operations (scout, raid, defend, breed scouts or wait) and Laya 421M reacts for groups in the field. **Compact** runs Laya for both. Factorio builds every menu from what living units have actually seen, checks each choice again before applying it and handles movement and combat itself. The model weights stay fixed during play.

</details>

## Learn more

- [How the Director works](docs/How-the-director-works.md): the scouting loop, the budget, the models and what the colony remembers.
- [FAQ](docs/publication/Portal-FAQ.md): downloads, difficulty, other mods, Mother Brain, data and troubleshooting.
- [Testing](docs/publication/Testing.md): how every change is checked, from Lua specs to live games with the local models.
- [Changelog](mod/changelog.txt)

## Feedback and development

If a group surprises you, select **Save support report** on the affected map and attach it to an issue with your Factorio version, mod list and what you saw. Ideas and pull requests are welcome. I used AI assistance to develop, document and test this mod. [Open an issue](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/issues/new) · [Pull requests](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/pulls)

<details>
<summary>Build and verify the release archives on Windows</summary>

Use PowerShell 7 and the .NET 10 SDK. The game ZIP build uses Windows PowerShell 5.1 to match the release compression. This example builds the 2.1 edition. Set `$series = '2.0'` for the 2.0 edition.

```powershell
$series = '2.1'
. ./packaging/Windows-Payload.ps1
$version = Get-DirectorReleaseVersion (Get-Location).Path $series
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -FactorioSeries $series -OutputDirectory "out/publication/$version/portal"
./packaging/Build-Windows.ps1 -FactorioSeries $series
./packaging/Build-PublicWindows.ps1 -FactorioSeries $series
python -B qa/publication_archives.py --factorio-series $series
```

The archive check verifies the game ZIP included in the host download. [Release workflow](.github/workflows/release.yml)

</details>

AI Enemy Director is a free, unofficial community mod. The project's original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt) · [Player notice](mod/Player-notice.txt)
