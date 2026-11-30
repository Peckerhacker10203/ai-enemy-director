"""Render the AI Enemy Director gallery panels in Factorio's style with the game's own fonts."""
import argparse
from functools import lru_cache
import json
import math
from pathlib import Path
from PIL import Image, ImageColor, ImageDraw, ImageFont

GALLERY = Path(__file__).with_name("gallery")
BACKGROUND, FRAME, PANEL = "#242323", "#403e3d", "#484645"
LIGHT, EDGE, RECESS = "#686564", "#272626", "#312f2e"
WHITE, AMBER, SUBTLE = "#f5f2ed", "#ffdfae", "#cfcac2"
# Turret reach hues, validated for color-vision separation on the map ground.
REACH = {"gun-turret": ("#c98500", "Gun turrets"), "flamethrower-turret": ("#d55181", "Flamethrowers"),
         "laser-turret": ("#3987e5", "Lasers")}
NEST, SMOG, GRID = "#b5403a", "#6e5641", "#3a3837"
# Release hues for the results panel, validated for color-vision separation on the recess.
CURRENT, PREVIOUS = "#c98500", "#3987e5"
SUPER = 4  # Maps are drawn at four times the panel resolution, then reduced.
font_directory = None


@lru_cache(None)
def font(size, weight="Regular"):
    filename = f"TitilliumWeb-{weight}.ttf"
    path = font_directory / filename if font_directory else filename
    try:
        return ImageFont.truetype(str(path), size)
    except OSError as error:
        raise SystemExit(f"Supply --font-dir pointing to Factorio's data/core/fonts ({filename}).") from error


def text(draw, x, y, value, size, *, color=WHITE, weight="Regular", anchor="lm"):
    draw.text((x,y), value, font=font(size,weight), fill=color, anchor=anchor)


def plate(draw, bounds, fill=PANEL, recessed=False):
    x,y,right,bottom=bounds
    upper,lower=(EDGE,LIGHT) if recessed else (LIGHT,EDGE)
    draw.rectangle(bounds,fill=fill)
    draw.line([(x,bottom),(x,y),(right,y)],fill=upper,width=2)
    draw.line([(right,y),(right,bottom),(x,bottom)],fill=lower,width=2)


def panel(view, caption):
    image=Image.new("RGB",(1280,720),BACKGROUND)
    draw=ImageDraw.Draw(image)
    plate(draw,(8,8,1271,711),FRAME)
    text(draw,36,47,"AI Enemy Director",37,weight="Bold",color=AMBER)
    for x in range(350,1022,8):
        draw.line((x,34,x,55),fill="#302e2e",width=3)
        draw.line((x+3,34,x+3,55),fill="#504e4d")
    text(draw,1240,46,"Nauvis",23,color=SUBTLE,anchor="rm")
    draw.line((26,79,1253,79),fill=EDGE,width=2)
    text(draw,38,124,view,42,weight="Bold",color=AMBER)
    text(draw,40,174,caption,26)
    return image,draw


def decisions():
    image, d = panel("Who decides on Nauvis?",
                     "Both roles run on the Windows host. Compact mode shares one Laya worker.")
    plate(d, (29, 209, 1250, 433), RECESS, recessed=True)
    for x, heading in ((50, "Decision"), (345, "Dual (default)"),
                       (558, "Compact"), (807, "Example choices")):
        text(d, x, 237, heading, 25, weight="SemiBold", color=AMBER)
    rows = [
        ("Colony operations", "When the nest can act", "Liquid d1-2B",
         "Send a scout, fund a raid", "or save for a larger wave."),
        ("Group tactics", "Under fire or at a breach", "Laya 421M",
         "Attack through a breach,", "take a detour or retreat."),
    ]
    for i, (role, trigger, dual_model, first, second) in enumerate(rows):
        y = 261 + i * 83
        plate(d, (34, y, 1245, y + 81), PANEL)
        text(d, 50, y + 25, role, 30, weight="Bold")
        text(d, 50, y + 59, trigger, 22, color=SUBTLE)
        text(d, 345, y + 40, dual_model, 27, weight="SemiBold")
        text(d, 558, y + 40, "Laya 421M", 27, weight="SemiBold")
        text(d, 807, y + 25, first, 25)
        text(d, 807, y + 56, second, 25)
    plate(d, (29, 448, 1250, 551), PANEL)
    text(d, 50, 477, "Mother Brain (optional)", 29, weight="Bold", color=AMBER)
    text(d, 50, 519, "It can focus several groups on one observed target or reserve credits for a later wave.", 26)
    plate(d, (29, 567, 1250, 684), RECESS, recessed=True)
    text(d, 50, 601, "When can an order go ahead?", 29, weight="SemiBold", color=AMBER)
    text(d, 50, 649, "Factorio checks the deadline and whether the colony or group can still carry out the chosen action.", 26)
    image.save(GALLERY / "decision-roles.png", optimize=True)


