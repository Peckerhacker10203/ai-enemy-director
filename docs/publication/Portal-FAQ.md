## Do I need the AI model?

No. The mod is complete without it: its own rules gather the waves, choose the targets, find the holes and send the scouts. The panel then says **Waiting for host**, and nothing is missing.

A host program for Windows adds one small model, Liquid d1-2B. It may answer two questions: where a wave strikes, and what a group that defends a nest does. In our tests the model made no difference that stands out from the spread of the runs. It stays in the mod so that it can be tested further.

## What changed in 0.30?

It is a major update.

- **Waves.** The Director now commands the attack groups that your pollution raises. They gather at home, strike one point and call the others when they open a hole. The raids and assaults of 0.20 are gone.
- **Models.** There were two local models and the optional planner Mother Brain. One model is left. Our own tests showed that the models made the enemy no more dangerous, and today's models are not yet good enough to replace very well written scripts.
- **Units.** The attackers are the biters and spitters of the base game. The old special units are gone, only the scout is special. Six new role units are optional and off.
- **Other mods.** The support for combat mods is gone. The mod is built for clean vanilla Factorio.

Everything is still in development. [Changelog](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/mod/changelog.txt)

## Which download do I need?

**Joining a game, or playing without the model?** Install **AI Enemy Director** from Factorio's Mods menu, on Windows or Linux. In a multiplayer game, match the host's Factorio patch, mod versions, startup settings and DLC.

**Playing solo or hosting with the model?** Use the Windows x64 host package for your Factorio series. It includes the matching game mod.

- **Factorio 2.0.77** · [Game mod 0.30.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.30.20/factorio-enemy-director_0.30.20.zip) · [Windows host 0.30.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.30.20/factorio-enemy-director-host_0.30.20.zip)
- **Factorio 2.1.25 and later 2.1 patches** · [Game mod 0.30.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.30.21/factorio-enemy-director_0.30.21.zip) · [Windows host 0.30.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/download/v0.30.21/factorio-enemy-director-host_0.30.21.zip)

## How do I set up the model?

1. Back up your save and close Factorio.
2. Install Microsoft's [.NET 10 Desktop Runtime x64](https://dotnet.microsoft.com/en-us/download/dotnet/10.0) if you do not have it. Most PCs already have the [Visual C++ runtime x64](https://aka.ms/vc14/vc_redist.x64.exe). Setup tells you if it is missing.
3. Extract the whole host ZIP and run `Start.cmd`. It downloads the model (1.1 GB) and the llama.cpp runtime: 26 MB for the CPU, 39 MB for Vulkan, 660 to 770 MB for NVIDIA cards. Then it installs the game mod and starts Factorio through Steam. A download that stopped goes on where it was.
4. Load a map with hostile nests on Nauvis, open **AI Enemy Director** and wait for **Decision model ready**. Leave **Combat test without models** off.

The model needs about 1.5 GB of graphics memory beside the game. With a card below 4,000 MiB, play with the mod alone, or run the model on the CPU with `.\Install-and-Play.ps1 -Action Install -Backend cpu`. [Windows host guide](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/Windows-Host-Guide.txt)

## How do I update from 0.20?

Back up the save first. It goes on in 0.30, but it cannot go back to 0.20.

- **Game mod:** update it in the Mods menu. Scouts, sightings and credits stay. Attacks that were under way in 0.20 end, and their units join the next wave. The old special units that still live in the save become units that fit them. If the panel still shows 0.20 afterwards, the old `Start.cmd` had fixed that version: pick the newest one under **Active version** in the Mods menu.
- **Windows host:** you need the new host ZIP, because the old host does not work with 0.30. Close Factorio, extract the ZIP into a fresh folder and run `Start.cmd`. It keeps the Liquid file you already have. If you chose custom folders, run `Install-and-Play.ps1` with the same `-HostDirectory` and `-ModDirectory`.

Use only the new folder from then on. The old installation with the second model, Laya, stays on your disk as the way back, and setup removes it after a later update. Files of Mother Brain are neither read nor deleted. The [host guide](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/Windows-Host-Guide.txt) says how to delete them. When you change the Factorio series, open a copy of the save.

