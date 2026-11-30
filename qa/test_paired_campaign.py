import unittest

from paired_campaign import native_attack_line, native_finishes


class NativeFinishTests(unittest.TestCase):
    def test_a_group_dissolved_at_its_finish_is_recorded_as_no_attack(self):
        diagnostics = {"group_events": [
            {"tick": 30000, "event": "created", "valid": True, "id": 155, "members": 1, "script_driven": False},
            {"tick": 31000, "event": "finished_gathering", "valid": True, "id": 160, "members": 8, "script_driven": True},
            {"tick": 33635, "event": "finished_gathering", "valid": False},
        ]}
        finishes = native_finishes(diagnostics)
        self.assertEqual(finishes, [{"tick": 33635, "attack": False, "members": None}])
        self.assertEqual(native_attack_line(finishes), "native attack at finish: no (tick 33635, dissolved)")

    def test_a_valid_native_group_at_its_finish_attacks(self):
        finishes = native_finishes({"group_events": [
            {"tick": 33635, "event": "finished_gathering", "valid": True, "id": 155, "members": 114, "script_driven": False}]})
        self.assertEqual(native_attack_line(finishes), "native attack at finish: yes (tick 33635, 114 members)")

    def test_no_native_finish(self):
        self.assertEqual(native_attack_line(native_finishes({})),
                         "native attack at finish: no (no native group finished gathering)")


if __name__ == "__main__":
    unittest.main()
