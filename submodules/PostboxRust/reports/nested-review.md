# Nested Postbox observations

The counts in this review refer to the first eight conversions. The [newer 118-group audit](adapter-review.md) records both full-suite failures and supersedes earlier suite totals.

Rust now decides the eight requested cases using output from the unmodified Swift Debug implementation. All nine focused contracts, including P2MB44, match their previous normalized trace hashes. The [execution table](nested-execution.csv) records the raw reply, compared reply and trace digests. The full conformance run passed 6,637 tests, 213 guards and four unchanged regressions. All 6,636 trace files and 6,636 normalized reply files matched the earlier recorded SHA-256 digests.

| Case | Rust checks | Rejected changes |
| --- | --- | ---: |
| P2A44 | Three IVs, seven offsets, all 5,000 bytes, six pieces and a decrypted window per IV | 6 |
| P2MB75 | Both copies of the original malformed bytes, denied reader, owner data and final state | 5 |
| P2MB76 | Error classification, missing and unreadable probes, previous key, corruption, busy and post-commit results, database contents | 11 |
| P2MB77 | Live, copied, WAL-only and closed stores at both WAL thresholds, file preservation and recovered rows | 8 |
| P2MB79 | Torn page, fallback to WAL, wrong key, missing WAL and 3,000 rows | 6 |
| P2MB80 | Main and first-page probes, WAL and database bytes, damaged state, migration and 1,900 rows | 11 |
| P2MB83 | First progress callback, 92-byte header with zero bytes at offsets 72–91, states and recovered data | 5 |
| P2MB84 | Both extension modes, exact file preservation, row data, search and plaintext state | 5 |
| P2MB44 | Oldest file survives release during the scan | 1 |

The [58 controls](nested-controls.csv) each changed a single live observation or a byte in an isolated snapshot. Rust rejected each one. The verifier also rejected ten incomplete or changed evidence sets. Separate [boolean controls](boolean-controls.csv) include a failed P2A44 apply call and a missing P2MB44 cancellation message. The two control lists overlap by test and measure different mutations.

## Independent expectations

The [Rust keystream check](../tests/domains/phase2_media_a.rs) constructs the original deterministic data and computes the expected output independently for the fixture key and three IVs. The Swift adapter returns API results and bytes. As a separate interoperability check, the local OpenSSL command-line implementation supplied the block outputs for all 939 synthetic counter blocks. All three whole outputs, offset samples, concatenated pieces and decrypted windows agreed. These fixtures test compatibility for the supplied inputs only.

The [storage assertions](../tests/domains/phase2_media_storage_b.rs) compare the 300 generated row payloads and require the original search match where an intact populated store was expected. The larger WAL fixtures retain their row-count contracts. Rust inspects actual same-store snapshots at recorded stages. Paths point to disposable files inside the fixture. The raw receipt digest covers the filenames and returned observations. Byte equality is checked while the snapshots exist, so reproducing that check requires live execution. The locked probe retains the original two-second bound.

## Cleanup investigation

[SqliteValueBox.swift](../../Postbox/Sources/SqliteValueBox.swift#L26) asserts that the database transaction operation succeeded. The earlier assertion at line 40 did not identify which operation failed. Both [storage objects](../../Postbox/Sources/StorageBox/StorageBox.swift#L1058) initialize asynchronously on the same serial queue. [The scan](../../Postbox/Sources/TimeBasedCleanup.swift#L404) uses a separate queue and logs completion after disposing of its temporary database. A finished scan alone cannot establish that storage initialization finished.

The [Rust schedule tests](../tests/cleanup_schedule.rs) select three real orderings. One waits for both total-size callbacks before scanning. The others hold the primary or cache open at its pre-open log event, release cleanup after scan reset, and resume the open only after cancellation. Both delayed runs drain the queues before teardown and require two zero sizes. Rust checks the order of the two opens, scan ID, cancellation, surviving oldest file and all three initialization commits. Each probe runs with strict transaction failures and the original 35-second deadline. No retry or arbitrary delay drives the schedules.

All three schedules passed in the focused run. Four concurrent groups passed all 12 checks alongside conformance, and a second 12 passed after conformance. The groups took 31.09–31.71 seconds under load and 6.41–6.53 seconds after conformance. These are diagnostic durations, with no benchmark claim. The original failure remains unexplained. The schedules demonstrate that scan completion can precede either database open. They do not recreate removal of a live database or establish a production defect. [Calibration failures](nested-failures.md) are separate.

## Remaining decisions

The [follow-up review](adapter-review.md) covers all 118 groups originally outstanding in the [inventory](nested-inventory.md). The original scope was 86 mixed replies, 27 nested groups and five internal summaries.

## Reproduce offline

Use the directory printed by `python3 -B scripts/behavior_run.py` as RUN. That command runs the full baseline and exits unsuccessfully while the broader strict obligations remain open. From PostboxRust, use fresh output directories for each linked run.

```sh
export CARGO_NET_OFFLINE=true
export POSTBOX_SWIFT="$RUN/swift/debug/PostboxProbe"
export CARGO_TARGET_DIR="$RUN/rust"
python3 -B scripts/verify_nested.py "$RUN/nested" --run
python3 -B scripts/verify_nested.py "$RUN/nested"
python3 -B scripts/test_verify_nested.py "$RUN/nested"
python3 -B scripts/check_cleanup_load.py "$RUN/cleanup-load"
python3 -B scripts/verify_booleans.py "$RUN/boolean" --run
python3 -B scripts/test_verify_booleans.py "$RUN/boolean"
```
