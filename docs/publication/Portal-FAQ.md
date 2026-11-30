## Which download do I need?

**Joining someone else's game on Windows or Linux?** Install **AI Enemy Director** in Factorio's Mods menu and sync to the server. Match the host's Factorio patch, mod versions, startup settings and required DLC. The host runs the AI for every player.

**Hosting or playing solo?** Use the Windows x64 host package for your Factorio series. It includes the matching game ZIP. Back up your save, close Factorio, extract the whole host ZIP and run `Start.cmd`. For a manual guest installation, put the smaller game ZIP in your mods folder and leave it zipped.

- **Factorio 2.0.77** · [Game mod 0.20.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.20.20/factorio-enemy-director_0.20.20.zip) · [Windows host 0.20.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.20.20/factorio-enemy-director-host_0.20.20.zip)
- **Factorio 2.1.25 and later 2.1 patches** · [Game mod 0.20.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.20.21/factorio-enemy-director_0.20.21.zip) · [Windows host 0.20.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.20.21/factorio-enemy-director-host_0.20.21.zip)

## What happens on first launch?

The launcher checks for Microsoft's **.NET 10 Desktop Runtime x64**. Install it if prompted, run `Start.cmd` again and read the host notice. In the default Dual mode, setup downloads the two models (about 1.55 GB of weights) and the matching llama.cpp runtime. An interrupted setup reuses verified downloads. The launcher installs the game mod and starts Factorio through Steam. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) · [Windows host guide](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/Windows-Host-Guide.txt)

Load a map with hostile nests on Nauvis. Open **AI Enemy Director** and look for **Decision models ready**. Leave **Combat test without models** off for model-driven play. Mother Brain can stay off.

## What do the pale scouts do?

The **scout biter** is the colony's eyes: fast, fragile, harmless and able to see 40 tiles. It never joins native attacks. Each colony keeps a small stock of scouts.

