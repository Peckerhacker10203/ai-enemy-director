"""Compare arms of the war map: what one arm lets the enemy break and destroy more than another, with bounds.

python qa/compare_arms.py RESULTS [NAME=RESULTS ...] --pair base alone [--pair alone NAME/alone ...] [--json FILE]

RESULTS is an output folder of qa/war_runs.py. The arms of a folder with a name are called NAME/ARM, so the
same arm of two versions of the mod can be compared. Two arms are paired by seed: both started from one save.
Each pair is compared for every engine, and for all engines together when there are several.

For each of these the table gives the sum over the runs of both arms and the gain of the second arm, the ratio
of the sums minus one, with the 95 % interval of a bootstrap over the seeds (percentiles of 10,000 draws, always
the same). A gain from nothing is unbounded:
- runs in which the line of the main place broke (an enemy unit fought behind its turrets), and the median tick;
- groups that got behind that line after the first one of a run;
- the value of the buildings destroyed within the walls of the main place, turrets and walls not counted, and
  of its production and power;
- the same value within the walls of all places, outposts included;
- the whole value of the buildings the enemy destroyed.
Values are in solid raw resources. The draw is of seeds: for all engines together a seed brings its runs on
every engine, since the same seed on two engines is not two independent pairs.

For an arm with a model a last table tells what the model was asked in all its runs, and how it answered.

Results written before the value inside was told by place lack this and are refused.
"""
import argparse
from collections import defaultdict
import json
import math
from pathlib import Path
import random
from statistics import median

from model_link import percentile

DRAWS, BOUNDS, SEED = 10000, (.025, .975), 20261204


def load(folders):
    """The runs by engine and arm, then by seed. A folder is given as its path or as name=path."""
    runs = defaultdict(dict)
    for given in folders:
        name, _, folder = given.rpartition('=')
        for path in sorted(Path(folder).glob('*.json')):
            row = json.loads(path.read_bytes())
            if 'run' not in row:
                continue
            if not {'main', 'outposts'} <= row['run']['inside'].keys():
                raise ValueError(f'{path} was written before the value inside was told by place '
                                 '(inside.main and inside.outposts are missing); play the run again')
            rows = runs[row['engine'], f"{name}/{row['arm']}" if name else row['arm']]
            if row['seed'] in rows:
                raise ValueError(f'{path} is a second run of its arm and seed, give its folder a name')
            rows[row['seed']] = row
    return dict(runs)


def entered(run, place=None):
    """How many groups got behind the line of the place, or of any."""
    return sum('inside' in g and (not place or place in g['inside']) for g in run['groups'])


# What a run has of the breakthrough and of the loss, in the order of the report.
MEASURES = dict(
    broken=('Runs with the main line broken', lambda run: int('main' in run['inside']['places'])),
    later=('Groups inside the main place after the first', lambda run: max(0, entered(run, 'main')-1)),
    main=('Value inside the main place', lambda run: run['inside']['main']['value']),
    production=('Production inside the main place', lambda run: run['inside']['main']['class'].get('production', 0)),
    power=('Power inside the main place', lambda run: run['inside']['main']['class'].get('power', 0)),
    inside=('Value inside all places', lambda run: run['inside']['value']),
    value=('Whole value', lambda run: run['value']['total']),
)


def pairing(one, other):
    """Two arms as {seed: row}: the seeds of both as {seed: (row of one, row of other)}."""
    seeds = sorted(one.keys() & other.keys())
    if len(seeds) < 3:
        raise ValueError('At least three seeds must be in both arms')
    for seed in seeds:
        a, b = one[seed], other[seed]
        different = [key for key in ('engine_sha256', 'scene_sha256', 'ticks', 'start_world_sha256') if a[key] != b[key]]
        if different:
            raise ValueError(f"Seed {seed} is no pair: {', '.join(different)}")
    return {seed: (one[seed], other[seed]) for seed in seeds}


def gain(first, second):
    """The ratio of sums minus one; from nothing it is unbounded, and nothing for nothing is no gain."""
    return second/first - 1 if first else (math.inf if second else 0)


