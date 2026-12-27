import json
import unittest
from copy import deepcopy
from run import fixtures, canonical, verify


class ComparatorTests(unittest.TestCase):
    def reject_change(self, case, change):
        path = fixtures / case.split(".")[0] / "cases.jsonl"
        rows = [json.loads(line) for line in path.read_text().splitlines()]
        row = next(r for r in rows if r["id"] == case)
        verify([row], [canonical(row["expected"])])
        changed = deepcopy(row["expected"])
        change(changed)
        with self.assertRaisesRegex(ValueError, case):
            verify([row], [canonical(changed)])

    def test_overlap(self):
        self.reject_change("sequence.combined_8", lambda x: x.update(classification="apply"))

    def test_merged_nulls(self):
        self.reject_change("batches.elevenThenUngroupedThenKeyed", lambda x: x.__setitem__(slice(2,4), [[11,13]]))

    def test_id_width(self):
        self.reject_change("reference.group_legacy_max", lambda x: x["encoded"][1].update(i=2147483647))

    def test_stale_cache(self):
        self.reject_change("currency.cache_expired_at_ttl", lambda x: x["events"].pop(2))

    def test_event_order(self):
        self.reject_change("currency.cache_expired_at_ttl", lambda x: x["events"].reverse())

    def test_protocol(self):
        rows = [{"id": "a", "expected": {"x": 1, "y": None}}]
        valid = '{"y":null,"x":1}'
        verify(rows, [valid])
        for result in ([], [valid, valid], ['{"x":1}'], ['{"x":true,"y":null}'], ['{"x":0,"x":1,"y":null}']):
            with self.assertRaises(ValueError):
                verify(rows, result)


if __name__ == "__main__":
    unittest.main()
