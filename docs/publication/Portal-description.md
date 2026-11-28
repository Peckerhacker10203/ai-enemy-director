Local AI models direct the enemy colonies on Nauvis. A scout that makes it home can reveal a gap in your defenses. Liquid can send a wave there, and Laya can redirect an exposed group while the fight is still happening. The colony compares damage and losses at that front before recruiting the next wave. An optional Mother Brain can compare observed fronts, concentrate several groups on one exposed factory or keep credits for a later operation.

**Joining on Windows or Linux?** Install **AI Enemy Director** from the in-game Mods menu and sync with the host. Only the Windows host or solo player needs the companion. Choose the downloads for your installed Factorio series.

- **Factorio 2.0.77 (Legacy)** · [Game mod and Windows host](https://github.com/Peckerhacker10203/ai-enemy-director/releases/tag/v0.10.20)
- **Factorio 2.1.25 and later 2.1 patches** · [Game mod and Windows host](https://github.com/Peckerhacker10203/ai-enemy-director/releases/tag/v0.10.21)

Each release contains one game ZIP and one matching Windows host ZIP. **Active version** in Factorio lists the copies installed in your profile. Keep the game ZIP for your series in the mod directory. Older copies can be kept outside that directory for an older save or server.

AI Enemy Director is a free, unofficial community mod. Keep a separate backup before adding, updating or removing it. The project's own code is provided as is under MIT. Mandatory rights and remedies under applicable law remain available. Each player can reopen the player notice in the AI Enemy Director window.

**Hosting or playing alone on Windows x64?** Choose the ZIP with `-host_` in its name from the same release. Extract the entire package and run `Start.cmd` with Factorio closed. It includes the matching game mod and starts Factorio through Steam. A fresh installation defaults to Dual mode and downloads about 1.55 GB of model weights plus the runtime. Compact mode downloads 449 MB of Laya 421M weights and runs both roles on a single worker.

The host needs Microsoft's separately installed **.NET 10 Desktop Runtime for Windows x64**. The launcher checks for it and shows the host notice before installing the models. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

## How the colonies fight

* **Laya 421M** reacts for a group already in the field. It can hold its objective, take a feasible detour or withdraw under fire. Factorio verifies that the group, target and order are still valid when the answer arrives.
* **Liquid d1-2B** decides what the colony can do with its available animals and wave credits. It can send a scout, defend a nest or coordinate attacks on different fronts. Pollution at known nests and witnessed nest losses can increase income. In a developed Nightmare game, the default limits allow up to three groups of 60 when enough recruits and credits are available. They can converge on one observed objective or attack separate fronts. A visible, destructible hostile building with a stable Factorio entity ID can be a target, including modded buildings, belts, pipes and rails. The colony compares cover along the approach and at the objective. Newly observed defenses can send a proposed raid back for another decision. A returning scout can check whether striking a power pole actually interrupted production.
* **Mother Brain** is an optional strategic planner. It receives a compact report when there is a planning opportunity. A host-approved endpoint can compare observed fronts, ask for a route probe or set a savings threshold, then review the outcome of a mission. Hosts can also enable small schematic maps of observed positions. The local operations worker can organize raids with Mother Brain off.

## What the swarm can learn

The colony compares melee-heavy, balanced and ranged-heavy groups at the same front. A group with more biters can do better when it can crowd a target. More spitters can help when attackers must fire across water. The colony uses comparable attacks to guide what it recruits at that front and periodically tries another mix as conditions change.

Exposed electricity generation, distribution and storage have high strategic value. A scout can recognize a working modded assembler making ammunition from the recipe's actual output. Oil extraction and the production of compatible turret fuel also matter. Coverage along the route influences which of these opportunities reaches the models. From Medium difficulty onward, a paid group can pass through an observed wall opening and directly attack a building inside. On Hard and Nightmare, Liquid can reassign another paid group to reinforce it. Where two observed gaps lead to the same facility, Liquid can choose between reinforcing one approach, splitting the groups or continuing the existing mission. Laya handles the crossing, and the game checks the route again as the group moves. A group that sees an engineer shoot one of its members can briefly search the last witnessed location before returning to the factory objective.

Hard and Nightmare can also unlock staggered approaches, breach reserves and extended siege range when the evidence and human counterweapons allow it. A fresh force with only a gun turret keeps a usable range advantage over the early reserve spitter.

You have tools to respond. Radar can report moving groups, teammates can claim a contact or request ammunition, and a powered **Swarm sensor** can feed nearby activity into your circuit network. Difficulty can change during a game. Admins can opt in to applying it to Factorio's native attack pollution cost and expansion cooldowns across the save. Hosts can set native biter and spitter birth intervals separately at startup. Both options default to the map's normal behavior. Some rules, including recruitment and permission for admins to choose Mother Brain profiles, are set when the map first initializes the mod.

## What happened on a fortified megabase?

On separate copies of the same factory, three groups of 60 were sent to the same three perimeter positions before and after changing how they choose a gathering point. On Factorio 2.0.77, damage to original player buildings rose from 132 to 208.8. On 2.1.25 it rose from 1,140 to 1,776 and two buildings were destroyed. All 180 attackers died in each run. None hit the three designated laser turrets. The new gallery panel shows how many animals were alive together between departures.

In a separate run, 31 nests hatched 172 animals. After keeping their guards, they could supply a raid of 60. With the original laser powered, Liquid chose a scout. The colony paid for one animal and the scout was lost. [Megabase trials, model choices and timings](https://github.com/Peckerhacker10203/ai-enemy-director/blob/v0.10.21/docs/publication/Testing.md#three-groups-of-60-on-the-community-megabase)

## Compatibility

Both editions direct enemies on **Nauvis**, including when Space Age is enabled. The native compatibility tests covered Factorio **2.0.77** and **2.1.25** with the combat mods below installed individually and together. Each integration is optional. The 2.1 menu marks Rampant Arsenal (Fork) as recommended. On 2.0 the recommendation appears in the description.

* **Rampant Arsenal (Fork)** is recommended. Scouts distinguish support weapons, artillery and specialized defenses.
* **Combat mechanics overhaul** can obstruct spitter fire and make an open breach valuable.
* **Bob's Warfare** adds threats such as sniper fire and plasma splash. Requires Bob's Library.
* **Bob's Vehicle Equipment** lets the colony associate observed hits with a visible vehicle. Its equipment grid stays private. Requires Bob's Library.
* **Alien Loot Economy** handles ore drops and kill progression. Director brood inherit loot from their parent units. Requires Quality.

To expand the **manual target priorities** of one of your turrets, select a turret within reach and run `/enemy-director-target-families`. You can also bind **Include enemy variants in selected turret priorities** in Controls. The command adds Director brood variants for the enemies already selected. Existing priorities keep their order, and turrets using a circuit-controlled list keep their circuit settings.

Open **AI Enemy Director** on the map to check model readiness or save a support report. Game admins can also adjust difficulty and other live settings there. The [FAQ](https://mods.factorio.com/mod/factorio-enemy-director/faq) covers first launch, privacy and multiplayer.
