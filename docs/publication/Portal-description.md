<!--
Mod portal texts for upload. Two fields, limits checked on 2026-11-30:
- Summary: at most 500 characters. Source: https://wiki.factorio.com/Mod_details_API
  (edit_details request body: "summary: Short description of the mod. Max length 500"; title: 1 to 250 characters).
- Description: Markdown. The same page documents no maximum length for "description"
  ("Long description of the mod in markdown format"), and https://wiki.factorio.com/Mod_portal_API lists no limit either.
Paste the text between SUMMARY and DESCRIPTION into the portal's Summary field (484 characters),
and everything after DESCRIPTION into the Description field (4,764 characters).
-->

<!-- SUMMARY -->
Enemy colonies on Nauvis scout before they strike. Pale scouts follow your pollution to the factory, search your turret line for gaps and carry what they saw home. The colony turns their reports into raids and sends mass assaults where your defense looks weakest. Two local AI models choose targets and react under fire, and Factorio checks every order. Joining players need only the mod; solo players and hosts run the models on Windows. Built for clean vanilla Factorio 2.0 and 2.1.

<!-- DESCRIPTION -->
**The biters on Nauvis start scouting.** A pale scout follows your pollution to the factory, walks along your turret line looking for a hole and runs home with what it saw. Soon after, a full raid marches through that gap. Close the gap, catch the scout or keep the factory out of sight: each changes what the colony knows. Ordinary Factorio attacks continue alongside the Director.

## What changes in your game

- **Scouts find the factory.** On Medium and above, polluted nests send scouts up the pollution trail, up to about 380 tiles out. Scouts are fast, fragile and harmless and see 40 tiles. On the trail they keep clear of every turret they have seen.
- **Walls get searched.** At a defended line a scout looks for a stretch of 24 tiles or more between two turrets that lies at least 8 tiles outside turret reach, or a building no turret protects.
- **Sightings become raids.** A delivered sighting can draw a full-size raid if the group can reach the target within 60 seconds of the delivery. The group confirms its target as soon as it sees it and turns back if a turret now covers the gap. A raid into turrets the base has seen gathers first, at least seven strong and one unit for every seen turret on its way.
- **Assaults keep coming.** When scouts see only defended targets, a base breeds a mass assault from its bank, gathers it near its nests like a vanilla attack group and sends it at the approach with the fewest seen turrets, again and again.
- **Losses teach the colony.** A base avoids the heading where it lost a scout for five minutes. After two losses, the next scout can come with up to four escorts.
- **Nests work as a base.** Nests close together share their sightings and raid together, and scouting never takes a raid's place.
- **New brood.** Reserve and siege spitters, runner and armored biters. Each unlocks only when you can field a turret that outranges it.

## How to stop the scouts

Deny them information. A scout on the pollution trail plans every walk at least 8 tiles beyond the reach of every turret it has seen, so a complete line hides what lies behind it: about 14 tiles behind gun turrets, 8 behind lasers, 2 behind flamethrowers and nothing behind rocket turrets. Close the gaps, keep outposts covered and hunt scouts with robots, vehicles, spidertrons or your own gun. A killed scout reports nothing. Assaults go where scouts saw the fewest turrets, so strengthen your weakest side first.

## Start playing

**Joining a multiplayer game?** Install **AI Enemy Director** from Factorio's Mods menu and sync with the host. Windows and Linux both work. The host runs the AI for everyone.

**Playing solo or hosting on Windows x64?** Back up your save, close Factorio, extract the matching host ZIP and run `Start.cmd`. It installs the mod, downloads the local models (about 1.55 GB, or 449 MB in Compact mode) and launches Factorio through Steam. Open **AI Enemy Director** in game and wait for **Decision models ready**.

- **Factorio 2.0.77** · [Game and Windows host 0.20.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.20.20)
- **Factorio 2.1.25 and later 2.1 patches** · [Game and Windows host 0.20.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.20.21)

In the default Dual mode, Liquid d1-2B chooses colony operations and Laya 421M reacts for groups in the field. Compact uses Laya for both. Mother Brain is an optional strategic planner on an endpoint the host chooses. [How the Director works](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md) · [Setup, difficulty and privacy FAQ](https://mods.factorio.com/mod/factorio-enemy-director/faq)

## Compatibility

Built for clean vanilla Factorio. There is no support for other mods for now; other enemy-AI mods are incompatible. The Director works on Nauvis with base Factorio or Space Age. Both editions declare 49 enemy-AI mods incompatible, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**, because two controllers would give the same group different orders. With one of them active, Factorio turns the Director off and the other mod keeps running. Mods that only add enemy types, such as **Bob's Enemies** or **Armoured Biters**, are not blocked, and buildings from other mods can still be raid targets.

AI Enemy Director is a free, unofficial community mod. Its own code is supplied as is under MIT. Third-party terms and mandatory rights under applicable law remain in effect. [License](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/LICENSE) · [Third-party notices](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/legal/Third-party-components.txt)
