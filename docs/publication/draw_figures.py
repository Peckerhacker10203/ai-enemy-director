"""Render the AI Enemy Director gallery panels in Factorio's style with the game's own fonts."""
import argparse
from functools import lru_cache
import json
import math
from pathlib import Path
import sys
from PIL import Image, ImageColor, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
GALLERY = Path(__file__).with_name("gallery")
BACKGROUND, FRAME, PANEL = "#242323", "#403e3d", "#484645"
LIGHT, EDGE, RECESS = "#686564", "#272626", "#312f2e"
WHITE, AMBER, SUBTLE = "#f5f2ed", "#ffdfae", "#cfcac2"
# Turret reach hues, validated for color-vision separation on the map ground.
REACH = {"gun-turret": ("#c98500", "Gun turrets"), "flamethrower-turret": ("#d55181", "Flamethrowers"),
         "laser-turret": ("#3987e5", "Lasers")}
NEST, SMOG, GRID = "#b5403a", "#6e5641", "#3a3837"
# The arms of the comparison in their fixed order: the base game in neutral grey, the two arms with the mod in hues
# validated for color-vision separation on the recess.
ARMS = {"base": ("#a39d96", "Base game"), "alone": ("#c98500", "Mod alone"), "model": ("#3987e5", "Mod with the model")}
LINE = ("#d55181", "#8c4461")  # The defence that fell before the line was broken, and after.
FALLEN = ("#ffdfae", "#f2a65a", "#d9662f", "#a8321f")  # What fell inside, from early to late.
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
                  "The report ties the objective to the gap: a wave on it goes through there.",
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


# A supersampled test-map view of the given tile bounds, centred in a box.
class TileView:
    def __init__(self, box, west, north, east, south):
        self.box = box
        size = (box[2] - box[0], box[3] - box[1])
        self.scale = min(size[0] / (east - west), size[1] / (south - north))
        self.west = (west + east) / 2 - size[0] / self.scale / 2
        self.north = (north + south) / 2 - size[1] / self.scale / 2
        self.layer = Image.new("RGB", (size[0] * SUPER, size[1] * SUPER), RECESS)
        self.draw = ImageDraw.Draw(self.layer)

    def at(self, x, y):
        return (x - self.west) * self.scale * SUPER, (y - self.north) * self.scale * SUPER

    def px(self, x, y):
        # Panel pixels, for labels drawn after the map is pasted.
        return self.box[0] + (x - self.west) * self.scale, self.box[1] + (y - self.north) * self.scale

    def disc(self, centre, radius, fill=None, outline=None, width=1):
        (x0, y0), (x1, y1) = self.at(centre[0] - radius, centre[1] - radius), self.at(centre[0] + radius, centre[1] + radius)
        self.draw.ellipse((x0, y0, x1, y1), fill=fill, outline=outline, width=width * SUPER)

    def shade(self, discs, color, share=0.24):
        # The union of the discs, tinted, with its true outline.
        cover = Image.new("L", self.layer.size, 0)
        shape = ImageDraw.Draw(cover)
        for centre, radius in discs:
            (x0, y0), (x1, y1) = self.at(centre[0] - radius, centre[1] - radius), self.at(centre[0] + radius, centre[1] + radius)
            shape.ellipse((x0, y0, x1, y1), fill=round(255 * share))
        self.layer = Image.composite(Image.new("RGB", self.layer.size, color), self.layer, cover)
        self.draw = ImageDraw.Draw(self.layer)
        reach_edge(self.draw, discs, color, self.at)

    def square(self, centre, half, fill):
        x, y = self.at(*centre)
        h = half * SUPER
        self.draw.rectangle((x - h, y - h, x + h, y + h), fill=fill, outline=EDGE, width=SUPER)

    def paste(self, image):
        size = (self.box[2] - self.box[0], self.box[3] - self.box[1])
        image.paste(self.layer.resize(size, Image.LANCZOS), self.box[:2])


