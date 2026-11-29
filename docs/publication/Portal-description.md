A scout spots the assembler that makes your ammunition. If it gets home, the colony can send a group through a gap in your wall to reach that machine while the front-line turret is still firing. Cover the gap, intercept the scout, or move production out of sight. Each changes what the colony can see or reach.

**AI Enemy Director (WIP)** gives enemy colonies on Nauvis local AI models for scouting and combat. Ordinary Factorio attacks continue. The Director keeps guards at each nest and spends wave credits on missions. It can wait for recruits, explore a quiet sector or commit several groups to an exposed factory. With **Use past experience** enabled, it remembers which mix of biters and spitters reached a similar target at that front.

## What to watch for

- **A scout near an outpost.** From Medium difficulty, ordinary scouts can spot buildings along the way and carry the sighting home. Intercepting the scout prevents delivery. Radar shows moving groups, and a powered **Swarm sensor** can warn your circuit network at 12 tiles.
- **A second wave through a breach.** On Medium a group can cross an observed gap to reach machinery. On Hard and Nightmare another group can reinforce it. Repairing the wall can close the route.
- **New enemy variants.** Green reserve spitters have a medium spitter's reach. Amber runner biters are fast and fragile. Blue armored biters are slower and tougher. Late violet siege spitters have longer range. The colony can unlock them only after every hostile player force has access to a stationary turret that can damage them from at least two tiles farther away.

## Standard map or Deathworld?

Medium is the default on both presets. In a three-minute Death world encounter on Factorio 2.0.77, the base game lost seven of eight outpost buildings and the Director run lost all eight. On 2.1.25 both lost all eight. On Default the outpost survived the opening three minutes. In a longer 2.0.77 replay, Director recruits recorded 139 hits on their assigned objectives.

On a working megabase, the strongest 30 seconds of fighting dealt more building damage with Dual on both game versions. Most damage came from native groups already in the save. The factory lost more buildings with Dual on one edition and fewer on the other. [Combat episodes, group attribution and performance graphs](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/publication/Freeplay-comparison.md)

## Start playing

**Joining a multiplayer game?** Install **AI Enemy Director** from Factorio's Mods menu. Windows and Linux clients sync to the host. The host runs the AI for everyone.

**Playing solo or hosting on Windows x64?** Back up your save, close Factorio, extract the matching host ZIP and run `Start.cmd`. It includes the game mod, checks for the .NET 10 Desktop Runtime and launches Factorio through Steam. Load a map with hostile nests on Nauvis and open **AI Enemy Director** to check for **Decision models ready**.

- **Factorio 2.0.77 (Legacy)** · [Game and Windows host 0.11.20](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.11.20)
- **Factorio 2.1.25 and later 2.1 patches** · [Game and Windows host 0.11.21](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/releases/tag/v0.11.21)

In the default Dual setup, Liquid chooses colony missions and Laya reacts for groups in the field. Compact uses Laya for both jobs. Mother Brain is an optional strategic planner. It can reserve credits or focus several groups on an observed front. [How the Director works](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/docs/How-the-director-works.md) · [Setup, performance and privacy FAQ](https://mods.factorio.com/mod/factorio-enemy-director/faq)

## Compatibility

Works on Nauvis with base Factorio or Space Age. Use the Director as your only enemy AI controller. Combining it with **Rampant**, **Rampant, fixed** or **Enhanced Enemy AI** is untested and unsupported.

**Rampant Arsenal (Fork)** is a recommended weapons mod. **Combat mechanics overhaul**, **Bob's Warfare**, **Bob's Vehicle Equipment** and **Alien Loot Economy** are optional. Both editions were tested with the combat integrations individually and together. Unfamiliar attackable buildings can qualify as ordinary infrastructure. A warehouse holding ammunition received no extra priority for its contents. [Compatibility and warehouse test](https://mods.factorio.com/mod/factorio-enemy-director/faq)

AI Enemy Director is a free, unofficial community mod. Its own code is supplied as is under MIT. Third-party terms and mandatory rights under applicable law remain in effect. [License](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/LICENSE) · [Third-party notices](https://github.com/Peckerhacker10203/ai-enemy-director-WIP-/blob/main/packaging/legal/Third-party-components.txt)
