# AI Enemy Director

<img align="right" width="112" height="112" src="mod/thumbnail.png" alt="AI Enemy Director emblem showing a rust-red armored alien with an amber eye">

AI Enemy Director runs local AI models on the Windows host to guide enemy colonies on Nauvis. Scouts bring home sightings, the colony decides where to spend its wave credits, and groups can react to incoming fire. What worked at one front influences the next attack there. An optional Mother Brain can plan across fronts.

**A note from the maintainer.** Playing *Rampant, fixed* by Dimm2101, based on *Rampant* by Veden, gave me the idea for this project. I wanted to see whether AI models running on a player's own computer could make Factorio's enemies better at learning where and how to attack. I used AI assistance to develop, document and test AI Enemy Director. [Rampant](https://mods.factorio.com/mod/Rampant) · [Rampant, fixed](https://mods.factorio.com/mod/RampantFixed)

I welcome bug reports, ideas and pull requests. If a group makes a surprising choice, tell me what you saw, which mods you used and what you expected. I review reports and proposed changes for feasibility and fit before merging improvements. [Open an issue](https://github.com/Peckerhacker10203/ai-enemy-director/issues/new) · [Pull requests](https://github.com/Peckerhacker10203/ai-enemy-director/pulls)

## Playing

Match the Factorio version in your main menu to the download below. Each release has a game mod for everyone and a Windows x64 host package for solo players and multiplayer hosts.

- **Factorio 2.0.77 (Legacy)** · [AI Enemy Director 0.10.20](https://github.com/Peckerhacker10203/ai-enemy-director/releases/tag/v0.10.20)
- **Factorio 2.1.25 and later 2.1 patches** · [AI Enemy Director 0.10.21](https://github.com/Peckerhacker10203/ai-enemy-director/releases/tag/v0.10.21)

**Joining on Windows or Linux?** Find **AI Enemy Director** in Factorio’s Mods menu and install the same game version and mods as the host. You can also download the smaller game ZIP from the matching release and leave it zipped. [Factorio Mod Portal](https://mods.factorio.com/mod/factorio-enemy-director)

**Hosting or playing solo on Windows x64?** Back up the save and close Factorio. Extract the matching ZIP with `-host_` in its name and run `Start.cmd`. The launcher requires the .NET 10 Desktop Runtime x64. It installs the included game mod, sets up the local connection and reuses verified model downloads across both editions. The Director operates on Nauvis, including with Space Age enabled. [Windows host guide](packaging/Windows-Host-Guide.txt)

Factorio’s **Active version** lists the mod versions installed in the current profile. Keep one matching game ZIP there. The FAQ explains how to switch series or recover an older version for a multiplayer save. [Version selection](docs/publication/Portal-FAQ.md#why-does-active-version-show-older-releases)

The workers start when the host loads a map with the Director enabled. Open **AI Enemy Director** and look for **Decision models ready**. Leave **Combat test without models** off for regular play. If a group does something unexpected, use **Save support report** while the map is open. [Installation and troubleshooting](docs/publication/Portal-FAQ.md)

Both 0.10 editions let admins scale the whole save's native attack pollution cost and expansion cooldowns with the Director's difficulty. Hosts can separately choose a startup hatching interval for native biter and spitter nests. The defaults preserve the map's original pacing. [Difficulty settings and measured birth intervals](docs/publication/Portal-FAQ.md#how-do-the-difficulty-settings-affect-native-enemies)

## Who decides what?

![On the Windows host, Liquid d1-2B chooses colony operations and Laya 421M handles group tactics. In Compact mode one Laya worker handles both. An optional Mother Brain can give the colony a strategic order. Factorio validates the choices.](docs/publication/gallery/decision-roles.png)

In Dual mode Liquid compares costs, available recruits and routes. Laya receives a shorter set of legal moves for the group in contact. If you drive past a raiding party, the group may get a chance to intercept you. By the time its tactical model answers, you may already be out of reach. Factorio checks that the proposed move is still possible before it changes the group's orders.

With **Mother Brain off**, the local operations model can still scout, save for a raid and coordinate several fronts. From Medium difficulty onward, with **Use past experience** enabled, it can send a scout to test another route and follow up if the scout returns. Pollution around known nests and witnessed nest losses can increase the wave budget.

For a smaller download choose **Compact**. One Laya worker serves both roles with 449 MB of model weights. Dual uses about 1.55 GB. Both setups also need the inference runtime. [Compact setup](docs/publication/Portal-FAQ.md#can-i-run-just-one-local-model)

## How large can a wave get?

On Nightmare, the default limits allow three paid groups of 60. A colony needs enough credits and surplus animals at the nests to launch them. It can send the groups to different objectives or concentrate them on one observed flank. Earlier groups can take casualties while later groups are still assembling. [Three-front and concentrated attack tests](docs/publication/Testing.md#check-campaign-behavior-and-timing)

![In controlled megabase trials, checking visible turrets raised the peak alive together from 72 to 102 on Factorio 2.0.77 and from 81 to 89 on 2.1.25. Damage to existing buildings rose from 132 to 208.8 HP and from 1,140 to 1,776 HP, respectively.](docs/publication/gallery/megabase-waves.png)

The 0.10 builds change where large groups assemble on Hard and Nightmare. They used to gather toward the target. If a visible turret covers that spot, the group now checks whether all recruited species can reach a less exposed spot behind or beside the nest. Each trial above used the same community megabase and its original powered defenses. The test supplied recruits and ordered three raids 300 ticks apart. All 180 attackers eventually died in each run without hitting their assigned laser turrets. A separate test on 2.0.77 explicitly ordered a rear rally and recorded all 180 alive together for 281 ticks.

When Liquid chose the mission itself on the final 2.1.25 build, 79 naturally hatched animals were available after the nests retained their guards. Liquid could send 60 against any one of three targets. It sent a single scout, which departed and was lost. No paid raid hit that perimeter during the 8,400-tick run. [Megabase trials and recorded damage](docs/publication/Testing.md#three-groups-of-60-on-the-community-megabase)

## What Mother Brain changes

Save an OpenAI-compatible endpoint in a profile on the Windows host, then select that profile on the map. When the colony can afford to act, new observations or a savings threshold can prompt a plan. A **focus** order gives a reachable target priority over competing raids from nests in the same sector. A **concentration** order can gather multiple groups at the same observed target. Its groups keep separate rosters and muster before advancing. A **reserve** order temporarily protects credits while Liquid chooses what to do with the spending allowance. Emergency defense remains available. A strategy can also specify what new observation or local supply threshold should trigger a follow-up. Later reports distinguish the plan, the operation chosen by the local model and the animals actually committed.

![In a recorded campaign, Qwen 3.8 27B chose to reserve credits. Factorio protected 75 credits and capped two raid options at six animals each. Liquid sent four on one raid. The group reached and damaged its objective.](docs/publication/gallery/reserve-order.png)

With **Use past experience** enabled, Mother Brain can save a lesson from a reported mission for later planning. Its host profile and the map setting control whether it also receives sketches of observed sectors. You can trace a recommendation through to the group's choice and reported outcome in the support report. [Mother Brain setup and privacy](docs/publication/Portal-FAQ.md#how-do-i-enable-mother-brain) · [Recorded reserve order](docs/publication/gallery/reserve-trace.json)

## How the colony learns at a front

With **Use past experience** enabled, the mod compares recent, witnessed attacks on similar targets at the same front. It weighs damage to the objective, losses and credits spent to decide which mix of biters and spitters to request next. The nests still have to supply the animals. This learning lives in the save and works with either local model setup.

![In the controlled radar trials, a spitter-heavy group dealt the most damage across water. A biter-heavy group did best where it could surround the radar on dry ground.](docs/publication/gallery/learning-from-a-front.png)

The two radars were identical test targets. That let us compare attack groups on different terrain. The six waves ran in a fixed order to compare the three mixes fairly. In separate encounters the colony chose its own mix for nine waves at each radar. Across five test layouts, seven of ten fronts showed a repeatable preference. The other three had too little evidence to declare a winner. In play the colony can revisit an earlier choice as the defenses change. [Reference trials](docs/publication/gallery/front-trials.json) · [Five-layout results and test method](docs/publication/Testing.md#test-what-the-brood-learns)

A discovered, destructible hostile building with a stable Factorio entity ID can be a raid target, including modded infrastructure. The models compare what a site does and what protects the approach. An exposed generator, accumulator or power pole is a high-value target. A working assembler making ammunition, guns or turrets shares the next tier with observed fuel extraction and production for fluid turrets. A working gear factory and an idle ammunition assembler present different evidence. An exposed ordinary machine can still be a better raid than a power station under overlapping fire.

An engineer who fires on a paid group can draw a brief response from Laya. The group searches the spot where a surviving member saw the shot. If the engineer moves, the group resumes its factory objective when that search ends.

**When the wall opens.** From Medium difficulty onward a paid group can spot a gap between surviving wall sections and a target beyond it. Factorio checks a path the animals can see. Laya can take it, pass the remaining front-line turrets and engage the interior target. On Hard and Nightmare a second paid group needs an operational decision from Liquid to leave its own mission and a tactical decision to cross. Rebuilding the wall or covering the approach can spoil the maneuver. When two usable gaps lead to the same observed facility, Liquid can reinforce the first, split the approach or stay on mission. The group checks the chosen gap again. A confirmed hit reported to the nest gives the planners a short-lived reason to check that area again.

Scouts can check whether losing a power pole interrupted a working machine. After repeated observations of a site losing power at the same time of day and recovering in between, the colony can send a scout to test that pattern. Reports expire and contrary observations change the prediction. Two nearby casualties can justify a trial with staggered groups. A witnessed major hit followed by a different finishing hit gives the colony reason to question which damage type caused the losses. Siege research still checks the range and damage of counterweapons available to the human forces.

Nests can relay sightings and unlock tactics such as staggered approaches or a breach reserve. With enemy expansion enabled, an isolated daughter nest can send a messenger to another supplier. Its supplies arrive only if the convoy reaches home. Players can watch for incoming groups on radar or connect a powered **Swarm sensor** to their circuit network. **Rampant Arsenal (Fork)** is the recommended combat integration. [Gameplay and five optional combat integrations](docs/publication/Portal-description.md#compatibility)

## Development

To build both downloads for either game series, open PowerShell 7 on Windows with the .NET 10 SDK. Use Windows PowerShell 5.1 for the game ZIP to match the release compression. This example builds the 2.1 edition.

```powershell
$series = '2.1'
. ./packaging/Windows-Payload.ps1
$version = Get-DirectorReleaseVersion (Get-Location).Path $series
powershell.exe -NoProfile -File ./packaging/Build-Mod.ps1 -FactorioSeries $series -OutputDirectory "out/publication/$version/portal"
./packaging/Build-Windows.ps1 -FactorioSeries $series
./packaging/Build-PublicWindows.ps1 -FactorioSeries $series
python -B qa/publication_archives.py --factorio-series $series
```

Use `$series = '2.0'` for the legacy edition. Each version has its own game ZIP in `portal`, host ZIP and `SHA256SUMS.txt` in `windows`. The archive check verifies the copy of the game mod inside its host ZIP. [Gameplay checks](docs/publication/Testing.md)

GitHub Actions builds both editions and publishes the game and host downloads for each changed target after a versioned merge to `main`. The 2.1 track is eligible for GitHub’s **Latest** badge. The version-specific links above identify both releases. [Release workflow](.github/workflows/release.yml)

AI Enemy Director’s original code and documentation are provided as is under MIT. Mandatory rights and remedies under applicable law remain available. The game, third-party mods, libraries and models retain their own terms. [MIT license](LICENSE) · [Third-party notices](packaging/legal/Third-party-components.txt)
