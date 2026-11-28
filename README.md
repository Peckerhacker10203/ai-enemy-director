# Enemy Director

Enemy Director gives the enemies on Nauvis scouts, a shared budget for raids and a memory of which groups did well at each front. The Windows host runs two local decision models for everyone in the game.

## Playing

Enemy Director 0.7.4 is for the Factorio 2.0 series starting at **2.0.77**, the version used for testing. With Space Age enabled, the Director still operates only on Nauvis. Back up your save before adding, updating or removing the mod.

- **Hosting or playing solo on Windows x64?** Close Factorio, extract the entire host ZIP and run `Start.cmd`. It includes the game mod. On first setup the launcher checks for the Microsoft .NET 10 Desktop Runtime (x64), downloads the model weights and inference runtime, and starts Factorio through Steam. Use `Start.cmd` for later hosting sessions too. [Download the Windows host](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.4/factorio-enemy-director-host_0.7.4.zip)
- **Joining from Windows or Linux?** Copy the game mod ZIP into your Factorio mods folder, leave it zipped and enable Enemy Director. Match the host’s Factorio version, active mods and required DLC. [Download the game mod](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.4/factorio-enemy-director_0.7.4.zip)

The model workers start when the host loads a map with the Director enabled. Open **Enemy Director** on the map and look for **Decision models ready**. Leave **Combat test without models** off to play with the models. [Installation and troubleshooting](docs/publication/Portal-FAQ.md) · [Release notes and checksums](https://github.com/Peckerhacker10203/enemy-director/releases/tag/v0.7.4)

## Who decides what?

![Mother Brain sets strategic priorities, Liquid d1-2B chooses colony operations, and Laya 421M reacts to threats facing a group.](docs/publication/gallery/decision-roles.png)

Factorio offers each model actions that are possible on the map and checks the choice again when the answer arrives. A group can lose its chance to intercept a passing vehicle if the vehicle has already escaped.

Liquid and Laya can direct the colony with Mother Brain switched off. To add Mother Brain, configure an OpenAI-compatible endpoint on the host and select its profile on the map. It can review completed attacks and ask to plan again when the colony reaches a higher wave budget. Sharing sketches of observed sectors is a separate setting. [Mother Brain setup and privacy](docs/publication/Portal-FAQ.md#how-do-i-enable-mother-brain)

## How the colony learns at a front

With **Use past experience** enabled, the mod compares attacks it witnessed at the same front. It considers damage to the objective, losses and credits spent when choosing the mix of biters and spitters to request for a larger raid. The units available at nearby nests determine which mix it can send.

![In the controlled radar trials, a spitter-heavy group dealt the most damage across water. A biter-heavy group did best where it could surround the radar on dry ground.](docs/publication/gallery/learning-from-a-front.png)

The wave order in the figure was fixed so that every mix faced both radar positions under the same conditions. In a separate run, the learner chose the mix for nine waves at each position and came to favor a different mix at each front. In a game it can still try other mixes as conditions change. [Combat measurements](docs/publication/gallery/front-trials.json) · [Test scenario](qa/compat_mods_scenes/matched_waves.lua)

On Hard and Nightmare, witnessed defenses can also unlock tactics such as staggered approaches or a breach reserve. Siege range research takes into account which counterweapons the opposing player forces can build and supply. Players can track approaching groups with radar or connect a powered swarm sensor to the circuit network. [Gameplay and five supported combat mods](docs/publication/Portal-description.md)

## Development

To build both ZIPs, open PowerShell 7 at the repository root on Windows with the .NET 10 SDK installed. The first command invokes Windows PowerShell 5.1 to match the game ZIP’s release ordering and compression.

```powershell
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.7.4/portal
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The game ZIP is in `out/publication/0.7.4/portal`. The host ZIP and `SHA256SUMS.txt` are in `out/publication/0.7.4/windows`. Run `python qa/publication_archives.py` with Python 3.11 or later to check both packages against the source, including the copy of the game ZIP inside the host.

Enemy Director’s original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt)