On Medium and above, a nest that measures your pollution can send a scout up the rising trail, up to about 380 tiles out. At a defended line, the scout walks along it outside turret reach and looks for a weak point. Back home, a building it saw can draw a full-size raid if the group can reach it within 60 seconds of the delivery. The raid marches through the reported gap, if there is one, and confirms its target as soon as it sees it. Where the scouts saw only defended targets, the base gathers a mass assault instead. Scouting has its own slots and recon credits, so it never delays a raid. [The scouting loop in detail](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md#the-scouting-loop)

## How do I stop enemy scouts?

Deny them information. A scout on the pollution trail plans every walk at least 8 tiles beyond the reach of every turret it has seen (16 once its base has lost scouts on every heading within the last five minutes), and it turns home the first time it is hit. Behind a complete line it sees:

- about 14 tiles behind gun turrets,
- about 8 tiles behind laser turrets,
- about 2 tiles behind flamethrower turrets,
- nothing behind rocket turrets.

Stretches of at least 24 tiles between two seen turrets that lie at least 8 tiles outside every seen turret's reach, and buildings no seen turret covers, are what scouts report; open ground beyond the last turret they saw is not. Close those gaps and keep outposts inside coverage. Combat robots, vehicles, spidertrons and you can still catch a scout, and a killed scout reports nothing. Its base avoids that heading for five minutes, and after two losses on similar headings the next scout may come with up to four ordinary units that absorb fire but do not fight.

## What is an assault, and how do I hold one off?

When a base's scouts have seen only defended targets, it breeds a mass assault from its bank: the units its nests spawn at the current evolution, as many as it can fund, up to the largest group a raid may take. The assault aims at the approach where the scouts saw the fewest turrets. It gathers near its nests like a vanilla attack group and goes once it is full and the colony's operation model sends it, or earlier with fewer units when its sighting is about to run out; a sighting stays current for 160 seconds after the scout saw it. At the target it fights its way in like a vanilla attack group. Whether it breaks through or not, the base can start the next one 30 seconds after the last ended, once its scouts deliver a fresh defended sighting.

Strengthen your weakest approach first, because that is where assaults go, and catch scouts before they get home: without a fresh sighting no assault starts. Native attacks continue alongside.

## What should I expect on Default or Death world?

Factorio's **Default** and **Death world** presets set up the world. The Director's **Difficulty** setting, Medium by default, controls its tactics on either preset. Death world gives the same Director more and larger enemy bases and faster evolution, so more nests have animals to spare and more of them sit in your pollution. Which nests can see you, what your defenses let a scout see and where your turret line has gaps still decide the next raid.

## How do the difficulty settings work?

Difficulty can be changed during play.

- **Easy:** 1 raid front, 1 scouting mission at a time, up to 4 recon credits, at least 1 scout in stock, short scouting trips only.
- **Medium:** 1 raid front, 2 scouting missions, up to 6 recon credits, 2 scouts, trail scouts.
- **Hard:** 2 raid fronts, 2 scouting missions, up to 8 recon credits, 2 scouts, trail scouts.
- **Nightmare:** 3 raid fronts, 3 scouting missions, up to 10 recon credits, 3 scouts, trail scouts.

The colony gains one recon credit every 30 seconds. Each scouting trip costs one recon credit and a clutch of two scouts costs two. While the stock holds fewer scouts than one clutch or the minimum, whichever is smaller, and a clutch could start, its two credits are held back, so scouting cannot starve a colony short of scouts. While the stock is below six, Liquid can breed another clutch of two. Under the default limits a raid takes up to 60 animals.

The Director keeps the map's native attack pacing by default. Two optional settings change it:

- **Scale native attack pollution cost and expansion cooldown (all surfaces).** An admin can enable it in the Director window. Easy uses 125% of the save's own values, Medium 100%, Hard 80% and Nightmare 60%. Lower costs buy more native attackers for the same pollution, and shorter cooldowns allow earlier expansion. Disabled pollution or expansion stays disabled. To restore the save's values, turn scaling off and save before removing the mod.
- **Native biter and spitter hatching interval** (startup). It scales the birth interval of base biter and spitter nests by the same percentages and takes effect after a restart. **Map default** leaves it unchanged.

## What are the new enemy variants?

- The pale **scout biter** sees farther than most turrets reach and deals no damage.
- The green **reserve spitter** has a medium spitter's reach. From 30% evolution, a nest short of ranged attackers can hatch a clutch of four. An early, supplied gun turret outranges it.
- The amber **runner biter** has 30% more speed and 20% less health than a big biter.
- The blue **armored biter** has 45% more health and 20% less speed.
- The violet **siege spitter** is a slower big spitter with longer reach, from 80% evolution and only with **Allow siege brood** enabled. A warning announces its range at least 90 seconds before the first eggs can hatch. On Hard and Nightmare with Rampant Arsenal (Fork), Combat Mechanics Overhaul, Bob's Warfare or Bob's Vehicle Equipment, **Siege Range II** adds two tiles of reach, subject to a fresh counter-turret check.

A variant unlocks only when every hostile player force can field a stationary turret that outranges it by at least two tiles. Your exposed outpost may still need that turret, ammunition and power. A turret whose manual priority list covers only the parent species may pass over the new brood: select the turret and run `/enemy-director-target-families`, or bind **Include enemy variants in selected turret priorities**. It extends the existing priorities and preserves circuit-controlled lists.

## Can the colony attack a building from an unfamiliar mod?

Yes. A building a unit has seen, owned by a hostile force and able to take damage, can be a raid target. The Director recognizes infrastructure by the building's Factorio prototype. A working assembler making ammunition has an observable purpose; ammunition stored in a warehouse does not give the warehouse extra priority.

## How do I tell whether a raid actually attacked?

**Wave credits** are spending capacity, not attackers. Even when the colony can afford a large raid, it can scout, wait or choose a smaller one. As an admin, select **Save support report**: its funnel counts scouting missions launched, returned and lost, sightings delivered, leads offered, departed and confirmed, and **paid objective hits**, the hits a funded group landed on the target it was sent against.

## Can I run just one local model?

Yes. In PowerShell, from the extracted Windows host folder, run `.\Install-and-Play.ps1 -ModelMode compact`. Compact downloads 449 MB of Laya 421M weights plus the runtime, and one worker handles both colony operations and group tactics. To return to separate workers, run `.\Install-and-Play.ps1 -ModelMode dual`. Guests use the same game ZIP in either mode.

## What does it cost in UPS and host resources?

**UPS** is the number of simulation updates Factorio completes per second; at 60 UPS a tick has about 16.7 ms. The game mod's Lua work, unit groups and pathfinding use part of that budget. To measure it on your own factory, compare disposable copies of the same save with and without the Director on the same engine, hardware and mods. In a benchmark of the release's test megabase on 2.1.25, run without the host, the game mod's standing cost per tick stayed within run-to-run noise of the same save without it. The cost of play with active model decisions was not measured.

**Model inference** runs in a separate process on the Windows host. It uses system memory and either a supported GPU or CPU time, and it can compete with the game for hardware. Factorio keeps simulating while the models answer and checks each choice again when it arrives. [Release measurements](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/publication/Testing.md#results-scouting-loop)

## Does every player need a GPU or an AI account?

No. Only the Windows host runs inference, on a supported GPU or the CPU. Neither local model needs an AI service account. A host can separately opt into an endpoint for Mother Brain.

## How much control do the models have?

In Dual mode **Liquid** chooses whether the colony scouts, raids, defends, breeds scouts or waits. **Laya** can direct a group under fire or at an opening to continue, change its approach or withdraw. Factorio supplies the list of feasible actions, owns budgets and movement and validates every choice again before applying it. Late answers expire. Individual biters still use Factorio's own movement and combat. The shipped model weights stay fixed. AI assistance was also used in developing, documenting and testing the mod.

## How do I enable Mother Brain?

Mother Brain is an optional strategic planner. It can prioritize a target, concentrate several groups, request more scouting or hold credits for later. The two local models keep running if the planner is off or its endpoint is unavailable.

1. On the host, open PowerShell in the extracted folder and run `.\Install-and-Play.ps1 -Action Profiles`. Supply `-HostDirectory` if you installed to a custom path.
2. Save a profile with the endpoint's OpenAI-compatible base URL, model ID and any credentials it requires. Reload an open map so the companion reads the profile.
3. Select its alias under **Mother Brain host profile**, or **off** to disable it. To let multiplayer admins switch profiles, enable **Allow game admins to select approved Mother Brain profiles** before the map first initializes the Director. The server console can use `/enemy-director-profile <alias>` or `/enemy-director-profile off`.

To send schematic maps, enable vision in the host profile and **Share observed sector sketches with Mother Brain** on the map.

## What data leaves the computer?

Setup downloads model and runtime files from their upstream publishers. The local models process game observations on the host. If the host enables Mother Brain, the selected endpoint receives a compact game report and, if separately enabled, a sketch of observed positions. Its operator can receive and retain this material. With **Use past experience** enabled, Mother Brain also keeps lessons from reported outcomes in a world-specific memory on the host, which the Profiles window manages. API credentials stay in Windows Credential Manager, and admins select approved profiles by alias.

## Can I add a combat mod to an existing save?

The Director works with base Factorio alone, including on Nauvis in Space Age. Run it as the only controller of enemy groups: combining it with another enemy AI mod such as **Enhanced Enemy AI**, **Rampant** or **Rampant, fixed** is unsupported, because two controllers can give the same group different orders. Back up the save and sync the mod list before adding combat content. The Director reads the active prototypes on load and drops outdated weapon knowledge when combat rules change.

- **Rampant Arsenal (Fork)** is the recommended weapons integration. Scouts can tell artillery, support weapons and specialized defenses apart, and modded turrets count with their own reach.
- **Combat mechanics overhaul** can block spitter fire at a wall, which makes an opening worth observing.
- **Bob's Warfare** adds threats such as sniper fire and plasma splash. **Bob's Vehicle Equipment** lets a visible vehicle be linked to the hits it causes while its equipment grid stays private. Both require **Bob's Library**.
- **Alien Loot Economy** adds ore drops and kill progression; Director brood inherits loot from its parent units. Requires **Quality**.

## Why does the panel say "Waiting for host"?

On the hosting PC, close Factorio, relaunch it through the extracted `Start.cmd` and reload the save. As a game admin, open **AI Enemy Director → Check host connection**. **Loading models** means the companion has answered and its workers are starting.

If the Director is disabled, check **Map rules**. The game records **AI Enemy Director for new maps** and **Recruitment on new maps** when the mod first initializes a map, including an existing save. To change those rules, set them before creating a map or loading a backup from before the mod was added. Director raids need hostile nests on Nauvis.

## Why does Active version show older releases?

**Active version** lists the game ZIPs installed in your Factorio profile. Server sync may install an older version a particular save needs. With the game closed, keep the matching game ZIP in the mods directory and move spare versions out of it. The defaults are `%APPDATA%\Factorio\mods` on Windows and `~/.factorio/mods` on Linux. The host setup moves superseded ZIPs beside the mod folder, normally to `mods.enemy-director-archive`.

## How do I update an existing host?

Back up the save and close Factorio. Extract the new matching host ZIP to a fresh folder and run `Start.cmd`. If you chose custom paths, run `Install-and-Play.ps1` with the same `-HostDirectory` and `-ModDirectory`. Guests update the game ZIP to match. Saves from 0.11 keep their scouts in flight, bookings, credits and sightings. When changing Factorio series, open a copy of the save and keep the original with the previous installation.

## How do I report a problem?

While the affected map is open, select **AI Enemy Director → Save support report** and find `enemy-director-support.json` in Factorio's `script-output` directory. An admin's report also shows each model's requests, replies and applied choices, and the scouting funnel. For installation or model problems, run `.\Install-and-Play.ps1 -Action Diagnostics` from the extracted host folder, adding your custom `-HostDirectory` if needed; it prints where the host report is. Include the game and mod versions, difficulty, approximate tick and what you saw. Review attachments before sharing and remove any credentials or account files. [Report a problem](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/issues)
