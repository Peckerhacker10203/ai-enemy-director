"""Predeclared maps for the matched policy arena. Keep whole layout families together."""
from hashlib import sha256


FAMILIES = {
    'reference': ('development', 'radar', 'radar', (27, 9), (23, -14), (21, 7)),
    'smelter': ('development', 'stone-furnace', 'stone-furnace', (26, 11), (20, -19), (20, 9)),
    'offset-factory': ('holdout', 'assembling-machine-1', 'assembling-machine-1', (25, 15), (22, -12), (20, 12)),
    'offset-lab': ('holdout', 'lab', 'lab', (24, -12), (24, 14), (18, -15)),
}
ROTATIONS = (0, 1, 2)


def specification(family, rotation):
    if family not in FAMILIES or rotation not in ROTATIONS:
        raise ValueError('Unknown arena family or rotation')
    split, guarded, open_name, guard_pos, open_pos, turret = FAMILIES[family]
    seed = 104729 if (family, rotation) == ('reference', 0) else int.from_bytes(
        sha256(f'ai-enemy-director/arena-v2/{family}/{rotation}'.encode()).digest()[:4], 'little')

    def point(x, y):
        return ([x,y], [-y,x], [x,-y])[rotation]

    sign = 1 if turret[1] > 0 else -1
    return dict(family=family, rotation=rotation, split=split, seed=seed,
        opening=dict(covered_name=guarded,open_name=open_name,covered=point(*guard_pos),
            open=point(*open_pos),turret=point(*turret),walls=[point(turret[0]-4, turret[1]+sign*i) for i in range(-3,4)],
            roster=[point(-9+i%6,-5+2*(i//6)) for i in range(24)],melee=12,ranged=12,magazines=5))
