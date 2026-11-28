"""Check the same-tick physical evidence required for the megabase stress run."""
import unittest

from megabase_live import evaluate_mass, full_formation, full_strength_choices


class MegabaseMassEvidence(unittest.TestCase):
    def setUp(self):
        self.groups = [dict(id=i+1, members=list(range(i*60+1, (i+1)*60+1))) for i in range(3)]
        self.mass = dict(peak_simultaneous_animals=180, peak_formation=dict(tick=123, groups=self.groups))

    def test_three_distinct_groups(self):
        self.assertTrue(full_formation(self.mass, 3))

    def test_rejects_duplicate_animal(self):
        self.groups[1]["members"][0] = self.groups[0]["members"][0]
        with self.assertRaises(ValueError):
            full_formation(self.mass, 3)

    def test_rejects_reused_group(self):
        self.groups[2]["id"] = self.groups[0]["id"]
        with self.assertRaises(ValueError):
            full_formation(self.mass, 3)

    def test_rejects_totals_without_a_single_full_tick(self):
        self.groups[1]["members"].pop()
        with self.assertRaises(ValueError):
            full_formation(self.mass, 3)

    def test_free_choice_matches_the_exact_full_strength_menu(self):
        self.mass["offers"] = [dict(request="map:1", id="joint:3:60", fronts=3, animals=180)]
        row = dict(event="choice", group="front", order="map:2", tick=120, options=["joint:3:60","wait"], chosen="wait")
        self.assertEqual([], full_strength_choices(self.mass, [row], 3))
        row["order"] = "map:1"
        choices = full_strength_choices(self.mass, [row], 3)
        self.assertEqual("wait", choices[0]["chosen"])
        self.assertFalse(choices[0]["chose_full_strength"])

    def test_observe_only_keeps_a_partial_physical_result(self):
        self.mass.update(mode="controlled", sites=[dict(target_id=i,target_initial_hp=1000,target_initial_energy=100,
                         animals_added=80,legal_capacity=60,booked=60) for i in range(3)])
        self.groups[0]["members"].pop()
        self.mass["peak_simultaneous_animals"]=179
        report=dict(mass=self.mass)
        with self.assertRaises(RuntimeError):
            evaluate_mass(report,"controlled",3,False)
        evaluate_mass(report,"controlled",3,True)
        self.assertFalse(report["formation_goal_met"])
        self.groups[1]["members"][0]=self.groups[0]["members"][0]
        with self.assertRaises(ValueError):
            evaluate_mass(report,"controlled",3,True)

    def test_free_observe_only_requires_stock_defenses_and_real_inference(self):
        self.mass.update(mode="free",sites=[dict(target_id=i,target_initial_hp=1000,target_initial_energy=100,
                         animals_added=80,legal_capacity=60) for i in range(3)])
        self.mass.update(peak_simultaneous_animals=0,peak_formation={})
        report=dict(mass=self.mass,operation_history=[],host_timing={})
        with self.assertRaises(RuntimeError):
            evaluate_mass(report,"free",3,True)
        report["host_timing"]["operation"]={"count":1}
        evaluate_mass(report,"free",3,True)
        self.assertFalse(report["strict_criterion_met"])
        self.mass["sites"][0]["target_initial_energy"]=0
        with self.assertRaises(RuntimeError):
            evaluate_mass(report,"free",3,True)

    def test_wait_on_full_menu_with_no_animals_deployed(self):
        self.mass.update(mode="free",peak_simultaneous_animals=0,peak_formation={},
            sites=[dict(target_id=i,target_initial_hp=1000,target_initial_energy=100,animals_added=80,legal_capacity=60) for i in range(3)],
            offers=[dict(request="map:1",id="joint:3:60",fronts=3,animals=180)])
        row=dict(event="choice",group="front",order="map:1",tick=120,options=["joint:3:60","wait"],chosen="wait")
        report=dict(mass=self.mass,operation_history=[row],host_timing={"operation":{"count":1}})
        evaluate_mass(report,"free",3,False)
        self.assertTrue(report["full_strength_menu_answered"])
        self.assertTrue(report["strict_criterion_met"])
        self.assertFalse(report["full_strength_selected"])
        self.assertFalse(report["full_formation_measured"])
        self.assertFalse(report["formation_goal_met"])


if __name__ == "__main__":
    unittest.main()
