# AI Enemy Director gallery

**Who decides on Nauvis?** Liquid d1-2B chooses what a colony can afford to do. Laya 421M handles short-lived decisions for groups in the field. In Compact mode a single Laya worker handles both roles. An optional Mother Brain can prioritize an observed flank, concentrate several groups on it or reserve credits for a future wave.

**Why Liquid sent a smaller raid.** In this AI Enemy Director campaign, Qwen 3.8 27B asked the colony to keep 75 credits in reserve. One target could otherwise have drawn 24 attackers. With the reserve in place, each of two targets could draw at most six. Liquid sent four to the other target. They reached and damaged it. [Recorded order, spending limits and outcome](reserve-trace.json)

**Which group dealt more damage?** Two identical radars served as targets so that the test could compare group composition across two approaches. Each group had eight units. Across water the six-spitter mix dealt 72 damage. On dry land the six-biter mix could surround the radar and dealt 192 damage. Each mix was tested twice. Separate encounters let the colony choose its own mix. [Controlled and adaptive trials](front-trials.json) · [Five-layout comparison](../brood-comparisons.jsonl) · [Test scenario](../../../qa/compat_mods_scenes/matched_waves.lua)

These are original diagrams for AI Enemy Director. To regenerate them, install Pillow for Python and pass the path to your Factorio installationâ€™s `data/core/fonts` directory to `python docs/publication/draw_figures.py --font-dir`. The renderer uses Titillium Web. [Figure source](../draw_figures.py)
