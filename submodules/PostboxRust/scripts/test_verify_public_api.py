import unittest

from verify_public_api import NO_OP_CASES, checked_evidence, parse_swift_public_decls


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
                         [("mapped", f"tests/conformance.rs::{name}")])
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


class ObservableNoOpTests(unittest.TestCase):
    def setUp(self):
        self.source = "tests/domains/noop_invariants.rs"
        self.declarations = [
            dict(file=file, line=line, symbol=symbol, is_executable=True, has_empty_body=True)
            for file, line, symbol in NO_OP_CASES
        ]
        self.cases = dict.fromkeys(NO_OP_CASES.values(), self.source)
        self.links = [
            dict(declaration, rust_case="", invariant_case=case,
                 observation="The state, rows, and logger observations match the no-op contract.")
            for declaration, case in zip(self.declarations, NO_OP_CASES.values())
        ]

    def resolve(self, links):
        return checked_evidence(self.declarations, self.cases, links, require_review=True)

    def test_all_five_hooks_have_distinct_invariants_without_direct_evidence(self):
        self.assertEqual(len(self.declarations), 5)
        evidence = self.resolve(self.links)
        self.assertEqual(evidence, {
            key: ("observable-no-op", f"{self.source}::{case.split('.')[1]}")
            for key, case in NO_OP_CASES.items()
        })

    def test_hooks_cannot_be_given_direct_evidence(self):
        link = self.links[0]
        direct = "storage.value_box_binary_ranges_in_both_layouts"
        self.cases[direct] = "tests/domains/storage.rs"
        for link in (dict(link, rust_case=direct), dict(link, rust_case=direct, invariant_case="")):
            with self.assertRaisesRegex(ValueError, "cannot supply direct evidence"):
                self.resolve([link, *self.links[1:]])

    def test_same_symbol_on_another_overload_cannot_use_invariant(self):
        overload = dict(self.declarations[0], line=self.declarations[0]["line"] + 1)
        self.declarations.append(overload)
        link = dict(self.links[0], line=overload["line"])
        with self.assertRaisesRegex(ValueError, "Invalid no-op invariant evidence"):
            self.resolve([*self.links, link])
        with self.assertRaisesRegex(ValueError, "cannot supply direct evidence"):
            self.resolve([*self.links, dict(link, invariant_case="", rust_case=link["invariant_case"])])

    def test_hook_requires_its_own_cataloged_invariant(self):
        link, other, *remaining = self.links
        with self.assertRaisesRegex(ValueError, "Invalid no-op invariant evidence"):
            self.resolve([dict(link, invariant_case=other["invariant_case"]), other, *remaining])
        case = link["invariant_case"]
        self.cases[case] = "tests/domains/storage.rs"
        with self.assertRaisesRegex(ValueError, "Missing Rust test"):
            self.resolve(self.links)
        del self.cases[case]
        with self.assertRaisesRegex(ValueError, "Unknown behavior"):
            self.resolve(self.links)

    def test_hook_with_a_changed_body_requires_review(self):
        for body in ("", "\n    ", 'postboxLog("emitted")', '"literal"'):
            with self.subTest(body=body):
                source = f"public class Table {{\n    open func clearMemoryCache() {{{body}}}\n}}"
                _, declaration = parse_swift_public_decls("Sources/Table.swift", source)
                self.assertEqual(declaration["has_empty_body"], not body.strip())
        self.declarations[0]["has_empty_body"] = False
        with self.assertRaisesRegex(ValueError, "Invalid no-op invariant evidence"):
            self.resolve(self.links)

    def test_review_without_an_invariant_does_not_supply_evidence(self):
        link = dict(self.links[0], invariant_case="")
        self.assertEqual(len(self.resolve([link, *self.links[1:]])), 4)
        with self.assertRaisesRegex(ValueError, "Missing observation or blocker"):
            self.resolve([dict(link, observation=""), *self.links[1:]])


if __name__ == "__main__":
    unittest.main()
