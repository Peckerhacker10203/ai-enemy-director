import hashlib
import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from engine_model_run import enable_combat_mods, joint_evidence, fought_on_all_fronts, campaign_links, reserve_evidence


class JointEvidenceTests(unittest.TestCase):
    def test_combined_game_rejects_modified_smart_archive_before_launch(self):
        from compat_mods_matrix import SERIES_PINS
        from smart_enemies_native import SMART
        partner=b'private fixture archive'
        pins={'partner':('1.0',hashlib.sha1(partner).hexdigest())}
        with tempfile.TemporaryDirectory() as temporary, patch.dict(SERIES_PINS,{'2.1':pins}):
            folder=Path(temporary)
            (folder/'world/mods').mkdir(parents=True)
            (folder/'partner_1.0.zip').write_bytes(partner)
            smart=folder/f'smart-enemy-ai_{SMART["2.1"][0]}.zip'
            smart.write_bytes(b'modified payload with the expected archive name')
            with self.assertRaisesRegex(ValueError,'Unexpected archive checksum'):
                enable_combat_mods(folder,{'game_version':'2.1.25'},folder,smart)
            self.assertFalse((folder/'world/mods'/smart.name).exists())

    def test_reserve_measurement_uses_only_its_own_live_window(self):
        event=dict(tick=30,action='raid:7:33',reason='reserve',floor=75,available=6,offered=24)
        sample=dict(plan='p',tick=31,until_tick=630,floor=75,credits=81,constraint=event)
        departure=dict(event='departure',plan='p',tick=50,chosen='raid:7:33',recruits=4)
        scene=dict(strategic_choices=[dict(order='p',chosen='reserve',tick=30)],
                   chain=[departure,dict(departure,tick=630),dict(departure,plan='other')])
        [w]=reserve_evidence([sample,dict(sample,tick=51,credits=77),dict(sample,tick=630,credits=1),
                              dict(sample,plan='other',credits=2)],scene)
        self.assertEqual((w['samples'],w['minimum_observed_bank'],w['constraints']),(2,77,[event]))
        self.assertEqual(w['departures'],[dict(choice='raid:7:33',paid=4,tick=50)])
    def test_strategic_trace_requires_a_paid_matching_order_and_tracks_a_different_target(self):
        plan=dict(order='p',chosen='focus:22',tick=20)
        choice=dict(role='operation',order='o',option='raid:7:21',taken=36)
        departure=dict(event='departure',plan='p',order='o',group='9',tick=36,recruits=12,chosen='raid:7:21')
        report=dict(event='outcome',group='9',order='o',outcome='partial',tick=82)
        scene=dict(strategic_choices=[plan],chain=[departure,report],first_hits={'9':60})
        [row]=campaign_links(scene,[choice])
        self.assertEqual((row['aligned'],row['first_hit'],row['outcome']),(False,60,'partial'))
        for mismatch in (dict(plan='unrelated'),dict(order='new'),dict(recruits=0),dict(tick=35)):
            self.assertEqual(campaign_links(dict(scene,chain=[dict(departure,**mismatch),report]),[choice]),[])
        survey='scout:7:22'
        [row]=campaign_links(dict(scene,chain=[dict(departure,chosen=survey)]),[dict(choice,option=survey)])
        self.assertFalse(row['aligned'])
    def test_fighting_three_fronts_requires_concurrent_animals_departures_and_separate_objectives(self):
        groups=[dict(group=i,area=i,goal=20+i,first_hit=900+i,max_physical=60,
                     committed=60,departure=dict(recruits=60)) for i in range(3)]
        row=dict(chosen='joint:3:60',selected=True,peak=dict(animals=180,fronts=3),groups=groups)
        self.assertTrue(fought_on_all_fronts(row))
        self.assertFalse(fought_on_all_fronts(dict(row,peak=dict(animals=177,fronts=3))))
        self.assertFalse(fought_on_all_fronts(dict(row,groups=[groups[0],groups[0],groups[2]])))
        groups[-1].pop('first_hit')
        self.assertFalse(fought_on_all_fronts(row))

    def test_only_the_consumed_operation_menu_proves_an_offer(self):
        choices = [
            dict(request='1', role='operation', taken=90, option='raid:8:9', options=['joint:3:60', 'raid:8:9', 'wait']),
            dict(request='2', role='tactic', taken=105, option='wait', options=['joint:3:60', 'wait']),
            dict(request='3', role='operation', option='wait', options=['joint:3:60', 'wait']),
        ]
        records = joint_evidence(choices, {})
        self.assertEqual(len(records), 1)
        self.assertEqual(records[0]['request'], '1')
        self.assertEqual(records[0]['offered'], ['joint:3:60'])
        self.assertEqual(records[0]['chosen'], 'raid:8:9')
        self.assertFalse(records[0]['selected'])
        self.assertEqual(records[0]['groups'], [])

    def test_only_departures_with_the_selected_order_are_attributed(self):
        choices = [dict(request='4', role='operation', taken=120, option='joint:3:60', options=['joint:3:60', 'wait'])]
        def command(group, order, started):
            return dict(id=group, joint_order=order, started=started, tick=started, committed=60, physical=60,
                        goal=group+10, target_area=group)
        commands = [command(1, 'joint:8:120', 120), command(1, 'joint:8:120', 120),
                    command(2, 'joint:8:120', 420), command(3, 'joint:8:120', 720),
                    command(4, 'joint:8:90', 390), command(5, None, 120)]
        scene = dict(commands=commands, departures=[dict(group=str(i),tick=t,recruits=60) for i,t in [(1,120),(2,420),(3,720)]],
                     joint_peaks={'joint:8:120': dict(tick=720, fronts=3, animals=180)}, first_hits={'2': 842})
        record = joint_evidence(choices, scene)[0]
        self.assertTrue(record['selected'])
        self.assertEqual(record['joint_order'], 'joint:8:120')
        self.assertEqual([x['group'] for x in record['groups']], [1,2,3])
        self.assertEqual([x['departure']['recruits'] for x in record['groups']], [60]*3)
        self.assertEqual(record['groups'][1]['first_hit'], 842)
        self.assertEqual(record['peak']['animals'], 180)


if __name__ == '__main__':
    unittest.main()