def blend(start, end, share):
    return tuple(round(a + (b - a) * share) for a, b in zip(ImageColor.getrgb(start), ImageColor.getrgb(end)))


def smog(value, low, high):
    return blend(RECESS, SMOG, 0.08 + 0.5 * (value - low) / (high - low))


def wrap(value, size, width, weight="Regular"):
    lines = [""]
    for word in value.split():
        trial = f"{lines[-1]} {word}".strip()
        if lines[-1] and font(size, weight).getlength(trial) > width:
            lines.append(word)
        else:
            lines[-1] = trial
    return lines


def dashed(draw, points, fill, width, dash, gap):
    # The dash rhythm carries on across the corners of the polyline.
    on, left = True, dash
    for a, b in zip(points, points[1:]):
        length, done = math.dist(a, b), 0.0
        while done < length:
            step = min(left, length - done)
            if on:
                draw.line([(a[0] + (b[0] - a[0]) * t / length, a[1] + (b[1] - a[1]) * t / length)
                           for t in (done, done + step)], fill=fill, width=width)
            done, left = done + step, left - step
            if left <= 0:
                on = not on
                left = dash if on else gap


def marker(draw, x, y, number):
    draw.ellipse((x - 12, y - 12, x + 12, y + 12), fill=BACKGROUND, outline=WHITE, width=2)
    text(draw, x, y, str(number), 17, weight="Bold", anchor="mm")


def reach_edge(draw, discs, color, at):
    # The outline of a reach area: the arcs of each disc that no other disc covers.
    for center, reach in discs:
        runs = [[]]
        for step in range(721):
            angle = math.radians(step / 2)
            point = (center[0] + reach * math.cos(angle), center[1] + reach * math.sin(angle))
            if any(math.dist(point, other) < r for other, r in discs if other != center):
                runs.append([])
            else:
                runs[-1].append(at(*point))
        for run in runs:
            if len(run) > 1:
                draw.line(run, fill=color, width=2 * SUPER, joint="curve")


# The test map at one scale in tiles: pollution, turret reach, the reported gap and the scout's path.
def scout_map(trace, west, north, scale, size):
    def at(x, y):
        return (x - west) * scale * SUPER, (y - north) * scale * SUPER

    layer = Image.new("RGB", (size[0] * SUPER, size[1] * SUPER), RECESS)
    m = ImageDraw.Draw(layer)
    chunks = trace["pollution_chunks"]
    low, high = min(v for *_, v in chunks), max(v for *_, v in chunks)
    for x, y, value in chunks:
        m.rectangle((*at(x, y), *at(x + 32, y + 32)), fill=smog(value, low, high))
    # Chunk borders, as on the in-game map.
    east, south = west + size[0] / scale, north + size[1] / scale
    x = west + (chunks[0][0] - west) % 32
    while x < east:
        m.line((*at(x, north), *at(x, south)), fill=GRID, width=SUPER)
        x += 32
    y = north + (chunks[0][1] - north) % 32
    while y < south:
        m.line((*at(west, y), *at(east, y)), fill=GRID, width=SUPER)
        y += 32
    turrets = [(tuple(p), row["reach"], row["type"]) for row in trace["turrets"] for p in row["positions"]]
    for kind, (color, _) in REACH.items():
        cover = Image.new("L", layer.size, 0)
        shape = ImageDraw.Draw(cover)
        for (x, y), reach, _ in (t for t in turrets if t[2] == kind):
            shape.ellipse((*at(x - reach, y - reach), *at(x + reach, y + reach)), fill=round(255 * 0.24))
        layer = Image.composite(Image.new("RGB", layer.size, color), layer, cover)
    m = ImageDraw.Draw(layer)
    for kind, (color, _) in REACH.items():
        reach_edge(m, [(p, reach) for p, reach, t in turrets if t == kind], color, at)
    half = max(scale, 3) * SUPER
    for p, _, kind in turrets:
        x, y = at(*p)
        m.rectangle((x - half, y - half, x + half, y + half), fill=REACH[kind][0], outline=EDGE, width=SUPER)
    weak, objective, path = trace["weak_point"], trace["objective"], trace["path"]
    ends = [at(*weak["from"]), at(*weak["to"])]
    m.line(ends, fill=AMBER, width=5 * SUPER)
    for x, y in ends:
        m.line((x, y - 9 * SUPER, x, y + 9 * SUPER), fill=AMBER, width=2 * SUPER)
    dashed(m, [at(*weak["at"]), at(*objective["at"])], AMBER, 2 * SUPER, 5 * SUPER, 5 * SUPER)
    # The way home starts where the outbound path ends.
    home = next(i for i, p in enumerate(path) if p[3] == "home")
    dashed(m, [at(x, y) for _, x, y, _ in path[home - 1:]], SUBTLE, 2 * SUPER, 7 * SUPER, 5 * SUPER)
    m.line([at(x, y) for _, x, y, _ in path[:home]], fill=WHITE, width=3 * SUPER, joint="curve")
    x, y = at(*objective["at"])
    m.rectangle((x - 6 * SUPER, y - 6 * SUPER, x + 6 * SUPER, y + 6 * SUPER), fill=AMBER, outline=EDGE, width=SUPER)
    x, y = at(*trace["nest"])
    m.ellipse((x - 8 * SUPER, y - 8 * SUPER, x + 8 * SUPER, y + 8 * SUPER), fill=NEST, outline=EDGE, width=SUPER)
    return layer.resize(size, Image.LANCZOS)


