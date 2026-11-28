# Enemy Director

Enemy Director gives the enemies on Nauvis scouts, a shared wave budget and a memory of what worked at each front. Two decision models run on the Windows host. The game checks their orders, recruits actual animals and synchronizes their actions for every player.

## Playing

Keep a separate save backup before adding, updating or removing Enemy Director. The project's own code is provided as is under MIT. Mandatory rights and remedies under applicable law remain available.

| What you want to do | How to start | Download |
|---|---|---|
| Join on Linux or Windows | Copy the unopened ZIP into your Factorio mods folder and enable Enemy Director. Match the host’s Factorio version, active mods and required DLC. The host runs the models for everyone. | [factorio-enemy-director_0.7.4.zip](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.4/factorio-enemy-director_0.7.4.zip) |
| Host or play solo on Windows x64 | Close Factorio, extract the entire companion ZIP and open `Start.cmd`. The launcher installs the included game mod, sets up the model workers and starts Factorio through Steam. | [factorio-enemy-director-host_0.7.4.zip](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.4/factorio-enemy-director-host_0.7.4.zip) |

Both downloads are for Factorio 2.0.77. [Release notes](https://github.com/Peckerhacker10203/enemy-director/releases/tag/v0.7.4) · [SHA-256 checksums](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.4/SHA256SUMS.txt)

The Windows host uses the separately installed **Microsoft .NET 10 Desktop Runtime x64**. The launcher checks for it and shows the project notice before installation. On a map with enemies, open **Enemy Director** and check that **Laya** and **d1** are ready. Leave **Combat test without models** off for model-driven play. The Director manages Nauvis, including with Space Age installed. The optional Mother Brain accepts a host-configured OpenAI-compatible endpoint. [Installation, profiles and support](docs/publication/Portal-FAQ.md)

## Who decides what?

| Model | When it is asked | Example decision |
|---|---|---|
| **Mother Brain** · optional strategy | A planning opportunity opens, for example when the colony reaches a saved budget threshold. It can also review a completed attack. | Prioritize an observed target, test a route, or save credits and ask again when a larger group is affordable. |
| **Liquid d1-2B** · colony operations | The colony has recruits, wave credits and an operation it can afford. | Scout a sector, defend a nest, or send groups to different fronts. |
| **Laya 421M** · group tactics | A group in the field has a choice, such as reacting to turret fire or a passing vehicle. | Keep attacking the radar, intercept the vehicle, or take a checked detour. |

![How a strategic priority becomes an affordable operation and an order for one group](docs/publication/gallery/decision-roles.png)

Factorio checks each choice against the current map before issuing an order. If a vehicle has escaped or a target has been destroyed, the group can only act on options that still apply. The two local models can run the colony on their own. The host can enable Mother Brain separately and choose whether to share sketches of observed sectors. [Model setup and privacy](docs/publication/Portal-FAQ.md)

## How the colony learns at a front

Biters must reach a target to bite it. Spitters can hit it from a distance. With **Use past experience** enabled, the colony compares witnessed attacks at the same front, accounting for damage, losses and credits spent. It uses the results when recruiting larger groups for an objective or a reported lead. The available animals and budget determine which mix it can actually send.

In the Factorio 2.0.77 combat test below, we gave each group of eight small enemies the same cost of eight credits. A fresh, undefended radar was either within reach on dry ground or across a water channel. We measured how many hit points the radar lost after 145 ticks. Each mix attacked each position twice.

| Waves | Biters / spitters | Across water · HP lost | Dry ground · HP lost |
|---|---|---:|---:|
| 1 and 4 | 4 / 4 | 48 | 160 |
| 2 and 5 | 2 / 6 | **72** | 128 |
| 3 and 6 | 6 / 2 | 24 | **192** |

![Results of equal-cost attacks with different mixes of biters and spitters at two radar positions](docs/publication/gallery/learning-from-a-front.png)

On a fresh run at each position, the learner chose the mix for nine consecutive waves. By the end it favored **six biters and two spitters on dry ground**, where the biters could crowd the radar, and **two biters and six spitters across water**, where the spitters could fire from the bank. It still scheduled occasional comparison waves and started an unfamiliar front with an even split. [Combat measurements and adaptive waves](docs/publication/gallery/front-trials.json)

On Hard and Nightmare, a colony can also invest in a staggered approach or a breach reserve after witnessing the relevant defenses. Siege range research accounts for the defensive weapons each opposing player force can make and supply. Radar contacts and a circuit-network swarm sensor give players ways to respond. [Gameplay and supported combat mods](docs/publication/Portal-description.md)

## Development

Enemy Director **0.7.4** targets Factorio **2.0.77**. The game ZIP follows Factorio’s `name_version.zip` convention and keeps the existing mod ID, `factorio-enemy-director`. This repository builds the 2.0 series and its five optional combat integrations. An earlier 2.1 build (0.6.1) is archived separately. [Factorio mod structure](https://lua-api.factorio.com/latest/auxiliary/mod-structure.html)

Run the following from the repository root in PowerShell 7 on Windows. The first command uses Windows PowerShell 5.1 so the release ZIP uses the same ordering and compression as the tested game download. Building the matching companion also requires the .NET 10 SDK.

```powershell
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.7.4/portal
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The game ZIP is in `out/publication/0.7.4/portal`. The host ZIP and the checksum file for both downloads are in `out/publication/0.7.4/windows`. With Python 3.11 or later, run `python qa/publication_archives.py` to check the release files against the source and print the results as JSON. It checks the filenames, versions, checksums, managed dependencies and the copy of the game ZIP inside the host package.

Enemy Director's original software and associated documentation use the [MIT License](LICENSE). The Windows companion checks the publishers' downloads against its recorded file sizes and SHA-256 hashes. The game, optional mods, libraries and models retain their respective terms. [Component notices](packaging/legal/Third-party-components.txt) · [Download catalog](setup/Catalog.cs)
