## Which download do I need?

Choose the file for your role from the host’s Enemy Director release. The table shows the filenames for 0.8.0. This version requires Factorio 2.0.77 or a later patch in the 2.0 series. [Published Enemy Director releases](https://github.com/Peckerhacker10203/enemy-director/releases)

| Player | File | Installation |
|---|---|---|
| Joining on Windows or Linux | `factorio-enemy-director_0.8.0.zip` | Copy the ZIP unopened to your Factorio mods folder and enable it. |
| Hosting or playing solo on Windows x64 | `factorio-enemy-director-host_0.8.0.zip` | Extract the ZIP and run `Start.cmd` with Factorio closed. It includes the game mod and starts the game through Steam. |

The default game mod folder is `%APPDATA%\Factorio\mods` on Windows and `~/.factorio/mods` on Linux. When joining, match the host’s Factorio patch, active mods, startup settings and required DLC.

## How do I update an existing host?

Back up your save, close Factorio and extract the new host ZIP to a fresh folder. Run `Start.cmd` there. Setup reuses verified files in your existing installation. If you chose custom folders, run `Install-and-Play.ps1` with the same `-HostDirectory` and `-ModDirectory` as before. Joining players update the game ZIP to match.

## What happens on first launch?

The launcher checks for the Microsoft .NET 10 Desktop Runtime for Windows x64. If it is missing, install the x64 Desktop Runtime and run `Start.cmd` again. After you accept the host notice, a fresh installation defaults to Dual mode. It downloads Laya and Liquid (about 1.55 GB together) plus the selected llama.cpp runtime. If setup is interrupted, run the launcher again to reuse verified files. [Microsoft .NET 10 downloads](https://dotnet.microsoft.com/en-us/download/dotnet/10.0)

The workers start after you load a map with the Director enabled. Open **Enemy Director** and look for **Decision models ready**. Dual mode lists **Laya** and **d1**. Compact mode lists **Liquid tactics** and **Liquid operations**. Keep **Combat test without models** off for model-driven play.

## Why does the panel say “Waiting for host”?

On the hosting PC, close Factorio and restart it through the extracted `Start.cmd` so the game receives the local connection settings. Reload the save and, as a game admin, select **Enemy Director → Check host connection**. **Loading models** means the companion has answered and its workers are starting. Joining players can ask the host to do this.

If the panel says **Enemy Director is disabled on this map**, check **Map rules**. The mod records **Enemy Director for new maps** and **Recruitment on new maps** when it first initializes a new map or an existing save. To change those rules, set them before creating the map or loading a backup from before the mod was added. Director raids need active enemy nests on Nauvis with peaceful mode off.

## Can I run just one local model?

Yes. Close Factorio, open PowerShell in the extracted 0.8.0 Windows host folder and run `.\Install-and-Play.ps1 -ModelMode compact`. Compact mode uses only the Liquid d1-2B weights (about 1.10 GB) plus the runtime. One worker handles both local roles. To restore Laya for tactics, run `.\Install-and-Play.ps1 -ModelMode dual`. Setup keeps your choice on later launches, repairs and updates. Joining players use the same game ZIP in either mode.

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

Use Factorio’s usual save and mod-sync workflow, keeping a backup before changing your mod set. On load, Enemy Director reads the active prototypes and startup settings. Changing the combat rules invalidates earlier weapons knowledge. Rampant Arsenal (Fork) and Rampant, Fixed are separate mods. Rampant, Fixed 2.02.08 itself declares an incompatibility with Combat mechanics overhaul.

## How do I report a problem?

Open **Enemy Director → Save support report** on the affected map. Find `enemy-director-support.json` under Factorio’s `script-output` directory. Include the Factorio version, installed mod versions, difficulty, approximate tick and what happened. For a setup or model problem, run `.\Install-and-Play.ps1 -Action Diagnostics` in PowerShell from the extracted host folder. If you use a custom host directory, include `-HostDirectory` with that path. The command prints the location of the JSON report. Review attachments and remove any API keys, RCON credentials or Factorio account files before sharing.
