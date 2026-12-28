# Postbox behavior review

Scope is the unmodified Postbox source on branch `loom-macos-pin` at `3c1574a8b61b3bdbf023c4633292e8b2f4daa09a`, with synthetic stores on macOS arm64. Swift Debug is the only implementation under test. No replacement was supplied. Release behavior and cross-backend storage exchange are unknown.

## Current adapter review

The [fresh traced run](phase-review.md) passed the full conformance suite. The [previous two runs](adapter-review.md) each failed one test. The execution totals, comparison digests and scope hashes below identify the earlier passing baseline. The earlier failures remain unexplained.

## Previous baseline execution

All 6,637 Rust conformance tests passed exactly once in the scheduled run, including the comparator self-test. The 6,636 Swift-backed traces matched their frozen hashes across 30,745 steps and 6,704 store sequences. All 213 guard tests ran explicitly and passed. All four unchanged regressions passed. The [failed earlier run](behavior-failures.txt) has no credit in these counts.

The [domain ledger](behavior-domains.csv) aggregates trace results. [Per-test receipts](comparisons.csv) identify the normalized replies by SHA-256. The [focused evidence](focus.json) contains inputs, expected values and returned replies for the eight additions, five strengthened hook tests and five media tests. Reproduce with `python3 -B scripts/behavior_run.py` from PostboxRust. Strict verification is expected to reject the open obligations described below.

The [boolean review](boolean-review.md) links all 283 original replies to their source of truth. Rust rejected 62 individually altered observations across 58 tests. The [nested review](nested-review.md) verifies the first eight groups. The [adapter review](adapter-review.md) records one rejected mutation for each of the other 118. These mutation checks predate the traced run.

The [execution log](behavior-execution.txt) records 9,252 Swift process batches and 213 guard processes. Rust compared 30,742 normalized replies, including three expected protocol errors. Three additional steps interrupted their processes intentionally. Of the replies, 1,072 had nonempty protocol event arrays and 29,670 had empty arrays. Some operations return callback samples in reads. Empty event arrays alone cannot establish silence on every subscription.

The 1,127 fresh API profile links include 1,098 declaration counters and 29 body or accessor counters. Seven ambiguous case identifiers required isolated attribution runs. All five no-op links have distinct invariant tests. The scoped verifier accepted the traces and rejected overall sign-off for the ten [open groups](../resources/outcome_gaps.csv). These groups have unknown internal cardinality.

[Raw coverage](progress.md) counted 53,080 lines from conformance and 610 more from guards, or 53,690 of 54,802 mapped lines. The 1,112 misses include 1,079 fingerprint-checked skips and 33 other lines. All 180 skip records remain in the raw denominator. The other 33 include 22 fault sites, four reverse-index lines and seven media migration lines. Compared with the preceding run, MediaBox lines 2032 and 2595–2596 ran, while MediaBoxEncryptionMigration lines 483–484, 487–488 and 500–502 missed. Those narrower timing windows remain open. No generated sequence, simulated damage or modified-source execution contributes to these counters. The strict gate also rejects 266 missed functions, 814 missed regions and absent branch counters.

## What each denominator means

- [Frozen scope](../resources/behavior-scope.json) binds the 244 Swift sources across 15 domains, the manifest and fixture, Swift reference tests, Rust assertions and trace catalog. [Reference review](../resources/references.csv) links 652 Swift declarations to Rust cases. It does not establish XCTest execution or benchmark results.
- [API outcomes](../resources/api-outcomes.csv) enumerates 1,132 executable declarations by file, start, end and symbol. For each, join the file, line and symbol to [reviewed observations](../resources/api_evidence.csv). The assertion case joins [Rust sources and expectations](../resources/behaviors.csv), [inputs and expected reply checksums](../resources/corpus.csv) and the comparison ledger. The optional guard names the additional Debug-only requirement. Numeric columns locate explicit return, absence, error, decision, mutation, storage and delivery syntax for review. Those columns are search aids. They can include nested closures or locals and miss implicit behavior. No count of source tokens represents a count of proven outcomes.
- [Source counters](api-profiles.csv) test whether each named case reached its declaration or body. Multiple APIs can share a case. Only the fixture and the specific Rust comparison determine the scope of each assertion. The five empty hooks have state, silence, and restart contracts without execution credit. The 946 declaration-only entries remain separate.
- In [conformance.rs](../tests/conformance.rs), successful complete reply comparisons export the actual normalized values. The verifier checks these against the checksum-pinned Rust expectations in order, preserving types, missing values, multiplicity and event silence. A deliberate process interruption emits no reply and instead requires exit 77 or 78. Some probes normalize observations, including cache bytes, query ordering and Swift-only diagnostics. The ledger describes the exposed protocol, not every internal value.
- [Raw reachability](reachability.csv), [reviewed skips](../resources/skips.tsv), [unmapped files](../resources/no-counters.csv) and [open obligations](../resources/outcome_gaps.csv) remain outside the passed-behavior totals. The adjusted line report changes only the descriptive denominator. All missed lines and missing branch counters still block strict verification.

