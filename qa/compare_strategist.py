"""Compare arms of the war map: how much more damage one arm does, with bounds, and how many runs that needs.

python qa/compare_strategist.py RESULTS [NAME=RESULTS ...] --pair base alone [--pair alone NAME/alone ...] [--json FILE]

RESULTS is an output folder of qa/war_runs.py. The arms of a folder with a name are called NAME/ARM, so the
same arm of two versions of the mod can be compared. The measure is the value of the player's buildings the enemy
destroyed, in solid raw resources, as a logarithm. Two arms are paired by seed: both started from one save.
Gain is the ratio of the geometric means minus one, its bounds are the 95 % interval of the mean
difference of the logarithms (Student's t). The spread is the coefficient of variation of a lognormal
measure with the standard deviation the logarithms have.
"""
import argparse
from collections import Counter, defaultdict
import json
import math
from pathlib import Path
from statistics import NormalDist, fmean, median, stdev

# The value of one stone wall. A run without a loss counts as this, since zero has no logarithm.
LEAST = 10
POWER, ERROR = .80, .05
CLASSES = ('turrets', 'walls', 'production', 'power', 'other')


def load(folders):
    """The runs by engine and arm, then by seed. A folder is given as its path or as name=path."""
    runs = defaultdict(dict)
    for given in folders:
        name, _, folder = given.rpartition('=')
        for path in sorted(Path(folder).glob('*.json')):
            row = json.loads(path.read_bytes())
            if 'run' not in row:
                continue
            rows = runs[row['engine'], f"{name}/{row['arm']}" if name else row['arm']]
            if row['seed'] in rows:
                raise ValueError(f'{path} is a second run of its arm and seed, give its folder a name')
            rows[row['seed']] = row
    return dict(runs)


def student(p, df):
    """The quantile p > .5 of Student's t, by bisection over the integrated density."""
    scale = math.exp(math.lgamma((df+1)/2) - math.lgamma(df/2)) / math.sqrt(df*math.pi)

    def area(t, steps=400):
        h = t/steps
        ends = [scale*(1+(i*h)**2/df)**(-(df+1)/2) for i in range(steps+1)]
        return h/3*(ends[0] + ends[-1] + 4*sum(ends[1:-1:2]) + 2*sum(ends[2:-1:2]))
    low, high = 0, 100
    while high-low > 1e-6:
        middle = (low+high)/2
        low, high = (middle, high) if area(middle) < p-.5 else (low, middle)
    return (low+high)/2


def logs(rows):
    return [math.log(max(row['run']['value']['total'], LEAST)) for row in rows]


def spread(deviation):
    return math.sqrt(math.exp(deviation**2) - 1)


def runs_needed(gain, deviation, paired):
    """Runs for each arm that show a true gain, one-sided. Paired: deviation is that of the differences."""
    z = NormalDist().inv_cdf(1-ERROR) + NormalDist().inv_cdf(POWER)
    return math.ceil((1 if paired else 2) * (z*deviation/math.log(1+gain))**2)


def describe(rows):
    rows = list(rows)
    runs = [row['run'] for row in rows]
    values = [run['value']['total'] for run in runs]
    measured = logs(rows)
    firsts = [run['destroyed']['first'] for run in runs if run['destroyed'].get('first') is not None]
    lost = sum(run['aliens']['lost'] for run in runs)
    classes = Counter()
    for run in runs:
        classes.update(run['destroyed']['class'])
    return dict(runs=len(rows), without_loss=sum(v < LEAST for v in values),
        buildings=fmean(run['destroyed']['total'] for run in runs),
        classes={name: classes[name]/len(rows) for name in CLASSES},
        value=fmean(values), value_geometric=math.exp(fmean(measured)), value_median=median(values),
        value_least=min(values), value_most=max(values),
        spread=spread(stdev(measured)) if len(rows) > 1 else None,
        first_loss_median=median(firsts) if firsts else None,
        units_lost=lost/len(rows), units_lost_per_1000_value=1000*lost/sum(values) if sum(values) else None)


