# Enemy Director

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="Enemy Director emblem showing a rust-red armored alien with an amber eye">

Enemy Director gives the enemies on Nauvis scouts, a shared budget for raids and a memory of which groups did well at each front. The Windows host runs the decision models for everyone in the game.

**A note from the maintainer.** Playing *Rampant, fixed* by Dimm2101, based on *Rampant* by Veden, gave me the idea for this project. I wanted to see whether AI models running on a player's own computer could make Factorio's enemies better at learning where and how to attack. I used AI assistance to develop, document and test Enemy Director. [Rampant](https://mods.factorio.com/mod/Rampant) · [Rampant, fixed](https://mods.factorio.com/mod/RampantFixed)

I welcome bug reports, ideas and pull requests. If a group makes a surprising choice, tell me what you saw, which mods you used and what you expected. I review reports and proposed changes for feasibility and fit before merging improvements. [Open an issue](https://github.com/Peckerhacker10203/enemy-director/issues/new) · [Pull requests](https://github.com/Peckerhacker10203/enemy-director/pulls)

## Playing

This branch documents **Enemy Director 0.8.2**. It supports the Factorio **2.0 series from 2.0.77**. The server tests used 2.0.77. The Director operates on **Nauvis**, including with Space Age enabled. Back up your save before changing your mod set. On GitHub, choose the game mod and host package from the **same release**. Check its version before using these instructions. [Published releases](https://github.com/Peckerhacker10203/enemy-director/releases)

- **Hosting or playing solo on Windows x64?** Choose the ZIP with `-host_` in its name. Close Factorio, extract the entire ZIP and run `Start.cmd`. It includes the game mod. On first setup the launcher checks for the Microsoft .NET 10 Desktop Runtime (x64), downloads the model weights and inference runtime, and starts Factorio through Steam. Use `Start.cmd` for later hosting sessions too.
- **Joining from Windows or Linux?** Choose the smaller game ZIP, copy it into your Factorio mods folder, leave it zipped and enable Enemy Director. Match the host’s Factorio version, active mods and required DLC.

The model workers start when the host loads a map with the Director enabled. Open **Enemy Director** on the map and look for **Decision models ready**. Leave **Combat test without models** off for regular play. Game admins can change the difficulty during a game. If a group does something unexpected, use **Save support report** while the map is open. [Installation and troubleshooting](docs/publication/Portal-FAQ.md)

## Who decides what?

![On the Windows host, Liquid d1-2B chooses colony operations and Laya 421M handles group tactics. In Compact mode Liquid handles both. An optional Mother Brain can give the colony a strategic order. Factorio validates the choices.](docs/publication/gallery/decision-roles.png)

If you drive past a raiding party, the group may get a chance to intercept you. By the time its tactical model answers, you may already be out of reach. Factorio checks that the proposed move is still possible before it changes the group's orders.

With **Mother Brain off**, Liquid can still scout, save for a raid and coordinate several fronts. From Medium difficulty onward, with **Use past experience** enabled, it can send a scout to test an alternative route and follow up if the scout returns. Pollution around known nests and witnessed nest losses can increase the wave budget. In a developed Nightmare game with the default limits, a colony with enough credits and recruits can field three groups of 60 at once. Hosts with less memory can choose **Compact** using the launcher command in the FAQ. Everyone joining uses the same game ZIP. [Compact setup](docs/publication/Portal-FAQ.md#can-i-run-just-one-local-model) · [Three-front server test](docs/publication/Testing.md#check-campaign-behavior-and-timing)

## What Mother Brain changes

Save an OpenAI-compatible endpoint in a profile on the Windows host, then select that profile on the map. When the colony can afford to act, new observations or a savings threshold can prompt a plan. A **focus** order gives a reachable target priority over competing raids from nests in the same sector. A **reserve** order temporarily protects credits while Liquid chooses what to do with the spending allowance. Emergency defense remains available.

![In a Factorio 2.0.77 test, Qwen chose to reserve credits. Factorio protected 75 credits and capped two raid options at six animals each. Liquid sent four on one raid. The group reached and damaged its objective.](docs/publication/gallery/reserve-order.png)

With **Use past experience** enabled, Mother Brain can save a lesson from a reported mission for later planning. Its host profile and the map setting control whether it also receives sketches of observed sectors. You can trace a recommendation through to the group's choice and reported outcome in the support report. [Mother Brain setup and privacy](docs/publication/Portal-FAQ.md#how-do-i-enable-mother-brain) · [Recorded reserve order](docs/publication/gallery/reserve-trace.json)

## How the colony learns at a front

With **Use past experience** enabled, the mod compares recent, witnessed attacks on similar targets at the same front. It weighs damage to the objective, losses and credits spent to decide which mix of biters and spitters to request next. The nests still have to supply the animals. This learning lives in the save and works with either local model setup.

![In the controlled radar trials, a spitter-heavy group dealt the most damage across water. A biter-heavy group did best where it could surround the radar on dry ground.](docs/publication/gallery/learning-from-a-front.png)

The six waves in the figure were sent in a fixed order to compare the three mixes fairly. In separate encounters the colony chose its own mix for nine waves at each radar. Across five test layouts, seven of ten fronts showed a repeatable preference. The other three had too little evidence to declare a winner. In play the colony can revisit an earlier choice as the defenses change. [Reference trials](docs/publication/gallery/front-trials.json) · [Five-layout results and test method](docs/publication/Testing.md#test-what-the-brood-learns)

Scouts bring back dated sightings of targets and defenses. If a distant party disappears, the nest records that it lost contact. When the colony witnesses repeated melee losses on the approach, it can research faster biters. Losses after the attackers reach the target can favor tougher biters. Siege range upgrades depend on which counterweapons the opposing player forces can build and supply.

On **Hard** and **Nightmare**, nests can relay sightings and unlock tactics such as staggered approaches or a breach reserve. With enemy expansion enabled, an isolated daughter nest can send a messenger to another supplier. Its supplies arrive only if the convoy reaches home. Players can watch for incoming groups on radar or connect a powered **Swarm sensor** to their circuit network. **Rampant Arsenal (Fork)** is the recommended combat integration. The compatibility guide covers it and the four other optional mods. [Gameplay and combat-mod compatibility](docs/publication/Portal-description.md#compatibility)

## Development

To build both ZIPs, open PowerShell 7 at the repository root on Windows with the .NET 10 SDK installed. The first command invokes Windows PowerShell 5.1 to match the game ZIP’s release ordering and compression.

```powershell
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.8.2/portal
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The game ZIP is in `out/publication/0.8.2/portal`. The host ZIP and `SHA256SUMS.txt` are in `out/publication/0.8.2/windows`. Run `python qa/publication_archives.py` with Python 3.11 or later to check both packages against the source, including the copy of the game ZIP inside the host. [Reproduce the gameplay checks](docs/publication/Testing.md)

A pull request that raises the version must update the mod manifest, the Factorio build target, both Windows projects and the changelog together. When the maintainer merges it into `main`, GitHub Actions builds the two ZIPs from that commit, verifies them and publishes the release with both ZIPs and their checksums. The workflow checks the public downloads after publication. [Release workflow](.github/workflows/release.yml)

Enemy Director’s original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt)
