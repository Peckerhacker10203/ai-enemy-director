"""Check that the role unit colors stay distinct (design 5.4.2).

The mask tints come from mod/campaign/roles.lua through lupa, the vanilla
mask tints from qa/fixtures/vanilla_enemy_tints.json. The icon tints are read
from the prototypes the data stage builds on the vanilla fixture
(qa/lua/data_fixture.lua). Colors are sRGB, converted to CIELAB under D65 and
compared with CIEDE2000 at full precision. With --factorio-data the fixture is
also checked against the game's base/prototypes/entity/enemy-constants.lua.
"""
import argparse
import itertools
import json
import math
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "out/lua-python"))
from lupa.lua52 import LuaRuntime

ROLES = ROOT / "mod/campaign/roles.lua"
FIXTURE = ROOT / "qa/fixtures/vanilla_enemy_tints.json"
# Global Constraints, palette: across roles, against vanilla and between
# tier-5 accents; between neighboring tiers of one role; tier-5 tint1 ceiling.
APART = 10.0
NEIGHBORS = 5.0
DARK = 20.0
# Icons: a tint multiplies the whole picture, so an icon tint keeps at least
# this lightness. L* 70 is Y = 0.41: the darkest icon keeps about 41 % of the
# vanilla icon's brightness. Icons of different roles that share a picture,
# the untinted vanilla icon included, stay APART like the sprites.
ICON_FLOOR = 70.0

# The D65 white of the sRGB matrices below.
WHITE = (0.95047, 1.0, 1.08883)
# Sharma, Wu and Dalal (2005), table 1: CIELAB pairs and their CIEDE2000.
REFERENCE = (
    ((50.0, 2.6772, -79.7751), (50.0, 0.0, -82.7485), 2.0425),
    ((50.0, 3.1571, -77.2803), (50.0, 0.0, -82.7485), 2.8615),
    ((50.0, 2.8361, -74.0200), (50.0, 0.0, -82.7485), 3.4412),
    ((50.0, -1.3802, -84.2814), (50.0, 0.0, -82.7485), 1.0000),
    ((50.0, -1.1848, -84.8006), (50.0, 0.0, -82.7485), 1.0000),
    ((50.0, -0.9009, -85.5211), (50.0, 0.0, -82.7485), 1.0000),
    ((50.0, 0.0, 0.0), (50.0, -1.0, 2.0), 2.3669),
    ((50.0, -1.0, 2.0), (50.0, 0.0, 0.0), 2.3669),
    ((50.0, 2.4900, -0.0010), (50.0, -2.4900, 0.0009), 7.1792),
    ((50.0, 2.4900, -0.0010), (50.0, -2.4900, 0.0010), 7.1792),
    ((50.0, 2.4900, -0.0010), (50.0, -2.4900, 0.0011), 7.2195),
    ((50.0, 2.4900, -0.0010), (50.0, -2.4900, 0.0012), 7.2195),
    ((50.0, -0.0010, 2.4900), (50.0, 0.0009, -2.4900), 4.8045),
    ((50.0, -0.0010, 2.4900), (50.0, 0.0010, -2.4900), 4.8045),
    ((50.0, -0.0010, 2.4900), (50.0, 0.0011, -2.4900), 4.7461),
    ((50.0, 2.5, 0.0), (50.0, 0.0, -2.5), 4.3065),
    ((50.0, 2.5, 0.0), (73.0, 25.0, -18.0), 27.1492),
    ((50.0, 2.5, 0.0), (61.0, -5.0, 29.0), 22.8977),
    ((50.0, 2.5, 0.0), (56.0, -27.0, -3.0), 31.9030),
    ((50.0, 2.5, 0.0), (58.0, 24.0, 15.0), 19.4535),
    ((50.0, 2.5, 0.0), (50.0, 3.1736, 0.5854), 1.0000),
    ((50.0, 2.5, 0.0), (50.0, 3.2972, 0.0), 1.0000),
    ((50.0, 2.5, 0.0), (50.0, 1.8634, 0.5757), 1.0000),
    ((50.0, 2.5, 0.0), (50.0, 3.2592, 0.3350), 1.0000),
    ((60.2574, -34.0099, 36.2677), (60.4626, -34.1751, 39.4387), 1.2644),
    ((63.0109, -31.0961, -5.8663), (62.8187, -29.7946, -4.0864), 1.2630),
    ((61.2901, 3.7196, -5.3901), (61.4292, 2.2480, -4.9620), 1.8731),
    ((35.0831, -44.1164, 3.7933), (35.0232, -40.0716, 1.5901), 1.8645),
    ((22.7233, 20.0904, -46.6940), (23.0331, 14.9730, -42.5619), 2.0373),
    ((36.4612, 47.8580, 18.3852), (36.2715, 50.5065, 21.2231), 1.4146),
    ((90.8027, -2.0831, 1.4410), (91.1528, -1.6435, 0.0447), 1.4441),
    ((90.9257, -0.5406, -0.9208), (88.6381, -0.8985, -0.7239), 1.5381),
    ((6.7747, -0.2908, -2.4247), (5.8714, -0.0985, -2.2286), 0.6377),
    ((2.0776, 0.0795, -1.1350), (0.9033, -0.0636, -0.5514), 0.9082),
)


