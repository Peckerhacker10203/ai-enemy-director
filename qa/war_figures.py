"""Write the measured figures of the war map for the documents: docs/publication/results.json, the recorded
breakthrough beside the gallery, and the markers [[name]] in the texts.

python -B qa/war_figures.py --base FOLDER --alone FOLDER --model FOLDER [--fill] [--text NAME=VALUE ...]

Each folder is an output of qa/war_runs.py. The figure shows the seeds that every arm played on an engine, so all its
bars come from the same start saves. The gains compare two arms over all seeds that both played, and the breakthrough is
from all seeds that the base game and the mod alone played.

--fill puts the figures into the texts in place of their markers. --text gives the ones that no series measures.
A marker without a value stays, and qa/test_publication.py names it.
"""
import argparse
from collections import defaultdict
import json
from math import isclose, isinf
from pathlib import Path
import random
import re
from statistics import fmean, median

import compare_arms as arms
from model_link import percentile

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / 'docs/publication/results.json'
BREAKTHROUGH = ROOT / 'docs/publication/gallery/breakthrough.json'
TEXTS = [ROOT / path for path in (
    'README.md', 'docs/How-the-director-works.md', 'docs/publication/Portal-description.md',
    'docs/publication/Portal-FAQ.md', 'docs/publication/Testing.md', 'docs/publication/gallery/Captions.md',
    'mod/changelog.txt')]
MARKER = re.compile(r'\[\[(\w+)\]\]')

NAMES = dict(base='Base game', alone='Mod alone', model='Mod with the model')
PAIRS = (('base', 'alone'), ('base', 'model'), ('alone', 'model'))
# What the figure shows of a run, and whether of all runs together or as the mean of a run.
SHOWN = dict(
    broken=("Runs in which the factory's line was broken", arms.MEASURES['broken'][1], sum),
    later=('Groups that came in after the first one, all runs', arms.MEASURES['later'][1], sum),
    work=('Production and power destroyed inside the factory, per run',
          lambda run: sum(arms.MEASURES[name][1](run) for name in ('production', 'power')), fmean),
    inside=('Destroyed inside the walls, outposts included, per run', arms.MEASURES['inside'][1], fmean),
    value=('Destroyed in all, walls and turrets included, per run', arms.MEASURES['value'][1], fmean),
)


def common(runs, names=tuple(NAMES)):
    """The runs of the seeds that each of these arms played: {arm: {(engine, seed): run}}."""
    engines = sorted({engine for engine, arm in runs if all((engine, other) in runs for other in names)})
    if not engines:
        raise ValueError(f"No engine has runs of all of these arms: {', '.join(names)}")
    chosen = {arm: {} for arm in names}
    for engine in engines:
        rows = {arm: runs[engine, arm] for arm in names}
        # The comparison's own check that two runs of a seed are a pair.
        for other in names[1:]:
            arms.pairing(rows[names[0]], rows[other])
        for seed in sorted(set.intersection(*(set(row) for row in rows.values()))):
            for arm in names:
                chosen[arm][engine, seed] = rows[arm][seed]['run']
    return engines, chosen


def spread(runs, of, total):
    """The 95 % interval of a bootstrap over the seeds, as in the comparison: a seed brings its runs on every engine."""
    seeds = defaultdict(list)
    for (_, seed), run in runs.items():
        seeds[seed].append(of(run))
    units, draws = list(seeds.values()), random.Random(arms.SEED)
    drawn = sorted(total([value for unit in draws.choices(units, k=len(units)) for value in unit]) for _ in range(arms.DRAWS))
    return [drawn[round(p*(arms.DRAWS-1))] for p in arms.BOUNDS]


def within(run, x, y):
    return any(max(abs(x+.5-place['x']), abs(y+.5-place['y'])) < place['half'] for place in run['places'])


