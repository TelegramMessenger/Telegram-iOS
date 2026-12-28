# Who determines the expected result?

The [original index](../resources/boolean-baseline.csv) contains 283 steps in 120 tests, including 98 single-boolean replies. It selects nonempty top-level boolean reads with no events. This review covers those exact test, case and step triples on the unmodified Swift Debug implementation. The [classification](boolean-classification.csv) records each rationale, the observed raw reply digest, normalization and any negative control. The [contract file](../resources/boolean-contracts.csv) pins the review by case.

| Original role | Steps | Boolean values | After review |
| --- | ---: | ---: | --- |
| Boolean API or operator | 188 | 641 | Rust checks the API values directly |
| Presence, callback or completion observation | 36 | 78 | 33 steps kept, three return additional raw data |
| Swift evaluated the expected outcome | 59 | 209 | All 59 now give Rust the operands |
| Total | 283 | 928 | 62 changed steps across 58 tests |

The role labels describe what the fixture measures. For example, equality between two Postbox values exercises the actual equality operator. Comparing the result of a decode with the original array in the adapter would instead decide whether the test passed. The presence group includes observations made with boolean APIs. OPEN03 (four steps), E02 and P2A16/17/18/32 use direct file-existence results, with an additional stream result in E02. P2MB18 and P2MB55 were labeled as direct FileManager calls. Counting those nine presence steps by return type gives 197 direct boolean steps and 24 other presence or lifecycle steps among the 221 retained replies. Those 24 include 16 invalid initializer pairs, two optional database opens, optional keys, four message-presence flags, filter results, disposal, queue drain and removal callbacks. Some replies combine several observations.

No aggregate Swift verdict remains in the reviewed 59 steps. This finding is limited to those earlier boolean-only replies. Of the 62 changed steps, 12 still normalize to boolean-only values **in Rust** after inspecting the underlying data. This explains why the [current normalized index](boolean-reads.csv) has 233 entries across 74 tests, including 91 single booleans, even though only 221 reviewed Swift responses remain boolean-only. The [trace changes](boolean-trace-changes.csv) record the previous and final hashes of 49 changed tests. The [normalized reply hashes](boolean-reply-changes.csv) changed for exactly the same 49 tests. All 6,587 other reply files matched their earlier hashes. Nine more tests retained their normalized expectations with stronger checks on the incoming data.

## What changed

- A02 now checks all three chunks including every byte of the 3 MiB middle chunk. Nine A03 steps compare intact decodes and require absent damaged decodes. The Swift fixture still constructs the wire inputs.
- Storage startup returns typed outcomes and ordered diagnostics. Rust checks both busy results around the production retry and the single corruption result, the unavailable probe, recovery and warning conditions. WAL-PATH checks the probe state, allowed primary errors and absent keyed results. P4API03 checks the exact failure code and text. E03 exposes relative file placement and device and inode identity.
- P2MB73 checks the 300 row payloads and search result. P2MB78 checks individual probe states, codes and elapsed times. P2MB81 compares database and WAL snapshots byte for byte in Rust. The checks use synthetic stores. These cases supply no new evidence for the populated v18 migration defect.
- Media checks include callback paths, file content, error names and codes, lease state, touch times and cancellation. P2MB44 waits for both storage queues to report size before starting cleanup and uses a scan reset event for synchronization. The original deadline still applies.
- P2C-MCI-05 checks the counter sequence, P2D62 compares hash pairs, and P1CTX-07 checks the stale row and cleanup result. Each changed observation has a [specific wrong output](boolean-controls.csv).

## Verification and limits

The focused run passed all 120 tests. A proxy changed one live reply at a time. Rust rejected all 62 wrong outputs. Each control required a mutation marker and the selected Rust test to fail, with no probe crash or timeout accepted. The focused evidence verifier also rejected 11 damaged copies covering stale scope, ignored and failed tests, missing and duplicated evidence, unverified controls, changed input, changed output, boolean substitution and wrong identity. It checks normalized comparisons and raw reply shape. The executable Rust assertions check the raw values, so rerun the probe to reproduce them. Temp paths, file identities and times can change raw digests.

Eight simultaneous P2MB44 instances and eight P1M07 instances passed in separate load checks. [Calibration failures](boolean-failures.md) remain separate from the final run. Each helper completed its assigned subset. The additional reviews cover [array records](boolean-array-record.csv), [media](boolean-p2mediaa.csv) and [storage](boolean-p2mediab.csv).

The [nested review](nested-review.md) and [adapter review](adapter-review.md) cover 126 additional groups. The broader ADAPTER-ORACLES obligation remains open for paths outside those selections.

## Reproduce

From PostboxRust, use the evidence directory printed by `python3 -B scripts/behavior_run.py`. That full command reports unresolved obligations and exits unsuccessfully while they are open. Supply the directory as RUN below. Use a fresh focused output directory for each run.

```sh
export CARGO_NET_OFFLINE=true
export POSTBOX_SWIFT="$RUN/swift/debug/PostboxProbe"
export CARGO_TARGET_DIR="$RUN/rust"
python3 -B scripts/verify_booleans.py "$RUN/boolean" --run
python3 -B scripts/verify_booleans.py "$RUN/boolean"
python3 -B scripts/test_verify_booleans.py "$RUN/boolean"
python3 -B scripts/audit_boolean_reads.py "$RUN"
```
