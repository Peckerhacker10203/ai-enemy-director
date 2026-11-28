## Which download do I need?

Choose the file for your role from the same release as the host. The names below are for 0.8.0. [Published Enemy Director releases](https://github.com/Peckerhacker10203/enemy-director/releases)

| Player | File | Installation |
|---|---|---|
| Joining on Windows or Linux | `factorio-enemy-director_0.8.0.zip` | Copy the ZIP unopened to your Factorio mods folder and enable it. |
| Hosting or playing solo on Windows x64 | `factorio-enemy-director-host_0.8.0.zip` | Extract the ZIP and run `Start.cmd` with Factorio closed. It includes the game mod and starts the game through Steam. |

## How do I update from 0.7.3?

The previous release paired game mod 0.7.3 with Windows host 0.3.5. Both downloads now use the same version number. Back up your save, close Factorio and extract the new host ZIP to a fresh folder. Run its launcher against your existing installation so setup can reuse verified model files. If you selected custom folders, pass the same `-HostDirectory` and `-ModDirectory` to `Install-and-Play.ps1`. Joining players update the game ZIP to match.

## What happens on first launch?

Close Factorio, extract the host package and run `Start.cmd`. The host uses the separately installed Microsoft .NET 10 Desktop Runtime for Windows x64. If it is missing, follow the launcher instructions to Microsoft's download page. Read the Enemy Director host notice and choose whether to continue. Setup then checks existing files and downloads the pinned Laya and Liquid weights and a compatible llama.cpp runtime. Subsequent launches reuse verified files. The background host waits for an active map before starting the model workers. Use the launcher when hosting again so Factorio receives the required local connection settings.

On the map, open **Enemy Director**. Look for **Decision models ready** and both **Laya** and **d1** ready. Keep **Combat test without models** off for model-driven play. That setting provides a separate rules-based mode for comparing combat behavior. A missing companion leaves model-driven play waiting for a host.

## Can I run just one local model?

Yes. For 0.8.0, open PowerShell in the extracted Windows host directory with Factorio closed and run `.\Install-and-Play.ps1 -ModelMode compact`. Setup downloads Liquid d1-2B and runs both roles through one worker. The map panel identifies Liquid as the tactical and operational model. To restore Laya as the tactical model, run `.\Install-and-Play.ps1 -ModelMode dual`. The host remembers the choice for later launches. Joining players use the same game ZIP in either mode.

## Does every player need a GPU or an AI account?

Only the Windows host runs inference. The host setup supports local GPU runtimes and a CPU fallback. Reaction times vary with hardware and game load. A joining player needs the same Factorio patch, the same game mods and their required DLC. The two local models work without an account at an AI service.

## How do I enable Mother Brain?

On the Windows host, run `.\Install-and-Play.ps1 -Action Profiles` in PowerShell from the extracted companion folder. Save a profile containing the endpoint’s OpenAI-compatible base URL, model ID and any required credentials. In the game's map settings enter the saved alias under **Mother Brain host profile**. Use **off** to disable it. For live changes by multiplayer admins, enable **Allow game admins to select approved Mother Brain profiles** before the map first initializes the Director. An authorized server console can use `/enemy-director-profile <alias>` or `/enemy-director-profile off`.

The planner runs when an eligible planning opportunity arises. The timing depends on available wave credits, recruits and observations. If the endpoint is slow or unavailable, the two local decision roles can continue running. For an endpoint that supports images, enable vision in the host profile and **Share observed sector sketches with Mother Brain** on the map. **Save support report** records the plan, selected mission and evidence from the returning group when available.

If the host log reports `response-truncated` or `timeout` for a reasoning model, try a longer timeout in that profile. Starting at 20 seconds the host allows a larger output budget for planning when the context size permits it. In a live Factorio test a 28-second test profile let Qwen return a reserve order that the game applied. After a temporary service failure, the host spaces out after-action reviews so the next planning opportunity has priority.

## What data leaves the computer?

The Windows companion fetches model and runtime files from their upstream publishers during setup. Laya and Liquid process game observations on the host. The optional Mother Brain receives a compact game report at the endpoint the host selects. When enabled, image sharing sends a schematic of observed sectors. The endpoint operator can receive and retain what is sent to that service. The host stores API credentials in Windows Credential Manager. Other players select an approved profile by its alias.

## How much control do the models have?

Factorio builds a list of legal options for each decision and checks the selected option again before applying it. The models can direct existing groups within that list. A response that arrives after its deadline, or selects a move that has become impossible, is discarded. The simulation owns budgets, research prerequisites and movement commands.

AI assistants were also used during development, documentation and testing. The gallery diagrams are drawn from the decision rules and from measurements in Factorio.

## Can I add a combat mod to an existing save?

Use Factorio’s usual save and mod-sync workflow, keeping a backup before changing your mod set. On load, Enemy Director reads the active prototypes and startup settings. Changing the combat rules invalidates earlier weapons knowledge. Rampant Arsenal (Fork) and Rampant, Fixed are separate mods. Rampant, Fixed 2.02.08 itself declares an incompatibility with Combat mechanics overhaul.

## How do I report a problem?

Open **Enemy Director → Save support report** on the affected map. Find `enemy-director-support.json` under Factorio’s `script-output` directory. Include the Factorio version, installed mod versions, difficulty, approximate tick and what happened. For a setup or model problem, the Windows host can also export companion diagnostics. Review any attachments before sharing them. Never post API keys, RCON credentials, or your Factorio account files.
