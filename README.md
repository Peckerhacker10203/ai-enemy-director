# AI Enemy Director (WIP)

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="AI Enemy Director emblem showing a rust-red armored alien with an amber eye">

**The aliens on Nauvis attack together.** They scout your factory, gather at home, strike one point with everything they have, and when a wall falls, the others come through the same hole.

Factorio 2.0 and 2.1 · Nauvis, with or without Space Age · works on its own, no AI model needed

> **0.30 is a major update, and the mod is still in development.** One of the two local models, the optional planner Mother Brain and part of the old logic are gone, and most of the attack logic is new. The reason is our own tests: the models made the enemy no more dangerous. Today's models are not yet good enough to replace very well written scripts. One decision model, Liquid d1-2B, stays so that it can be tested further with the mod. You do not need it: the mod is complete without it.

## A breakthrough

1. **They gather at home.** Your pollution raises attack groups, as in the base game. The Director takes them over and lets a small group wait at its base, up to three minutes on Medium, until it has the size of a real wave.
2. **They come with mass and strike one point.** A wave goes where its base saw the fewest turrets. It walks round the turrets it knows, stops out of their reach and then takes down, one by one, the turrets that cover its way. It does not turn back.
3. **They recognize the hole.** When a turret or a wall falls in sight of a wave, the colony knows that spot as a way in.
4. **Reinforcements come.** Waves nearby, also those that still wait at home, are called to the hole. They widen it or go through.
5. **Inside, they go for what keeps you running.** Buildings without turret cover come first, and among them power and running production before the rest.
6. **They remember.** The hole stays a target for ten minutes, or until an alien sees it closed, so a later attack can use it again. A hole that only killed them is a trap, and their base avoids it for good.

![A factory map from a test run: the line falls, and the buildings behind it fall in the order in which the waves reached them.](docs/publication/gallery/breakthrough.png)
*One recorded breakthrough. It is the strongest run of the mod in the test, not a typical one.*

## What it changes, measured

We played the same start saves three times: with the base game, with the mod alone, and with the mod and its model.

