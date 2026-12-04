import json
import math
from pathlib import Path
import tempfile
import threading
import time
import unittest
from unittest import mock
from zipfile import ZipFile, ZipInfo

import compare_strategist as compare
import war_runs


def row(seed, value, arm='base', inside=(), **changes):
    """inside: the ticks at which a group got behind the line of the main place."""
    run = dict(inside=dict(units=5*len(inside), places=dict(main=min(inside)) if inside else {}, value=100*len(inside), **{'class': {'power': 100*len(inside)} if inside else {}}),
               groups=[dict(id=9)] + [dict(id=i, inside=dict(main=tick)) for i, tick in enumerate(inside)], value=dict(total=value), destroyed=dict(total=3, first=900, **{'class': {'walls': 2, 'turrets': 1}}),
               aliens=dict(lost=50))
    return dict(dict(engine='2.1.25', engine_sha256='e', scene_sha256='s', ticks=60000, start_world_sha256=f'w{seed}',
                     arm=arm, seed=seed, run=run), **changes)


class CompareTests(unittest.TestCase):
    def test_student_quantiles(self):
        for df, wanted in ((2, 4.303), (11, 2.201), (39, 2.023)):
            self.assertAlmostEqual(compare.student(.975, df), wanted, places=3)

    def test_runs_needed_match_the_design(self):
        # Design 6.3: runs for each arm at +25, +35 and +50 % for a spread of 30, 40 and 50 %.
        for cv, wanted in ((.3, (22, 12, 7)), (.4, (37, 21, 12)), (.5, (56, 31, 17))):
            deviation = math.sqrt(math.log(1+cv**2))
            self.assertEqual(tuple(compare.runs_needed(g, deviation, False) for g in (.25, .35, .5)), wanted)
            self.assertAlmostEqual(compare.spread(deviation), cv)

    def test_gain_is_paired_and_geometric(self):
        one = {s: row(s, v) for s, v in ((1, 100), (2, 1000), (3, 10000))}
        twice = {s: row(s, 2*r['run']['value']['total'], 'alone') for s, r in one.items()}
        result = compare.compare(one, twice)
        self.assertEqual((result['pairs'], result['better_in']), (3, 3))
        for key in ('gain', 'lower', 'upper'):
            self.assertAlmostEqual(result[key], 1)
        mixed = compare.compare(one, {1: row(1, 50), 2: row(2, 1000), 3: row(3, 20000)})
        self.assertAlmostEqual(mixed['gain'], 0)
        self.assertLess(mixed['lower'], 0)
        self.assertGreater(mixed['upper'], 0)

    def test_the_breakthrough_of_an_arm_and_of_a_pair(self):
        one = {1: row(1, 100), 2: row(2, 100, inside=[500]), 3: row(3, 100)}
        other = {1: row(1, 100, inside=[900, 700, 800]), 2: row(2, 100), 3: row(3, 100, inside=[300])}
        arm = compare.describe(other.values())
        self.assertAlmostEqual(arm['broken'], 2/3)
        self.assertEqual((arm['broken_at_median'], arm['power'], arm['production']), (500, 400/3, 0))
        other[2]['run']['groups'].append(dict(id=9, inside=dict(coal=100)))
        self.assertEqual(arm['main'], arm['groups'])
        self.assertAlmostEqual(compare.describe(other.values())['groups'], 5/3)
        self.assertAlmostEqual(arm['main'], 4/3)
        self.assertAlmostEqual(arm['later_groups'], 2/3)
        more = compare.compare(one, other)['more']
        self.assertAlmostEqual(more['main']['mean'], 1)
        self.assertEqual((more['broken']['better_in'], more['broken']['worse_in']), (2, 1))
        self.assertLess(more['inside']['lower'], 0)
        self.assertGreater(more['inside']['upper'], 100)

    def test_the_engines_are_also_compared_together(self):
        runs = {(engine, arm): {s: row(s, value*s, arm, engine=engine) for s in (1, 2, 3)}
                for engine in ('2.0.77', '2.1.25') for arm, value in (('base', 100), ('alone', 200))}
        pairs = compare.report(runs, [('base', 'alone')])['pairs']
        self.assertEqual({name: p['pairs'] for name, p in pairs.items()},
                         {'2.0.77 base -> alone': 3, '2.1.25 base -> alone': 3, 'all base -> alone': 6})
        self.assertAlmostEqual(pairs['all base -> alone']['gain'], 1)

    def test_a_run_without_a_loss_counts_as_one_wall(self):
        self.assertEqual(compare.logs([row(1, 0), row(2, 10)]), [math.log(10)]*2)
        self.assertEqual(compare.describe([row(1, 0), row(2, 10)])['without_loss'], 1)

    def test_other_worlds_are_no_pair(self):
        one = {s: row(s, 10) for s in (1, 2, 3)}
        with self.assertRaisesRegex(ValueError, 'Seed 2 is no pair: start_world_sha256'):
            compare.compare(one, one | {2: row(2, 10, start_world_sha256='x')})
        with self.assertRaisesRegex(ValueError, 'three seeds'):
            compare.compare(one, {1: row(1, 10)})

    def test_report_reads_a_result_folder(self):
        with tempfile.TemporaryDirectory() as folder:
            for arm, factor in (('base', 1), ('alone', 3)):
                for seed in (1, 2, 3):
                    file = Path(folder)/f'2.1.25-{arm}-{seed:04d}.json'
                    file.write_text(json.dumps(row(seed, 100*seed*factor, arm)))
            (Path(folder)/'summary.json').write_text('{}')
            result = compare.report(compare.load([folder]), [('base', 'alone'), ('alone', 'missing')])
            self.assertEqual(list(result['arms']), ['2.1.25 alone', '2.1.25 base'])
            self.assertEqual(list(result['pairs']), ['2.1.25 base -> alone'])
            self.assertIn('+200 %', compare.text(result))
            # The same arm of two versions of the mod: the second folder needs a name.
            with self.assertRaisesRegex(ValueError, 'give its folder a name'):
                compare.load([folder, folder])
            versions = compare.report(compare.load([folder, f'new={folder}']), [('base', 'new/alone'), ('alone', 'new/alone')])
            self.assertEqual([round(p['gain']) for p in versions['pairs'].values()], [2, 0])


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

    def play(self, **changes):
        inputs = dict(engine='2.1.25', engine_sha256='e', scene_sha256='s', ticks=600) | changes
        played = []

        def play(engine, work, save, arm, wanted, package, timeout):
            played.append(wanted['arm'])
            return dict(**wanted, wall_seconds=1, run=dict(destroyed=dict(total=1), inside=dict(value=0), value=dict(total=10), aliens=dict(lost=2)))
        package = self.root/'mod.zip'
        package.write_bytes(b'mod')
        with mock.patch.object(war_runs, 'play', play), mock.patch.object(war_runs, 'start_save', return_value='save'):
            war_runs.play_seed(None, self.root/'scratch', self.root, 4, ['base', 'alone'], war_runs.Places(1), inputs, package, 5)
        return played

    def test_a_stopped_campaign_goes_on_and_other_inputs_stop_it(self):
        self.assertEqual(self.play(), ['base', 'alone'])
        self.assertEqual(self.play(), [])
        (self.root/'2.1.25-alone-0004.json').unlink()
        self.assertEqual(self.play(), ['alone'])
        with self.assertRaisesRegex(ValueError, 'run of other inputs'):
            self.play(scene_sha256='changed')


if __name__ == '__main__':
    unittest.main()
