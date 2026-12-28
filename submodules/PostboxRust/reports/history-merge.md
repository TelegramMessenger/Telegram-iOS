# Higher-than-anchor history merge

[HV04](../tests/domains/history.rs#L180) exercises [MessageHistoryViewState.swift 587–588](../../Postbox/Sources/MessageHistoryViewState.swift#L581) on the unmodified Swift Debug implementation. The [previous run](reach-lifetime.md) missed both lines. This addresses the variability of these two counters. It does not diagnose a production ordering defect.

## Why both dictionary orders reach the branch

Rust inserts namespace 1 first and namespace 0 second for the same synthetic peer. Each namespace contains IDs 1 through 10. Namespace 0 has even timestamps from 100 through 118 and namespace 1 has odd timestamps from 101 through 119. The lower-bound anchor puts all entries above it. Both namespaces have more entries when the first two winners are chosen. If the scan visits namespace 1 first, namespace 0 replaces it at timestamp 100. If it visits namespace 0 first, namespace 1 replaces it at timestamp 101 on the next pass. No dictionary seed or ordering assumption selects the winner.

The [adapter](../TestSupport/adapter/History.swift) passes the requested namespaces and exposes each namespace, numeric ID and timestamp without sorting the response. The existing single-namespace format is unchanged. The Rust oracle compares the entire response and checks uniqueness of the namespace and numeric ID pairs. All three windows require an absent earlier cursor, no holes or loading flags and no events.

| Limit | Expected visible timestamps in order | Later cursor as [namespace, ID, timestamp] |
| --- | --- | --- |
| 7 | 100 through 106 | [1, 4, 107] |
| 8 | 100 through 107 | [0, 5, 108] |
| 20 | 100 through 119 | absent |

## Isolated evidence

All [12 distinct Swift processes](history-merge.csv) passed the exact Rust test. All 48 raw replies matched the Rust expectations without normalization. Each process wrote an isolated profile. The two line counters were equal in every process and ranged from 17 to 19. Different replacement counts therefore produced the same exact ordered results.

After its real comparison, the Rust test swaps positions 2 and 3 in the seven-entry reply and requires a comparison error at HV04 step 2. A separate disposable proxy also swapped [0, 2, 102] and [1, 2, 103] before delivery to Rust. The ordinary comparison failed at HV04 step 2 with Cargo exit 101, zero passed and one failed. This expected negative run contributes no coverage.

## Reproduction

From PostboxRust, set POSTBOX_SWIFT to an isolated debug probe built with testing and Swift coverage enabled, and CARGO_TARGET_DIR to the offline Rust target. Use a new evidence directory. The Rust test has no platform-specific dependency. The profile collector uses the local Xcode LLVM tools.

```sh
python3 -B scripts/check_history_merge.py "$EVIDENCE"
cargo test --offline --locked --test conformance -- --exact history::history_interleaves_namespaces_above_anchor_without_duplicates
```

| Input | SHA-256 |
| --- | --- |
| Swift probe | 1cfc057c0899031bfd7d8669ffb63b558780d0a913328ce59717d77d4817e90f |
| Scope | 73e023b6931b31ed4e02bb17d97a85d9196aee5e9ac78790a9de704ca4a5c2c4 |
| Unchanged skip ledger | bc06b923be999c0103423c80425e091de91e4dfe8853eead458bf7d38a7fccbc |

## Fresh full schedule

The separate offline run of `python3 -B scripts/parallel.py` passed all 6,643 conformance tests exactly once. The 213 diagnostic guards and four unchanged regressions passed separately. All 6,641 previous request and normalized reply hashes were unchanged. HV04 added one trace and four replies. The full verifier checked 9,258 Swift batches, 213 guards and 30,751 replies across 6,642 traces. The full run's HV04 process (PID 83158) independently hit both lines 19 times.

The [merged measure](progress.md) gained exactly lines 587 and 588, from 53,688 to 53,690 of 54,802 mapped Swift lines. No other line changed status. All 1,077 skips are unchanged. The strict gate still exits 1 with 1,112 missed lines, 266 missed functions, 814 missed regions and unmeasured branches. Prior [unexplained failures](adapter-failures.md) remain separate.
