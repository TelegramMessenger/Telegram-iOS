import unittest
from pathlib import Path
from tempfile import TemporaryDirectory

from coverage_report import changed_coverage, report
from Roadmap.groups import audit, inventory
from Roadmap.variants import results


class CoverageTests(unittest.TestCase):
    def test_changed_lines_keep_uninstrumented_additions_separate(self):
        diff = """+++ b/A.swift
@@ -1 +1 @@
@@ -5,0 +6,3 @@
@@ -10,2 +12,0 @@
+++ b/B.swift
@@ -0,0 +1,2 @@
"""
        files = {"A.swift": {1: True, 2: False, 6: False, 7: False}}
        self.assertEqual(changed_coverage(diff, files), {
            "A.swift": {"changed": 4, "instrumented": 3, "covered": 1, "uncovered_ranges": [[6, 7]]},
            "B.swift": {"changed": 2, "instrumented": 0, "covered": 0, "uncovered_ranges": []},
        })

    def test_unique_lines_preserve_omissions_and_reject_wrapped_counts(self):
        work = Path(__file__).parent / ".build"
        work.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=work) as directory:
            root = Path(directory)
            for name in ("A.swift", "B.swift"):
                (root / name).touch()
            first = root / "first.lcov"
            second = root / "second.lcov"
            first.write_text("SF:submodules/TelegramCore/Sources/A.swift\nDA:1,4\nDA:2,0\nDA:3,18446744073709551314\nDA:4,18446744073709551615\nend_of_record\n")
            second.write_text("SF:Sources/A.swift\nDA:1,0\nDA:2,1\nDA:4,3\nend_of_record\n")
            output = report([first, second], root)
            self.assertEqual(output["omitted"], ["B.swift"])
            self.assertEqual(output["files"]["A.swift"], {"instrumented": 4, "covered": 3, "uncovered_ranges": [[3, 3]]})
            self.assertEqual([item["line"] for item in output["untrusted_counters"]], [3, 4])

    def test_partial_export_fails(self):
        work = Path(__file__).parent / ".build"
        work.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=work) as directory:
            root = Path(directory)
            (root / "A.swift").touch()
            partial = root / "partial.lcov"
            partial.write_text("SF:A.swift\nDA:1,1\n")
            with self.assertRaises(ValueError):
                report([partial], root)

    def test_group_inventory_requires_each_discovered_method_exactly_once(self):
        case = "TelegramCoreRustTests.Example/testValues"
        expected = inventory(["Building for debugging...", case])
        for invalid in ([], [case, case], [case, "TelegramCoreRustTests.Broken"]):
            with self.assertRaises(ValueError):
                inventory(invalid)
        work = Path(__file__).parent / ".build"
        work.mkdir(exist_ok=True)
        with TemporaryDirectory(dir=work) as directory:
            folder = Path(directory)
            with self.assertRaises(ValueError):
                audit(folder, expected)
            suite = folder / "Example"
            suite.mkdir()
            prefix = "Test Case '-[TelegramCoreRustTests.Example testValues]' "
            (suite / "test.log").write_text("\n".join([prefix + "started.", prefix + "passed (0.01 seconds).",
                "Test Suite 'Selected tests' passed at noon.", "Executed 1 test, with 0 failures"]))
            self.assertEqual(audit(folder, expected), 1)
            with self.assertRaises(ValueError):
                audit(folder, inventory([case, "TelegramCoreRustTests.Example/testMissing"]))
            with self.assertRaises(ValueError):
                audit(folder, inventory(["TelegramCoreRustTests.Example/testDifferent"]))

    def test_matrix_requires_completed_consistent_runs(self):
        prefix = "Test Case '-[Target.Suite testName]' "
        log = [prefix + "started.", prefix + "skipped (0.1 seconds).",
               "Test Suite 'All tests' passed at noon.",
               "Executed 1 test, with 1 test skipped and 0 failures"]
        self.assertEqual(results(log), {"Suite.testName": "skipped"})
        for invalid in (log[:-1], log[1:], log + log, log[:-1] + ["Executed 1 test, with 0 failures"]):
            with self.assertRaises(ValueError):
                results(invalid)


if __name__ == "__main__":
    unittest.main()