![Bars for the base game, the mod alone and the mod with the model: runs in which the factory's line was broken, groups that followed, and the value destroyed inside and in all.](docs/publication/gallery/comparison.png)
*Base game, mod alone and mod with the model, on the same maps.*

|  | Base game | Mod alone | Mod with the model |
| --- | ---: | ---: | ---: |
| Runs in which the factory's line was broken | 34 of 50 | 30 of 50 | 29 of 50 |
| Groups that came in after the first one, all runs | 14 | 6 | 9 |
| Production and power destroyed inside the factory, per run | 78 | 123 | 78 |
| Destroyed inside the walls, outposts included, per run | 1,071 | 2,501 | 2,506 |
| Destroyed in all, walls and turrets included, per run | 3,702 | 4,826 | 4,832 |

Value is counted in raw resources: the ore, coal, stone and wood in what was destroyed.

- **The mod breaks the main line about as often as the base game.** The difference to look at is what happens after the wall is open.
- **Inside the walls**, outposts included, the change from the base game to the mod alone is +140% (+99% to +194%). For everything that was destroyed it is +27% (+17% to +39%). Most of what falls inside falls in the outposts. The base game and the mod alone played 50 layouts on each version, so these two figures rest on 100 pairs of runs.
- The model made no difference that stands out from the spread of the runs.

The figures in brackets are 95% intervals, so they show how much is chance. The table shows the 25 factory layouts that all three played, on Factorio 2.0.77 and 2.1.25, and each run lasts about 17 minutes. It is one kind of factory at one stage of the game, with a player who has just reached chemical science, on Medium difficulty. A script plays the defender: it repairs, rebuilds and adds gun turrets. The test says nothing about other stages, other difficulties, long games or your own defenses. [How we test](docs/publication/Testing.md)

On a community megabase, an update took 20.5 ms without the mod and 20.8 ms with it on Factorio 2.0.77, and 28.2 and 29.3 ms on 2.1.25. The mod with the model was not measured there. [Cost per tick](docs/publication/Testing.md#cost-per-tick)

![Bars for the time of one update on a megabase, without and with the mod on two versions of Factorio, and the time of the Director's own script.](docs/publication/gallery/performance.png)
*What the mod costs a megabase, without the host.*

## Scouts come first

- **Scouts find the factory.** On Medium and above, a pale scout can follow your pollution from its nest, up to about 380 tiles. It sees 40 tiles, does no damage and keeps clear of every turret it has seen.
- **They search your walls.** A scout that meets a turret line walks along it, out of reach, and looks for a gap of at least 24 tiles or a building that no turret covers.
- **What they bring home counts.** A base attacks what its own units have seen. What no alien saw, no wave is sent to. Without any sighting, a wave follows the pollution.
- **Losses teach them.** A base avoids the direction in which it lost a scout for five minutes. After two losses, the next scout can come with up to four escorts.

![A scout's recorded trip on a test map: it follows the pollution to a turret line, walks along it out of reach, looks through a 30-tile gap at a solar panel and walks home.](docs/publication/gallery/scouting-loop.png)
*A scout finds a gap in a turret line and carries it home.*

![A scout's recorded way home: a gun turret appears beside its path, the scout backs out, goes around it and reaches its base.](docs/publication/gallery/scout-way-home.png)
*A turret placed on its way home does not stop a scout. It goes around.*

## How to defend yourself

**Keep them blind.** A scout on the pollution trail stays at least 8 tiles outside the reach of every turret it has seen. A complete line therefore hides what lies behind it:

| Turret line | What a scout sees behind it |
| --- | --- |
| Gun turret | about 14 tiles |
| Laser turret | about 8 tiles |
| Flamethrower turret | about 2 tiles |
| Rocket turret (Space Age) | nothing |

- **Close the gaps** of 24 tiles or more, and cover your outposts.
- **Hunt the scouts** with robots, vehicles, spidertrons or your own gun. A dead scout reports nothing.
- **Strengthen your weakest side first.** That is where the waves go.
- **Repair a hole at once.** Every wave nearby is on its way to it. Once an alien sees it closed, it is no target any more.
- **Put turrets behind the wall too.** Waves that get in go for uncovered buildings first.
- A powered **Swarm sensor** puts enemies within 12 tiles on your circuit network.

<details>
<summary>Where these numbers come from</summary>

A scout sees 40 tiles. The base game's turrets reach 18 tiles (gun), 24 (laser), 30 (flamethrower) and 36 (rocket), and 40 − (reach + 8) is how far a scout sees past the line. When a base has lost a scout in every direction lately, its scouts keep 16 tiles away instead of 8. A small scout has 15 health, and later tiers have more.

</details>

## Role units, if you want them

The attackers are the biters and spitters of the base game. Only the scout is a unit of this mod. Six more role units are ready, each with a job and a weakness: tanks go in front, artillery spitters stay behind. **They are off**, because in our tests they made the attacks no more dangerous. They bring variety.

![The seven role units with their colors in five tiers, what each one does, and which damage each is strong or weak to.](docs/publication/gallery/roles.png)
*The optional role units, their colors and what stops them. The scout is always there.*

To try them, set **Role units** to **On** under Settings > Mod settings > Startup. No role unit is immune to a turret, and none outranges a laser turret.

## Who decides

![A table of four questions: the mod's rules answer all of them, and with the host the model d1-2B may answer two.](docs/publication/gallery/decision-roles.png)
*The mod's rules decide. The model may answer two questions.*

Without the host program the rules answer everything. With it, Liquid d1-2B runs on your own PC and may choose where a wave strikes and what a group that defends a nest does. The game checks every answer. If one is late or wrong, the rule applies. No game data goes to the Internet.

## Editions and requirements

| Your Factorio | Mod release |
| --- | --- |
| 2.0.77 | [AI Enemy Director 0.30.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.30.20) |
| 2.1.25 and later 2.1 patches | [AI Enemy Director 0.30.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.30.21) |

- **Every player** needs the game mod, on Windows or Linux. Guests get it by syncing with the server.
- **The map** needs hostile nests on Nauvis and peaceful mode off. Base Factorio and Space Age both work.
- **The model is optional.** It needs **Windows x64**, the **.NET 10 Desktop Runtime x64** and about 1.5 GB of graphics memory beside the game. Setup downloads 1.1 GB for the model and 26 to 770 MB for the program that runs it, depending on your hardware. Only the host of a multiplayer game needs it.
- **Other mods.** Built for clean vanilla Factorio. There is no support for other mods for now; other enemy-AI mods are incompatible. Both editions declare 49 of them incompatible, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**. Mods that only add enemy types are not blocked.

## Quick start

**Without the model:** back up your save, install **AI Enemy Director** from Factorio's Mods menu and play. The panel then says **Waiting for host**. That is fine: the rules do the work.

**With the model, on Windows:**

1. Back up your save and close Factorio.
2. Extract the whole matching `-host_` ZIP from the release and run `Start.cmd`. It installs the game mod, downloads the model and starts Factorio through Steam.
3. Load the map, open **AI Enemy Director** and wait for **Decision model ready**.

**Updating from 0.20?** If you use the host, you need the new host ZIP: the old one does not work with this version. Your save goes on, but it cannot go back to 0.20, so keep a backup.

[Mod Portal](https://mods.factorio.com/mod/factorio-enemy-director) · [Windows host guide](packaging/Windows-Host-Guide.txt) · [FAQ](docs/publication/Portal-FAQ.md)

## Learn more

- [How the Director works](docs/How-the-director-works.md): waves, holes, traps, scouts, role units and the model.
- [FAQ](docs/publication/Portal-FAQ.md): setup, difficulty, other mods, data and troubleshooting.
- [Testing](docs/publication/Testing.md): how every change is checked, and all measured figures.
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
