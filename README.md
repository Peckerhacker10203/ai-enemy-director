# Enemy Director

Enemy Director is an unofficial Factorio mod for Nauvis. Its enemies scout your defenses, spend a shared budget on raids and remember which troop mixes worked at each front. Two local decision models run on the Windows host. Factorio checks each order before it recruits units or changes a group's objective.

This source tree contains game mod **0.7.2** for **Factorio 2.0.77** and Windows companion **0.3.4**. With Space Age active, the Director still manages Nauvis.

## Playing

| Player | What to install |
| --- | --- |
| Joining on Windows or Linux | Install the game ZIP. Match the host's Factorio patch, active mods, startup settings and required DLC. The host runs inference for everyone. |
| Hosting or playing solo | On Windows x64 with the Steam edition of Factorio, extract the matching companion ZIP and run `Start.cmd` with Factorio closed. The launcher installs its included game mod, sets up the model workers and starts Factorio. |

Setup downloads Laya 421M and Liquid d1-2B on first use. The weights total about 1.55 GB, plus the runtime selected for your hardware. On the map, open **Enemy Director** and look for **Laya ready** and **d1 ready**. Leave **Combat test without models** off for model-driven play. [Installation, multiplayer and Mother Brain setup](docs/FAQ.md)

## How the models share decisions

| Model | In-game role |
| --- | --- |
| **Laya 421M** | Reacts to a change that affects a group already in the field. Its legal choices can include continuing an attack, taking a detour or withdrawing. |
| **Liquid d1-2B** | Chooses an affordable operation such as scouting, defending a nest or coordinating groups across fronts. The simulation owns the units and the budget. |
| **Mother Brain** (optional) | Reviews observed sectors and past outcomes when a strategic planning opportunity arises. The host configures an OpenAI-compatible endpoint and can opt to share small schematic maps with it. |

![Laya, Liquid and Mother Brain receive different game observations. Factorio checks their orders before applying them.](docs/images/decision-roles.png)

The colony can compare losses and damage at each front before changing its melee and ranged mix. In Hard and Nightmare, evidence and the human players' available counterweapons can unlock specialized brood and attack patterns. [Combat behavior and the five supported combat mods](docs/Gameplay.md)

![Four attacks at the same cost inflicted different amounts of damage when the colony changed the mix of biters and spitters.](docs/images/learning-from-a-front.png)

## Building on Windows x64

Run these commands from the repository root in PowerShell 7. The game ZIP can be built independently. Building the companion also requires the Windows x64 .NET 10 SDK, including its Windows Desktop runtime packs or access to NuGet to restore them.

```powershell
./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.7.2/portal
```

This produces `out/publication/0.7.2/portal/factorio-enemy-director_0.7.2.zip`. Keep the ZIP intact when copying it into Factorio's mods folder.

```powershell
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The second command pairs the game ZIP with the host built by the first. Find `EnemyDirector-Host-Windows-x64-0.3.4-Factorio-2.0.zip` and `SHA256SUMS.txt` under `out/publication/0.7.2/windows/`. The [Windows host guide](packaging/Windows-Host-Guide.txt) covers launching, repair, offline imports and diagnostics.

## License

Enemy Director's original code and documentation are available under the [MIT License](LICENSE). The optional combat mods, AI models, inference runtime and bundled Microsoft components retain their respective terms. See the [component notices](packaging/legal/Third-party-components.txt) and the [pinned download catalog](setup/Catalog.cs). Factorio is a game by Wube Software. Enemy Director is an independent community project.
