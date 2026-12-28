import copy
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from checks import branches as b


class BranchTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = b.audit.snapshot()
        b.require(cls.data == json.loads(b.audit.register.read_text()), "Check the frozen inputs")
        cls.rows = b.table(b.baseline)
        cls.geometry = {r["module"]: r for r in b.table(b.geometry)}
        cls.current = b.table(b.evidence)
        cls.totals = b.table(b.audit.root / "coverage.csv", ",")
        b.validate(cls.data, cls.rows, cls.geometry, cls.current, cls.totals)

    def reject(self, rows=None, current=None, observed=None, totals=None):
        with self.assertRaises(ValueError):
            b.validate(self.data, rows or self.rows, self.geometry, current or self.current,
                       totals or self.totals, observed)

    def test_missing_direction(self):
        self.reject(current=self.current[:-1])

    def test_duplicate_direction(self):
        self.reject(rows=self.rows[:-1] + [self.rows[0]])

    def test_direction_swapped(self):
        current = copy.deepcopy(self.current)
        current[0]["missing"] = "false" if current[0]["missing"] == "true" else "true"
        self.reject(current=current)

    def test_fictitious_hit(self):
        current = copy.deepcopy(self.current)
        next(r for r in current if r["status"] == "open")["status"] = "observed"
        self.reject(current=current)

    def test_regression_outside_baseline(self):
        observed = {b.key(r): (int(bool(r["isolated_test"])), r["condition"]) for r in self.rows}
        observed[(self.rows[0]["module"], 1, 1, "false")] = (0, "extra")
        self.reject(observed=observed)

    def test_stale_condition(self):
        observed = {b.key(r): (int(bool(r["isolated_test"])), r["condition"]) for r in self.rows}
        observed[b.key(self.rows[0])] = (0, "changed")
        self.reject(observed=observed)

    def test_denominator_changed(self):
        totals = copy.deepcopy(self.totals)
        totals[0]["branches_total"] = "0"
        self.reject(totals=totals)


if __name__ == "__main__":
    unittest.main()
