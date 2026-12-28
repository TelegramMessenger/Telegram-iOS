# Extended Swift verification

## Rust model inventory

The [model catalog](../resources/seed-models.csv) freezes the operation and expectation digest for 1,000 schedules per domain. [Rust](../tests/seeded/model.rs) interleaves four banks beginning at 65536, 131072, 196608 and 262144, with 250 seeds in each. Every seed starts a new store. The [runner](../tests/seeded.rs) sends only operations and compares every returned version, case, step, status, read and event array. The model generator can run offline without Swift via `cargo run --offline --locked --quiet --example seed_catalog`. The [verifier](../scripts/extended.py) reconstructs those same JSON lines from the receipts, checks the exact seed order, rejects duplicate operation streams within a domain and compares the digest with the frozen catalog. Observations have a separate digest.

| Domain | Independent Rust expectation |
|---|---|
| D01 | Build tagged little-endian bytes and decode a prior record, including integer extremes and Unicode. |
| D02 | Compare ordered binary and compact key maps, set-or-ignore, deletion, scan and two-direction bounded ranges. |
| D03 | Compare pre-upgrade, discarded and committed versions, progress and preference neighbors across the 12 in-place transitions. |
| D04 | Compare pending reads with the committed snapshot used by scans. |
| D05 | Materialize small sets of IDs per namespace, recompute contiguous ranges, membership, merges and splits. |
| D06 | Recompute message, regular and custom tag views after insertion, retagging, thread changes and deletion. |
| D07 | Recompute unread totals, read maxima and explicit unread marking. |
| D08 | Order chat pages from group, pin slots, timestamp and message identity. |
| D09 | Keep pending operations by local index and check merged references, edits, prefix removal, missing updates and next index. |
| D10 | Distinguish transaction-local peer reads from committed reverse associations. |
| D11 | Track each byte and hole across writes, reset, truncation, completion and out-of-range reads. |
| D12 | Keep separate peer story maps, seen positions, flags and expiration thresholds. |
| D13 | Model two ordered lists and cache maps across updates, caps, deletion and clear. |
| D14 | Compare ordered history windows, exclusions, ties and removal against the Rust map. |
| D15 | Track insertion order, saved dictionaries, equality and binary search bounds. |

The [core](../tests/seeded/core.rs), [social](../tests/seeded/social.rs) and [content](../tests/seeded/content.rs) models each exercise a subset of the domain. A step counts one protocol operation, which may contain several actions. Each persistent schedule family except D03 has 64 explicit child-process reopens. D03 separately closes and inspects stores inside its adapter. D01 and D15 model in-memory data. No diagnostic, page interruption, benchmark or candidate result contributes to the generated counts. The [partition audit](seed-partitions.md) records the additional negative and boundary witnesses separately.

## Failed attempts

The [failure records](seed-failures.json) retain the original sequences and shortest prefixes that reproduced the same failing index and error. D08 seed 65536 exposed the need to retain pin slots across group changes, D10 exposed committed reverse associations, and D14 reached the view precondition with a count of one. Their prefixes contain 7, 2 and 3 steps respectively. The models now preserve pin slots and commit timing. The generated valid view sizes start at two. The invalid request remains in the failure evidence. Prefix reduction preserves the original schedule and does not prove a globally minimal subsequence.

An intermediate run overlapped a probe relink. Thirteen children exited with signal 9 and one spawn failed with a missing executable. Those results are excluded in full. The later run used an immutable copy of the completed executable. No failed seed is retried for credit. The [failure log](behavior-failures.txt) separates those attempts from the final run.

## Media observations

P1M07 previously used delayed invalidation and polled for inode replacement. Its recorded timeout did not establish a production defect. The new fixture synchronously invalidates at the real `willCommit` callback for a group of 1,000 representations. A second callback blocks staging of alias 63 among 120 names. Rust checks both callback names, deferred and encrypted counts, unchanged bytes, the one missing alias, 120 hard links, blocker removal, an empty staging list and decrypted bytes. The original 15-second guards remain. The blocker exercises the secondary link failure. It does not establish the distinct rename failure after a successful link or invalidation between the idle check and admission.

P1M08 and P1M09 expose cancellation counts. Rust checks 0–199 stale removals and 1–500 remaining files, then stores the accepted interval in normalized receipts. P1M08 also checks the stored bytes. These ranges cannot determine an exact cancellation point. P2A39 records writer admission, wait return, release and writer completion under semaphore control. P2A40 checks the entire sorted directory listing and journal identifiers. Other adapter decisions still need review.

Run `python3 -B scripts/behavior_run.py` and retain the printed evidence directory. Run `python3 -B scripts/check_extended_controls.py <directory>` and `python3 -B scripts/audit_boolean_reads.py <directory>` to check the additional negative controls and list boolean-only replies. With POSTBOX_SWIFT and CARGO_TARGET_DIR set to that directory's probe and Cargo output, run `python3 -B scripts/check_media_load.py <new-directory>` for eight simultaneous comparisons. An exit due to remaining strict gaps is expected.

## Results on the current Debug probe

The [receipt ledger](seeded.csv) passed the model and observation checks for all 15,000 sequences, 141,703 steps and 768 explicit process reopens. Each sequence rejected a missing nonempty read in Rust. The [supplementary verifier controls](../scripts/check_extended_controls.py) rejected 90 changes to generated observations and 50 changes to recovery evidence. These are changes to recorded replies, separate from source mutations and the independent [page recovery cases](page-crash.md). The eight concurrent stress checks also passed with receipt validation. They do not increase the primary case count.

The [boolean review](boolean-review.md) classifies the original 283 steps and records 62 raw observations with deliberately incorrect controls. The [normalized reply index](boolean-reads.csv) can include booleans computed in Rust after checking raw values. The review excludes mixed and nested replies.

- The [reference mapping](../resources/references.csv) is a static cross-check. It does not run reference benchmarks. The known populated v18 migration trap remains a diagnostic. No replacement or bidirectional parity run was available.