def scouting_loop(trace):
    path, rows, weak, objective, trip = (trace[k] for k in ("path", "turrets", "weak_point", "objective", "trip"))
    phases = ("trail", "line", "look", "home")
    legs = {phase: [p for p in path if p[3] == phase] for phase in phases}
    assert [p[3] for p in path] == [phase for phase in phases for _ in legs[phase]] and all(legs.values())
    assert trip["ended"] == "objective" and not trip["entered_reach"]
    assert objective["tied_to"] == weak["at"] and math.dist(weak["from"], weak["to"]) == weak["span"]
    image, d = panel("The scouting loop",
                     "A recorded scout trip on a test map: it follows the pollution and finds the one gap in the line.")
    plate(d, (29, 205, 1250, 690), RECESS, recessed=True)
    # The whole line fits the width; the nest sits at the bottom edge.
    box = (31, 207, 1249, 689)
    size = (box[2] - box[0], box[3] - box[1])
    west = min(p[0] - row["reach"] for row in rows for p in row["positions"]) - 4
    scale = size[0] / (max(p[0] + row["reach"] for row in rows for p in row["positions"]) + 4 - west)
    north = trace["nest"][1] + 8 - size[1] / scale
    image.paste(scout_map(trace, west, north, scale, size), box[:2])

    def at(x, y):
        return box[0] + (x - west) * scale, box[1] + (y - north) * scale

    def name(row, x, y, anchor):
        color, kind = REACH[row["type"]]
        label = f'{kind} · reach {row["reach"]}'
        width = font(19, "SemiBold").getlength(label)
        start = {"lm": x, "mm": x - width / 2, "rm": x - width}[anchor]
        d.rectangle((start - 20, y - 6, start - 8, y + 6), fill=color)
        text(d, start, y, label, 19, weight="SemiBold")

    def above(row):
        return at(0, row["positions"][0][1] - row["reach"])[1] - 14

    first, flame, laser, last = rows
    name(first, at((first["positions"][0][0] + first["positions"][-1][0]) / 2, 0)[0], above(first), "mm")
    # Flamethrower and laser labels share one line above the taller flamethrower reach.
    # The east gun label joins that line at the right edge, so the weak point's label
    # can sit below the east reach, right of the gap, where it crosses no outline.
    name(flame, at(flame["positions"][-1][0], 0)[0], above(flame), "rm")
    name(laser, at(laser["positions"][0][0], 0)[0] + 20, above(flame), "lm")
    name(last, box[2] - 10, above(flame), "rm")
    x, y = at(*objective["at"])
    text(d, x + 12, y, f'Objective: {objective["name"].replace("-", " ")}, tied to the gap', 19, weight="SemiBold")
    x, y = at(weak["to"][0], last["positions"][0][1] + last["reach"])
    text(d, x + 18, y + 12, f'Weak point · {weak["span"]} tiles', 19, weight="SemiBold")
    x, y = at(*trace["nest"])
    text(d, x + 14, y, "Nest", 19, weight="SemiBold")
    # Each number sits beside its part of the path, offset in tiles.
    stops = (legs["trail"][len(legs["trail"]) // 2], legs["line"][len(legs["line"]) // 2],
             legs["look"][-1], legs["home"][-1])
    for number, ((_, x, y, _), (dx, dy)) in enumerate(zip(stops, ((-14, 0), (0, 14), (-10, 10), (-14, -2))), 1):
        marker(d, *at(x + dx, y + dy), number)
    plate(d, (40, 378, 486, 680), PANEL)
    text(d, 56, 400, "The scout's trip", 21, weight="SemiBold", color=AMBER)
    for i, step in enumerate(("Out along the rising pollution", "Along the line, outside turret reach",
                              "Looks into the gap, sees the objective", "Home along its own trail")):
        marker(d, 68, 436 + 34 * i, i + 1)
        text(d, 92, 436 + 34 * i, step, 19)
    d.line((92, 575, 176, 575), fill=WHITE, width=3)
    text(d, 186, 575, "out", 19, color=SUBTLE)
    dashed(d, [(250, 575), (334, 575)], SUBTLE, 2, 7, 5)
    text(d, 344, 575, "home", 19, color=SUBTLE)
    for i in range(4):
        d.rectangle((92 + 21 * i, 600, 112 + 21 * i, 620), fill=smog(i, 0, 3))
    text(d, 186, 610, "pollution, low to high", 19, color=SUBTLE)
    bar = 50 * scale
    d.line((92, 650, 92 + bar, 650), fill=WHITE, width=3)
    for x in (92, 92 + bar):
        d.line((x, 643, x, 657), fill=WHITE, width=2)
    text(d, 104 + bar, 650, "50 tiles · grid: 32-tile chunks", 19, color=SUBTLE)
    plate(d, (906, 396, 1240, 680), PANEL)
    text(d, 922, 418, "What it means", 21, weight="SemiBold", color=AMBER)
    y = 452
    for point in (f'It stayed out of turret reach, about {min(trip["closest_clearance"].values()):.0f} tiles '
                  "clear at its closest, and still found the gap.",
                  "The objective was reported with the gap: a raid on it goes through there.",
                  "Counter: close every gap of 24 tiles or more and keep buildings out of the scout's "
                  f'{trace["scout_vision"]}-tile sight.'):
        for line in wrap(point, 19, 302):
            text(d, 922, y, line, 19)
            y += 24
        y += 10
    image.save(GALLERY / "scouting-loop.png", optimize=True)


def bar(draw, x, y, length, color):
    # A thin bar on its baseline, rounded only at its data end.
    if length >= 1:
        draw.rounded_rectangle((x, y - 11, x + length, y + 11), radius=min(4, length / 2), fill=color,
                               corners=(False, True, True, False))


def swatch(draw, x, y, color, label):
    draw.rectangle((x, y - 7, x + 14, y + 7), fill=color)
    text(draw, x + 24, y, label, 19, color=SUBTLE)


def signed(value):
    return f'{"−" if value < 0 else "+"}{abs(value):.2f}'


def results(data):
    image, d = panel("Release measurements",
                     "Final 0.20 runs beside earlier 0.11 runs: maps with both local models, cost without the host.")
    plate(d, (29, 205, 693, 690), RECESS, recessed=True)
    text(d, 50, 233, "Default map · paid objective hits", 25, weight="SemiBold", color=AMBER)
    swatch(d, 50, 268, CURRENT, "0.20, this release")
    swatch(d, 270, 268, PREVIOUS, "0.11, one earlier run")
    engines = data["default"]["engines"]
    top = max(run for e in engines for side in ("director", "baseline") for run in e[side]["runs"])
    left, scale, y = 214, 280 / top, 312
    rows = []
    for e in engines:
        text(d, 50, y, f'Factorio {e["engine"]}', 22, weight="SemiBold")
        y += 38
        director, baseline = e["director"], e["baseline"]
        if len(set(director["runs"])) == 1:
            runs = director["runs"]
            rows.append((y, director["release"], runs[0], CURRENT,
                         f'{runs[0]} in all {len(runs)} runs' if len(runs) > 1 else str(runs[0])))
            y += 38
        else:
            for number, run in enumerate(director["runs"], 1):
                rows.append((y, f'{director["release"]} · run {number}', run, CURRENT, str(run)))
                y += 38
        rows.append((y, baseline["release"], baseline["runs"][0], PREVIOUS, str(baseline["runs"][0])))
        y += 50
    d.line((left, rows[0][0] - 19, left, rows[-1][0] + 19), fill=LIGHT, width=2)
    for row_y, label, value, color, value_label in rows:
        text(d, 66, row_y, label, 20, color=SUBTLE)
        bar(d, left + 1, row_y, value * scale, color)
        text(d, left + value * scale + 10, row_y, value_label, 20)
    native = next(e for e in engines if "native_group_attack_tick" in e)
    note = ("The 0.11 bars are single earlier runs, not repeated, that did not record whether the engine's own "
            f'pollution group attacked. On {native["engine"]} that group attacks the outpost at tick '
            f'{native["native_group_attack_tick"]:,} in both {native["director"]["release"]} runs. '
            "Variation between runs there follows model reply timing.")
    y = rows[-1][0] + 48
    for line in wrap(note, 19, 610):
        text(d, 50, y, line, 19, color=SUBTLE)
        y += 24

    plate(d, (709, 205, 1250, 478), RECESS, recessed=True)
    megabase = data["megabase"]["engines"]
    text(d, 730, 233, "Megabase · fully defended", 25, weight="SemiBold", color=AMBER)
    scouts = {tuple(sorted(e["scouts"].items())) for e in megabase}
    assert len(scouts) == 1, scouts
    scouts = megabase[0]["scouts"]
    text(d, 730, 272, f'{scouts["lost"]} scouts lost', 30, weight="Bold")
    text(d, 730, 304, f'Each engine: {scouts["launched"]} out, {scouts["home"]} home, '
         f'{scouts["still_out"]} still out at the end.', 19, color=SUBTLE)
    text(d, 730, 338, "Assaults at the weakest seen sector, in units", 20, weight="SemiBold")
    top = max(a["units"] for e in megabase for a in e["assaults"])
    left, scale, y = 820, 200 / top, 370
    for e in megabase:
        text(d, 746, y, e["engine"], 20, color=SUBTLE)
        for a in e["assaults"]:
            bar(d, left + 1, y, a["units"] * scale, CURRENT)
            text(d, left + a["units"] * scale + 10, y, f'{a["units"]} · {a["outcome"]}', 20)
            y += 30
    d.line((left, 370 - 15, left, y - 15), fill=LIGHT, width=2)
    hits = sum(e["paid_objective_hits"] for e in megabase)
    text(d, 730, y + 4, f'{hits} paid hits within {data["megabase"]["ticks"]:,} ticks.', 19, color=SUBTLE)

    plate(d, (709, 494, 1250, 690), RECESS, recessed=True)
    cost = data["performance"]
    text(d, 730, 520, f'Cost per tick · megabase on {cost["engine"]}', 25, weight="SemiBold", color=AMBER)
    left, right, span = 970, 1226, 1.5
    centre = (left + right) / 2

    def at(ms):
        return centre + ms / span * (right - left) / 2

    d.line((centre, 536, centre, 598), fill=LIGHT, width=2)
    for ms, label in ((-1, "−1 ms"), (0, "vanilla"), (1, "+1 ms")):
        d.line((at(ms), 592, at(ms), 598), fill=LIGHT, width=2)
        text(d, at(ms), 611, label, 17, color=SUBTLE, anchor="mm")
    y = 552
    for row, color in zip(cost["releases"], (CURRENT, PREVIOUS)):
        rounds = row["director_minus_vanilla_ms"]
        mean = sum(rounds) / len(rounds)
        sd = math.sqrt(sum((r - mean) ** 2 for r in rounds) / (len(rounds) - 1))
        text(d, 730, y, f'{row["release"]}   {signed(mean)} ± {sd:.2f} ms', 20)
        d.line((at(mean - sd), y, at(mean + sd), y), fill=color, width=2)
        for end in (mean - sd, mean + sd):
            d.line((at(end), y - 7, at(end), y + 7), fill=color, width=2)
        d.ellipse((at(mean) - 6, y - 6, at(mean) + 6, y + 6), fill=color, outline=RECESS, width=2)
        y += 28
    vanilla = min(row["vanilla_mean_ms"] for row in cost["releases"])
    for i, line in enumerate(wrap("Director minus vanilla, whole update, game mod only without the host: mean ± sd "
                                  f"of four 1,200-tick rounds. Vanilla itself takes about {vanilla:.0f} ms per tick.",
                                  17, 500)):
        text(d, 730, 634 + 20 * i, line, 17, color=SUBTLE)
    image.save(GALLERY / "results.png", optimize=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir",type=Path,help="Factorio data/core/fonts directory")
    parser.add_argument("--scout-trace",type=Path,default=GALLERY/"scouting-loop.json")
    parser.add_argument("--results",type=Path,default=GALLERY/"results.json")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
    scouting_loop(json.loads(options.scout_trace.read_bytes()))
    results(json.loads(options.results.read_bytes()))
