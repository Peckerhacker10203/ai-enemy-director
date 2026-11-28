## Which download do I need?

Joining players install the game mod in Factorio. Only a Windows x64 host or solo player needs the companion. For manual installation on GitHub, choose the edition for your game. Each host ZIP contains its matching game ZIP.

* **Factorio 2.0.77** · [Game mod 0.10.20](https://github.com/Peckerhacker10203/ai-enemy-director/releases/download/v0.10.20/factorio-enemy-director_0.10.20.zip) · [Windows host 0.10.20](https://github.com/Peckerhacker10203/ai-enemy-director/releases/download/v0.10.20/factorio-enemy-director-host_0.10.20.zip)
* **Factorio 2.1.25 and later patches in the 2.1 series** · [Game mod 0.10.21](https://github.com/Peckerhacker10203/ai-enemy-director/releases/download/v0.10.21/factorio-enemy-director_0.10.21.zip) · [Windows host 0.10.21](https://github.com/Peckerhacker10203/ai-enemy-director/releases/download/v0.10.21/factorio-enemy-director-host_0.10.21.zip)

The middle number identifies the shared update. The final number identifies the Factorio series. For example, the updates after 0.10.20 and 0.10.21 are 0.11.20 and 0.11.21.

Both hosts use the same model weights. Extract the complete host ZIP and run `Start.cmd` with Factorio closed. Everyone joining needs the same Factorio patch, mod versions, startup settings and required DLC as the host.

## Why does Active version show older releases?

**Active version** shows copies installed in your Factorio mod directory. GitHub’s **Latest** badge identifies the current 2.1 release. Publishing an update to GitHub or the Mod Portal cannot remove ZIPs from a player’s disk. Server synchronization can also install a specific older version needed for that game.

Keep one game ZIP for the series you play in each mod directory. On Windows the default is `%APPDATA%\Factorio\mods`; on Linux it is `~/.factorio/mods`. If you have old copies from manual downloads, close Factorio and move those ZIPs outside the mod directory. Separate mod directories let you keep both game series installed. The Windows host setup moves superseded game ZIPs to a sibling directory named after your mod folder. For the standard `mods` folder, look in `mods.enemy-director-archive`. Restore an older ZIP from that archive when a save or server needs it.

Before changing game series, make a copy of your save. Open the copy in the newer game and keep the original for your 2.0 installation.

## How do the difficulty settings affect native enemies?

Changing **Difficulty** on a running map changes the Director's decisions. Two optional controls also change how Factorio supplies enemies.

* In the Director window, an admin can turn on **Scale native attack pollution cost and expansion cooldown (all surfaces)**. Easy uses 125% of the save's original cost and cooldowns, Medium 100%, Hard 80% and Nightmare 60%. A lower cost allows the same pollution to fund more native attackers. The game still needs eligible enemies and places to expand. Factorio stores these settings across the entire save, including other surfaces. Colonies directed by the mod operate on Nauvis. Disabled pollution or expansion stays disabled, and peaceful Nauvis pauses the scaling. Turn this option off and save **before removing the mod** to restore its managed settings. If an admin changes a managed value manually, the Director yields that part of the map settings until the option is switched off. A peaceful interval or a change of difficulty preserves the admin's edit.
* Under **Settings → Mod settings → Startup**, the host can select **Native biter and spitter hatching interval** and restart Factorio. It scales the base biter and spitter nest types wherever they occur. **Map default** preserves the installed prototypes. This preset applies independently of the live difficulty. At zero evolution with room for new units, the measured median intervals on both supported engines were 451 ticks on Easy, 361 on Medium (also map default), 289 on Hard and 217 on Nightmare. Population limits and evolution still matter on a real map.

The two controls start at map default or off. A host can raise tactical difficulty while preserving the save's population pacing. An admin support report records recent births, how many sampled newborns were eligible for recruitment and paid groups whose orders changed.

## How do I tell whether a large wave actually attacked?

In the Director panel, **Wave credits** are the colony's spending capacity. **Committed animals** counts animals assigned to funded operations. An offer for three fronts of 60 needs 180 credits, eligible recruits, enough open front slots and observed objectives. The colony may still hold its reserves or investigate a site. Even after Liquid selects a large raid, each departure checks the current recruits, guards and objective again. Look for paid departures to see what left the nests, and for hits credited to those groups to see which objectives they reached. Casualties between departures can make the largest living formation smaller than the total number sent.

In an admin support report, compare the choices requested, received and taken for each model. Laya can choose to continue an existing order under fire. A consumed reply can therefore leave the squad moving toward the same target. The recruitment section distinguishes real births from the capped sample checked for eligibility. Its order-change count requires a living paid animal in a group that lost its command.

In the controlled 2.0.77 megabase test, three groups of 60 shared a rear gathering point and all 180 were alive together for 281 ticks. In the ordinary 2.0.77 comparison, the same number left over time and the final build peaked at 102 living recruits. Both runs used specified bookings. [Conditions and measured outcomes](https://github.com/Peckerhacker10203/ai-enemy-director/blob/v0.10.20/docs/publication/Testing.md#three-groups-of-60-on-the-community-megabase)

## How do I update an existing host?

Back up your save, close Factorio and extract the new host ZIP to a fresh folder. Run `Start.cmd` there. Setup reuses verified files in your existing installation. If you chose custom folders, run `Install-and-Play.ps1` with the same `-HostDirectory` and `-ModDirectory` as before. Joining players update the game ZIP to match.

## What happens on first launch?

The launcher checks for the Microsoft .NET 10 Desktop Runtime for Windows x64. If it is missing, install the x64 Desktop Runtime and run `Start.cmd` again. After you accept the host notice, a fresh installation defaults to Dual mode. It downloads Laya and Liquid (about 1.55 GB together) plus the selected llama.cpp runtime. If setup is interrupted, run the launcher again to reuse verified files. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

The workers start after you load a map with the Director enabled. Open **AI Enemy Director** and look for **Decision models ready**. Dual mode lists **Laya** and **d1**. Compact mode lists **Laya tactics** and **Laya operations**. Keep **Combat test without models** off for model-driven play.

## Why does the panel say “Waiting for host”?

On the hosting PC, close Factorio and restart it through the extracted `Start.cmd` so the game receives the local connection settings. Reload the save and, as a game admin, select **AI Enemy Director → Check host connection**. **Loading models** means the companion has answered and its workers are starting. Joining players can ask the host to do this.

If the panel says **AI Enemy Director is disabled on this map**, check **Map rules**. The mod records **AI Enemy Director for new maps** and **Recruitment on new maps** when it first initializes a new map or an existing save. To change those rules, set them before creating the map or loading a backup from before the mod was added. Director raids need active enemy nests on Nauvis with peaceful mode off.

## Can I run just one local model?

Yes. Close Factorio, open PowerShell in the extracted Windows host folder for your game and run `.\Install-and-Play.ps1 -ModelMode compact`. Compact mode uses only the Laya 421M weights (449 MB) plus the runtime. One worker handles both local roles. To add Liquid d1-2B for operations, run `.\Install-and-Play.ps1 -ModelMode dual`. Opening an older Compact installation with the new launcher migrates its shared worker to Laya. Setup keeps cached weights when you switch modes. Joining players use the same game ZIP in either mode.

## Does every player need a GPU or an AI account?

Only the Windows host runs inference. Setup supports local GPU runtimes and a CPU fallback. Reaction times vary with hardware and game load. Both local roles work without an AI service account.

## How do I enable Mother Brain?

Mother Brain is off by default. On the Windows host, run `.\Install-and-Play.ps1 -Action Profiles` in PowerShell from the extracted companion folder. Include `-HostDirectory` if you installed to a custom path. Save a profile with the endpoint’s OpenAI-compatible base URL, model ID and any required credentials. The host reads saved profiles when a map session starts. If the map was already open, reload it.

Select the saved alias under **Mother Brain host profile**, or choose **off** to disable it. To let multiplayer admins switch profiles during play, enable **Allow game admins to select approved Mother Brain profiles** before the map first initializes the Director. The server console can use `/enemy-director-profile <alias>` or `/enemy-director-profile off`.

The planner runs when an eligible planning opportunity arises. The timing depends on available wave credits, recruits and observations. If the endpoint is slow or unavailable, the two local decision roles can continue running. For an endpoint that supports images, enable vision in the host profile and **Share observed sector sketches with Mother Brain** on the map. **Save support report** records the plan, selected mission and evidence from the returning group when available.

If the host log reports `response-truncated` or `timeout` for a reasoning model, try a longer timeout in that profile. Starting at 20 seconds the host allows a larger output budget for planning when the context size permits it. In a live Factorio test a 28-second test profile let Qwen return a reserve order that the game applied. After a temporary service failure, the host spaces out after-action reviews so the next planning opportunity has priority.

## What data leaves the computer?

The Windows companion fetches model and runtime files from their upstream publishers during setup. The local workers process game observations on the host. The optional Mother Brain receives a compact game report at the endpoint the host selects. When enabled, image sharing sends a schematic of observed sectors. The endpoint operator can receive and retain what is sent to that service. The host stores API credentials in Windows Credential Manager. Authorized admins select an approved profile by its alias.

## How much control do the models have?

Factorio builds a list of legal options for each decision and checks the selected option again before applying it. The models can direct existing groups within that list. A response that arrives after its deadline, or selects a move that has become impossible, is discarded. The simulation owns budgets, research prerequisites and movement commands.

AI assistants were also used during development, documentation and testing. The gallery diagrams are drawn from the decision rules and from measurements in Factorio.

## Can I add a combat mod to an existing save?

Use Factorio’s usual save and mod-sync workflow, keeping a backup before changing your mod set. On load, AI Enemy Director reads the active prototypes and startup settings. Changing the combat rules invalidates earlier weapons knowledge. Rampant Arsenal (Fork) and Rampant, Fixed are separate mods. Rampant, Fixed 2.02.08 itself declares an incompatibility with Combat mechanics overhaul.

## How do I report a problem?

Open **AI Enemy Director → Save support report** on the affected map. Find `enemy-director-support.json` under Factorio’s `script-output` directory. Include the Factorio version, installed mod versions, difficulty, approximate tick and what happened. For a setup or model problem, run `.\Install-and-Play.ps1 -Action Diagnostics` in PowerShell from the extracted host folder. If you use a custom host directory, include `-HostDirectory` with that path. The command prints the location of the JSON report. Review attachments and remove any API keys, RCON credentials or Factorio account files before sharing.

### How can I tell whether the models are keeping up?

In an admin support report, `raid_reviews` covers up to twelve 600-tick windows. A scan counts the origins and observed objectives the planner examined. Menu counts show whether the operations worker could choose a direct raid, follow a scout report or launch a joint wave. Cooldowns, unavailable recruits and committed fronts can explain why no raid reached the model. A scan can inspect several candidates, so its counts need not match the number of menus.

For a wall opening, compare `corridor_counts` with `paid_objective_hits`. A checked path, a group physically crossing the wall, an independent reinforcement and a paid recruit damaging its assigned building are separate events. Ordinary native enemy damage can still be visible in the game.

Open **AI Enemy Director** on the map and save a support report. For each role, the game counts replies received, choices taken and actions applied separately. Recent round trips are measured in simulation ticks. A paused or overloaded map changes the relationship between ticks and wall time. Admin reports also include colony and campaign information.

The Windows host support export groups recent observations by anonymous session, model mode and compute backend. Sent replies have wall-clock timing percentiles. Expired requests, requests dropped at capacity and superseded choices appear in separate counters. A reply sent by the host becomes a game action only after Factorio validates it.
