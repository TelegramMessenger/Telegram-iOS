# Public API partition review

**API-PARTITIONS remains open.** The source review covered 1,132 executable declarations in the pinned [API ledger](../resources/api_evidence.csv). Each row number is one-based after the header. File, source line and symbol distinguish overloads. The [combined review](overload-evidence.csv) joins that identity to concrete inputs, independently checked outcomes, effects, outstanding partitions and observed replies. A selected assertion demonstrates only its stated projection.

| Source group | Complete for reviewed outcomes | Partial | Unresolved |
|---|---:|---:|---:|
| [1–113](../resources/overloads-1.csv) | 9 | 104 | 0 |
| [114–226](../resources/overloads-2.csv) | 8 | 105 | 0 |
| [227–339](../resources/overloads-3.csv) | 5 | 108 | 0 |
| [340–452](../resources/overloads-4.csv) | 25 | 88 | 0 |
| [453–565](../resources/overloads-5.csv) | 29 | 84 | 0 |
| [566–678](../resources/overloads-6.csv) | 4 | 109 | 0 |
| [679–791](../resources/overloads-7.csv) | 0 | 113 | 0 |
| [792–904](../resources/overloads-8.csv) | 2 | 111 | 0 |
| [905–1017](../resources/overloads-9.csv) | 6 | 107 | 0 |
| [1018–1132](../resources/overloads-10.csv) | 23 | 92 | 0 |
| Total | 111 | 1,021 | 0 |

These are judgments about the listed branches, inputs, side effects and limits. They do not quantify all possible behaviors. A partial row has a concrete witness but leaves an explicitly identified question. A test may check several declarations together. The 52 supplemental links for 36 declarations appear after the 1,132 reviews in the combined file and never add to that denominator. [Row 1125](filtered-pages.md) now checks independent equal keys against copied Hasher states. The exact hash feed remains unspecified. The same report traces the key-only page overage to the public matching count.

The [limits register](../resources/overload-limits.csv) identifies unsupported partitions separately from diagnostic-only and unresolved outcomes. For example, the documented Postbox transaction callback has no rollback result. Interrupting an actual process demonstrates persistence across a commit boundary. An uncommitted SQLite transaction closed without commit is a separate case. Neither proves a user-visible Swift transaction error. Invalid tag conversions and excluded negative range starts have no supported recoverable result. The pending notice-cache assertion is a Debug guard.

## Observable difference at the filter limit

On unmodified SqliteValueBox.swift, the values overload at line 1991 stops inside the callback when it reaches the accepted count. The keys overload at line 2030 checks at the next page boundary. With five keys, a limit of two and one skipped key in the first page, the second page can supply an extra accepted key. The [Rust tests](../tests/domains/overload_effects.rs) check the accepted rows and every visited key. These are observed compatibility outcomes. The intended behavior of the extra result needs a decision before a rewrite.

| Witness | Skip | Accepted by values | Accepted by keys | Visited by keys |
|---|---|---|---|---|
| OP-FILTER step 3, binary ascending | 01 | 02 03 | 02 03 04 | 01 02 03 04 |
| OP-FILTER step 4, binary descending | 05 | 04 03 | 04 03 02 | 05 04 03 02 |
| OP-CALLBACK step 5, signed ascending | −2 | −1 0 | −1 0 1 | −2 −1 0 1 |

Explicit stop still stops the visit, and a negative limit is unbounded. The binary test deliberately removes the extra accepted and visited keys from a copy of the reply. Rust must reject that change.

## Other supplemental outcomes

- OP-PREF commits three prefix neighbors, exits before commit with code 77, then exits after commit with code 78. Fresh observers distinguish empty bytes, a committed replacement and absence. Equal replacements stay silent. Repeated deletion emits one reduced snapshot and survives reopen.
- OP-STOP returns false from the enumeration callback at Rust-selected counts. A subsequent scan starts again at the first committed value. The update callback returns nil twice and receives empty bytes then absence. The first deletion emits one snapshot, the second emits none. A new process sees the deletion. The two test adapter expressions accept a scan bound and an omitted replacement value. The existing forms retain their behavior.
- OP-COPY and OP-DDL observe close without commit, reopen and reuse across two tables. They check copies from absent and empty rows, inclusive forward and reversed deletion, rename, drop and recreation. OP-SIGNED checks removal at both signed endpoints and rollback of an uncommitted clear.
- OP-ENTRY checks synthetic database entries through transactional and direct access. OP-NOTICE reads missing, empty and nonempty values through remove, reinsert, duplicate deletion and restart with an unaffected namespace. These fixtures never use an account or the system credential store.

