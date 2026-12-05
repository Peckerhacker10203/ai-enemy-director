# AI Enemy Director gallery

The images in the order of the mod portal. `results.json` and `breakthrough.json` are written by `qa/war_figures.py`.

**A breakthrough.** The test run in which the mod alone destroyed the most inside the factory. It is the strongest of 100 runs, not a typical one. The map shows the factory with its walls and turrets: what fell before the line was broken, what fell after, and the buildings inside in the order in which they fell. [Plotted data](breakthrough.json)

**Breakthroughs and damage, measured.** Base game, mod alone and mod with the model, 50 runs of each on Factorio 2.0.77 and 2.1.25, all from the same start saves. Shown are the runs in which the factory's line was broken, the groups that came in after the first one, and the value destroyed in the factory, inside all walls and in all. Value is counted in raw resources. The thin lines are 95% intervals. The test is one kind of factory in 25 layouts, at one stage of the game. [Plotted data](../results.json)

**The scouting loop.** One scout's trip, recorded on a test map in Factorio 2.1.25. The scout leaves its nest along the rising pollution and meets a line of gun, flamethrower and laser turrets. It walks along the line without ever entering a turret's reach, finds a gap of 30 tiles, sees a solar panel through it and walks home along its own trail. Its report ties the panel to the gap, so a wave on the panel goes through the gap. To stop this, close every gap of 24 tiles or more and keep buildings out of a scout's sight. [Plotted data](scouting-loop.json)

**Optional role units.** Off by default; only the scout is always there. The seven roles with their colors in five tiers. The colors, reaches and resistances come from the mod's own table. No unit is immune to a turret. [Source](../../../mod/campaign/roles.lua)

**Who decides?** The mod's rules decide everything. With the Windows host, the small local model Liquid d1-2B may answer two questions: where a wave strikes, and what a group that defends a nest does. The rules apply when it is off, late or wrong.

**The way home, around a turret.** One scout's way home, recorded on a test map in Factorio 2.1.25. The test places an unarmed gun turret 20.7 tiles from the scout, inside the 26 tiles it keeps from a gun. The scout backs out along its trail. The test then puts it back where it started, as a scout that lags behind its group would stand. It walks on, goes around the gun at least 27.8 tiles away and delivers its report. [Plotted data](scout-way-home.json)

**What it costs a megabase.** The time of one whole update on a community megabase that makes about 3,000 science packs a minute, without the host: four runs of 3,600 ticks each without and with the mod, taken by turns, on Factorio 2.0.77 and 2.1.25. On the right, the time of the Director's own script over 30,000 ticks. The mod with the model was not measured on this factory. [Plotted data](performance.json)

These are original diagrams for AI Enemy Director. To draw them again, install Pillow for Python and run `python docs/publication/draw_figures.py --font-dir "PATH/TO/Factorio/data/core/fonts"`. They use Titillium Web from the game installation. The role table is read with [`lupa`](https://pypi.org/project/lupa/). [Figure source](../draw_figures.py)
