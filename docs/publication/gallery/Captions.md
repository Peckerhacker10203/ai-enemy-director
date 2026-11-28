# Enemy Director gallery

**Decision orders.** On the Windows host, Liquid d1-2B chooses colony operations and Laya 421M takes tactical decisions for deployed groups. Compact mode runs both roles on one Liquid worker. An optional Mother Brain can set a priority or protect a reserve. Factorio checks whether an order is still possible before applying it to the shared game.

**A reserve order in play.** In a Factorio 2.0.77 session with Enemy Director 0.8.0, Qwen chose to hold a reserve. Factorio protected 75 credits and offered two raids of at most six animals each. Liquid sent four on one of them. The group later damaged its objective. The lowest balance sampled during the reserve was 81 credits. [Recorded order, limits and outcome](reserve-trace.json)

**Group composition.** The same three mixes attacked two radars in Factorio 2.0.77. Each wave had eight small units and 145 ticks to deal damage. The six-spitter group dealt 72 damage across water. The six-biter group dealt 192 on dry ground where it could surround the radar. Repeating each trial produced the same damage.

The six rows come from the controlled trials in Enemy Director 0.7.4. In separate encounters the learner started with an even mix and came to prefer different mixes at the two fronts. Tests during 0.8.0 development reproduced all six rows at the same two sites and compared four more layouts. [Original controlled and adaptive trials](front-trials.json) · [Five-layout comparison](../brood-comparisons.jsonl) · [Factorio test scenario](../../../qa/compat_mods_scenes/matched_waves.lua)

These are original diagrams for Enemy Director. To regenerate them, install Pillow for Python and pass the path to your Factorio installation’s `data/core/fonts` directory to `python docs/publication/draw_figures.py --font-dir`. The renderer uses Titillium Web. [Figure source](../draw_figures.py)