def lab(rgb):
    """CIELAB (D65) of an sRGB color with channels from 0 to 1."""
    def linear(c):
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4

    def f(t):
        return t ** (1 / 3) if t > (6 / 29) ** 3 else t / (3 * (6 / 29) ** 2) + 4 / 29

    r, g, b = (linear(c) for c in rgb[:3])
    x = (0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / WHITE[0]
    y = (0.2126729 * r + 0.7151522 * g + 0.0721750 * b) / WHITE[1]
    z = (0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / WHITE[2]
    return 116 * f(y) - 16, 500 * (f(x) - f(y)), 200 * (f(y) - f(z))


def ciede2000(lab1, lab2):
    """CIEDE2000 color difference with kL = kC = kH = 1."""
    (l1, a1, b1), (l2, a2, b2) = lab1, lab2
    c_bar = (math.hypot(a1, b1) + math.hypot(a2, b2)) / 2
    g = 0.5 * (1 - math.sqrt(c_bar ** 7 / (c_bar ** 7 + 25 ** 7)))
    a1p, a2p = (1 + g) * a1, (1 + g) * a2
    c1p, c2p = math.hypot(a1p, b1), math.hypot(a2p, b2)
    h1p = math.degrees(math.atan2(b1, a1p)) % 360
    h2p = math.degrees(math.atan2(b2, a2p)) % 360
    delta_l, delta_c = l2 - l1, c2p - c1p
    if c1p * c2p == 0:
        delta_h, h_bar = 0.0, h1p + h2p
    else:
        delta_h = h2p - h1p
        if delta_h > 180:
            delta_h -= 360
        elif delta_h < -180:
            delta_h += 360
        if abs(h1p - h2p) <= 180:
            h_bar = (h1p + h2p) / 2
        elif h1p + h2p < 360:
            h_bar = (h1p + h2p + 360) / 2
        else:
            h_bar = (h1p + h2p - 360) / 2
    delta_hue = 2 * math.sqrt(c1p * c2p) * math.sin(math.radians(delta_h) / 2)
    l_bar, cp_bar = (l1 + l2) / 2, (c1p + c2p) / 2
    t = (1 - 0.17 * math.cos(math.radians(h_bar - 30)) + 0.24 * math.cos(math.radians(2 * h_bar))
         + 0.32 * math.cos(math.radians(3 * h_bar + 6)) - 0.20 * math.cos(math.radians(4 * h_bar - 63)))
    rotation = 30 * math.exp(-(((h_bar - 275) / 25) ** 2))
    r_c = 2 * math.sqrt(cp_bar ** 7 / (cp_bar ** 7 + 25 ** 7))
    s_l = 1 + 0.015 * (l_bar - 50) ** 2 / math.sqrt(20 + (l_bar - 50) ** 2)
    s_c = 1 + 0.045 * cp_bar
    s_h = 1 + 0.015 * cp_bar * t
    r_t = -math.sin(math.radians(2 * rotation)) * r_c
    dl, dc, dh = delta_l / s_l, delta_c / s_c, delta_hue / s_h
    return math.sqrt(dl * dl + dc * dc + dh * dh + r_t * dc * dh)


def rgb(hex_color):
    return tuple(int(hex_color[i:i + 2], 16) / 255 for i in (1, 3, 5))


def role_tints(roles_path):
    """Per role: {tier: tint1} and the tier-5 accent, from the role table."""
    roles = LuaRuntime().execute(roles_path.read_text(encoding="utf-8"))
    ids = [roles.ROLES[index] for index in range(1, len(roles.ROLES) + 1)]
    tints, accents = {}, {}
    for role in ids:
        tints[role] = {}
        for tier in range(1, 6):
            row = roles.row(role, tier)
            if row is not None and row.tint1 is not None:
                tints[role][tier] = row.tint1
        five = roles.row(role, 5)
        if five is not None and five.tint2 is not None:
            accents[role] = five.tint2
    names = {roles.name(chassis, tier) for chassis in ("biter", "spitter") for tier in range(1, 5)}
    return tints, accents, names


def fixture_failures(fixture, names, factorio_data):
    """The fixture must name the eight vanilla units; with game data, its tints must match it."""
    failures = []
    if set(fixture) != names:
        failures.append(f"FAIL fixture units {sorted(fixture)} are not the vanilla units {sorted(names)}")
    if factorio_data is not None:
        lua = LuaRuntime()
        constants = factorio_data / "base/prototypes/entity/enemy-constants.lua"
        lua.execute(constants.read_text(encoding="utf-8"))
        game = lua.globals()
        for unit, entry in sorted(fixture.items()):
            value = game[entry["constant"]]
            found = None if value is None else [value[index] for index in range(1, len(value) + 1)]
            if found != entry["tint"]:
                failures.append(f"FAIL fixture {unit}: {entry['constant']} is {found} in {constants}, "
                                f"{entry['tint']} in the fixture")
    return failures


def built_icons(roles_path):
    """The unit icons the data stage builds on the vanilla fixture with this role
    table: (name, role, picture, tint) each; an untinted icon has tint (1, 1, 1)."""
    lua = LuaRuntime()
    root = ROOT.as_posix()
    lua.execute(f"package.path='{root}/mod/?.lua;'..package.path")
    roles = lua.execute(roles_path.read_text(encoding="utf-8"))
    lua.globals().package.loaded["campaign.roles"] = roles
    raw = lua.eval(f"(function() local data=dofile('{root}/qa/lua/data_fixture.lua')('2.1') "
                   f"dofile('{root}/mod/data.lua') dofile('{root}/mod/data-final-fixes.lua') return data.raw end)()")
    icons = []
    for name, unit in sorted(raw.unit.items()):
        owner = roles.of(name)
        if owner[0] is None:
            continue
        layer = unit.icons[1] if unit.icons is not None else None
        picture = unit.icon if layer is None else layer.icon
        tint = (1.0, 1.0, 1.0) if layer is None or layer.tint is None else (layer.tint.r, layer.tint.g, layer.tint.b)
        icons.append((name, owner[0], picture, tint))
    return icons


def icon_failures(icons, accents):
    """Icons of different roles that share a picture stay APART, every tinted icon
    keeps ICON_FLOOR, and the roles' icon lightness follows their accents'."""
    found = []

    def hexed(tint):
        return "#" + "".join(f"{round(channel * 255):02x}" for channel in tint)

    for first, second in itertools.combinations(icons, 2):
        if first[2] == second[2] and first[1] != second[1]:
            delta = ciede2000(lab(first[3]), lab(second[3]))
            if delta < APART:
                found.append(f"FAIL icons sharing {first[2]}: {first[0]} {hexed(first[3])} - "
                             f"{second[0]} {hexed(second[3])}: dE00 {delta:.4f} < {APART}")
    lightness = {}
    for name, role, _, tint in icons:
        if tint != (1.0, 1.0, 1.0):
            here = lab(tint)[0]
            lightness.setdefault(role, []).append(here)
            if here < ICON_FLOOR:
                found.append(f"FAIL icon lightness: {name} {hexed(tint)} has L* {here:.4f} < {ICON_FLOOR}")
    order = {role: lab(rgb(accent))[0] for role, accent in accents.items() if role in lightness}
    for first, second in itertools.permutations(sorted(order), 2):
        if order[first] < order[second] and max(lightness[first]) > min(lightness[second]) + 1e-9:
            found.append(f"FAIL icon order: {first} icons are lighter than {second} icons, "
                         f"but its accent is darker")
    return found


def failures(roles_path=ROLES, fixture_path=FIXTURE, factorio_data=None):
    """Every failing pair or bound, each as one line; empty when the palette passes."""
    found = []
    for index, (first, second, expected) in enumerate(REFERENCE, 1):
        if abs(ciede2000(first, second) - expected) >= 5e-5:
            found.append(f"FAIL CIEDE2000 reference pair {index}: {ciede2000(first, second):.4f}, want {expected}")
    tints, accents, names = role_tints(roles_path)
    fixture = json.loads(fixture_path.read_text(encoding="utf-8"))["tints"]
    found += fixture_failures(fixture, names, factorio_data)
    vanilla = {unit: entry["tint"] for unit, entry in fixture.items()}

    def check(kind, first, second, bound):
        (name1, color1), (name2, color2) = first, second
        rgb1 = color1 if isinstance(color1, list) else rgb(color1)
        rgb2 = color2 if isinstance(color2, list) else rgb(color2)
        delta = ciede2000(lab(rgb1), lab(rgb2))
        if delta < bound:
            found.append(f"FAIL {kind}: {name1} {color1} - {name2} {color2}: dE00 {delta:.4f} < {bound}")

    early = [(f"{role} T{tier}", color) for role, by_tier in tints.items() for tier, color in sorted(by_tier.items())
             if tier <= 4]
    for first, second in itertools.combinations(early, 2):
        if first[0].split()[0] != second[0].split()[0]:
            check("across roles", first, second, APART)
    for role, by_tier in tints.items():
        for tier, color in sorted(by_tier.items()):
            for unit, tint in sorted(vanilla.items()):
                check("against vanilla", (f"{role} T{tier}", color), (unit, tint), APART)
            if tier + 1 in by_tier:
                check("neighboring tiers", (f"{role} T{tier}", color), (f"{role} T{tier + 1}", by_tier[tier + 1]),
                      NEIGHBORS)
        if 5 in by_tier and lab(rgb(by_tier[5]))[0] > DARK:
            found.append(f"FAIL tier 5 tint1: {role} {by_tier[5]} has L* {lab(rgb(by_tier[5]))[0]:.4f} > {DARK}")
    for first, second in itertools.combinations(sorted(accents.items()), 2):
        check("tier-5 accents", (f"{first[0]} accent", first[1]), (f"{second[0]} accent", second[1]), APART)
    # Every accent against vanilla but the normal spitter's, which is the
    # vanilla small spitter's own tint by design (design 5.4.1).
    for role, accent in sorted(accents.items()):
        if role != "spitter":
            for unit, tint in sorted(vanilla.items()):
                check("accent against vanilla", (f"{role} accent", accent), (unit, tint), APART)
    found += icon_failures(built_icons(roles_path), accents)
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--roles", type=Path, default=ROLES, help="role table to check (default: the mod's)")
    parser.add_argument("--factorio-data", type=Path, help="Factorio data directory to verify the fixture against")
    args = parser.parse_args(argv)
    found = failures(args.roles, FIXTURE, args.factorio_data)
    for line in found:
        print(line, flush=True)
    if not found:
        print("PASS role_palette", flush=True)
    return 1 if found else 0


if __name__ == "__main__":
    sys.exit(main())
