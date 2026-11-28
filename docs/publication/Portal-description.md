# Enemy Director

A scout spots a radar behind your wall. If it gets home, the colony can spend its next wave on that radar. If a turret starts cutting down the attackers, their group can change course before the colony plans another raid. Enemy Director gives the enemies on Nauvis both kinds of decision.

**Joining a game?** Install Enemy Director through Factorio’s Mods menu and sync the host’s gameplay mods. Windows and Linux clients use the same game ZIP.

Enemy Director is a free, unofficial community mod. Keep a separate backup before adding, updating or removing it. The project's own code is provided as is under MIT. Mandatory rights and remedies under applicable law remain available. Each player can reopen the player notice in the Enemy Director window.

**Hosting or playing alone?** Install the game mod, then get the **Windows x64 companion** from [GitHub Releases](https://github.com/Peckerhacker10203/enemy-director/releases). Extract the host package and run `Start.cmd` with Factorio closed. The companion downloads the two pinned models on first setup and starts Factorio through Steam. The two weights total about 1.55 GB, plus the selected runtime. Only the host needs this download.

The host needs Microsoft's separately installed **.NET 10 Desktop Runtime for Windows x64**. The launcher checks for it and shows the host notice before installing the models. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

## How the colonies fight

* **Laya 421M** reacts for a group already in the field. It can hold its objective, take a feasible detour or withdraw under fire. Factorio verifies that the group, target and order are still valid when the answer arrives.
* **Liquid d1-2B** decides what the colony can do with its available animals and wave credits. It can send a scout, defend a nest or coordinate attacks on different fronts. Pollution at known nests and witnessed nest losses can increase income. In a developed Nightmare game, the default limits allow up to three fronts of 60 animals each when the colony can afford them.
* **Mother Brain** is an optional strategic planner. It receives a compact report when there is a planning opportunity. A host-approved endpoint can prioritize a front and review the outcome of an attack. Hosts can also enable small schematic maps of observed positions. Laya and Liquid work with Mother Brain switched off.

## What the swarm can learn

The colony compares outcomes at the same front. If buying more spitters repeatedly gets more damage out of the same budget, it can change the next group’s composition. Hard and Nightmare can also unlock staggered approaches, breach reserves and extended siege range when the evidence and human counterweapons allow it. A fresh force with only a gun turret keeps a usable range advantage over the early reserve spitter.

You have tools to respond. Radar can report moving groups, teammates can claim a contact or request ammunition, and a powered **Swarm sensor** can feed nearby activity into your circuit network. Difficulty can change during a game. Some rules, including recruitment and permission for admins to choose Mother Brain profiles, are set when the map first initializes the mod.

## Compatibility

Tested on **Factorio 2.0.77**. The Director manages enemies on **Nauvis**, including with Space Age enabled. All five integrations are optional to install.

| Mod | What changes |
|---|---|
| **Rampant Arsenal (Fork)** · recommended | Scouts distinguish observed support weapons, artillery and specialized defenses. |
| Combat mechanics overhaul | Obstructed spitter fire and open breaches can change the route a group takes. |
| Bob’s Warfare | Sniper fire and plasma splash present different threats, including splash inside a turret’s minimum targeting range. Requires Bob’s Library. |
| Bob’s Vehicle Equipment | Visible mobile sources can be associated with observed hits. A vehicle’s equipment grid stays private. Requires Bob’s Library. |
| Alien Loot Economy | Director brood inherit loot from their parent units. Alien Loot handles ore drops and kill progression. Requires Quality. |

Open **Enemy Director** on the map to check model readiness, change live settings or save a support report. The FAQ covers first launch, privacy and multiplayer.
