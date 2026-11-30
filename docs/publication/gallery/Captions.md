# AI Enemy Director gallery

**Who decides on Nauvis?** Liquid d1-2B chooses what a colony can afford to do. Laya 421M handles short-lived decisions for groups in the field. In Compact mode a single Laya worker handles both roles. An optional Mother Brain can focus several groups on one observed target or reserve credits for a later wave. Factorio checks every order before it goes ahead.

**The scouting loop.** One scout trip recorded on a test map in Factorio 2.1.25. The scout leaves its nest along the rising pollution and meets a line of gun, flamethrower and laser turrets. It walks along the line without ever entering a turret's reach, finds a 30-tile weak point, looks through it, sees a solar panel behind it and walks home along its own trail. Its report ties the panel to the weak point, so a raid on the panel goes through the gap. To stop this, close every gap of 24 tiles or more and keep buildings out of a scout's 40-tile sight. [Plotted data](scouting-loop.json)

These are original diagrams for AI Enemy Director. To regenerate them, install Pillow for Python and run `python docs/publication/draw_figures.py --font-dir "PATH/TO/Factorio/data/core/fonts"`. The renderer uses Titillium Web from the game installation. [Figure source](../draw_figures.py)
