import unittest

from verify_public_api import checked_evidence


class ApiEvidenceTests(unittest.TestCase):
    def setUp(self):
        self.declaration = dict(file="Sources/SqliteValueBox.swift", line=1922,
                                symbol="SqliteValueBox.range", is_executable=True)
        self.case = "storage.value_box_binary_ranges_in_both_layouts"
        self.cases = {self.case: "tests/domains/storage.rs"}
        self.link = dict(self.declaration, rust_case=self.case, observation="Range ordering and both endpoint bounds.")

    def resolve(self, *links):
        return checked_evidence([self.declaration], self.cases, links)

    def test_named_case_is_bound_only_to_the_reviewed_overload(self):
        overload = dict(self.declaration, line=2064)
        evidence = checked_evidence([self.declaration, overload], self.cases, [self.link])
        self.assertEqual(list(evidence), [("Sources/SqliteValueBox.swift", 1922, "SqliteValueBox.range")])

    def test_line_hits_and_domain_membership_supply_no_evidence(self):
        self.declaration.update(measurement="swift-debug", missed_lines=0, domain="D02")
        self.assertEqual(self.resolve(), {})

    def test_blank_case_needs_a_reason_and_never_counts_as_evidence(self):
        blocker = dict(self.link, rust_case="", observation="The binary range fixture omits the Int64 overload.")
        self.assertEqual(self.resolve(blocker), {})
        with self.assertRaises(ValueError):
            self.resolve(blocker, self.link)
        for row in (blocker, self.link):
            with self.assertRaises(ValueError):
                self.resolve(dict(row, observation="   "))

    def test_complete_review_rejects_omitted_overload(self):
        with self.assertRaises(ValueError):
            checked_evidence([self.declaration], self.cases, [], require_review=True)

    def test_root_case_requires_an_actual_test_function(self):
        name = "preferences_commit_events_and_reopen"
        self.cases[name] = "tests/conformance.rs"
        self.assertEqual(list(self.resolve(dict(self.link, rust_case=name)).values()),
                         [f"tests/conformance.rs::{name}"])
        self.cases["check"] = "tests/conformance.rs"
        with self.assertRaises(ValueError):
            self.resolve(dict(self.link, rust_case="check"))

    def test_module_paths_cannot_replace_a_test(self):
        for case in ("tests/domains/storage.rs", "tests/conformance.rs", "storage"):
            with self.subTest(case=case), self.assertRaises(ValueError):
                self.resolve(dict(self.link, rust_case=case))

    def test_catalog_entry_must_be_a_real_test_in_the_declared_file(self):
        self.cases["storage.restart_storage"] = "tests/domains/storage.rs"
        with self.assertRaises(ValueError):
            self.resolve(dict(self.link, rust_case="storage.restart_storage"))
        self.cases[self.case] = "tests/domains/queries.rs"
        with self.assertRaises(ValueError):
            self.resolve(self.link)

    def test_duplicate_and_stale_locations_are_rejected(self):
        with self.assertRaises(ValueError):
            self.resolve(self.link, self.link)
        for field, value in (("file", "Sources/Other.swift"), ("line", 2064), ("symbol", "SqliteValueBox.get")):
            with self.subTest(field=field), self.assertRaises(ValueError):
                self.resolve(dict(self.link, **{field: value}))

    def test_declaration_only_entry_cannot_receive_execution_credit(self):
        self.declaration["is_executable"] = False
        with self.assertRaises(ValueError):
            self.resolve(self.link)


if __name__ == "__main__":
    unittest.main()
