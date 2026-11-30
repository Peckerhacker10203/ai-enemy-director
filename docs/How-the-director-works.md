# How the Director works

Every attack the Director plans starts with something a living enemy saw. A scout spots a building and carries the sighting home. The colony decides whether a raid on it is worth the animals, and Factorio checks the choice again before a group leaves. Nothing is read from the map that no unit has seen, and a nest only measures pollution at its own position.

**The loop:** sighting → report delivered at the base → raid offered and chosen → the paid group hits its objective.

![A scout trip recorded on a test map: the scout follows the rising pollution to a turret line, walks along it outside the reach of every gun, flamethrower and laser turret, looks through a 30-tile gap at a solar panel and walks home. Its report ties the panel to the gap, so a raid on the panel goes through the gap.](publication/gallery/scouting-loop.png)

## The scouting loop

**1. A stock of scouts.** The pale scout biter is built for reconnaissance: 15 health, 40 tiles of vision, fast, no damage, and it never joins native attacks. Each colony keeps a minimum stock and hatches a clutch of two automatically, for two recon credits, when it drops below. While the stock, eggs included, is below six, Liquid can also choose to breed another clutch of two. [Scout unit](../mod/data.lua) · [Scout stock](../mod/campaign/brood.lua)

**2. Following the pollution.** On Medium and above, nests that measure pollution can send a trail scout. It walks in 32-tile legs, measures pollution at its position and at five probe points ahead and turns toward the strongest rise, for up to 12 legs (about 380 tiles). Easy keeps short scouting trips. [Trail scouting](../mod/field/trail.lua)

**3. Searching a defended line.** Every leg is planned at least 8 tiles beyond the reach of each turret the scout has seen; walking can drift it a tile or so closer, never into reach. When no heading forward is safe, the scout has found a defended line: it follows the line outside turret reach and looks for a weak point, a stretch of at least 24 tiles that no seen turret's reach comes within 8 tiles of, or a building no seen turret covers.

**4. Bringing the report home.** A scout keeps every target it sees, up to 24 per trip, ranked by the turrets it saw covering each one, then by purpose and distance. It turns home when it sees an unguarded building worth attacking, when its time runs short or when its route ends, and delivers at the nearest living nest of its base. [Scout reports](../mod/field/intelligence.lua)

**5. From sighting to raid.** A delivered sighting can draw a full-size raid, a *lead*, if the group can reach the target within 60 seconds of the delivery. The group musters and marches, through the weak point if the target was seen through one. It confirms the target as soon as its carrier sees it, with or without a dated report, and attacks it; a large lead that has not confirmed it when the window closes turns home. If the target changed or a turret now covers the gap, the lead ends and the base updates its notebook. A lead whose straight march or goal lies in the reach of turrets the base has seen gathers first, with at least seven units and one for every such turret, or waits while the base gathers an assault; when its leading unit falls, the next one leads on. Every lead fights its way in like a vanilla attack group at its target (it attacks the area around it, turning on the enemies it meets); on the way through a scouted gap or approach it fights only outside the reach of seen turrets. A lead is walked again if it ever stands without an order. [Raid recruitment](../mod/campaign/front_recruits.lua)

**5b. Assaults.** When a base's scouts saw only defended targets, it gathers a mass assault at its weakest known approach: the fresh sighting with the fewest seen turrets on the march and at the goal. It hatches its nests' own spawn for the current evolution from the bank, up to the largest group the colony can fund and book, at most the per-group maximum. A sighting stays current for 160 seconds after the scout saw it, and an assault starts only on one that still leaves time for the map's minimum group gathering time, the muster and the march. Like a vanilla attack group it gathers for at least that minimum and goes when it is full, or, with the floor it can reach (early in a game fewer than seven), at the maximum gathering time. On the last update its sighting allows, it turns to another sighting of the same area that still holds, if one exists, and keeps gathering; otherwise it goes with the units present, even before the minimum gathering time. If its target is gone, it turns to the freshest sighting of the same area, or else to the weakest approach. A muster (of an assault or any large raid) counts the units within the map's group radius for its size and advances once three quarters of them are present, or at the deadline that gives its farthest recruit time to arrive. Concurrent assaults share the bank and never count each other's units, and an assault always leaves the nursery room for the next scout clutch. The operation model still decides to launch it. Like every lead it fights its way in, attacking the enemies it meets as a vanilla attack group does. Survivors who come home after taking fire feed the raid trials that shift the next mix between biters and spitters. The next assault can start half a minute after the last one ended, however it went, once the scouts have delivered a fresh defended sighting. While a base gathers, its unguarded leads still go. [Assaults](../mod/campaign/assault.lua)

