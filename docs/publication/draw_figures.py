"""Render original Enemy Director gallery panels from a controlled Factorio run."""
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
    image,d=panel("Decision orders","What prompts each model to act on a Nauvis map.")
    plate(d,(29,209,1250,558),RECESS,recessed=True)
    for x,heading in ((50,"Decision maker"),(343,"Trigger"),(788,"What it can decide")):
        text(d,x,240,heading,25,weight="SemiBold",color=AMBER)
    rows=[
        ("Mother Brain","Optional strategy","A planning threshold is reached","and the colony can afford to act.","Prioritize a front, build reserves","or pursue reconnaissance."),
        ("Liquid d1-2B","Local operations","The colony has an affordable","operation to choose.","Select a scout mission, defend","a nest or fund a wave."),
        ("Laya 421M","Local group tactics","A group in the field encounters","a new threat or loses its target.","Continue the attack, change","course or withdraw."),
    ]
    for i,row in enumerate(rows):
        y=264+i*96
        plate(d,(34,y,1245,y+93),PANEL)
        text(d,50,y+30,row[0],30,weight="Bold")
        text(d,51,y+64,row[1],22,color=SUBTLE)
        for x,a,b in ((343,row[2],row[3]),(788,row[4],row[5])):
            text(d,x,y+32,a,25)
            text(d,x,y+64,b,25)
    plate(d,(29,576,1250,684),RECESS,recessed=True)
    text(d,50,608,"Factorio validates the order",27,weight="SemiBold",color=AMBER)
    text(d,50,650,"Targets, credits and expiry are checked before an order takes effect for every player.",26)
    image.save(GALLERY/"decision-roles.png",optimize=True)


def trials(report):
    sites=report["fronts"]
    elapsed=report["ticks"]
    size=report["units"]
    water=sites["water"]["controlled"]
    dry=sites["dry"]["controlled"]
    assert len(water)==len(dry)==6 and size==8
    image,d=panel("Group composition",f"Radar damage after {elapsed} ticks. Each wave costs 8 credits and starts with 8 small units.")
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
    text(d,50,606,"Preferred mix at each front",27,color=AMBER,weight="SemiBold")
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
    parser.add_argument("--thumbnail",action="store_true",help="Also regenerate the separate in-game mod icon")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
    trials(json.loads(options.measurements.read_bytes()))
    if options.thumbnail:
        thumbnail()
