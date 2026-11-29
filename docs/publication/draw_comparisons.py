"""Render the measured freeplay comparisons from their public records using Pillow."""
import argparse
import json
import math
from pathlib import Path

import draw_figures as art


HERE = Path(__file__).resolve().parent
EDITIONS = ("2.0.77", "2.1.25")
CASES = ("default", "death-world", "megabase")
LABELS = {"default": "Default", "death-world": "Death world", "megabase": "Megabase"}
ARMS = (("vanilla", art.SPITTER), ("director", art.BITER))


def legend(draw, first, second):
    for x, label, (_, color) in zip((40, 284), (first, second), ARMS, strict=True):
        draw.rectangle((x, 212, x+18, 229), fill=color)
        art.text(draw, x+29, 220, label, 24, weight="SemiBold")


def nice_limit(value):
    unit = 10 ** math.floor(math.log10(value or 1))
    return next(k * unit for k in (1, 2, 2.5, 4, 5, 8, 10) if k * unit >= value)


def paired_bars(draw, x, y, width, values, maximum, num):
    for i, ((_, color), val) in enumerate(zip(ARMS, values, strict=True)):
        pos = y+24*i
        draw.line((x, pos, x+width, pos), fill=art.EDGE, width=2)
        if val:
            draw.rectangle((x, pos-5, x+max(1,round(width*val/maximum)), pos+5), fill=color)
        art.text(draw, x+width+12, pos, num(val), 21, color=color, weight="SemiBold")


def performance(records, dest):
    image,d = art.panel("Freeplay simulation cost", "Mean time for Factorio to advance one tick, in milliseconds. Lower is faster.")
    legend(d, "Base game", "AI Enemy Director")
    for j, version in enumerate(EDITIONS):
        art.text(d, 374+j*431, 267, f"Factorio {version}", 29, weight="Bold")
    for i, scenario in enumerate(CASES):
        y = 305+i*91
        art.plate(d, (28,y-10,1250,y+68), art.RECESS, recessed=True)
        values = {v: [records[v][scenario][a+"_mean_ms"] for a,_ in ARMS] for v in EDITIONS}
        maximum = nice_limit(max(max(v) for v in values.values()))
        art.text(d,44,y+11,LABELS[scenario],28,weight="SemiBold")
        art.text(d,44,y+42,f"Scale 0–{maximum:g} ms",21,color=art.SUBTLE)
        for j,version in enumerate(EDITIONS):
            paired_bars(d,374+j*431,y+13,258,values[version],maximum,
                        lambda v: f"{v:.3f}" if maximum < 2 else f"{v:.2f}")
    art.text(d,40,604,"Unchanged freeplay saves. Fresh presets have no factory. Each pair loads the same save.",24)
    art.text(d,40,644,"Windows headless, Core i7-9700K. The external model host was off for this engine benchmark.",24,color=art.SUBTLE)
    image.save(dest, optimize=True)


def live_speed(records, dest):
    image,d = art.panel("Freeplay with the models running",
                        "Simulation updates per second on an unattended megabase. Higher is faster.")
    legend(d, "Base game", "Director + Dual")
    for i,version in enumerate(EDITIONS):
        block = records[version]
        y = 282+i*142
        art.plate(d,(28,y-15,1250,y+104),art.RECESS,recessed=True)
        art.text(d,47,y+19,f"Factorio {version}",32,weight="Bold")
        art.text(d,47,y+60,block["release"],23,color=art.SUBTLE)
        values=[block[a]["ups"] for a,_ in ARMS]
        paired_bars(d,340,y+23,648,values,60,lambda val:f"{val:.1f} UPS")
        art.text(d,340,y+75,"0",20,color=art.SUBTLE)
        art.text(d,988,y+75,"60 UPS at normal speed",20,color=art.SUBTLE,anchor="rm")
    art.text(d,40,594,"Same save within each edition. Two rounds in alternating order, one game running at a time.",24)
    art.text(d,40,641,"Core i7-9700K and RTX 5080. Medium, native pacing, local Dual workers, Mother Brain off.",24,color=art.SUBTLE)
    image.save(dest,optimize=True)


