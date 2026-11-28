import json
from pathlib import Path
import tempfile
import unittest

from policy_layouts import FAMILIES, ROTATIONS, specification
from compare_policy_arena import compare, held_out
from engine_policy_arena import host_timing


class ArenaTests(unittest.TestCase):
    def setUp(self):
        self.root=tempfile.TemporaryDirectory()
        self.addCleanup(self.root.cleanup)

    def report(self, family, rotation, mode, **overrides):
        design=specification(family,rotation)
        row=dict(mode=mode,game='2.1.25',archive_sha256='a',scene_sha256='b',create_exit=0,game_exit=0,
            seed=design['seed'],family=family,rotation=rotation,split=design['split'],endpoint='controlled' if mode=='brain' else 'off',
            arena=dict(opening=design['opening'],start=2400,duration=1500,credit_start=12,lost=4,
                choices=[],damage={'open':50,'covered':10},opening_hp={'covered':100,'open':100}),**overrides)
        if mode in ('dual','compact','brain'): row.update(host_sha256='c',device='test-device')
        file=Path(self.root.name)/f'{family}-{rotation}-{mode}.json'
        file.write_text(json.dumps(row))
        return file

    def test_design_is_stable_disjoint_and_mirrors_whole_roster(self):
        designs=[specification(f,r) for f in FAMILIES for r in ROTATIONS]
        self.assertEqual(len({d['seed'] for d in designs}),len(designs))
        self.assertEqual(specification('reference',0)['seed'],104729)
        normal=specification('offset-lab',0)['opening']
        mirror=specification('offset-lab',2)['opening']
        for key in ('open','turret','covered'):
            self.assertEqual(mirror[key],[normal[key][0],-normal[key][1]])
        self.assertEqual(mirror['roster'],[[x,-y] for x,y in normal['roster']])

    def test_host_latency_keeps_deadline_misses_out_of_success_percentiles(self):
        prefix='decision metric session=01ab mode=dual backend=cuda role=tactic result='
        (Path(self.root.name)/'host.log').write_text('\n'.join(prefix+x for x in ('sent ms=10','sent ms=30','expired ms=1500')))
        role=host_timing(Path(self.root.name))['tactic']
        self.assertEqual((role['sent_p50_ms'],role['sent_p95_ms'],role['outcomes']),(10,30,{'sent':2,'expired':1}))

    def test_no_radar_credit_for_factory_and_no_mismatched_reports(self):
        a=self.report('offset-factory',1,'vanilla')
        b=self.report('offset-factory',1,'dual')
        d=compare([a,b])['rows'][0]
        self.assertEqual((d['exposed_hp'],d['guarded_hp'],d['radar_hp']),(50,10,0))
        with self.assertRaises(ValueError):
            compare([a,self.report('offset-factory',0,'dual')])
        modified=json.loads(b.read_bytes())
        modified['arena']['opening']['covered_name']='radar'
        b.write_text(json.dumps(modified))
        with self.assertRaises(ValueError):
            compare([a,b])

    def test_paid_hits_preserve_zero_and_unknown(self):
        legacy=self.report('offset-lab',2,'dual')
        self.assertIsNone(compare([legacy])['rows'][0]['paid_objective_hits'])
        run=json.loads(legacy.read_bytes())
        for hits in (0,7):
            run['arena']['paid_objective_hits']=hits
            legacy.write_text(json.dumps(run))
            self.assertEqual(compare([legacy])['rows'][0]['paid_objective_hits'],hits)

    def test_complete_holdout_and_all_required_pairs(self):
        all_files=[self.report(f,r,m) for f,val in FAMILIES.items() if val[0]=='holdout'
            for r in ROTATIONS for m in ('vanilla','fixed','dual','compact','brain')]
        result=held_out(all_files)
        self.assertEqual(len(result['pairs']),6)
        self.assertEqual(len(result['paired_differences_from_dual']),4)
        with self.assertRaises(ValueError):
            held_out(all_files[:-1])
        with self.assertRaises(ValueError):
            held_out(all_files+[self.report('reference',0,'dual')])


if __name__=='__main__':
    unittest.main()
