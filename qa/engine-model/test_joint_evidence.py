import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from engine_model_run import joint_evidence, fought_on_all_fronts


class JointEvidenceTests(unittest.TestCase):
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
