"""Render the AI Enemy Director gallery with local Factorio fonts and recorded game data."""
import argparse
from functools import lru_cache
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

GALLERY = Path(__file__).with_name("gallery")
BACKGROUND, FRAME, PANEL = "#242323", "#403e3d", "#484645"
LIGHT, EDGE, RECESS = "#686564", "#272626", "#312f2e"
WHITE, AMBER, SUBTLE = "#f5f2ed", "#ffdfae", "#cfcac2"
BITER, SPITTER = "#d49856", "#90afb0"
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


def reserve_order(trace):
    protected = trace["reserve_credits"]
    lowest = trace["minimum_observed_balance"]
    possible = trace["candidate_animals"]
    cap = trace["offered_animals"]
    dispatched = trace["dispatched_animals"]
    options = trace["capped_raids"]
    # The large candidate and the dispatched group refer to different targets.
    assert trace["candidate_raid"] in options and trace["selected_raid"] in options
    assert trace["candidate_raid"] != trace["selected_raid"]
    assert 0 < dispatched <= cap < possible and lowest >= protected
    assert trace["objective_hit"] and trace["first_hit_tick"] > trace["reserve_until_tick"]

    image, d = panel("How a reserve limited two raid options",
                     f'In this campaign, {trace["planner"]} was the Mother Brain. Liquid chose the raid.')
    plate(d, (29, 209, 1250, 312), PANEL)
    text(d, 50, 238, "Mother Brain set a reserve", 29, weight="Bold", color=AMBER)
    text(d, 50, 279, f"Factorio protected {protected} wave credits.", 27)
    text(d, 832, 238, f'Lowest of {trace["balance_samples"]} balance readings', 25, color=SUBTLE)
    text(d, 832, 279, f"{lowest} wave credits", 29, weight="Bold")

    plate(d, (29, 327, 1250, 551), RECESS, recessed=True)
    text(d, 50, 352, "Two raid targets shared one spending limit", 26, weight="SemiBold", color=AMBER)
    text(d, 1224, 352, "Animals", 25, weight="SemiBold", color=AMBER, anchor="rm")
    rows = [
        ("Target A before the limit", possible),
        ("Limit for either target", cap),
        ("Group sent to target B", dispatched),
    ]
    slot_width = 598 / possible
    for i, (label, count) in enumerate(rows):
        y = 377 + i * 56
        if i % 2 == 0:
            d.rectangle((34, y, 1245, y + 54), fill=PANEL)
        text(d, 50, y + 26, label, 26)
        for j in range(possible):
            x = 472 + round(j * slot_width)
            right = 468 + round((j + 1) * slot_width)
            d.rectangle((x, y + 15, right, y + 38), fill=BITER if j < count else BACKGROUND)
        text(d, 1224, y + 26, str(count), 31, weight="Bold", anchor="rm")

    plate(d, (29, 567, 1250, 684), PANEL)
    text(d, 50, 601, "The group damaged target B", 29, weight="SemiBold", color=AMBER)
    text(d, 50, 649, "Liquid sent the group while the reserve was active. Its first hit came after the reserve expired.", 26)
    image.save(GALLERY / "reserve-order.png", optimize=True)


def trials(report):
    sites=report["fronts"]
    elapsed=report["ticks"]
    size=report["units"]
    water=sites["water"]["controlled"]
    dry=sites["dry"]["controlled"]
    assert len(water)==len(dry)==6 and size==8
    cost=water[0]["spent"]
    assert all(w["spent"]==cost for w in water+dry)
    image,d=panel("Which group dealt more damage?",
                  f"Each radar faced six waves of {size} attackers, with {elapsed} ticks per wave and a preset mix.")
    plate(d,(29,209,1250,552),RECESS,recessed=True)
    for x,label in ((51,"Wave"),(191,"Biters / Spitters"),(628,"Damage across water"),(944,"Damage on dry land")):
        text(d,x,239,label,26,color=AMBER,weight="SemiBold")
    for a,b in zip(water,dry,strict=True):
        assert (a["wave"],a["biters"],a["spitters"]) == (b["wave"],b["biters"],b["spitters"])
        i=a["wave"]-1
        y=264+47*i
        if i%2==0:
            d.rectangle((34,y,1245,y+46),fill=PANEL)
        text(d,56,y+23,str(i+1),26,weight="SemiBold")
        text(d,196,y+23,f'{a["biters"]} / {a["spitters"]}',27,weight="SemiBold")
        for j in range(size):
            x=288+26*j
            d.rectangle((x,y+13,x+21,y+32),fill=BITER if j<a["biters"] else SPITTER)
        text(d,634,y+23,f'{a["damage"]:g} HP',27)
        text(d,950,y+23,f'{b["damage"]:g} HP',27)
    plate(d,(29,571,1250,685),PANEL)
    text(d,50,606,"Highest damage in these trials",27,color=AMBER,weight="SemiBold")
    text(d,50,648,"Each mix was tested twice",23,color=SUBTLE)
    for x,site,caption in ((628,"water","Across water"),(944,"dry","On dry ground")):
        value=sites[site]["controlled"][-1]["preferred_ranged"]
        assert value in (.25,.5,.75)
        text(d,x,606,caption,23,color=SUBTLE)
        text(d,x,648,f"{round(size*(1-value))} biters / {round(size*value)} spitters",26,weight="Bold")
    image.save(GALLERY/"learning-from-a-front.png",optimize=True)