def megabase_timeline(records, dest):
    start = records["damage_series_start_tick"]
    step = records["damage_series_tick_step"]
    ticks = range(start, 30_001, step)
    if start != 0 or step != 600 or ticks[-1] != 30_000:
        raise ValueError("Expected cumulative damage every 600 ticks from 0 through 30,000")
    editions = {row["engine"]: row for row in records["editions"]}
    differences = {}
    for version in EDITIONS:
        arms = {arm["arm"]: arm["damage_series_hp"] for arm in editions[version]["arms"]
                if arm["arm"] in ("base_only", "release_dual")}
        for name in ("base_only", "release_dual"):
            series = arms[name]
            if (len(series) != len(ticks) or series[0] != 0 or
                    not all(math.isfinite(v) and v >= 0 for v in series) or
                    any(later < earlier for earlier, later in zip(series, series[1:]))):
                raise ValueError(f"Invalid cumulative damage for {version} {name}")
        differences[version] = [dual - base for dual, base in
                                zip(arms["release_dual"], arms["base_only"], strict=True)]

    largest = max(abs(value) for series in differences.values() for value in series)
    limit = nice_limit(largest or 1)
    image, draw = art.panel("Megabase damage over time",
                            "Cumulative enemy damage to player buildings, in HP. The 0.10 Dual run minus the base game.")
    for panel_index, (version, release) in enumerate(zip(EDITIONS, ("0.10.20", "0.10.21"), strict=True)):
        frame = 28 + 617 * panel_index
        art.plate(draw, (frame, 211, frame + 605, 553), art.RECESS, recessed=True)
        art.text(draw, frame + 18, 243, f"Factorio {version}", 29, weight="Bold")
        art.text(draw, frame + 18, 271, f"Mod {release}", 19, color=art.SUBTLE)
        values = differences[version]
        art.text(draw, frame + 586, 244, f"End gap {values[-1]:+,.1f} HP", 24,
                 color=art.AMBER, weight="SemiBold", anchor="rm")

        left, right = frame + 100, frame + 578
        top, bottom = 293, 460
        middle = (top + bottom) / 2
        def x_position(tick):
            return left + (right - left) * tick / ticks[-1]

        for y, value in ((top, limit), (middle, 0), (bottom, -limit)):
            label = f"{value:+,g}" if value else "0"
            art.text(draw, left - 11, y, label, 22, color=art.SUBTLE, anchor="rm")
            draw.line((left, y, right, y), fill=art.SUBTLE if value == 0 else art.LIGHT,
                      width=2 if value == 0 else 1)
        for tick, anchor in ((0, "lm"), (10_800, "mm"), (30_000, "rm")):
            x = x_position(tick)
            for y in range(top, bottom, 10):
                draw.line((x, y, x, min(y + 4, bottom)), fill=art.LIGHT, width=1)
            seconds = tick // 60
            art.text(draw, x, 487, f"{tick:,}", 23, weight="SemiBold", anchor=anchor)
            art.text(draw, x, 523, f"{seconds // 60}:{seconds % 60:02d}", 21,
                     color=art.SUBTLE, anchor=anchor)
        art.text(draw, left - 11, 487, "Ticks", 21, color=art.SUBTLE, anchor="rm")
        art.text(draw, left - 11, 523, "Time", 21, color=art.SUBTLE, anchor="rm")

        points = [(x_position(tick), middle - value * (middle - top) / limit)
                  for tick, value in zip(ticks, values, strict=True)]
        draw.line(points, fill=art.BITER, width=4)
        for tick in (10_800, 30_000):
            x, y = points[ticks.index(tick)]
            draw.ellipse((x - 5, y - 5, x + 5, y + 5), fill=art.AMBER, outline=art.RECESS)

    art.text(draw, 40, 595, "Zero means equal cumulative damage. Above zero, more damage had accrued in the Dual run.", 24)
    art.text(draw, 40, 640, "One pair per edition. Both runs include native waves. Samples are 10 game seconds apart.",
             24, color=art.SUBTLE)
    image.save(dest, optimize=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir", type=Path, required=True)
    args=parser.parse_args()
    art.font_directory=args.font_dir
    figures=HERE/"figures"
    figures.mkdir(exist_ok=True)
    data=json.loads((HERE/"freeplay-comparison.json").read_bytes())
    performance(data["simulation"],figures/"freeplay-performance.png")
    live_speed(data["live_performance"],figures/"freeplay-dual.png")
    timeline = json.loads((HERE / "megabase-30000.json").read_bytes())
    megabase_timeline(timeline, figures / "megabase-timeline.png")
