"""Render the AI Enemy Director gallery panels in Factorio's style with the game's own fonts."""
import argparse
from functools import lru_cache
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

GALLERY = Path(__file__).with_name("gallery")
BACKGROUND, FRAME, PANEL = "#242323", "#403e3d", "#484645"
LIGHT, EDGE, RECESS = "#686564", "#272626", "#312f2e"
WHITE, AMBER, SUBTLE = "#f5f2ed", "#ffdfae", "#cfcac2"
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


if __name__ == "__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--font-dir",type=Path,help="Factorio data/core/fonts directory")
    options=parser.parse_args()
    font_directory=options.font_dir
    GALLERY.mkdir(parents=True,exist_ok=True)
    decisions()