## Evidence rules

The [verifier](../scripts/verify_overloads.py) binds the review to the frozen corpus and compares the exported Rust expectations with actual normalized replies. The step is the one-based row in a test export. Case and in-case request step are recorded separately when an export contains several fresh stores. Interrupted requests have no ordinary reply. Explicit restarts cannot serve as observation witnesses. [Control IDs](overload-controls.csv) deduplicate shared replies. For each distinct selected reply, [Rust](../examples/overload_controls.rs) first accepts the actual response, changes each top-level read and event individually, checks extra entries for empty arrays, changes status or error and restores the exact original. The [same comparator](../tests/support/reply.rs) must reject each alteration. A comparator check cannot prove that an adapter exposes a missing field. Full-call effects, implicit assumptions and diagnostic cases remain documented in the review.

Run `python3 -B scripts/behavior_scope.py` before checking evidence. With POSTBOX_SWIFT set to the built Debug probe, run `cargo test --offline --locked --test conformance overload_effects:: -- --test-threads=2` for the new scenarios. Use `python3 -B scripts/behavior_run.py` for a complete run and `python3 -B scripts/verify_behavior.py <directory>` for real Swift evidence. The strict mode also checks open obligations. The [prior timeout and SQLite failures](adapter-failures.md), [seed failures](seed-failures.json) and [partition pilot failures](partition-pilot-failures.json) remain separate. One development command passed two filters to Cargo before its argument separator and launched no tests. Both targeted tests passed with the filters passed to the Rust harness.

## Earlier nine-case verification on 3c1574a8b6

The rebuilt Debug probe passed nine focused Rust cases with 67 requests, 65 replies, 16 explicit restarts and two intentional process exits. Their full-run traces and replies matched the focused ones byte for byte. All 6,652 conformance tests ran once across three disjoint groups. The 213 diagnostic guards and four unchanged regressions passed separately. The 6,651 traces contained 30,821 requests, 30,816 replies and five intentional interruptions. All previous 6,642 comparison rows were byte-identical after removing the nine new rows. The verifier matched 9,283 Swift batches plus 213 guard profiles, 1,127 API profile links and five observable no-op invariants. Profile hits did not assign review status.

The 1,131 linked primary rows select 484 replies from 332 tests. The 43 supplemental links select 30 more replies from nine tests. Rust rejected all 4,739 top-level response changes across these 514 distinct replies. These counts exclude the targeted inline controls, which include reversing commit outcomes, losing prefix neighbors, persisting a rolled-back write, and trimming the extra accepted key and visit. The nine cases exercise real Swift behavior. No disposable fault copy or replacement implementation contributes to this measurement.

After the test adapter change, all 15,000 seeded sequences passed again with 141,703 steps and 768 reopens. The 46 supplemental schedules, three real page interruptions and two simulated file-damage cases also passed. Their receipt ledgers matched the prior run. Reference, API, migration, storage-format and skip checks passed, as did all 11 behavior verifier tests and 15 public API verifier tests. The offline build warned about an existing SSignalKit dependency identity conflict and the deprecated SwiftPM native build flag.

The unmodified [Swift line measure](progress.md) remained 53,692 of 54,802. The skip ledger remained unchanged. Strict progress failed with 1,110 missed lines, 266 functions, 813 regions and unmeasured branches. Real Swift comparison verification passed. Strict behavior verification rejected the nine remaining [obligations](../resources/outcome_gaps.csv), including API-PARTITIONS. This run does not explain the historical SQLite assertion or the two earlier timeouts.

| SHA-256 subject | Digest |
|---|---|
| Frozen scope | 8dd6b899128976b7dc614a551def956135c75140f88be2997756ee4d718ddf50 |
| Swift probe | 9e945c2140f62a55232ed8aef243493509e64f46f48b34a9df2f85527ea84982 |
| Comparison ledger | 9adb5f45ea5a75cc7819f7e0fe23240ef719a0d2af3ec0424f28d40e1cabce96 |
| Overload evidence | 04b77df4a03108c1359d54dd8de5f780e298fcb2794752cb158b5d8f9cf7c98b |
| Comparator controls | 8c9980016a3c73bf48778e01d34542c907bf329deb3d4ea147281ef7ff39c4c4 |
