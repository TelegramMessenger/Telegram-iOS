from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parent / "Roadmap"))
from measure import stress_ids
from reconcile import execution
from verify_current import traces


class EvidenceTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        self.discovery = self.log("discovery", "first: test\nsecond: test\n")

    def log(self, name, data):
        path = self.root / name
        path.write_text(data)
        return path

    def test_exact_partition(self):
        execution(self.discovery, [self.log("one", "test first ... ok\n"), self.log("two", "test second ... ok\n")])

    def test_no_retry_union(self):
        good = self.log("good", "test first ... ok\ntest second ... ok\n")
        for result in ("FAILED", "ignored", "ok"):
            with self.subTest(result=result), self.assertRaises(ValueError):
                execution(self.discovery, [self.log("bad", f"test first ... {result}\n"), good])

    def test_missing_extra_and_duplicate_results(self):
        for log in ("test first ... ok\n", "test extra ... ok\n", "test second ... ok\ntest second ... ok\n"):
            with self.subTest(log=log), self.assertRaises(ValueError):
                execution(self.discovery, [self.log("log", log)])

    def test_observations_need_inputs_and_one_output_each(self):
        directory = self.root / "observations/linked"
        directory.mkdir(parents=True)
        for content in ("", '["suite",[],[]]', '["suite",[1,2],[1]]', '["suite",[1],[1,2]]'):
            (directory / "probe.first").write_text(content)
            with self.subTest(content=content), self.assertRaises(ValueError):
                traces(self.root, "linked", "probe::first")
        (directory / "probe.first").write_text('["suite",[1],[null]]')
        self.assertEqual(traces(self.root, "linked", "probe::first")[:3], (1, 1, "suite"))

    def test_empty_profiles_prevent_signoff(self):
        from verify_current import profile_failures
        self.assertEqual(len(profile_failures(self.root)), 3)
        for phase in ("ordinary", "idle", "traps"):
            directory = self.root / phase / "profiles"
            directory.mkdir(parents=True)
            (directory / "one.profraw").write_bytes(b"diagnostic")
        self.assertFalse(profile_failures(self.root))
        (self.root / "ordinary/profiles/two.profraw").touch()
        self.assertEqual(profile_failures(self.root), [("ordinary", "empty profile", "two.profraw")])

    def test_historical_stress(self):
        tests = stress_ids()
        self.assertEqual(len(tests), 42)
        self.assertIn("core_chan::a_push_for_an_unstored_channel_asks_its_difference_from_pts_one", tests)
        self.assertIn("story_more_lists::update_reads_deliver_the_story_before_completion_on_either_side_of_subscription", tests)

class ContractInventoryTests(unittest.TestCase):
    def test_both_replay_modes_have_a_frozen_record_count(self):
        from check_fixtures import fixture_counts
        for mode, total in [("debug", 1678), ("release", 1673)]:
            inventory = fixture_counts(mode)
            self.assertEqual(len(inventory), 73)
            self.assertEqual(sum(inventory.values()), total)

    def test_mutation_does_not_change_original(self):
        from fixture_controls import change
        for value in [False, True, 0, 41, 0.25, None, [], {}, "", {"a": [[1, 2]]}]:
            import copy
            saved = copy.deepcopy(value)
            self.assertNotEqual(change(value), saved)
            self.assertEqual(value, saved)

    def test_source_and_outcome_pins(self):
        from contracts.snapshot import verify
        from verify_current import fingerprint, inputs, tracked
        self.assertEqual(len(tracked()), 1593)
        self.assertEqual(fingerprint(inputs()), verify()["inputs"])

    def test_offline_contract_receipt(self):
        import json
        from contracts.receipt import check, here
        self.assertEqual(check(json.loads((here / "results.json").read_text())), (7, 25, 24))

    def test_macro_contract_points_to_the_fixture_assertion(self):
        from verify_current import assertion_file, references
        source = assertion_file("linked", "sequence")
        line, locations = references(source, "sequence")
        lines = source.read_text().splitlines()
        self.assertIn("linked_suite!(sequence,", lines[line - 1])
        self.assertTrue(any("assert_eq!(observation," in lines[int(n) - 1] for n in locations.split()))

    def test_distinct_schedules_keep_all_historical_ids(self):
        import csv
        from verify_current import base
        with (base / "current-stress.csv").open() as stream:
            rows = list(csv.DictReader(stream))
        self.assertEqual(len(rows), 252)
        for schedule in ["original", "delivery-checkpoint"]:
            for i in (1, 2, 3):
                records = [r for r in rows if r["schedule"] == schedule and int(r["round"]) == i]
                self.assertCountEqual([r["test"] for r in records], stress_ids())
                self.assertTrue(all(len(r["trace_sha256"]) == 64 for r in records))
                failures = [r["test"] for r in records if r["status"] != "ok"]
                self.assertEqual(failures, ["story_more_lists::a_hashtag_search_applies_updates_that_arrive_while_its_page_loads"]
                                 if schedule == "original" and i == 3 else [])


class LocationReportTests(unittest.TestCase):
    def test_missing_file_counter_and_zero_counter_are_distinct(self):
        from location_report import result
        reports = {"source.swift": {3: False, 4: True}}
        self.assertEqual(result(reports, "other.swift", 1), "omitted")
        self.assertEqual(result(reports, "source.swift", 0), "instrumented file")
        self.assertEqual(result(reports, "source.swift", 1), "no counter")
        self.assertEqual(result(reports, "source.swift", 3), "miss")
        self.assertEqual(result(reports, "source.swift", 4), "hit")

    def test_simulator_does_not_accept_repeated_or_failed_ids(self):
        from archive_current import simulator
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            log = root / "simulator.log"
            data = "".join(f"desktop{i}: test\n" for i in range(3))
            for size in (13, 29):
                data += f"running {size} tests\n"
                data += "".join(f"test group{size}::{i} ... ok\n" for i in range(size))
                data += f"test result: ok. {size} passed; 0 failed; 0 ignored;\n"
            data += "Simulator legacy events: 92/92\n"
            log.write_text(data)
            simulator(root, root / "ledger")
            for bad in ("group13::1 ... ok", "group13::0 ... FAILED", "desktop0 ... ok"):
                log.write_text(data.replace("group13::0 ... ok", bad))
                with self.assertRaises(ValueError):
                    simulator(root, root / "ledger")
