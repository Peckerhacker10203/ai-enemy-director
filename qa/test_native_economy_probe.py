import unittest

from native_economy_probe import birth_intervals, compare_species


class NativeHatchingTests(unittest.TestCase):
    def test_slots_time_the_next_birth_after_each_recorded_species(self):
        self.assertEqual(
            birth_intervals([10, 20, 60, 70], ["big", "behemoth", "big", "behemoth"]),
            {"big": {"count": 2, "median": 10}, "behemoth": {"count": 1, "median": 40}},
        )

    def test_mixed_medians_may_change_when_species_counts_differ(self):
        cases = {}
        for preset, interval in (("easy", 125), ("medium", 100), ("hard", 80), ("nightmare", 60)):
            big = 25 if preset == "medium" else 5
            cases[preset] = {"big": {"count": big, "median": interval},
                             "behemoth": {"count": 30-big, "median": 4*interval}}
        self.assertEqual(set(compare_species(cases)), {"big", "behemoth"})
        cases["nightmare"]["big"]["median"] = 90
        with self.assertRaises(AssertionError):
            compare_species(cases)

    def test_empty_or_sparse_comparisons_fail(self):
        cases = {preset: {"small": {"count": 2, "median": 100}}
                 for preset in ("easy", "medium", "hard", "nightmare")}
        with self.assertRaises(AssertionError):
            compare_species(cases)