def steps(d, box, title, rows, below=False):
    # A numbered list of what happened, each step's tick at the right or on a line below.
    plate(d, box, PANEL)
    text(d, box[0] + 16, box[1] + 24, title, 21, weight="SemiBold", color=AMBER)
    y = box[1] + 60
    for number, (what, when) in enumerate(rows, 1):
        marker(d, box[0] + 28, y, number)
        text(d, box[0] + 50, y, what, 19)
        if below:
            text(d, box[0] + 50, y + 24, when, 17, color=SUBTLE)
            y += 66
        else:
            text(d, box[2] - 14, y, when, 19, color=SUBTLE, anchor="rm")
            y += 30


def way_home(trace):
    gun, e, closest = trace["gun"], trace["events"], trace["closest"]
    margin = gun["reach"] + gun["margin"]
    assert closest["go_around"]["distance"] >= margin and closest["home_leg"]["distance"] >= margin
    image, d = panel("The way home, around a turret",
                     "A recorded engine test on a test map in Factorio 2.1.25: the scout backs out, then goes around.")
    plate(d, (29, 205, 820, 600), RECESS, recessed=True)
    view = TileView((31, 207, 818, 598), -48, -104, 38, -49)
    color = REACH["gun-turret"][0]
    view.shade([(gun["at"], gun["reach"])], color)
    ring = [view.at(gun["at"][0] + margin * math.cos(math.radians(a / 2)), gun["at"][1] + margin * math.sin(math.radians(a / 2)))
            for a in range(721)]
    dashed(view.draw, ring, color, 2 * SUPER, 6 * SUPER, 5 * SUPER)
    path = trace["path"]
    before = [view.at(x, y) for t, x, y, _ in path if t <= e["gun_seen"]]
    view.draw.line(before, fill=SUBTLE, width=2 * SUPER, joint="curve")
    for a, b in ((e["gun_seen"], e["put_back"]), (e["left_the_spot"], e["delivered"] + 1)):
        points = [view.at(x, y) for t, x, y, _ in path if a <= t <= b]
        view.draw.line(points, fill=WHITE, width=3 * SUPER, joint="curve")
    # The test puts the scout back where its back-out walk began.
    walked = [p for p in path if p[0] < e["put_back"]][-1]
    dashed(view.draw, [view.at(*walked[1:3]), view.at(*e["put_back_at"])], AMBER, 2 * SUPER, 4 * SUPER, 4 * SUPER)
    view.disc(e["finished_group_at"], 1.2, outline=AMBER, width=2)
    for key in ("go_around", "home_leg"):
        dashed(view.draw, [view.at(*gun["at"]), view.at(*closest[key]["at"])], SUBTLE, SUPER, 4 * SUPER, 4 * SUPER)
    view.square(gun["at"], 0.9 * view.scale, color)
    view.paste(image)
    x, y = view.px(gun["at"][0] - 2, gun["at"][1])
    text(d, x, y, f'Gun · reach {gun["reach"]}', 19, weight="SemiBold", anchor="rm")
    x, y = view.px(gun["at"][0] - margin - 1, gun["at"][1] - 2)
    text(d, x, y, f'reach + {gun["margin"]} = {margin}', 17, color=SUBTLE, anchor="rm")
    for key in ("go_around", "home_leg"):
        p = closest[key]["at"]
        mx, my = view.px((p[0] + gun["at"][0]) / 2, (p[1] + gun["at"][1]) / 2)
        text(d, mx + 4, my - 12, f'{closest[key]["distance"]:.1f}', 17, weight="SemiBold", anchor="lm")
    x, y = view.px(*e["finished_group_at"])
    text(d, x + 14, y - 14, "its finished group", 17, color=SUBTLE)
    exit_x, exit_y = view.px([x for t, x, y, _ in path if y <= -49][-1], -49)
    text(d, exit_x + 10, exit_y - 14, "on to the nest", 17, color=SUBTLE)
    gone = [p for p in path if p[0] <= e["go_around"]][-1]
    around = [p for p in path if p[0] <= (e["go_around"] + e["home_leg"]) // 2][-1]
    numbered = ((e["seen_at"], (-3, 0)), (walked[1:3], (-3, 0)), (e["put_back_at"], (3, 0)),
                (gone[1:3], (3, 0)), (around[1:3], (3, 0)), (closest["home_leg"]["at"], (3, 0)))
    for number, (p, (dx, dy)) in enumerate(numbered, 1):
        marker(d, *view.px(p[0] + dx, p[1] + dy), number)
    for i, (style, label) in enumerate((("before", "before the gun"), ("after", "after"), ("put", "put back by the test"))):
        y = 228 + 24 * i
        if style == "put":
            dashed(d, [(48, y), (88, y)], AMBER, 2, 4, 4)
        else:
            d.line((48, y, 88, y), fill=SUBTLE if style == "before" else WHITE, width=2 if style == "before" else 3)
        text(d, 96, y, label, 17, color=SUBTLE)

    steps(d, (836, 205, 1250, 690), "What happened", [
        (f'Sees a gun {e["gun_seen_distance"]:.1f} tiles away', f'tick {e["gun_seen"]:,} · inside the {margin}-tile margin'),
        ("Backs out along its trail", f'ticks {e["gun_seen"]:,}–{e["put_back"]:,}'),
        (f'Put back {e["group_distance_when_put_back"]:.1f} tiles behind its group',
         f'tick {e["put_back"]:,} by the test · walks on at {e["left_the_spot"]:,}'),
        (f'Turns to go around, {closest["go_around"]["distance"]:.1f} tiles away', f'tick {e["go_around"]:,} · never closer after that'),
        ("Goes around the gun", f'ticks {e["go_around"]:,}–{e["home_leg"]:,}'),
        ("Walks home and delivers", f'tick {e["delivered"]:,} · {closest["home_leg"]["distance"]:.1f} tiles at the closest'),
    ], below=True)
    plate(d, (29, 616, 820, 690), PANEL)
    y = 640
    for line in wrap(f'It never came closer than where it first saw the gun, never into its {gun["reach"]}-tile reach, '
                     f'and once clear kept the {margin}-tile margin all the way home. A scout behind its group walks on.',
                     19, 760):
        text(d, 45, y, line, 19)
        y += 24
    image.save(GALLERY / "scout-way-home.png", optimize=True)


def lua(module):
    # A Lua module of the repository that needs no game, read as the specs read it.
    sys.path.insert(0, str(ROOT / "out/lua-python"))
    from lupa.lua52 import LuaRuntime
    return LuaRuntime(unpack_returned_tuples=True).execute((ROOT / module).read_text(encoding="utf-8"))


def decisions():
    image, d = panel("Who decides?", "The mod decides everything by its own rules. With the host, a small local model "
                     "may answer two questions.")
    plate(d, (29, 205, 1250, 560), RECESS, recessed=True)
    for x, heading in ((50, "Question"), (560, "Mod alone"), (850, "Mod with the model")):
        text(d, x, 230, heading, 24, weight="SemiBold", color=AMBER)
    rules = ("Rules of the mod", "Rules of the mod")
    rows = [
        ("Where a wave strikes, or if it waits", "Asked once, when it stands before the defense", ("Rules of the mod", "d1-2B, or the rules")),
        ("What a group that defends a nest does", "Go on, wait outside or bring the wounded home",
         ("It defends the nest", "d1-2B, or it defends")),
        ("How a wave attacks, and what it does at a hole", "Which turrets fall first, widen the hole or go in", rules),
        ("What the colony hatches, scouts and builds", "Within its credits", rules),
    ]
    for i, (question, note, answers) in enumerate(rows):
        y = 254 + i * 76
        plate(d, (34, y, 1245, y + 74), PANEL)
        text(d, 50, y + 24, question, 23, weight="SemiBold")
        text(d, 50, y + 54, note, 19, color=SUBTLE)
        for x, answer in zip((560, 850), answers):
            asked = "d1-2B" in answer
            d.rectangle((x, y + 30, x + 12, y + 42), fill=ARMS["model" if asked else "alone"][0])
            text(d, x + 22, y + 36, answer, 23, weight="SemiBold" if asked else "Regular")
    plate(d, (29, 576, 1250, 690), PANEL)
    text(d, 50, 602, "When the model is off, late or wrong", 24, weight="SemiBold", color=AMBER)
    for i, line in enumerate(wrap("A wave waits at most five seconds for an answer, then the rule decides. Factorio checks every "
                                  "answer again before a group moves. Without the host nothing is missing.", 21, 1170)):
        text(d, 50, 634 + 28 * i, line, 21)
    image.save(GALLERY / "decision-roles.png", optimize=True)


def role_roster():
    roles = lua("mod/campaign/roles.lua")
    names = {"physical": "bullets", "laser": "lasers", "fire": "fire", "explosion": "explosions", "electric": "Tesla"}
    image, d = panel("Optional role units",
                     "Off by default: only the scout is always there. Color tells the role, a darker shade the tier.")
    plate(d, (29, 205, 1250, 690), RECESS, recessed=True)
    columns = (50, 300, 560, 880, 1065)
    for x, heading in zip(columns, ("Role", "Small to Nightmare", "What it does", "Strong to", "Weak to")):
        text(d, x, 230, heading, 21, weight="SemiBold", color=AMBER)
    reach = [roles.row("artillery", tier).range for tier in (1, 4)]
    rows = (("scout", "Scout biter", "Sees 40 tiles, never attacks"),
            ("tank", "Tank biter", "Slow and tough, draws the fire"),
            ("runner", "Runner biter", "Fast and fragile"),
            ("swarm", "Swarm biter", "Cheap mass"),
            ("artillery", "Artillery spitter", f"Reach {reach[0]} to {reach[1]} tiles, low health"),
            ("mirror", "Laser-resistant biter", "Goes where lasers stand"),
            ("ceramic", "Fire-resistant biter", "Goes where flames burn"))
    for i, (role, name, does) in enumerate(rows):
        y = 252 + i * 58
        plate(d, (34, y, 1245, y + 56), PANEL)
        text(d, columns[0], y + 28, name, 22, weight="SemiBold")
        for tier in range(1, 6):
            row, x = roles.row(role, tier), columns[1] + 42 * (tier - 1)
            d.rounded_rectangle((x, y + 12, x + 32, y + 44), radius=4, fill=row.tint1,
                                outline=row.tint2 if tier == 5 else EDGE, width=3 if tier == 5 else 1)
        text(d, columns[2], y + 28, does, 20)
        for x, listed, none in ((columns[3], roles.strong, "nothing"), (columns[4], roles.weak, "any turret")):
            text(d, x, y + 28, ", ".join(names[kind] for kind in listed(role, 3).values()) or none, 20)
    text(d, 50, 674, "Strong and weak at the Big tier. No unit is immune to a turret, and none outranges a laser turret.", 18,
         color=SUBTLE)
    image.save(GALLERY / "roles.png", optimize=True)


def comparison(data):
    measures = {"broken": ("Factory line broken", f'runs of {data["runs"]}'),
                "later": ("Groups that came in after the first", "all runs together"),
                "work": ("Production and power, in the factory", "destroyed value per run"),
                "inside": ("All inside the walls, with outposts", "destroyed value per run"),
                "value": ("Everything, with walls and turrets", "destroyed value per run")}
    minutes = data["ticks"] / 3600
    image, d = panel("Breakthroughs and damage, measured",
                     f'{data["runs"]} runs of each on Factorio {" and ".join(data["engines"])}, {minutes:.0f} minutes long, '
                     "all from the same start saves.")
    x = 1240
    for color, name in reversed(ARMS.values()):
        x -= font(19).getlength(name)
        text(d, x, 124, name, 19, color=SUBTLE)
        d.rectangle((x - 24, 117, x - 10, 131), fill=color)
        x -= 48
    cells = [(29 + 411 * (i % 3), 205 + 224 * (i // 3)) for i in range(6)]
    for (left, top), (name, (title, unit)) in zip(cells, measures.items()):
        plate(d, (left, top, left + 399, top + 212), RECESS, recessed=True)
        text(d, left + 16, top + 24, title, 21, weight="SemiBold", color=AMBER)
        text(d, left + 16, top + 50, unit, 17, color=SUBTLE)
        rows = {arm: data["arms"][arm][name] for arm in ARMS}
        # The axis starts at zero and ends at the widest interval, or at all runs.
        most = data["runs"] if name == "broken" else max(row["between"][1] for row in rows.values()) or 1
        zero, scale = left + 88, 292 / most
        d.line((zero, top + 72, zero, top + 196), fill=LIGHT, width=2)
        for i, (arm, row) in enumerate(rows.items()):
            y = top + 92 + 42 * i
            text(d, zero - 12, y, f'{row["value"]:,.0f}', 21, weight="SemiBold", anchor="rm")
            bar(d, zero + 1, y, row["value"] * scale, ARMS[arm][0])
            low, high = (zero + bound * scale for bound in row["between"])
            d.line((low, y + 17, high, y + 17), fill=SUBTLE, width=2)
            for end in (low, high):
                d.line((end, y + 13, end, y + 21), fill=SUBTLE, width=2)
    left, top = cells[5]
    plate(d, (left, top, left + 399, top + 212), RECESS, recessed=True)
    text(d, left + 16, top + 24, "Inside the walls, over time", 21, weight="SemiBold", color=AMBER)
    text(d, left + 16, top + 50, "destroyed value per run", 17, color=SUBTLE)
    zero, base, width, height = left + 62, top + 176, 316, 100
    peak = max(max(rows) for rows in data["course"].values()) or 1
    d.line((zero, base, zero + width, base), fill=LIGHT, width=2)
    text(d, zero - 8, base, "0", 15, color=SUBTLE, anchor="rm")
    text(d, zero - 8, base - height, f"{peak:,.0f}", 15, color=SUBTLE, anchor="rm")
    for minute in range(0, int(minutes) + 1, 5):
        x = zero + width * minute / minutes
        d.line((x, base, x, base + 5), fill=LIGHT, width=2)
        text(d, x, base + 18, f"{minute} min", 15, color=SUBTLE, anchor="mm")
    for arm, (color, _) in ARMS.items():
        rows = data["course"][arm]
        d.line([(zero + width * i / (len(rows) - 1), base - height * value / peak) for i, value in enumerate(rows)],
               fill=color, width=3, joint="curve")
    text(d, 40, 662, "Value is in raw resources: ore, coal, stone and wood. The thin lines are 95% intervals: how far the figure "
         "moves by chance alone.", 17, color=SUBTLE)
    text(d, 40, 684, f'{data["seeds"]} layouts of one kind of factory, one stage of the game, Medium difficulty, a scripted player who repairs and adds turrets.',
         17, color=SUBTLE)
    image.save(GALLERY / "comparison.png", optimize=True)


def performance(data):
    engines = data["engines"]
    image, d = panel("What it costs a megabase", f'{data["factory"]}, without the host.')
    x = 1240
    for arm in ("alone", "base"):
        color, name = ARMS[arm]
        x -= font(19).getlength(name)
        text(d, x, 124, name, 19, color=SUBTLE)
        d.rectangle((x - 24, 117, x - 10, 131), fill=color)
        x -= 48
    plate(d, (29, 205, 830, 690), RECESS, recessed=True)
    text(d, 45, 229, "Time of one update", 21, weight="SemiBold", color=AMBER)
    text(d, 45, 255, f'mean of {len(engines[0]["update_ms"]["base"])} runs of {engines[0]["ticks_per_run"]:,} ticks '
         "each, taken by turns; the dots are the runs", 17, color=SUBTLE)
    zero, most = 230, 5 * math.ceil(max(max(e["update_ms"]["mod"] + e["update_ms"]["base"]) for e in engines) / 5)
    scale, axis = 560 / most, 590
    budget = zero + 1000 / 60 * scale
    dashed(d, [(budget, 286), (budget, axis)], SUBTLE, 2, 6, 5)
    text(d, budget + 8, 292, "60 UPS", 17, color=SUBTLE)
    for i, engine in enumerate(engines):
        top = 330 + 130 * i
        text(d, 45, top, f'Factorio {engine["engine"]}', 21, weight="SemiBold")
        for j, (arm, key) in enumerate((("base", "base"), ("alone", "mod"))):
            runs = engine["update_ms"][key]
            y = top + 36 + 42 * j
            text(d, zero - 12, y, f"{sum(runs) / len(runs):.1f} ms", 21, weight="SemiBold", anchor="rm")
            bar(d, zero + 1, y, sum(runs) / len(runs) * scale, ARMS[arm][0])
            for run in runs:
                d.ellipse((zero + run * scale - 4, y - 4, zero + run * scale + 4, y + 4), fill=WHITE, outline=EDGE)
    d.line((zero, 300, zero, axis), fill=LIGHT, width=2)
    d.line((zero, axis, zero + most * scale, axis), fill=LIGHT, width=2)
    for value in range(0, most + 1, 10):
        d.line((zero + value * scale, axis, zero + value * scale, axis + 5), fill=LIGHT, width=2)
        text(d, zero + value * scale, axis + 18, f"{value} ms", 15, color=SUBTLE, anchor="mm")
    text(d, 45, 640, "Below 60 UPS even without the mod on our test PC: the factory is that large.", 19, color=SUBTLE)
    text(d, 45, 666, "The mod with the model was not measured on this factory.", 19, color=SUBTLE)
    scripts = [engine["script"] for engine in engines]
    per_tick = [script["per_tick_ms"] for script in scripts]
    rows = [(f"{sum(per_tick) / len(per_tick):.1f} ms", "a tick on average, " + " and ".join(
                 f'{value:.2f} on {engine["engine"]}' for value, engine in zip(per_tick, engines))),
            (f'about {sum(s["slot_ms"]["mean"] for s in scripts) / len(scripts):.0f} ms',
             f'once every {scripts[0]["slot_ticks"]} ticks, when it works'),
            (f'{min(s["slot_ms"]["p95"] for s in scripts):.0f} to {max(s["slot_ms"]["p95"] for s in scripts):.0f} ms',
             "or more, in one of twenty of those"),
            (f'{max(s["slot_ms"]["max"] for s in scripts):.0f} ms', f'the longest step in {scripts[0]["ticks"]:,} ticks')]
    plate(d, (846, 205, 1250, 690), PANEL)
    text(d, 862, 229, "The Director's own script", 21, weight="SemiBold", color=AMBER)
    text(d, 862, 255, "part of the update on the left", 17, color=SUBTLE)
    y = 312
    for value, meaning in rows:
        text(d, 862, y, value, 34, weight="Bold")
        lines = wrap(meaning, 19, 370)
        for k, line in enumerate(lines):
            text(d, 862, y + 34 + 23 * k, line, 19, color=SUBTLE)
        y += 74 + 23 * len(lines)
    image.save(GALLERY / "performance.png", optimize=True)


def factory(sides):
    # The plan of the test factory with the given kind of defence on each side: the buildings within its walls.
    plan = lua("qa/scenarios/war-map/plan.lua")
    size = {"gun-turret": 2, "laser-turret": 2, "substation": 2, "accumulator": 2, "electric-mining-drill": 3,
            "electric-furnace": 3, "assembling-machine-2": 3, "solar-panel": 3, "radar": 3, "roboport": 4,
            "boiler": (3, 2), "steam-engine": (3, 5)}
    for first in range(1, 5):
        for second in range(1, 4):
            for third in (1, 2):
                # The plan shuffles the kinds with its first three numbers; the rest moves only what lies outside.
                draws = iter((first, second, third))
                drawn = plan.draw(lambda low, high=None: next(draws, low if high is not None else 1))
                if dict(drawn.places[1].kinds) == sides:
                    rows = []
                    for row in drawn.buildings.values():
                        w, h = (lambda s: s if isinstance(s, tuple) else (s, s))(size.get(row.name, 1))
                        if max(abs(row.x), abs(row.y)) < plan.MAIN + 3:
                            rows.append((row.name, row.x - w / 2, row.y - h / 2, row.x + w / 2, row.y + h / 2))
                    return rows
    raise ValueError(f"The plan has no such sides: {sides}")


def duration(ticks):
    return f"{ticks / 60:.0f} seconds" if ticks < 2 * 3600 else f"{ticks / 3600:.0f} minutes"


def breakthrough(trace):
    image, d = panel("A breakthrough", f'The strongest of {trace["runs"]} test runs of the mod alone, on Factorio {trace["engine"]}.')
    plate(d, (29, 205, 700, 690), RECESS, recessed=True)
    half = trace["half"]
    view = TileView((31, 207, 698, 688), -half - 4, -half - 4, half + 4, half + 4)
    defence, broken = ("stone-wall", "gun-turret", "laser-turret"), trace["broken"]
    span = max(1, trace["last"] - broken + 1)
    fallen, line, before = {}, set(), set()
    for tick, name, x, y in trace["losses"]:
        if name in defence:
            (before if tick <= broken else line).add((x, y))
        else:
            # Robots may build a thing again: the figure shows when it fell first.
            fallen.setdefault((x, y), min(len(FALLEN) - 1, max(0, (tick - broken) * len(FALLEN) // span)))
    for name, left, top, right, bottom in factory(trace["sides"]):
        tiles = {(x, y) for x in range(math.floor(left), math.ceil(right)) for y in range(math.floor(top), math.ceil(bottom))}
        if name in defence:
            fill = LINE[0] if tiles & before else LINE[1] if tiles & line else SUBTLE
        else:
            early = [fallen[tile] for tile in tiles if tile in fallen]
            fill = FALLEN[min(early)] if early else "#5d5a58"
        view.draw.rectangle((*view.at(left, top), *(c - SUPER for c in view.at(right, bottom))), fill=fill)
    view.paste(image)
    side = trace["hit"]["at"].partition("-")
    entered = trace["entered"]
    more = len(entered) - 1
    rows = [(f'A wave of {trace["units"]} sets out', f'tick {trace["sent"]:,}'),
            (f"It hits the {side[2]} side" if side[0] == "main" else "It hits an outpost first", f'tick {trace["hit"]["tick"]:,}'),
            ("The line of the factory is broken", f"tick {broken:,}")]
    if more:
        rows.append((f'{more} more {"group comes" if more == 1 else "groups come"} in',
                     f"ticks {entered[1]:,}–{entered[-1]:,}" if more > 1 else f"tick {entered[1]:,}"))
    rows.append((f'{trace["buildings"]} buildings inside are lost', f'the last at tick {trace["last"]:,}'))
    steps(d, (716, 205, 1250, 410), "What happened", rows)
    plate(d, (716, 426, 1250, 528), PANEL)
    for x, y, color, label in ((734, 448, LINE[0], "line, before the break"), (984, 448, LINE[1], "line, after it"),
                               (734, 476, SUBTLE, "line, still standing"), (984, 476, "#5d5a58", "building, still standing")):
        swatch(d, x, y, color, label)
    for i, color in enumerate(FALLEN):
        d.rectangle((734 + 22 * i, 497, 754 + 22 * i, 511), fill=color)
    text(d, 832, 504, f"fell inside, early to late over {duration(span)}", 19, color=SUBTLE)
    plate(d, (716, 544, 1250, 690), PANEL)
    y = 566
    for point in (f'Value lost inside the factory: {trace["value"]:,.0f} raw resources. The base game, from the same save: '
                  f'{trace["base_value"]:,.0f}.',
                  f'The strongest of {trace["runs"]} runs, not a typical one: in half of them the factory lost '
                  + (f'{trace["median_value"]:,.0f} or less in there.' if trace["median_value"] else "nothing in there.")):
        for row in wrap(point, 19, 500):
            text(d, 732, y, row, 19)
            y += 24
        y += 10
    image.save(GALLERY / "breakthrough.png", optimize=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir",type=Path,help="Factorio data/core/fonts directory")
    parser.add_argument("--scout-trace",type=Path,default=GALLERY/"scouting-loop.json")
    parser.add_argument("--results",type=Path,default=Path(__file__).with_name("results.json"))
    parser.add_argument("--breakthrough",type=Path,default=GALLERY/"breakthrough.json")
    parser.add_argument("--way-home-trace",type=Path,default=GALLERY/"scout-way-home.json")
    parser.add_argument("--performance",type=Path,default=GALLERY/"performance.json")
    parser.add_argument("--gallery",type=Path,default=GALLERY,help="Folder for the images")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY=options.gallery
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
    role_roster()
    scouting_loop(json.loads(options.scout_trace.read_bytes()))
    way_home(json.loads(options.way_home_trace.read_bytes()))
    comparison(json.loads(options.results.read_bytes()))
    breakthrough(json.loads(options.breakthrough.read_bytes()))
    performance(json.loads(options.performance.read_bytes()))
