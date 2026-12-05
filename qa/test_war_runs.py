import json
import math
from pathlib import Path
import tempfile
import threading
import time
import unittest
from unittest import mock
from zipfile import ZipFile, ZipInfo

import compare_arms as compare
import war_runs


def row(seed, value, arm='base', inside=(), outposts=0, **changes):
    """inside: the ticks at which a group got behind the line of the main place; outposts: value lost within their walls."""
    worth = 100*len(inside)
    run = dict(inside=dict(units=5*len(inside), places=dict(main=min(inside)) if inside else {}, value=worth+outposts,
                           main=dict(value=worth, **{'class': {'power': worth} if inside else {}}),
                           outposts=dict(value=outposts, **{'class': {'production': outposts} if outposts else {}}),
                           **{'class': {'power': worth, 'production': outposts} if inside else {}}),
               groups=[dict(id=9)] + [dict(id=i, inside=dict(main=tick)) for i, tick in enumerate(inside)], value=dict(total=value), destroyed=dict(total=3, first=900, **{'class': {'walls': 2, 'turrets': 1}}),
               aliens=dict(lost=50))
    return dict(dict(engine='2.1.25', engine_sha256='e', scene_sha256='s', ticks=60000, start_world_sha256=f'w{seed}',
                     arm=arm, seed=seed, run=run), **changes)


def units(one, other):
    """Compared seeds as compare takes them, from two arms given as {seed: row}."""
    return [[pair] for pair in compare.pairing(one, other).values()]