def megabase_waves(report):
    count = report["groups_per_run"]
    size = report["animals_per_group"]
    total = count * size
    image, d = panel("Two ways to assemble at a megabase",
                     f"The test booked {count} waves of {size} against the megabase’s original powered defenses.")

    # The earlier and updated rally rules use the same scale within each measure.
    rules = (("towards_target", SPITTER), ("checks_visible_turrets", BITER))
    plate(d, (29, 208, 1250, 266), PANEL)
    for x, (_, color), label in zip(
        (51, 614), rules,
        ("Before · Assemble toward the target", "After · Check visible turret ranges first"),
        strict=True,
    ):
        d.rectangle((x, 230, x + 25, 245), fill=color)
        text(d, x + 39, 236, label, 26, weight="SemiBold")

    plate(d, (29, 279, 1250, 552), RECESS, recessed=True)
    columns = (
        (233, 398, total, "Peak attackers alive at once", "peak_living_paid_animals", (0, 60, 120, 180)),
        (749, 384, 2000, "Damage to existing buildings (HP)", "original_building_damage_hp", (0, 1000, 2000)),
    )
    text(d, 50, 312, "Factorio", 26, weight="SemiBold", color=AMBER)
    for x, _, _, label, _, _ in columns:
        text(d, x, 312, label, 26, weight="SemiBold", color=AMBER)
    d.line((40, 342, 1240, 342), fill=EDGE, width=2)
    d.line((40, 427, 1240, 427), fill=EDGE, width=2)

    for x, width, maximum, _, field, ticks in columns:
        for tick in ticks:
            line_x = x + round(width * tick / maximum)
            d.line((line_x, 351, line_x, 506), fill=FRAME, width=1)
            text(d, line_x, 529, f"{tick:,}", 21, color=SUBTLE, anchor="mm")
        for index, pair in enumerate(report["editions"].values()):
            middle = 386 + index * 85
            for offset, (rule, color) in zip((-17, 17), rules, strict=True):
                value = pair[rule][field]
                bar_end = x + round(width * value / maximum)
                y = middle + offset
                d.rectangle((x, y - 7, bar_end, y + 7), fill=color)
                text(d, bar_end + 10, y - 1, f"{value:,g}", 25, weight="SemiBold")

    for index, edition in enumerate(report["editions"]):
        text(d, 50, 386 + index * 85, edition, 34, weight="Bold")

    runs = [run for pair in report["editions"].values() for run in pair.values()]
    assert all(run["paid_animals_lost"] == total and run["assigned_laser_hits"] == 0 for run in runs)
    plate(d, (29, 567, 1250, 684), PANEL)
    text(d, 50, 601, "No group hit its assigned laser", 29, weight="Bold", color=AMBER)
    text(d, 50, 648, f"The damage came from hits on other buildings. All {total} attackers died in each of the four runs.", 26)
    image.save(GALLERY / "megabase-waves.png", optimize=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir",type=Path,help="Factorio data/core/fonts directory")
    parser.add_argument("--measurements",type=Path,default=GALLERY/"front-trials.json")
    parser.add_argument("--reserve-trace",type=Path,default=GALLERY/"reserve-trace.json")
    parser.add_argument("--megabase-results",type=Path,default=GALLERY/"megabase-waves.json")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
    trials(json.loads(options.measurements.read_bytes()))
    reserve_order(json.loads(options.reserve_trace.read_bytes()))
    megabase_waves(json.loads(options.megabase_results.read_bytes()))