## Can I remove the mod from a save?

Yes. Back up the save. If you scaled the native attacks in the map settings, turn that off and save. Then remove the mod. Its scouts disappear with it, the attack groups on the way finish their orders, and the base game forms new ones as always.

One known limit: a small group of spitters can stay where its last order ended. It attacks what comes near, but it does not go home.

## What does an attack look like now?

A small group waits at its base until it is a real wave. The wave goes where its base saw the fewest turrets, stops out of their reach and takes down the turrets that cover its way. It does not turn back.

When a wall or turret falls in sight of a wave, waves nearby are called to the hole. They widen it or go through, and inside they go for buildings without turret cover, power and running production first. The hole stays a target for ten minutes, or until an alien sees it closed. A hole that only killed them is a trap, and their base avoids it for good. [The steps in detail](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md#a-wave-step-by-step)

## How do I hold the waves off?

- Strengthen your weakest side first. That is where the waves go.
- Repair a hole at once. Until then, every wave nearby is on its way to it.
- Put turrets behind the wall too. Waves that get in go for uncovered buildings first.
- Cover your outposts. One that stands apart without turrets is an early target.
- Catch the scouts. A base attacks what its own units have seen.

## How do I stop the scouts?

The pale **scout biter** is fast, does no damage and sees 40 tiles. On Medium and above it can follow your pollution for up to about 380 tiles. It stays at least 8 tiles outside the reach of every turret it has seen, or 16 when its base has lost scouts in every direction lately. Behind a complete line it sees:

- about 14 tiles behind gun turrets,
- about 8 tiles behind laser turrets,
- about 2 tiles behind flamethrower turrets,
- nothing behind rocket turrets.

Close gaps of 24 tiles or more. Robots, vehicles, spidertrons and you can catch a scout, and a dead scout reports nothing. Its base avoids that direction for five minutes. After two losses, the next scout can come with up to four escorts. [Scouts in detail](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md#scouts)

## What do the difficulty settings change?

You can change the difficulty during play.

| | Easy | Medium | Hard | Nightmare |
| --- | --- | --- | --- | --- |
| Wave size, from evolution 0 to 1 | 8 to 32 | 12 to 48 | 16 to 64 | 20 to 80 |
| Longest wait at home | 1.5 min | 3 min | 4.5 min | 6 min |
| A hole calls waves within | 96 tiles | 128 tiles | 160 tiles | 192 tiles |
| Scouting missions at once | 1 | 2 | 2 | 3 |
| Scouts on the pollution trail | no | yes | yes | yes |

Three more settings change the native enemies. All of them start at the values of the base game.

- **Scale native attack pollution cost and expansion cooldown** (map setting, admins): Easy 125% of the save's own values, Medium 100%, Hard 80%, Nightmare 60%. Turn it off and save before you remove the mod.
- **Native biter and spitter hatching interval** (startup): the same percentages for how often nests hatch.
- **Role units** (startup): see the next question.

## What are the role units, and how do I turn them on?

Units with a job and a weakness of their own. They are **off**, because in our own test on 24 factories the attacks with them destroyed about as much as those of vanilla units alone. Only the scout biter, which sees far and never attacks, is always there. To try the others, set **Role units** to **On** under Settings > Mod settings > Startup. Factorio restarts for it. Then the colonies choose a mix of them for their attacks, and ordinary nests hatch them too. **Reduced** halves their share in ordinary nests.

Each role comes in five tiers that follow evolution. The last tier exists only on Nightmare difficulty.

- **Tank biter**: slow and tough. Strong against bullets and explosions, weak to lasers and Tesla turrets.
- **Runner biter**: fast and fragile.
- **Swarm biter**: cheap mass, weak to fire and explosions.
- **Artillery spitter**: reaches 16 to 22 tiles and has low health.
- **Laser-resistant biter** and **fire-resistant biter**: each is weak to something else.

No unit is immune to a turret, and none outranges a laser turret. A ranged unit comes only when your force can build a turret that outranges it by two tiles.

A turret with a manual target list may pass over the scouts and the role units. Select it and run `/enemy-director-target-families`, or bind **Include enemy variants in selected turret priorities**. It adds them behind your own priorities.

## What should I expect on Default or Death world?

The preset sets up the world, and the Director's **Difficulty** sets its tactics. It is Medium by default on both. Death world has more and larger enemy bases and faster evolution, so the same Director has more units to work with.

## What does it cost in UPS?

We measured it on a community megabase that makes about 3,000 science packs a minute, without the host. An update took 28.2 ms without the mod and 29.3 ms with it on Factorio 2.1, and 20.5 ms and 20.8 ms on Factorio 2.0 (means of four runs of 3,600 ticks each, taken by turns; the runs of one kind differ by 2 to 3 ms). The script of the Director takes 0.4 ms a tick on average. It works every 15 ticks, for about 6 ms then, and in one of twenty cases for more than 12 to 17 ms. The longest step in 30,000 ticks took 61 ms. Our test PC runs this factory below 60 UPS even without the mod.

The mod's own work, the groups and their pathfinding use part of the time of each tick. To measure it on your factory, compare two copies of the same save with and without the Director.

The model runs in a separate process on the host. It uses system memory, and your graphics card or CPU. The game does not wait for it. [Measurements](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/publication/Testing.md#cost-per-tick)

## Does every player need a GPU or an AI account?

No. Only the Windows host runs the model, on a supported graphics card or the CPU. It needs no account and no service.

## What data leaves the computer?

None of your game. Setup downloads the model and its runtime from their publishers. After that, the model works with what the colony sees, on the host PC.

## Does the Director work with other mods?

Built for clean vanilla Factorio. There is no support for other mods for now; other enemy-AI mods are incompatible. The Director runs on Nauvis with base Factorio or Space Age and gives the enemy groups their orders, and a second enemy AI would give the same group different orders. Both editions therefore declare 49 enemy-AI mods incompatible, among them **Rampant, fixed**, **Enemy Race Manager**, **Enemy AI Enhancement**, **Intelligent Enemy**, **More Enemies** and **Zombie Horde**. If one of them is active, Factorio turns the Director off and the other mod keeps running. The mod portal lists all 49 as conflicts on the Director's dependencies page.

Mods that only add enemy types, such as **Bob's Enemies** or **Armoured Biters**, are not blocked. Buildings from other mods can still be targets. Back up your save before you change its mod list.

## Why does the panel say "Waiting for host"?

No host program answers. If you play without the model, that is how it should be, and the enemy follows the rules of the mod.

If you want the model, close Factorio on the hosting PC, start it through the extracted `Start.cmd` and load the save again. As an admin, open **AI Enemy Director → Check host connection**. **Loading the model** means that the host has answered. **Decision model not available** means that the model could not start. The host report says why, see the last question.

## Why does nothing happen on my map?

Look at **Map rules** in the **AI Enemy Director** window. The game records **AI Enemy Director for new maps** and **Recruitment on new maps** when it first meets the mod on a map, also on an existing save. To change them, set them before you create a map, or load a backup from before the mod was added. The Director needs hostile nests on Nauvis and peaceful mode off.

## Why does Active version show older releases?

**Active version** lists the game ZIPs installed in your Factorio profile. Server sync may install an older version a particular save needs. With the game closed, keep the matching game ZIP in the mods directory and move spare versions out of it. The defaults are `%APPDATA%\Factorio\mods` on Windows and `~/.factorio/mods` on Linux. The host setup moves superseded ZIPs beside the mod folder, normally to `mods.enemy-director-archive`.

## How do I report a problem?

Open the affected map, select **AI Enemy Director → Save support report** and find `enemy-director-support.json` in Factorio's `script-output` folder. The report of an admin also shows the waves, the scouting trips and the questions to the model. For problems with the installation or the model, run `.\Install-and-Play.ps1 -Action Diagnostics` in the extracted host folder. It prints where the host report is.

Add the game and mod versions, the difficulty, the rough time and what you saw. Look through the files before you share them. [Report a problem](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/issues)