See the [extended verification](extended-review.md) and [process recovery tests](page-crash.md) for separate evidence beyond this trace count.

## Targeted distinctions

The two [warm-reader schedules](../tests/domains/process_media.rs) use two real Swift processes and a third reopen. The writer cannot start until the reader has returned its negative lookup. The reader cannot resume until writer termination. The lookup schedule rejects a missing foreign record. Both schedules reject a missing callback, a stale media record following deletion, a missing replacement and a stale reopened label. All nine controls change copies of successful replies in Rust. They establish comparator sensitivity and do not simulate an independent backend.

P05 sends the fourth interrupt argument from Rust. Exit 78 occurs inside the real afterCommit callback. Reopening observes the replacement and its neighboring key, retry produces no event, deletion emits one survivor, and the next reopen sees the deletion. P03 and STORE-REVIEW-INTERRUPT-INSERT continue to require precommit rollback. No test here interrupts a physical page write.

[Recovery review](recovery-audit.md) records schema and storage partitions. [Fault review](fault-audit.md) identifies the 22 original source locations and the substitutions exercised only on a disposable copy. Neither injection nor diagnostic guards add portable contracts.

## Failures retained

The initial run had 6,635 passing tests and one failure. P1M07 terminated with SIGTRAP after `Phase1Media.swift:411: Fatal error: migration2 timeout`. Other disk activity was concurrent. The cause is unconfirmed. Its four timer tests, 212 guards and four regressions passed. Its trace check also caught the newly added in-place rollback case missing from that earlier run. That run cannot certify the final inventory. The [new media schedule](extended-review.md) retains the 15-second deadline and all original result checks while adding explicit observation barriers and file comparisons. Each conformance test runs once in the final schedule. Shared case IDs can require separate isolated replays solely for API profile attribution.

## Audit of the largest shared cases

These three cases carry 77 declaration links. Their comparison targets below use one-based reply steps and zero-based array offsets. The observations can be checked in [Rust storage](../tests/domains/storage.rs), [Rust coding](../tests/domains/coding.rs), [storage bindings](../TestSupport/adapter/Storage.swift) and [coding bindings](../TestSupport/adapter/Coding.swift).

| Case | Links | Actual assertion boundary |
|---|---:|---|
| D02-key | 29 | Step 1 has 93 reads. Offsets 0–80 compare the nine-by-nine input pairs for less-than, equality and prefix against Rust slices. Offsets 81–86 check increment, wrap, decrement, shortening, reversal and concatenation. Offset 87 checks the prefix, Data, sliced buffer and full buffer. Offsets 88–89 compare valid UTF-8 and a split code point. Offsets 90–92 compare independently assembled 22-byte encodings and each typed read, including native UInt16 versus big-endian Int32, UInt32 and Int64. |
| C02 | 25 | Step 1 compares a Rust-built tagged byte stream including signed 64-bit extremes, negative zero, a NaN payload, UTF-8, empty bytes and a 127-byte key. Step 2 compares 25 reads including missing-option and fallback behavior. Step 3 returns one boolean. That is the actual value of the single legacy boolean field encoded as byte 255. |
| C04 | 23 | Step 1 checks the exact object, array and dictionary wire bytes. Step 2 compares 15 values including the type hash, payload and repeated custom decode results. Steps 3–4 separate the trailing scalar, unknown types, optional values and empty collections. Steps 5–6 require raw array and key/value payloads. The single-entry dictionary fixture cannot establish iteration order for multiple entries. |

This is a targeted audit of three heavily reused links. It does not turn the remaining links or the unobserved paths within these declarations into independent outcome proofs.
