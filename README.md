# Enemy Director

Enemy Director gives the enemies on Nauvis scouts, a shared budget for raids and a memory of which groups did well at each front. The Windows host runs the decision models for everyone in the game.

**A note from the maintainer.** Playing *Rampant, fixed* by Dimm2101, based on *Rampant* by Veden, gave me the idea for this project. I wanted to see whether AI models running on a player's own computer could make Factorio's enemies better at learning where and how to attack. I used AI assistance to develop, document and test Enemy Director. [Rampant](https://mods.factorio.com/mod/Rampant) · [Rampant, fixed](https://mods.factorio.com/mod/RampantFixed)

I welcome bug reports, ideas and pull requests. If a group makes a surprising choice, tell me what you saw, which mods you used and what you expected. I review reports and proposed changes for feasibility and fit before merging improvements. [Open an issue](https://github.com/Peckerhacker10203/enemy-director/issues/new) · [Pull requests](https://github.com/Peckerhacker10203/enemy-director/pulls)

## Playing

This branch contains Enemy Director **0.8.0** for the Factorio 2.0 series starting at **2.0.77**, the version used for testing. With Space Age enabled, the Director operates on Nauvis. Back up your save before adding, updating or removing the mod. The public downloads follow the latest published release. [GitHub downloads](https://github.com/Peckerhacker10203/enemy-director/releases/latest)

- **Hosting or playing solo on Windows x64?** Choose the ZIP with `-host_` in its name. Close Factorio, extract the entire ZIP and run `Start.cmd`. It includes the game mod. On first setup the launcher checks for the Microsoft .NET 10 Desktop Runtime (x64), downloads the model weights and inference runtime, and starts Factorio through Steam. Use `Start.cmd` for later hosting sessions too.
- **Joining from Windows or Linux?** Choose the smaller game ZIP, copy it into your Factorio mods folder, leave it zipped and enable Enemy Director. Match the host’s Factorio version, active mods and required DLC.

The model workers start when the host loads a map with the Director enabled. Open **Enemy Director** on the map and look for **Decision models ready**. Leave **Combat test without models** off to play with the models. [Installation and troubleshooting](docs/publication/Portal-FAQ.md)

## Who decides what?

![Mother Brain sets strategic priorities, Liquid d1-2B chooses colony operations, and Laya 421M reacts to threats facing a group.](docs/publication/gallery/decision-roles.png)

Factorio offers each model actions that are possible on the map and checks the choice again when the answer arrives. A group can lose its chance to intercept a passing vehicle if the vehicle has already escaped.

With Mother Brain off, Liquid can save credits for a larger wave, send a scout to test a route and act on the report when the scout returns. Laya handles urgent group decisions while Liquid plans the next mission. Hosts with less memory can choose **Compact** mode, which runs both roles on one Liquid worker. [Model setup](docs/publication/Portal-FAQ.md#can-i-run-just-one-local-model)

To add Mother Brain, configure an OpenAI-compatible endpoint on the host and select its profile on the map. When a mission is affordable, it can compare observed fronts, set a savings target or ask for reconnaissance before committing a wave. A reserve order temporarily protects wave credits. A focus order can defer competing raids on the same front while the chosen target remains reachable. Emergency defense stays available. After a mission, the planner can record a lesson for that front. Sharing sketches of observed sectors is a separate setting. The support report links recommendations to group decisions and records the observed outcome. [Mother Brain setup and privacy](docs/publication/Portal-FAQ.md#how-do-i-enable-mother-brain)

## How the colony learns at a front

With **Use past experience** enabled, the mod compares attacks it witnessed at the same front. It considers damage to the objective, losses and credits spent when choosing the mix of biters and spitters to request for a larger raid. The units available at nearby nests determine which mix it can send.

![In the controlled radar trials, a spitter-heavy group dealt the most damage across water. A biter-heavy group did best where it could surround the radar on dry ground.](docs/publication/gallery/learning-from-a-front.png)

The wave order in the figure was fixed so that every mix faced both radar positions under the same conditions. In a separate run, the learner chose the mix for nine waves at each position and came to favor a different mix at each front. In a game it can still try other mixes as conditions change. [Combat measurements](docs/publication/gallery/front-trials.json) · [Test scenario](qa/compat_mods_scenes/matched_waves.lua)

Returning scouts can carry this knowledge to distant nests. On Hard and Nightmare, witnessed defenses can unlock tactics such as staggered approaches or a breach reserve. Losing melee units on the approach gives different research evidence from losing them after they start dealing damage. Siege range research takes into account which counterweapons the opposing player forces can build and supply. An isolated daughter nest can send a messenger to another supplier and receives supplies only when the carriers reach it. [Gameplay and five supported combat mods](docs/publication/Portal-description.md)

## Development

To build both ZIPs, open PowerShell 7 at the repository root on Windows with the .NET 10 SDK installed. The first command invokes Windows PowerShell 5.1 to match the game ZIP’s release ordering and compression.

```powershell
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.8.0/portal
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The game ZIP is in `out/publication/0.8.0/portal`. The host ZIP and `SHA256SUMS.txt` are in `out/publication/0.8.0/windows`. Run `python qa/publication_archives.py` with Python 3.11 or later to check both packages against the source, including the copy of the game ZIP inside the host. [Reproduce the gameplay checks](docs/publication/Testing.md)

Enemy Director’s original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt)