def compare(one, other):
    """Two arms as {seed: row}, the gain of `other` over `one`."""
    seeds = sorted(one.keys() & other.keys())
    if len(seeds) < 3:
        raise ValueError('At least three seeds must be in both arms')
    for seed in seeds:
        a, b = one[seed], other[seed]
        different = [key for key in ('engine_sha256', 'scene_sha256', 'ticks', 'start_world_sha256') if a[key] != b[key]]
        if different:
            raise ValueError(f"Seed {seed} is no pair: {', '.join(different)}")
    first, second = logs(one[s] for s in seeds), logs(other[s] for s in seeds)
    change = [b-a for a, b in zip(first, second)]
    middle, deviation = fmean(change), stdev(change)
    margin = student(.975, len(seeds)-1) * deviation / math.sqrt(len(seeds))
    within = math.sqrt((stdev(first)**2 + stdev(second)**2) / 2)
    return dict(pairs=len(seeds), gain=math.exp(middle)-1, lower=math.exp(middle-margin)-1, upper=math.exp(middle+margin)-1,
        better_in=sum(d > 0 for d in change), spread=spread(within), deviation=within, deviation_of_pairs=deviation,
        runs={f'{g:.0%}': dict(unpaired=runs_needed(g, within, False), paired=runs_needed(g, deviation, True))
              for g in (.25, .35, .5)})


def percent(value):
    return f'{100*value:+.0f} %'


def table(titles, rows):
    return '\n'.join('| ' + ' | '.join(map(str, row)) + ' |' for row in [titles, ['---']*len(titles), *rows])


def report(runs, pairs):
    arms = {f'{engine} {arm}': describe(rows.values()) for (engine, arm), rows in sorted(runs.items())}
    result = dict(arms=arms, pairs={})
    for engine in sorted({engine for engine, _ in runs}):
        for one, other in pairs:
            if (engine, one) in runs and (engine, other) in runs:
                result['pairs'][f'{engine} {one} -> {other}'] = compare(runs[engine, one], runs[engine, other])
    return result


def text(result):
    def number(value, digits=0):
        return '-' if value is None else f'{value:,.{digits}f}'
    arms = table(['Engine and arm', 'Runs', 'Buildings', *CLASSES, 'Value (geometric mean)', 'Value (mean)', 'Least to most',
                  'Spread', 'First loss (tick)', 'Units lost', 'Units lost per 1,000 value'],
        [[name, a['runs'], number(a['buildings'], 1), *(number(a['classes'][c], 1) for c in CLASSES),
          number(a['value_geometric']), number(a['value']), f"{number(a['value_least'])} to {number(a['value_most'])}",
          '-' if a['spread'] is None else f"{100*a['spread']:.0f} %", number(a['first_loss_median']),
          number(a['units_lost']), number(a['units_lost_per_1000_value'], 1)] for name, a in result['arms'].items()])
    pairs = table(['Pair', 'Seeds', 'Gain in value', '95 % bounds', 'Better in', 'Spread of one arm',
                   'Runs per arm for +25 %', '+35 %', '+50 %'],
        [[name, p['pairs'], percent(p['gain']), f"{percent(p['lower'])} to {percent(p['upper'])}",
          f"{p['better_in']} of {p['pairs']}", f"{100*p['spread']:.0f} %",
          *(f"{n['unpaired']} ({n['paired']} paired)" for n in p['runs'].values())] for name, p in result['pairs'].items()])
    return arms + '\n\n' + pairs


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('results', nargs='+', metavar='[NAME=]RESULTS')
    parser.add_argument('--pair', nargs=2, action='append', metavar=('ONE', 'OTHER'), default=[])
    parser.add_argument('--json', type=Path)
    args = parser.parse_args()
    result = report(load(args.results), args.pair or [('base', 'alone')])
    print(text(result))
    if args.json:
        args.json.write_text(json.dumps(result, indent=1), encoding='utf-8')


if __name__ == '__main__':
    main()