def lost_inside(run):
    """The losses within the walls, turrets and walls not counted, as (tick, value, place in the list)."""
    rows = [(tick, run['values'][name]) for tick, name, x, y, _ in run['losses']
            if name not in ('stone-wall', 'gun-turret', 'laser-turret') and within(run, x, y)]
    if not isclose(sum(value for _, value in rows), run['inside']['value'], abs_tol=1):
        raise ValueError(f"The losses of seed {run['seed']} do not add up to the value inside")
    return rows


def course(runs, ticks, step=600):
    """The mean value lost inside the walls up to each tick."""
    lost = [lost_inside(run) for run in runs.values()]
    return [round(sum(value for rows in lost for tick, value in rows if tick <= at)/len(lost), 1)
            for at in range(0, ticks+1, step)]


def breakthrough(alone, base):
    """The run of the mod alone that destroyed the most inside the factory, as the figure draws it."""
    (engine, seed), run = max(alone.items(), key=lambda item: (item[1]['inside']['main']['value'], item[0]))
    half = run['places'][0]['half']
    entered = {g['id']: g['inside']['main'] for g in run['groups'] if 'main' in g.get('inside', {})}
    first = min(entered, key=lambda group: (entered[group], group))
    near = [row for row in run['losses'] if max(abs(row[2]), abs(row[3])) < half+4]
    plain = [row for row in near if row[1] not in ('stone-wall', 'gun-turret', 'laser-turret')
             and max(abs(row[2]+.5), abs(row[3]+.5)) < half]
    group = next(g for g in run['groups'] if g['id'] == first)
    return dict(
        engine=engine, seed=seed, runs=len(alone), half=half, ticks=run['ticks'], sides=run['places'][0]['kinds'],
        sent=group['sent'], units=sum(group['kinds'].values()), hit=group['hit'], broken=min(entered.values()),
        entered=sorted(entered.values()), buildings=len(plain), last=max((row[0] for row in plain), default=None),
        by_class=run['inside']['main']['class'], value=run['inside']['main']['value'],
        median_value=median(r['inside']['main']['value'] for r in alone.values()),
        base_value=base[engine, seed]['inside']['main']['value'],
        losses=[row[:4] for row in near])


def signed(value):
    return 'more than nothing' if isinf(value) else f'{100*value:+.0f}%'.replace('-', '\N{MINUS SIGN}')


def number(value):
    return f'{value:,.0f}'


def gain(row):
    return f"{signed(row['gain'])} ({signed(row['lower'])} to {signed(row['upper'])})"


def direction(row, better, same, worse):
    return better if row['lower'] > 0 else worse if row['upper'] < 0 else same


def answers(games):
    """What became of the questions to the model, over all games of its arm, and how long it took to answer, in ms."""
    total = {field: sum(game[field] for game in games) for field in ('asked', 'answered', 'late', 'defaulted')}
    times = [question['ms'] for game in games for question in game['questions'] if 'ms' in question]
    return dict(total, p50=percentile(times, .5), p95=percentile(times, .95))


def share(part, whole):
    return f'{100*part/whole:.0f}%' if whole else 'none'


