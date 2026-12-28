import copy
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent))
from verify import check_ranges, focus, here, timing


class Evidence(unittest.TestCase):
    def setUp(self):
        self.rows = json.loads((here / "record/focused.json").read_text())
        self.profiles = json.loads((here / "record/measurement.json").read_text())["ordinary"]["ranges"]

    def test_recorded_witnesses(self):
        focus(self.rows)
        check_ranges(self.profiles)

    def test_missing_focused_process(self):
        del self.rows["round2-3"]
        with self.assertRaises(ValueError):
            focus(self.rows)

    def test_deadline(self):
        events = self.rows["round1-1"]["events"]
        for e in events:
            if e[1].endswith("again") and e[1].startswith("callback"):
                e[0] += 25_000_000_000
        with self.assertRaises(ValueError):
            timing(events)

    def test_duplicate_callback(self):
        events = self.rows["round1-0"]["events"]
        events.append(next(e for e in events if e[1] == "callback failed"))
        with self.assertRaises(ValueError):
            timing(events)

    def test_other_timer(self):
        events = self.rows["round3-2"]["events"]
        next(e for e in events if e[1].startswith("expired "))[1] = "expired unknown"
        with self.assertRaises(ValueError):
            timing(events)

    def test_empty_wrong_or_unobserved_abort(self):
        for field, value in [("bytes", 0), ("hits", {"1562": 1}), ("fatal", False), ("continuous", False)]:
            rows = copy.deepcopy(self.profiles)
            next(r for r in rows if r["fatal"])[field] = value
            with self.assertRaises(ValueError):
                check_ranges(rows)

    def test_repeated_profile_in_place_of_other_case(self):
        self.profiles[0] = self.profiles[1]
        with self.assertRaises(ValueError):
            check_ranges(self.profiles)


if __name__ == "__main__":
    unittest.main()