class CompareTests(unittest.TestCase):
    def test_gain_is_the_ratio_of_sums(self):
        one = {s: row(s, v) for s, v in ((1, 100), (2, 1000), (3, 10000))}
        twice = {s: row(s, 2*r['run']['value']['total'], 'alone') for s, r in one.items()}
        whole = compare.compare(units(one, twice))['measures']['value']
        self.assertEqual((whole['first'], whole['second']), (11100, 22200))
        for key in ('gain', 'lower', 'upper'):
            self.assertAlmostEqual(whole[key], 1)
        # The seed with the large value decides, as it does in the sums.
        mixed = compare.compare(units(one, {1: row(1, 50), 2: row(2, 1000), 3: row(3, 20000)}))['measures']['value']
        self.assertAlmostEqual(mixed['gain'], 21050/11100-1)
        self.assertLess(mixed['lower'], mixed['gain'])
        self.assertGreater(mixed['upper'], mixed['gain'])

    def test_the_breakthrough_of_an_arm_and_of_a_pair(self):
        one = {1: row(1, 100), 2: row(2, 100, inside=[500]), 3: row(3, 100)}
        other = {1: row(1, 100, inside=[900, 700, 800], outposts=50), 2: row(2, 100), 3: row(3, 100, inside=[200])}
        other[2]['run']['groups'].append(dict(id=9, inside=dict(coal=100)))
        result = compare.compare(units(one, other))
        measures = result['measures']
        self.assertEqual(list(measures), ['broken', 'later', 'main', 'production', 'power', 'inside', 'value'])
        self.assertEqual((measures['broken']['first'], measures['broken']['second']), (1, 2))
        self.assertAlmostEqual(measures['broken']['gain'], 1)
        self.assertEqual(result['broken_at_median'], [500, 450])
        self.assertEqual((measures['later']['first'], measures['later']['second']), (0, 2))
        self.assertEqual(measures['later']['gain'], math.inf)
        # The outposts add to the value inside of all places, and to nothing of the main place.
        self.assertEqual((measures['main']['first'], measures['main']['second']), (100, 400))
        self.assertEqual((measures['power']['second'], measures['production']['second']), (400, 0))
        self.assertEqual((measures['inside']['first'], measures['inside']['second']), (100, 450))
        self.assertEqual(compare.compare(units(other, other))['measures']['later']['gain'], 0)

    def test_the_interval_is_bounded_and_repeats(self):
        one = {s: row(s, 100, inside=[500] if s % 2 else [], outposts=10*s) for s in range(1, 9)}
        other = {s: row(s, 100+s, 'alone', inside=[400]*(s % 3), outposts=5*s) for s in range(1, 9)}
        result = compare.compare(units(one, other))
        for m in result['measures'].values():
            self.assertLessEqual(m['lower'], m['gain'])
            self.assertLessEqual(m['gain'], m['upper'])
        self.assertEqual(compare.compare(units(one, other)), result)

    def test_two_identical_engines_do_not_narrow_the_interval(self):
        # The same seed on two engines is one draw, not two: pooled, two engines that go alike are as wide as one.
        one = {s: row(s, 100*s*s, inside=[500] if s % 2 else [], outposts=30*s) for s in range(1, 9)}
        other = {s: row(s, 60*s*s+700, 'alone', inside=[400]*(s % 3), outposts=20*s) for s in range(1, 9)}
        runs = {(engine, arm): rows for engine in ('2.0.77', '2.1.25') for arm, rows in (('base', one), ('alone', other))}
        pairs = compare.report(runs, [('base', 'alone')])
        self.assertEqual(list(pairs), ['2.0.77 base -> alone', '2.1.25 base -> alone', 'all base -> alone'])
        pooled, single = pairs['all base -> alone'], pairs['2.1.25 base -> alone']
        self.assertEqual((pooled['seeds'], pooled['runs'], single['seeds'], single['runs']), (8, 16, 8, 8))
        for name, m in single['measures'].items():
            for key in ('gain', 'lower', 'upper'):
                self.assertAlmostEqual(pooled['measures'][name][key], m[key])
        # Drawn as single runs, the same data would give a narrower interval.
        naive = compare.compare([[pair] for _ in range(2) for pair in compare.pairing(one, other).values()])
        self.assertLess(naive['measures']['value']['upper']-naive['measures']['value']['lower'],
                        single['measures']['value']['upper']-single['measures']['value']['lower'])

    def test_the_engines_are_compared_together_by_seed(self):
        runs = {(engine, arm): {s: row(s, value*s, arm, engine=engine) for s in seeds}
                for engine, seeds in (('2.0.77', (1, 2, 3)), ('2.1.25', (2, 3, 4)))
                for arm, value in (('base', 100), ('alone', 200))}
        pairs = compare.report(runs, [('base', 'alone')])
        self.assertEqual({name: (p['seeds'], p['runs']) for name, p in pairs.items()},
                         {'2.0.77 base -> alone': (3, 3), '2.1.25 base -> alone': (3, 3), 'all base -> alone': (4, 6)})
        self.assertAlmostEqual(pairs['all base -> alone']['measures']['value']['gain'], 1)

    def test_other_worlds_are_no_pair(self):
        one = {s: row(s, 10) for s in (1, 2, 3)}
        with self.assertRaisesRegex(ValueError, 'Seed 2 is no pair: start_world_sha256'):
            compare.pairing(one, one | {2: row(2, 10, start_world_sha256='x')})
        with self.assertRaisesRegex(ValueError, 'three seeds'):
            compare.pairing(one, {1: row(1, 10)})

    def test_report_reads_a_result_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            for arm, factor in (('base', 1), ('alone', 3)):
                for seed in (1, 2, 3):
                    file = Path(folder)/f'2.1.25-{arm}-{seed:04d}.json'
                    file.write_text(json.dumps(row(seed, 100*seed*factor, arm)))
            (Path(folder)/'summary.json').write_text('{}')
            result = compare.report(compare.load([folder]), [('base', 'alone'), ('alone', 'missing')])
            self.assertEqual(list(result), ['2.1.25 base -> alone'])
            shown = compare.text(result)
            self.assertIn('+200 %', shown)
            self.assertEqual([line.split(' | ')[0] for line in shown.splitlines()[4:]],
                             ['| Runs with the main line broken', '| Median tick of the break', '| Groups inside the main place after the first',
                              '| Value inside the main place', '| Production inside the main place', '| Power inside the main place',
                              '| Value inside all places', '| Whole value'])
            # The same arm of two versions of the mod: the second folder needs a name.
            with self.assertRaisesRegex(ValueError, 'give its folder a name'):
                compare.load([folder, folder])
            versions = compare.report(compare.load([folder, f'new={folder}']), [('base', 'new/alone'), ('alone', 'new/alone')])
            self.assertEqual([round(p['measures']['value']['gain']) for p in versions.values()], [2, 0])

    def test_what_the_model_did_is_summed_over_the_games(self):
        def game(**counts):
            ticks = counts.pop('ticks')
            return dict(dict(asked=3, answered=2, late=1, invalid=0, defaulted=1, changed=1, faults=[]), **counts,
                        answer_ticks=dict(median=None, p95=None, last=ticks))
        runs = {('2.1.25', 'base'): {1: row(1, 10)},
                ('2.1.25', 'model'): {1: row(1, 10, 'model', decisions=game(ticks=[4, 9])),
                                      2: row(2, 10, 'model', decisions=game(ticks=[3], faults=['x'], invalid=2))}}
        result = compare.asked(runs)
        self.assertEqual(result, {'2.1.25 model': dict(games=2, asked=6, answered=4, late=2, invalid=2, defaulted=2, changed=2,
                                                       faults=1, median=4, p95=9)})
        self.assertIn('| 2.1.25 model | 2 | 6 | 4 | 2 | 2 | 4 of 6 | 2 | 4 (9) | 1 |', compare.asked_text(result))

    def test_results_without_the_split_by_place_are_refused(self):
        with tempfile.TemporaryDirectory() as folder:
            old = row(1, 100)
            del old['run']['inside']['main']
            (Path(folder)/'2.1.25-base-0001.json').write_text(json.dumps(old))
            with self.assertRaisesRegex(ValueError, r'2\.1\.25-base-0001\.json was written before .* by place'):
                compare.load([folder])