def marks(result):
    """The text of every marker that the series decide."""
    gains = {pair: row['measures'] for pair, row in result['gains'].items()}
    model, runs = result['model'], result['runs']
    rows = [['', *NAMES.values()], ['---', *['---:']*len(NAMES)]]
    for name, (title, _, total) in SHOWN.items():
        rows.append([title, *(number(result['arms'][arm][name]['value']) + (f' of {runs}' if name == 'broken' else '')
                              for arm in NAMES)])
    proof = [['', *(f'{NAMES[one]} \N{RIGHTWARDS ARROW} {NAMES[other].lower()}' for one, other in PAIRS)], ['---']*(len(PAIRS)+1)]
    for name, (title, _) in arms.MEASURES.items():
        proof.append([title, *(gain(gains[f'{one} -> {other}'][name]) for one, other in PAIRS)])
    table = lambda lines: '\n'.join('| ' + ' | '.join(line) + ' |' for line in lines)
    text = dict(
        runs=str(runs), seeds=str(result['seeds']), engines=' and '.join(result['engines']),
        pairs_alone=str(result['gains']['base -> alone']['runs']), pairs_model=str(result['gains']['alone -> model']['runs']),
        table_arms=table(rows), table_gains=table(proof),
        line_often=direction(gains['base -> alone']['broken'], 'more often than', 'about as often as', 'less often than'),
        model_verdict=direction(gains['alone -> model']['inside'],
                                'With the model, the waves destroyed more inside the walls than the mod alone',
                                'The model made no difference that stands out from the spread of the runs',
                                'With the model, the waves destroyed less inside the walls than the mod alone'),
        model_asked=number(model['asked']), model_answered=number(model['answered']),
        model_share=share(model['answered'], model['answered']+model['defaulted']),
        model_p50=number(model['p50']) if model['p50'] is not None else 'no')
    for arm in NAMES:
        text.update({f'{name}_{arm}': number(result['arms'][arm][name]['value']) for name in SHOWN})
    for other in ('alone', 'model'):
        for name in ('inside', 'value'):
            text[f'gain_{name}_{other}'] = signed(gains[f'base -> {other}'][name]['gain'])
            text[f'range_{name}_{other}'] = gain(gains[f'base -> {other}'][name])
    return text


def collect(runs):
    engines, chosen = common(runs)
    ticks = {run['ticks'] for rows in chosen.values() for run in rows.values()}
    if len(ticks) != 1:
        raise ValueError('The runs are not equally long')
    ticks, = ticks
    report = arms.report(runs, PAIRS)
    # All engines together where there are several, else the one there is.
    gains = {}
    for pair in (' -> '.join(pair) for pair in PAIRS):
        gains[pair] = report.get(f'all {pair}') or next(row for name, row in report.items() if name.endswith(f' {pair}'))
    return dict(
        engines=engines, runs=len(chosen['base']), seeds=len({seed for _, seed in chosen['base']}), ticks=ticks,
        arms={arm: {name: dict(value=total([of(run) for run in rows.values()]), between=spread(rows, of, total))
                    for name, (_, of, total) in SHOWN.items()} for arm, rows in chosen.items()},
        course={arm: course(rows, ticks) for arm, rows in chosen.items()},
        gains=gains, model=answers([runs[engine, 'model'][seed]['decisions'] for engine, seed in chosen['model']])
    ), breakthrough(**common(runs, PAIRS[0])[1])


def fill(text, values):
    """The text with the figures in place of their markers."""
    return MARKER.sub(lambda match: values.get(match[1], match[0]), text)


def named(text):
    name, _, value = text.partition('=')
    return name, value


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    for arm in NAMES:
        parser.add_argument(f'--{arm}', type=Path, required=True, help=f'Results of the arm: {NAMES[arm].lower()}')
    parser.add_argument('--results', type=Path, default=RESULTS)
    parser.add_argument('--breakthrough', type=Path, default=BREAKTHROUGH)
    parser.add_argument('--fill', action='store_true', help='Put the figures into the texts')
    parser.add_argument('--text', type=named, action='append', default=[], metavar='NAME=VALUE')
    args = parser.parse_args()
    try:
        result, trace = collect(arms.load([str(getattr(args, arm)) for arm in NAMES]))
    except ValueError as error:
        parser.exit(1, f'{parser.prog}: {error}\n')
    for path, data in ((args.results, result), (args.breakthrough, trace)):
        # One key on a line, so that a change shows where it is.
        lines = ',\n'.join(f' {json.dumps(key)}: {json.dumps(value)}' for key, value in data.items())
        path.write_text(f'{{\n{lines}\n}}\n', encoding='utf-8', newline='\n')
    values = {**marks(result), **dict(args.text)}
    for name, value in values.items():
        print(f'{name}: {value}')
    if args.fill:
        for path in TEXTS:
            # Bytes, because the changelog has CRLF ends.
            path.write_bytes(fill(path.read_bytes().decode('utf-8'), values).encode('utf-8'))


if __name__ == '__main__':
    main()
