# Enemy Director

A scout spots a radar behind your wall. If it gets home, the colony can spend its next wave on that radar. If a turret starts cutting down the attackers, their group can change course before the colony plans another raid. Enemy Director gives the enemies on Nauvis both kinds of decision.

**Joining a game?** Match the host’s Enemy Director release. Copy its game mod ZIP unopened into your Factorio mods folder and enable it. Windows and Linux players use the same file. [Enemy Director releases](https://github.com/Peckerhacker10203/enemy-director/releases)

Enemy Director is a free, unofficial community mod. Keep a separate backup before adding, updating or removing it. The project's own code is provided as is under MIT. Mandatory rights and remedies under applicable law remain available. Each player can reopen the player notice in the Enemy Director window.

**Hosting or playing alone on Windows x64?** Choose the ZIP with `-host_` in its name from the same release. Extract the entire package and run `Start.cmd` with Factorio closed. It includes the matching game mod and starts Factorio through Steam. A fresh installation defaults to Dual mode and downloads about 1.55 GB of model weights plus the runtime. Version 0.8.0 also offers Compact mode, which needs about 1.10 GB of weights and runs both roles on one Liquid worker.

The host needs Microsoft's separately installed **.NET 10 Desktop Runtime for Windows x64**. The launcher checks for it and shows the host notice before installing the models. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

## How the colonies fight

* **Laya 421M** reacts for a group already in the field. It can hold its objective, take a feasible detour or withdraw under fire. Factorio verifies that the group, target and order are still valid when the answer arrives.
* **Liquid d1-2B** decides what the colony can do with its available animals and wave credits. It can send a scout, defend a nest or coordinate attacks on different fronts. Pollution at known nests and witnessed nest losses can increase income. In a developed Nightmare game, the default limits allow up to three fronts of 60 animals each when the colony can afford them.
* **Mother Brain** is an optional strategic planner. It receives a compact report when there is a planning opportunity. A host-approved endpoint can compare observed fronts, ask for a route probe or set a savings threshold, then review the outcome of a mission. Hosts can also enable small schematic maps of observed positions. Liquid can organize a campaign with Mother Brain off.

## What the swarm can learn

The colony compares melee-heavy, balanced and ranged-heavy groups at the same front. A group with more biters can do better when it can crowd a target. More spitters can help when attackers must fire across water. The colony uses comparable attacks to guide what it recruits at that front and periodically tries another mix as conditions change.

Hard and Nightmare can also unlock staggered approaches, breach reserves and extended siege range when the evidence and human counterweapons allow it. A fresh force with only a gun turret keeps a usable range advantage over the early reserve spitter.

You have tools to respond. Radar can report moving groups, teammates can claim a contact or request ammunition, and a powered **Swarm sensor** can feed nearby activity into your circuit network. Difficulty can change during a game. Some rules, including recruitment and permission for admins to choose Mother Brain profiles, are set when the map first initializes the mod.

## Compatibility

Enemy Director 0.8.0 requires **Factorio 2.0.77** or a later patch in the **2.0 series**. The game tests ran on 2.0.77. The Director manages enemies on **Nauvis**, including with Space Age enabled. All five integrations are optional to install.

| Mod | What changes |
|---|---|
| **Rampant Arsenal (Fork)** · recommended | Scouts distinguish observed support weapons, artillery and specialized defenses. |
| Combat mechanics overhaul | Obstructed spitter fire and open breaches can change the route a group takes. |
| Bob’s Warfare | Sniper fire and plasma splash present different threats, including splash inside a turret’s minimum targeting range. Requires Bob’s Library. |
| Bob’s Vehicle Equipment | Visible mobile sources can be associated with observed hits. A vehicle’s equipment grid stays private. Requires Bob’s Library. |
| Alien Loot Economy | Director brood inherit loot from their parent units. Alien Loot handles ore drops and kill progression. Requires Quality. |

Open **Enemy Director** on the map to check model readiness or save a support report. Game admins can also adjust difficulty and other live settings there. The FAQ covers first launch, privacy and multiplayer.