class RunnerTests(unittest.TestCase):
    def setUp(self):
        self.folder = tempfile.TemporaryDirectory()
        self.addCleanup(self.folder.cleanup)
        self.root = Path(self.folder.name)

    def test_seeds(self):
        self.assertEqual(war_runs.numbers('7'), [7])
        self.assertEqual(war_runs.numbers('1-3'), [1, 2, 3])

    def test_the_base_arm_gets_nothing_of_the_mod(self):
        package = self.root/'factorio-enemy-director_0.30.21.zip'
        package.write_bytes(b'zip')
        for name, given in (('base', None), ('alone', package)):
            mods = self.root/name
            mods.mkdir()
            war_runs.install(mods, '2.1', 600, 1000, given, {'fed-difficulty': 'hard'} if given else None, '2.1.25')
            enabled = {m['name'] for m in json.loads((mods/'mod-list.json').read_bytes())['mods'] if m['enabled']}
            self.assertEqual(enabled, {'base', 'war-map'} | ({war_runs.PRODUCT} if given else set()))
            self.assertEqual(any(war_runs.PRODUCT in path.name for path in mods.iterdir()), bool(given))
            self.assertEqual((mods/'mod-settings.dat').exists(), bool(given))
            self.assertEqual((mods/'war-map_1.0.0/config.lua').read_text(), 'return {ticks=600,speed=1000}\n')
        self.assertFalse(war_runs.ARMS['base'].director)
        self.assertTrue(war_runs.ARMS['alone'].director)

    def test_one_game_while_the_quiet_file_exists(self):
        marker = self.root/'quiet'
        self.assertEqual(war_runs.Places(3, marker).limit(), 3)
        marker.mkdir()
        self.assertEqual(war_runs.Places(3, marker).limit(), 1)
        self.assertEqual(war_runs.Places(3).limit(), 3)
        places, running, most = war_runs.Places(3, marker), [], []

        def game():
            with places:
                running.append(1)
                most.append(len(running))
                time.sleep(.02)
                running.pop()
        games = [threading.Thread(target=game) for _ in range(4)]
        for g in games:
            g.start()
        for g in games:
            g.join()
        self.assertEqual(most, [1]*4)

    def test_a_world_keeps_its_digest_whatever_the_dates(self):
        saves = []
        for name, year, level in (('a', 2000, 'x'), ('b', 2020, 'x'), ('c', 2020, 'y')):
            saves.append(self.root/f'{name}.zip')
            with ZipFile(saves[-1], 'w') as archive:
                archive.writestr(ZipInfo(name+'/level.dat0', (year, 1, 1, 0, 0, 0)), level)
                archive.writestr(ZipInfo(name+'/info.json', (year, 1, 1, 0, 0, 0)), name)
        one, same, other = map(war_runs.world_digest, saves)
        self.assertEqual(one, same)
        self.assertNotEqual(one, other)

    def play(self, arms=('base', 'alone'), host=None, **changes):
        inputs = dict(engine='2.1.25', engine_sha256='e', scene_sha256='s', ticks=600) | changes
        played = []

        def play(engine, work, save, arm, wanted, package, timeout, host):
            played.append(wanted['arm'])
            decisions = dict(asked=2, answered=2, late=0, invalid=0, answer_ticks=dict(median=3, p95=4), faults=[])
            if arm.model:
                work.mkdir(parents=True)
                (work/'host.log').write_text('ready')
            return dict(**wanted, wall_seconds=1, decisions=decisions, run=dict(destroyed=dict(total=1), inside=dict(value=0, main=dict(value=0), outposts=dict(value=0)), value=dict(total=10), aliens=dict(lost=2)))
        package = self.root/'mod.zip'
        package.write_bytes(b'mod')
        with mock.patch.object(war_runs, 'play', play), mock.patch.object(war_runs, 'start_save', return_value='save'):
            war_runs.play_seed(None, self.root/'scratch', self.root, 4, arms, war_runs.Places(1), inputs, package, 5, host)
        return played

    def test_a_stopped_campaign_goes_on_and_other_inputs_stop_it(self):
        self.assertEqual(self.play(), ['base', 'alone'])
        self.assertEqual(self.play(), [])
        (self.root/'2.1.25-alone-0004.json').unlink()
        self.assertEqual(self.play(), ['alone'])
        with self.assertRaisesRegex(ValueError, 'run of other inputs'):
            self.play(scene_sha256='changed')

    def test_the_arm_with_the_model_is_told_apart_by_host_model_and_speed(self):
        host = war_runs.Host(['dotnet'], dict(host_sha256='h', weights_sha256='w'))
        self.assertEqual(self.play(['model'], host), ['model'])
        record = json.loads((self.root/'2.1.25-model-0004.json').read_bytes())
        self.assertEqual(record['model'], dict(host_sha256='h', weights_sha256='w', speed=war_runs.ARMS['model'].speed))
        self.assertEqual((self.root/'2.1.25-model-0004.host.log').read_text(), 'ready')
        self.assertEqual(self.play(['model'], host), [])
        with self.assertRaisesRegex(ValueError, 'run of other inputs'):
            self.play(['model'], host._replace(digests=dict(host_sha256='other', weights_sha256='w')))


if __name__ == '__main__':
    unittest.main()