def compare(units):
    """The gain of the second arm over the first. units: for each seed the pairs of runs it brings, one for each engine."""
    sums = [{name: (sum(of(a['run']) for a, _ in pairs), sum(of(b['run']) for _, b in pairs))
             for name, (_, of) in MEASURES.items()} for pairs in units]
    draws = random.Random(SEED)
    chosen = [[sums[i] for i in draws.choices(range(len(sums)), k=len(sums))] for _ in range(DRAWS)]
    result = {}
    for name in MEASURES:
        first, second = (sum(unit[name][side] for unit in sums) for side in (0, 1))
        around = sorted(gain(sum(unit[name][0] for unit in draw), sum(unit[name][1] for unit in draw)) for draw in chosen)
        lower, upper = (around[round(p*(DRAWS-1))] for p in BOUNDS)
        result[name] = dict(first=first, second=second, gain=gain(first, second), lower=lower, upper=upper)
    ticks = [[run['inside']['places']['main'] for pairs in units for run in (pair[side]['run'] for pair in pairs)
              if 'main' in run['inside']['places']] for side in (0, 1)]
    return dict(seeds=len(units), runs=sum(map(len, units)), measures=result,
                broken_at_median=[median(t) if t else None for t in ticks])


def report(runs, pairs):
    result = {}
    for one, other in pairs:
        both = [engine for engine in sorted({engine for engine, _ in runs}) if (engine, one) in runs and (engine, other) in runs]
        paired = {engine: pairing(runs[engine, one], runs[engine, other]) for engine in both}
        for engine in both:
            result[f'{engine} {one} -> {other}'] = compare([[pair] for pair in paired[engine].values()])
        if len(both) > 1:
            seeds = defaultdict(list)
            for engine in both:
                for seed, pair in paired[engine].items():
                    seeds[seed].append(pair)
            result[f'all {one} -> {other}'] = compare([seeds[seed] for seed in sorted(seeds)])
    return result


def asked(runs):
    """What the model did in each arm that has one, by engine."""
    result = {}
    for (engine, arm), rows in sorted(runs.items()):
        games = [row['decisions'] for row in rows.values() if 'decisions' in row]
        if not games:
            continue
        sums = {key: sum(game[key] for game in games) for key in ('asked', 'answered', 'late', 'invalid', 'defaulted', 'changed')}
        ticks = sorted(tick for game in games for tick in game['answer_ticks']['last'])
        result[f'{engine} {arm}'] = dict(games=len(games), **sums, faults=sum(len(game['faults']) for game in games),
                                         median=percentile(ticks, .5), p95=percentile(ticks, .95))
    return result


def percent(value):
    return 'unbounded' if math.isinf(value) else f'{100*value:+.0f} %'


def table(titles, rows):
    return '\n'.join('| ' + ' | '.join(map(str, row)) + ' |' for row in [titles, ['---']*len(titles), *rows])


def text(result):
    def number(value):
        return '-' if value is None else f'{value:,.0f}'
    tables = []
    for name, pair in result.items():
        one, other = name.partition(' ')[2].split(' -> ')
        rows = []
        for measure, (title, _) in MEASURES.items():
            m = pair['measures'][measure]
            rows.append([title, number(m['first']), number(m['second']), percent(m['gain']),
                         f"{percent(m['lower'])} to {percent(m['upper'])}"])
            if measure == 'broken':
                rows.append(['Median tick of the break', *map(number, pair['broken_at_median']), '-', '-'])
        tables.append(f"{name}: {pair['seeds']} seeds, {pair['runs']} pairs of runs\n\n"
                      + table(['', one, other, 'Gain', '95 % interval'], rows))
    return '\n\n'.join(tables)


def asked_text(result):
    titles = ['Model', 'Games', 'Questions', 'Answered in time', 'Late', 'Invalid', 'Waves decided by it', 'Other than the rule',
              'Answer in ticks, median (p95)', 'Faults of the host']
    return table(titles, [[name, m['games'], m['asked'], m['answered'], m['late'], m['invalid'],
                           f"{m['answered']} of {m['answered']+m['defaulted']}", m['changed'], f"{m['median']} ({m['p95']})", m['faults']]
                          for name, m in result.items()])


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('results', nargs='+', metavar='[NAME=]RESULTS')
    parser.add_argument('--pair', nargs=2, action='append', metavar=('ONE', 'OTHER'), default=[])
    parser.add_argument('--json', type=Path)
    args = parser.parse_args()
    try:
        runs = load(args.results)
        result = report(runs, args.pair or [('base', 'alone')])
    except ValueError as error:
        parser.exit(1, f'{parser.prog}: {error}\n')
    print(text(result))
    if models := asked(runs):
        print()
        print(asked_text(models))
    if args.json:
        args.json.write_text(json.dumps(result | (dict(models=models) if models else {}), indent=1), encoding='utf-8')


if __name__ == '__main__':
    main()