![An assault recorded in an engine test on a test map: the base's only sighting is a solar panel under two gun turrets. Its nests hatch 24 units beside them, the assault gathers from 20 to 44 units, and the 44 march and destroy the panel.](publication/gallery/assault.png)

**6. Learning from losses.** A base that loses a scout records the heading it sent the scout on, not where or how it died. For five minutes, new trails avoid headings within 45 degrees of it. After two losses within 45 degrees of each other, the colony can send a scout with up to four ordinary units that absorb fire but do not fight. Only the scout carries the report.

<details>
<summary>Trail scouting in detail</summary>

- **Origin.** The wave census already reads pollution at each nest's own position. The most polluted nests with a scout in stock take turns as trail origins, so no single nest holds the place. Only a nest whose ground leads three legs, 96 tiles, away can be an origin: a nest on an island or on a shore that water closes sends no trail scouts. A trail that cannot start, escorted or not, is not offered again from that nest for 30 seconds.
- **Legs.** The first leg leaves toward the most polluted of twelve probe points around the nest, one every 30 degrees, skipping recently lost headings; an escorted scout instead sets out along its lost route. After that, at each leg end the scout compares the pollution where it stands with five probe points 32 tiles out, from 60 degrees left to 60 degrees right, all within its vision. It never turns more than 90 degrees from its mean outbound heading. Two legs without a rise end the outbound trip.
- **Caution.** A leg is acceptable only if its planned path stays at least reach + 8 tiles from every turret seen on this trip. The scout judges its walk from where it actually stands at every update, out and home, because the engine can lead a group several tiles off its planned path: a walk that is no longer acceptable ends on the spot, and on the way home the scout backs out or goes around rather than cross a turret's margin. A newly visible turret cancels the current leg on the spot. When every heading has a recent loss, the margin grows to 16 tiles. Targets are observed from where they become visible; the scout does not approach them, and it turns home the first time it is hit. Every other scouting trip (search, probe, survey, relay, short scouting), whether a pale scout or an ordinary unit carries it, keeps the same margin from the base's current turret sightings and, when a pale scout carries it, from the turrets it sees on the way (an ordinary unit sees only 30 tiles, inside some turrets' margin), and observes a goal inside it from the farthest safe point on the line toward it. [Caution](../mod/field/trail.lua)
- **Probing.** Along a defended line the scout moves in 16-tile steps, up to eight per side, toward the side with more pollution first. It records every turret it sees and delivers weak points and turret positions as dated observations.
- **Budget and return.** The scout turns home when its elapsed time plus the walk back would exceed the mission budget, and returns along its own leg endpoints.

![A trail scout's way home, recorded in an engine test on a test map: a gun turret appears 20.7 tiles from the scout, inside its 26-tile margin. The scout backs out, walks on when it is put back behind its group, goes around the gun at least 27.8 tiles away and walks home.](publication/gallery/scout-way-home.png)

</details>

## Bases share what they learn

Knowledge belongs to an enemy base, not to a single nest. A new nest joins the base whose first nest lies within 32 tiles, up to 16 nests per base. Its members share one notebook: the best 12 sightings, up to 128 dated turret sightings, weak points and lost routes. A returning scout delivers at whichever living member is nearest, so a report survives the loss of the nest that sent it. A raid recruits from the base's own nests first. [Bases](../mod/field/bases.lua)

## Reconnaissance has its own budget

Scouting never takes a raid front and never delays the next raid. The colony gains one recon credit every 30 seconds of game time. Each scouting trip costs one recon credit and a clutch of two scouts costs two. While the stock, eggs included, holds fewer scouts than one clutch or the minimum, whichever is smaller, and a clutch could start, the clutch's two credits are held back. Scouting trips spend only the credits above them, so they cannot starve a colony short of scouts. Only escorts are paid from wave credits, like any raid unit.

| | Easy | Medium | Hard | Nightmare |
| --- | ---: | ---: | ---: | ---: |
| Raid fronts at once | 1 | 1 | 2 | 3 |
| Scouting missions at once | 1 | 2 | 2 | 3 |
| Recon credits held at most | 4 | 6 | 8 | 10 |
| Minimum scout stock | 1 | 2 | 2 | 3 |
| Trail scouts | no | yes | yes | yes |

Scout stock, trails and lost routes work whether or not **Use past experience** is enabled. If every scout dies, native attacks continue as in the base game. [Wave budget](../mod/campaign/wave_budget.lua)

## Who decides

![Factorio offers observed, affordable choices. Optional Mother Brain strategy can constrain Liquid's mission choices. Factorio checks a raid and recruits a group. Later, Laya can choose a move for that group, which Factorio checks again.](publication/diagrams/decision-path.svg)

- **Liquid d1-2B** chooses colony operations in Dual mode. Factorio builds its menu from what the base has seen and checks wave credits, eligible recruits, the guards each nest keeps and the fronts already committed. Liquid can send a scout, fund a raid or a lead, defend a nest, breed scouts or wait, and on harder settings coordinate several groups. [Mission offers](../mod/campaign/operation_planner.lua)
- **Laya 421M** handles the field. A witnessed event, such as turret fire or an opening in a wall, gives a group a short list of moves. In Compact mode one Laya worker answers both kinds of question. [Turret reactions](../mod/field/turret_reaction.lua)
- **Factorio** owns budgets, pathfinding, movement and combat. It rejects expired replies and checks the current group, order and target before issuing a command. The colony pays for the animals the game actually books. [Reply checks](../mod/inference/map_session.lua)
- **Mother Brain** is an optional strategic planner on a host-selected endpoint. An accepted strategy can give one target priority, concentrate several groups or hold credits for later. Liquid still chooses within that allowance, and the local models carry on if the planner is off or unreachable. [Planning conditions](../mod/campaign/directives.lua)

<details>
<summary>When a wall opens</summary>

From Medium difficulty, a paid group that sees a gap between wall sections and a building beyond it can be offered the crossing. The game checks a path through the opening first. On Hard and Nightmare a second paid group can leave its own mission to reinforce, which needs its own operations decision. Rebuild the wall, add crossfire or remove the target before the answer arrives, and the game drops the move. A recruit earns credit only for an actual hit on the interior objective. [Crossing checks](../mod/field/breach_corridor.lua)

</details>

<details>
<summary>What the colony remembers between raids</summary>

With **Use past experience** enabled, the save keeps up to 16 trials per front across up to 64 fronts. It compares recent, witnessed raids with similar objectives, starting health, group size and cost, scored by damage, survival and time. Repeated results can shift the ratio of biters to spitters the colony requests at that front, and periodic trials revisit other mixes. Which animals actually leave still depends on what the nests can spare. The model weights stay fixed during play. [Trial scoring](../mod/campaign/brood_trials.lua)

</details>

<details>
<summary>Where the models run and what is shared</summary>

One Windows host runs both models and returns choices to the shared simulation, so every player in a multiplayer game sees the same groups and orders. Local models process game observations on the host only. Enabling Mother Brain sends the selected endpoint a compact report of observations, and an observed-sector sketch only if both the host profile and the map allow it. For an admin, **Save support report** records the scouting funnel: missions launched, returned and lost, sightings delivered, leads offered, departed and confirmed, and hits by paid groups on their assigned objectives. [FAQ: privacy and diagnostics](publication/Portal-FAQ.md)

</details>
