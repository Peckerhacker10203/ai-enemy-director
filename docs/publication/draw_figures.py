"""Render the Enemy Director gallery with local Factorio fonts and recorded game data."""
import argparse
from functools import lru_cache
import json
import math
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parents[2]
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
    text(draw,36,47,"Enemy Director",37,weight="Bold",color=AMBER)
    for x in range(289,1022,8):
        draw.line((x,34,x,55),fill="#302e2e",width=3)
        draw.line((x+3,34,x+3,55),fill="#504e4d")
    text(draw,1240,46,"Factorio 2.0.77",23,color=SUBTLE,anchor="rm")
    draw.line((26,79,1253,79),fill=EDGE,width=2)
    text(draw,38,124,view,42,weight="Bold",color=AMBER)
    text(draw,40,174,caption,26)
    return image,draw


def decisions():
    image, d = panel("Who decides on Nauvis?",
                     "On the Windows host, Dual runs two local workers. Compact uses one Liquid worker for both roles.")
    plate(d, (29, 209, 1250, 433), RECESS, recessed=True)
    for x, heading in ((50, "Decision"), (345, "Dual (default)"),
                       (558, "Compact"), (807, "Example choices")):
        text(d, x, 237, heading, 25, weight="SemiBold", color=AMBER)
    rows = [
        ("Colony operations", "When a mission is available", "Liquid d1-2B",
         "Send a scout, fund a raid", "or save for a larger wave."),
        ("Group tactics", "When a group faces danger", "Laya 421M",
         "Attack through a breach,", "take a detour or retreat."),
    ]
    for i, (role, trigger, dual_model, first, second) in enumerate(rows):
        y = 261 + i * 83
        plate(d, (34, y, 1245, y + 81), PANEL)
        text(d, 50, y + 25, role, 30, weight="Bold")
        text(d, 50, y + 59, trigger, 22, color=SUBTLE)
        text(d, 345, y + 40, dual_model, 27, weight="SemiBold")
        text(d, 558, y + 40, "Liquid d1-2B", 27, weight="SemiBold")
        text(d, 807, y + 25, first, 25)
        text(d, 807, y + 56, second, 25)
    plate(d, (29, 448, 1250, 551), PANEL)
    text(d, 50, 477, "Mother Brain (optional)", 29, weight="Bold", color=AMBER)
    text(d, 50, 519, "With either setup, a configured endpoint can focus a target, protect wave credits or ask for a scout.", 26)
    plate(d, (29, 567, 1250, 684), RECESS, recessed=True)
    text(d, 50, 601, "Factorio checks each order for the shared map", 29, weight="SemiBold", color=AMBER)
    text(d, 50, 649, "A raid can proceed if the target is still valid, the colony can pay and the order arrived on time.", 26)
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

    image, d = panel("How a reserve order changed one raid",
                     f'One recorded campaign with {trace["planner"]} as Mother Brain in Enemy Director {trace["mod"]}.')
    plate(d, (29, 209, 1250, 312), PANEL)
    text(d, 50, 238, f'{trace["planner"]} chose to hold reserves', 29, weight="Bold", color=AMBER)
    text(d, 50, 279, f"Factorio protected {protected} wave credits.", 27)
    text(d, 832, 238, "Lowest observed balance", 25, color=SUBTLE)
    text(d, 832, 279, f"{lowest} wave credits", 29, weight="Bold")

    plate(d, (29, 327, 1250, 551), RECESS, recessed=True)
    text(d, 50, 352, "Raid options and dispatch", 26, weight="SemiBold", color=AMBER)
    text(d, 1224, 352, "Animals", 25, weight="SemiBold", color=AMBER, anchor="rm")
    rows = [
        ("Possible raid at one target", possible),
        (f"Limit on each of {len(options)} raid options", cap),
        ("Liquid’s raid on the other target", dispatched),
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
    text(d, 50, 601, "The group hit its objective", 29, weight="SemiBold", color=AMBER)
    text(d, 50, 649, f'It left at tick {trace["dispatch_tick"]:,}. The first hit came at tick {trace["first_hit_tick"]:,}, after the reserve expired.', 26)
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
    image,d=panel("Group composition at two radar sites",
                  f"Each wave had {elapsed} ticks to damage the radar and spent {cost} credits on {size} small units.")
    plate(d,(29,209,1250,552),RECESS,recessed=True)
    for x,label in ((51,"Wave"),(191,"Biters / Spitters"),(628,"Across water"),(944,"On dry ground")):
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
    text(d,50,606,"Preferred mix at these two sites",27,color=AMBER,weight="SemiBold")
    text(d,50,648,"After two trials per mix",23,color=SUBTLE)
    for x,site,caption in ((628,"water","Across water"),(944,"dry","On dry ground")):
        value=sites[site]["controlled"][-1]["preferred_ranged"]
        assert value in (.25,.5,.75)
        text(d,x,606,caption,23,color=SUBTLE)
        text(d,x,648,f"{round(size*(1-value))} biters / {round(size*value)} spitters",26,weight="Bold")
    image.save(GALLERY/"learning-from-a-front.png",optimize=True)


def thumbnail():
    # Abstract swarm emblem constructed from geometric primitives at 4x resolution.
    image = Image.new("RGB",(576,576),"#142a2d")
    d=ImageDraw.Draw(image)
    d.rounded_rectangle((24,24,551,551),radius=95,outline="#526863",width=6)
    for left in (True,False):
        mirror = lambda points: points if left else [(576-x,y) for x,y in points]
        for points in [[(271,198),(220,136),(167,104),(188,170),(238,221)],
                       [(252,276),(193,226),(119,210),(163,255),(231,298)],
                       [(239,322),(162,306),(96,338),(166,346),(237,347)],
                       [(246,378),(178,389),(135,447),(199,419),(258,407)]]:
            d.polygon(mirror(points),fill="#e8a66b")
    for cy,rx,ry in [(214,41,37),(295,56,55),(382,46,64)]:
        d.polygon([(288+rx*math.cos(i*math.pi/3),cy+ry*math.sin(i*math.pi/3)) for i in range(6)],fill="#edf0d9")
    d.ellipse((276,202,300,226),fill="#b65b37")
    image.resize((144,144),Image.Resampling.LANCZOS).save(ROOT/"mod/thumbnail.png",optimize=True)


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir",type=Path,help="Factorio data/core/fonts directory")
    parser.add_argument("--measurements",type=Path,default=GALLERY/"front-trials.json")
    parser.add_argument("--reserve-trace",type=Path,default=GALLERY/"reserve-trace.json")
    parser.add_argument("--thumbnail",action="store_true",help="Also regenerate the separate in-game mod icon")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
    trials(json.loads(options.measurements.read_bytes()))
    reserve_order(json.loads(options.reserve_trace.read_bytes()))
    if options.thumbnail:
        thumbnail()
