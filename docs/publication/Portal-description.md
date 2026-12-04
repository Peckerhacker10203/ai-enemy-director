<!--
Mod portal texts for upload. Two fields, limits checked on 2026-11-30:
- Summary: at most 500 characters. Source: https://wiki.factorio.com/Mod_details_API
  (edit_details request body: "summary: Short description of the mod. Max length 500"; title: 1 to 250 characters).
- Description: Markdown. The same page documents no maximum length for "description"
  ("Long description of the mod in markdown format"), and https://wiki.factorio.com/Mod_portal_API lists no limit either.
Paste the text between SUMMARY and DESCRIPTION into the portal's Summary field and everything after DESCRIPTION into the
Description field. qa/test_publication.py checks the length of the summary.
Upload the gallery in the order of gallery/Captions.md.
-->

<!-- SUMMARY -->
The aliens on Nauvis attack together. Scouts follow your pollution and look for gaps in your walls. Waves gather at home, strike one point with mass, and when a wall falls, others come through the same hole to your production and power. They remember traps and weak spots. Works on its own: the small local AI model on a Windows host is optional. Joining players need only the mod. Built for clean vanilla Factorio 2.0 and 2.1.

<!-- DESCRIPTION -->
**The aliens on Nauvis attack together.** They scout your factory, gather at home, strike one point with everything they have, and when a wall falls, the others come through the same hole.

> **0.30 is a major update, and the mod is still in development.** One of the two local models, the optional planner Mother Brain and part of the old logic are gone, and most of the attack logic is new. The reason is our own tests: the models made the enemy no more dangerous. Today's models are not yet good enough to replace very well written scripts. One decision model, Liquid d1-2B, stays so that it can be tested further with the mod. You do not need it: the mod is complete without it.

## A breakthrough

1. **They gather at home.** Your pollution raises attack groups, as in the base game. A small group now waits at its base until it has the size of a real wave.
2. **They strike one point.** A wave goes where its base saw the fewest turrets, takes down the ones that cover its way and does not turn back.
3. **They recognize the hole.** When a turret or a wall falls in sight of a wave, the colony knows that spot as a way in.
4. **Reinforcements come.** Waves nearby, also those that still wait at home, are called to the hole. They widen it or go through.
5. **Inside, they destroy what keeps you running.** Buildings without turret cover come first, and among them power and running production.
6. **They remember.** A later attack can use the hole again for ten minutes, or until an alien sees it closed. A hole that only killed them is a trap, and their base avoids it for good.

## What it changes, measured

We played the same start saves three times: with the base game, with the mod alone and with the mod and its model. That makes [[runs]] runs of each, on [[seeds]] different factory layouts.

- **The factory's line was broken** in [[broken_base]] runs with the base game, [[broken_alone]] with the mod alone and [[broken_model]] with the model.
- **Destroyed inside the walls**, outposts included, in raw resources per run: [[inside_base]], [[inside_alone]] and [[inside_model]].
- **Destroyed in all**, walls and turrets included: [[value_base]], [[value_alone]] and [[value_model]].
- [[model_verdict]].

So the mod breaks your main line [[line_often]] the base game. The difference to look at is what happens after the wall is open. The test is one kind of factory at one stage of the game, Medium difficulty, 17 minutes per run, with a script that repairs and adds turrets. It says nothing about other stages, long games or your own defenses. [All figures and how we test](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/publication/Testing.md)

## Scouts and how to stop them

On Medium and above, a pale and harmless scout can follow your pollution to the factory, up to about 380 tiles. It sees 40 tiles and walks along your turret line, out of reach, until it finds a gap of 24 tiles or more or a building that no turret covers. What it brings home decides where the next wave goes.

- **Keep them blind.** A complete line hides what lies behind it: a scout sees about 14 tiles past gun turrets, 8 past lasers, 2 past flamethrowers and nothing past rocket turrets.
- **Hunt them** with robots, vehicles, spidertrons or your own gun. A dead scout reports nothing.
- **Strengthen your weakest side first**, cover your outposts and put turrets behind the wall too.
- **Repair a hole at once.** Every wave nearby is on its way to it.

## Role units, if you want them

The attackers are the biters and spitters of the base game. Only the scout is a unit of this mod. Tanks, runners, swarm biters, artillery spitters and biters that resist lasers or fire are ready but **off**, because in our tests they made the attacks no more dangerous. To try them, set **Role units** to **On** in the startup settings. Each has a weakness, none is immune to a turret, and none outranges a laser turret.

## Start playing

**Without the model, or joining a game:** back up your save and install **AI Enemy Director** from Factorio's Mods menu. Windows and Linux both work. The panel says **Waiting for host** when no host program runs. That is fine: the rules of the mod do the work.

**With the model, solo or as host on Windows x64:** back up your save, close Factorio, extract the matching host ZIP and run `Start.cmd`. It installs the mod, downloads the model (1.1 GB) with its runtime and starts Factorio through Steam. Wait for **Decision model ready** in the panel.

- **Factorio 2.0.77** · [Game and Windows host 0.30.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.30.20)
- **Factorio 2.1.25 and later 2.1 patches** · [Game and Windows host 0.30.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.30.21)

**Updating from 0.20?** If you use the host, you need the new host ZIP: the old one does not work with this version. Your save goes on, but it cannot go back to 0.20.

[How the Director works](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md) · [FAQ: setup, difficulty, data](https://mods.factorio.com/mod/factorio-enemy-director/faq)

## Compatibility

Built for clean vanilla Factorio. There is no support for other mods for now; other enemy-AI mods are incompatible. The Director works on Nauvis with base Factorio or Space Age. Both editions declare 49 enemy-AI mods incompatible, among them **Rampant, fixed**, **Enemy Race Manager** and **Enemy AI Enhancement**, because two controllers would give the same group different orders. With one of them active, Factorio turns the Director off and the other mod keeps running. Mods that only add enemy types, such as **Bob's Enemies** or **Armoured Biters**, are not blocked.

AI Enemy Director is a free, unofficial community mod. Its own code is supplied as is under MIT. Third-party terms and mandatory rights under applicable law remain in effect. [License](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/LICENSE) · [Third-party notices](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/legal/Third-party-components.txt)
