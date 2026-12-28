# Who checks nested Postbox results?

The [subsequent phase investigation](phase-review.md) used a new probe and a separate full suite. The results below describe the adapter review before phase tracing.

**The two complete runs on that adapter revision each passed 6,636 of 6,637 tests.** The first hit the transaction deadline in P2C-PITR-06. The isolated run hit the second migration deadline in P1M07. The strict suite and group gates reject both runs. All 213 guards and four unchanged regression tests passed in each.

The [source inventory](nested-inventory.csv) covers 126 review groups across 30 adapter files. The [first eight](nested-review.md) were already verified. This pass moved the remaining 86 mixed groups, 27 nested groups and five internal summaries to Rust, with one selected wrong observation per group across 116 linked tests. All 118 have Rust checks. Both runs failed the full-suite gate. The 118 controls are representative. They do not exercise every leaf or every branch.

The [frozen register](../resources/adapter-groups.csv) links the selector family, representative test, case, step and zero-based raw read path to each assertion. The [execution table](adapter-execution.csv) and [controls](adapter-controls.csv) record the actual reply digests and individual interventions. A shared helper can cover multiple tests. For example, the recovery fixture is used in four rotation modes. A single mutation establishes sensitivity in one selected mode. The other modes still run in conformance.

## Storage and recovery

| Cases | What Rust checks |
| --- | --- |
| P2MB64, 82 | First-page identity through non-owner opens, row bytes, search results and the expected read-only acceptance or refusal |
| P2MB65 | Ten migration interruption phases for each of two source modes, intermediate key state, staging cleanup, recovered payloads and search, then 300 replacement rows and final reopen per fixture |
| P2MB66, 67 | Data through a live reader, blocked and subsequent migration results, foreign database preservation and original-key reopen |
| P2MB70, 72, 74 | Replaced-handle diagnostic, exact 16-byte SQLite header, low-space fallback rows, search, progress and staging absence |

Fault injection here is a test input to the unchanged implementation. The separate fault build edits a disposable copy. Its 20 cases and 22 instrumented sites never contribute to the original-source profile.

## Five shared summaries

- NI-036 compares the initial view and 300 edits per seed across five seeds against directly read messages and read states.
- NI-040 checks shadow decisions in order, hook failures, participating rules and both snapshot operands.
- NI-041 compares index decisions and Swift and Lean snapshots, including operation counts on the large fixtures. These counts establish no performance result.
- NI-044 replays 120 seeded counter sessions with 4,588 observations against a Rust server model.
- NI-046 checks each trusted row and primitive result. Rust reconstructs thread tag masks and custom initialization from fixture inputs and compares snapshot operands. Swift supplies fixture descriptions, generated operations and database observations. The Swift and Lean comparisons are checks of two existing paths. They provide no evidence for a future replacement.

## Direct API outputs

NI-030 checks the direct chat-state equality operator on both fixtures alongside original fields, decoded fields and encoded JSON. The [two operator controls](adapter-operator-controls.csv) flip this result separately from the changed message ID. The [separate classification](boolean-classification.csv) records 188 direct boolean API or operator steps, 33 retained projections, three expanded projections and 59 former Swift verdicts. File presence, returned key classifications, API equality and key mismatch results, callback events, wait outcomes and enum tags are observations. Rust decides whether they match expectations. For example, NI-017 preserves each wait result, NI-048 checks that the remaining count is strictly between 0 and 2,000, and NI-112 requires a nonempty runtime description. The [earlier controls](boolean-controls.csv) and [nested controls](nested-controls.csv) overlap by test. Their counts are separate.

## Verification boundaries

The [API profiles](api-profiles.csv) were identical in both runs. They show 1,098 declaration counters and 29 body or accessor counters. Five empty hooks use observable invariants separately. The isolated run left 1,115 lines, 266 functions and 816 regions uncovered. Branches remain unmeasured.

The seed verification recorded 15,000 sequences, 141,703 steps and 768 process reopens. Its 90 altered results were rejected. Five recovery cases and 50 altered recovery observations were checked separately. Four concurrent groups of three P2MB44 schedules passed. All eight concurrent PN02 and media-fetch pairs passed. The earlier SQLite assertion remains unexplained.

The [execution record](adapter-execution.txt) contains source and probe hashes, suite results and strict gate output. The isolated run matched all 6,636 request trace hashes. Its 6,635 complete normalized comparison files matched their previous digests. P1M07 had no reply. The [diagnostic table](adapter-execution.csv) labels every row with the failed suite status. No results are merged between executions. The raw observations include temporary paths, process-specific values and nondeterministic storage bytes. Raw hashes identify this execution. Rust compares related observations within each store.

The [failed executions](adapter-failures.md) include the unresolved SQLite assertion, the overloaded run and controls that timed out before injection. No check received credit from those runs. The broader [gap register](../resources/outcome_gaps.csv) remains open, including unknown adapter paths outside the inspected groups, configuration and public API partitions, the known migration defect and candidate parity. The source scan is a lower bound. There is no claim of complete behavior coverage.

## Reproduction

From PostboxRust, run `CARGO_NET_OFFLINE=true python3 -B scripts/behavior_run.py`. It prints the isolated evidence directory, builds the probe and checks the registered groups as part of the suite. The command returns a failure when any suite fails or the strict obligations remain open. For the recorded run, SwiftPM used an SSD scratch copy of the same adapters with local dependencies resolved to the checkout. Cargo ran the seeded suite separately on four threads. The isolated conformance run began after both the seed workload and the disposable fault build finished. With RUN set to that directory, check the recorded results and deliberate evidence corruption as follows.

```sh
export CARGO_NET_OFFLINE=true
export POSTBOX_SWIFT="$RUN/swift/debug/PostboxProbe"
export CARGO_TARGET_DIR="$RUN/rust"
python3 -B scripts/verify_groups.py "$RUN/groups" "$RUN"
python3 -B scripts/test_verify_groups.py "$RUN/groups" "$RUN"
python3 -B scripts/check_chat_operator.py "$RUN/operator-extra"
python3 -B scripts/verify_nested.py "$RUN/nested" --run
python3 -B scripts/test_verify_nested.py "$RUN/nested"
python3 -B scripts/verify_booleans.py "$RUN/boolean" --run
python3 -B scripts/test_verify_booleans.py "$RUN/boolean"
python3 -B scripts/verify_behavior.py "$RUN" --strict
```

For a failed suite, run `python3 -B scripts/audit_group_failures.py "$RUN/groups" "$RUN"`. It checks the logged test IDs, every trace hash and complete successful comparison against the earlier baseline, then links each targeted intervention to the observed raw field. It always exits unsuccessfully. The successful-suite tampering test requires a clean suite and has no passing credit here.
