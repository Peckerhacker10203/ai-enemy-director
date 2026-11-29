"""Count and chart damage episodes in the 600-tick megabase observations."""
import argparse
import json
import math
from pathlib import Path


HERE = Path(__file__).resolve().parent
ARMS = ("base_only", "release_dual", "release_offline", "private_transit_scout_candidate_dual")
STEP = 600


def increments(series):
    if len(series) != 51 or series[0] != 0 or not all(math.isfinite(value) for value in series):
        raise ValueError("Expected 51 finite cumulative observations from 0 to 30,000 ticks")
    deltas = [round(b - a, 4) for a, b in zip(series, series[1:])]
    if any(change < 0 for change in deltas):
        raise ValueError("Cumulative observations decreased")
    return deltas


def find_episodes(damage, losses, paid_hits, quiet_bins):
    active = [i for i, hp in enumerate(damage) if hp > 0]
    spans = []
    for i in active:
        if not spans or i - spans[-1][-1] > quiet_bins:
            spans.append([i])
        else:
            spans[-1].append(i)
    results = []
    for span in spans:
        first, last = span[0], span[-1]
        bins = slice(first, last + 1)
        results.append(dict(first_bin_start_tick=first * STEP, last_bin_end_tick=(last + 1) * STEP,
                            observed_span_ticks=(last + 1 - first) * STEP, active_bins=len(span),
                            damage_hp=round(sum(damage[bins]), 2), destroyed=sum(losses[bins]),
                            paid_objective_hits=sum(paid_hits[bins]), peak_hp_per_600_ticks=max(damage[bins]),
                            starts_near_record_boundary=first < quiet_bins,
                            ends_near_record_boundary=len(damage) - 1 - last < quiet_bins))
    return results


def best_window(deltas, bins):
    scores = [round(sum(deltas[i:i + bins]), 2) for i in range(len(deltas) - bins + 1)]
    maximum = max(scores)
    i = scores.index(maximum)
    return dict(window_ticks=bins * STEP, earliest_start_tick=i * STEP,
                end_tick=(i + bins) * STEP, damage_hp=maximum)


def summarize(record):
    if record["damage_series_start_tick"] != 0 or record["damage_series_tick_step"] != STEP:
        raise ValueError("Unexpected observations")
    report = {"method": "Damage to player buildings across Nauvis. Ten-second bins. Two consecutive empty bins separate episodes. Military groups can overlap. Boundary episodes may have begun earlier or continued later.",
              "editions": {}}
    for edition in record["editions"]:
        rows = {}
        for row in edition["arms"]:
            dmg = increments(row["damage_series_hp"])
            losses = increments(row["destroyed_series"])
            paid = increments(row["paid_objective_hits_series"])
            episodes = find_episodes(dmg, losses, paid, 2)
            if (abs(sum(r["damage_hp"] for r in episodes) - row["enemy_building_damage_hp"]) > .05 or
                    sum(r["destroyed"] for r in episodes) != row["player_structures_destroyed"] or
                    sum(r["paid_objective_hits"] for r in episodes) != sum(paid)):
                raise ValueError(f'Inconsistent totals for {edition["engine"]} {row["arm"]}')
            rows[row["arm"]] = dict(episodes=episodes, damage_hp_per_600_ticks=dmg,
                                    peak_windows=[best_window(dmg, bins) for bins in (1, 3, 6)],
                                    count_by_quiet_seconds={str(10*n): len(find_episodes(dmg, losses, paid, n)) for n in (1, 2, 3)})
        if set(rows) != set(ARMS):
            raise ValueError("Missing comparison arm")
        report["editions"][edition["engine"]] = rows
    return report


def render(report, target, font_dir):
    import draw_figures as art
    from draw_comparisons import nice_limit

    art.font_directory = font_dir
    chart, draw = art.panel("When did attacks do damage?", "Enemy damage to player buildings in each 10-second interval on the megabase.")
    arms = (("base_only", "Base game", art.SPITTER), ("release_dual", "Director + Dual", art.BITER))
    for i, (_, name, color) in enumerate(arms):
        x = 43 + i * 253
        draw.rectangle((x, 212, x + 18, 228), fill=color)
        art.text(draw, x + 30, 220, name, 23, weight="SemiBold")
    maximum = nice_limit(max(max(rows[arm]["damage_hp_per_600_ticks"]) for rows in report["editions"].values() for arm,_,_ in arms) or 1)
    for i, (edition, rows) in enumerate(sorted(report["editions"].items())):
        x, y = 32 + 616*i, 253
        art.plate(draw, (x, y, x+598, 550), art.RECESS, recessed=True)
        art.text(draw, x+22, 286, f"Factorio {edition}", 29, weight="Bold")
        left, right, top, bottom = x+77, x+574, 327, 481
        for f in (0, .5, 1):
            height = bottom - (bottom - top)*f
            draw.line((left, height, right, height), fill=art.EDGE, width=2)
            art.text(draw,left-8,height,f"{maximum*f:,.0f}",19,color=art.SUBTLE,anchor="rm")
        stride = (right - left) / 50
        for k, (arm, _, color) in enumerate(arms):
            for n, value in enumerate(rows[arm]["damage_hp_per_600_ticks"]):
                if value <= 0:
                    continue
                l = left + n*stride + (0 if k == 0 else stride/2)
                h = bottom - (bottom - top)*value/maximum
                draw.rectangle((round(l), min(bottom-1,round(h)), round(l + stride/2)-1, bottom-1), fill=color)
        for t, anchor in ((0,"lm"),(12000,"mm"),(24000,"mm"),(30000,"rm")):
            seconds = t//60
            art.text(draw, left + (right-left)*t/30000, 519, f"{seconds//60}:{seconds%60:02d}",20,color=art.SUBTLE,anchor=anchor)
    art.text(draw,40,596,"Each bar covers ten seconds of game time. Taller bars mean more damage during that interval.",24)
    art.text(draw,40,641,"Native attacks continue in both games. A quiet interval by itself gives no evidence of planning.",24,color=art.SUBTLE)
    chart.save(target, optimize=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir", type=Path, required=True)
    parser.add_argument("--input", type=Path, default=HERE/"megabase-30000.json")
    parser.add_argument("--results", type=Path, default=HERE/"megabase-episodes.json")
    parser.add_argument("--figure", type=Path, default=HERE/"figures/megabase-episodes.png")
    args = parser.parse_args()
    analysis = summarize(json.loads(args.input.read_bytes()))
    args.results.write_text(json.dumps(analysis, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    render(analysis, args.figure, args.font_dir)
