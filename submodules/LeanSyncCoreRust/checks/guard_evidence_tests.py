import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import audit
from checks import guard_map


class GuardEvidence(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.data = audit.snapshot()
        cls.traces = json.loads(audit.evidence.read_text())["traces"]
        audit.require(cls.data == json.loads(audit.register.read_text()), "Stale inputs")
        cls.mapping = guard_map.mappings(cls.data)

    def test_inventory(self):
        source = dict(self.data["guards"])
        source.pop(next(iter(source)))
        with self.assertRaisesRegex(ValueError, "inventory drift"):
            guard_map.statements({**self.data, "guards": source})

    def test_mapping_rejections(self):
        line = (guard_map.directory / "gate.tsv").read_text().splitlines()[0]
        parts = line.split("\t")
        with tempfile.TemporaryDirectory(dir=audit.root) as temp:
            folder = Path(temp)
            for bad, error in [
                (line + "\n" + line, "duplicate"),
                (line.replace(parts[0], "unknown"), "Unknown"),
                (line.replace(parts[2], "guard_direct::missing"), "Unregistered"),
                ("\t".join(parts[:4] + ["true"]), "Missing independent outcome"),
                ("\t".join(parts[:4]), "tsv"),
            ]:
                (folder / "case.tsv").write_text(bad + "\n")
                with patch.object(guard_map, "directory", folder), self.assertRaisesRegex(ValueError, error):
                    guard_map.mappings(self.data)

    def test_reached_sites(self):
        test = "guard_direct::seeded_gate"
        with self.assertRaisesRegex(ValueError, "No executed local assertion"):
            guard_map.generate(self.data, {**self.traces, test: {"tests/common/mod.rs:1:1": 300}})

    def test_omitted_case(self):
        test = "guard_index::index_store_guards"
        with self.assertRaisesRegex(ValueError, "registered case checks"):
            guard_map.generate(self.data, {**self.traces, test: {key: 1 for key in self.traces[test]}})

    def test_missing_seed(self):
        test = "guard_equiv::history_comparison"
        short = {key: min(3999, n) for key, n in self.traces[test].items()}
        with self.assertRaisesRegex(ValueError, "expected 4000"):
            guard_map.generate(self.data, {**self.traces, test: short})

    def test_dropped_report_row(self):
        full = guard_map.evidence.read_text()
        with tempfile.TemporaryDirectory(dir=audit.root) as temp:
            incomplete = Path(temp) / "partial.tsv"
            incomplete.write_text("\n".join(full.splitlines()[:-1]) + "\n")
            with patch.object(guard_map, "evidence", incomplete), patch.object(sys, "argv", ["guard_map.py"]):
                with self.assertRaisesRegex(ValueError, "changed evidence"):
                    guard_map.main()


if __name__ == "__main__":
    unittest.main()
