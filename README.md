# Enemy Director

Enemy Director gives the enemies on Nauvis scouts, a shared wave budget and a memory of what worked at each front. Two decision models run on the Windows host. The game checks their orders, recruits actual animals and synchronizes their actions for every player.

## Playing

Keep a separate save backup before adding, updating or removing Enemy Director. The project's own code is provided as is under MIT. Mandatory rights and remedies under applicable law remain available.

| What you want to do | How to start | Download |
|---|---|---|
| Join on Linux or Windows | Copy the unopened ZIP into your Factorio mods folder and enable Enemy Director. Match the host’s Factorio version, active mods and required DLC. The host runs the models for everyone. | [Game mod 0.7.3](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.3/factorio-enemy-director_0.7.3.zip) |
| Host or play solo on Windows x64 | Close Factorio, extract the entire companion ZIP and open `Start.cmd`. The launcher installs the included game mod, sets up the model workers and starts Factorio through Steam. | [Windows host 0.3.5](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.3/EnemyDirector-Host-Windows-x64-0.3.5-Factorio-2.0.zip) |

Both downloads are for Factorio 2.0.77. [Release notes](https://github.com/Peckerhacker10203/enemy-director/releases/tag/v0.7.3) · [SHA-256 checksums](https://github.com/Peckerhacker10203/enemy-director/releases/download/v0.7.3/SHA256SUMS.txt)

The Windows host uses the separately installed **Microsoft .NET 10 Desktop Runtime x64**. The launcher checks for it and shows the project notice before installation. On a map with enemies, open **Enemy Director** and check that **Laya** and **d1** are ready. Leave **Combat test without models** off for model-driven play. The Director manages Nauvis, including with Space Age installed. The optional Mother Brain accepts a host-configured OpenAI-compatible endpoint. [Installation, profiles and support](docs/publication/Portal-FAQ.md)

## Colony behavior

Laya 421M makes time-sensitive choices for individual groups. Liquid d1-2B chooses affordable operations across fronts. An optional Mother Brain reviews observations and outcomes when a strategic decision is due. Hosts can opt to send it a small sector sketch. The endpoint and credentials are configured on the host. [Gameplay and supported combat mods](docs/publication/Portal-description.md)

![How the three models share decisions and how Factorio validates the resulting order](docs/publication/gallery/decision-roles.png)

On Hard and Nightmare, a colony can invest in a staggered approach or a breach reserve after witnessing the relevant defenses. Siege range research accounts for the defensive weapons each opposing player force can make and supply. Radar contacts and a circuit-network swarm sensor give players ways to respond.

![Four equal-cost waves caused 48 or 72 damage depending on their spitter count. The preferred mix changed at the observed front.](docs/publication/gallery/learning-from-a-front.png)

## Development

Enemy Director **0.7.3** targets Factorio **2.0.77**. Its internal mod ID is `factorio-enemy-director`. The separate historical 2.1 build (0.6.1) belongs to an earlier feature set. The five combat integrations target the 2.0 branch. [Factorio mod versioning](https://lua-api.factorio.com/latest/auxiliary/mod-structure.html#factorio_version)

Run the following from the repository root in PowerShell 7 on Windows. The first command uses Windows PowerShell 5.1 so the release ZIP uses the same ordering and compression as the tested game download. Building the matching companion also requires the .NET 10 SDK.

```powershell
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -OutputDirectory ./out/publication/0.7.3/portal
./packaging/Build-Windows.ps1
./packaging/Build-PublicWindows.ps1
```

The resulting archives are in `out/publication/0.7.3/portal` and `out/publication/0.7.3/windows`. Enemy Director's original software and associated documentation use the [MIT License](LICENSE). The Windows companion checks the publishers' downloads against its recorded file sizes and SHA-256 hashes. The game, optional mods, libraries and models retain their respective terms. [Component notices](packaging/legal/Third-party-components.txt) · [Download catalog](setup/Catalog.cs)
