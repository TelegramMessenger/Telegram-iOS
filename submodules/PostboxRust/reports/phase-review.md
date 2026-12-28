# Postbox wait investigation

December 28, 2026. Swift Debug on macOS arm64, production revision `3c1574a8b61b3bdbf023c4633292e8b2f4daa09a`. Both schedules used isolated synthetic storage and the same instrumented probe. The only changes in the probe are opt-in stderr timing, shared fixture helpers and equivalent input selection. The three adapter files together shrank from 3,792 to 3,788 lines. No Rust expectation, transaction boundary, deadline, queue policy or production source changed.

## What the waits measure

- [P1M07](../TestSupport/adapter/Phase1Media.swift#L344) submits each asynchronous migration with a separate zero-count semaphore. Its 15-second deadline starts when the call returns. The completion closure stores the result before signaling. The first inline callback invalidates the resource among 1,000 linked representations. It defers one group and encrypts none. Only after the first successful wait does the second fixture submit the migration with 120 aliases. In the second inline callback, creating the directory at staging index 63 must succeed before returning. Rust still requires the original payload, the two callback names in order, one encrypted group, exactly alias 63 missing, link count 120, successful blocker removal, no staging residue and the decrypted payload, alongside both rename checks.
- [Production migration](../../Postbox/Sources/MediaBoxEncryptionMigration.swift#L321) uses a background queue with throttled disk I/O. Its [commit path](../../Postbox/Sources/MediaBoxEncryptionMigration.swift#L471) calls the fixture before the synchronous data queue section and alias replacements. The post-callback interval also includes the rest of the scan and completion work. This measurement cannot isolate any single filesystem operation.
- [P2C-PITR-06](../tests/domains/phase2_index_counters_c.rs#L2135) runs 45 process batches with 44 restart rows. Step 69 is the 35th batch, removeIn on threadOwn, subset indices 0 through 15. There are 28 inclusive intervals over 1 through 7 and one reversed interval per subset. These 464 cases fit in **one** transaction under the 500-case limit. The [Rust oracle](../tests/domains/phase2_index_counters_c.rs#L940) checks 464 build/apply pairs and expects 928 observations with no discrepancies. The verifier separately checks the raw operation order.
- [The transaction waiter](../TestSupport/adapter/Phase2IndexCountersC.swift#L259) starts a 30-second deadline immediately after subscription returns. [Postbox](../../Postbox/Sources/Postbox.swift#L4992) executes the transaction closure and returns from the internal transaction before delivering the result. The subscriber stores it and signals. The wait is for that signal, independent of signal-stream completion, disposal and the later fixture teardown. Result callback exit can race the waiting thread after signaling. The verifier does not impose an order between these two events or require wait entry before callback entry. The existing 90-second process guards remain in place.

## Independent executions

The [focused schedule](phase-focused.csv) passed both exact tests serially in 90.78 seconds. Both request hashes and all 90 normalized replies matched the frozen baseline. The second migration waited 155.829 ms, including 0.132 ms inside the staging callback and 153.225 ms between callback exit and the pre-signal marker. Step 69 waited 1,789.824 ms, including 1,763.962 ms in the transaction body and 25.758 ms between body exit and result callback entry.

The [fresh full schedule](phase-full.csv) passed 6,637 tests exactly once. The serial disk group passed 2, the general group passed 6,631 and the timer group passed 4. All 213 explicitly selected diagnostic guards and 4 unchanged regressions passed. P2MB44 passed its normal Rust comparison. No focused result filled a gap in the full run.

| Wait in milliseconds | Focused | Full | Deadline |
| --- | ---: | ---: | ---: |
| Migration 1 | 19.619 | 19.338 | 15,000 |
| Migration 2 | 155.829 | 149.358 | 15,000 |
| Step 69 | 1,789.824 | 6,109.784 | 30,000 |

In the full run the second migration callback took 0.170 ms. Completion publication followed 142.283 ms after callback exit. Step 69 entered its transaction body 0.182 ms after the subscription marker, spent 6,075.744 ms in the body and delivered the result 33.833 ms after body exit. Almost all of the observed difference between the two step 69 waits occurred inside the body. This is a comparison of two executions, insufficient to assign causality to load.

All 6,636 request hashes and [normalized comparison hashes](comparisons.csv) matched. Across 30,745 steps there were 30,742 replies, including three expected errors, 1,072 eventful replies and 29,670 silent replies. Three interruption steps have no response. There were 2,546 restart operations. The verifier checked 9,252 Swift batches plus 213 guard processes. All 1,127 [API counters](api-profiles.csv) matched the existing table. Five empty hooks still have invariant checks only.

The [strict line gate](progress.md) exited 1. Conformance alone reached 53,078 lines. With diagnostics the result was 53,688 of 54,802 mapped lines. The 1,114 misses include all 1,079 reviewed skips. There were 266 missed functions, 815 missed regions and no branch counters. Passing this conformance schedule does not establish complete behavioral coverage or Rust candidate parity.

## Earlier failures and limits

The two [previous conformance runs](adapter-failures.md) each failed a different deadline. Neither recorded these phase markers. Each establishes only that its semaphore wait timed out. There is no demonstrated fixture race to correct and no confirmed production defect. No retries, additional synchronization or longer waits were introduced. Timing with tracing enabled includes logging overhead. It cannot establish the cause of either previous timeout.

**P2MB44 remains unexplained.** The [earlier SQLite assertion](boolean-failures.md) at `SqliteValueBox.swift:40` occurred before the wrong-output injection. A passing cleanup test cannot explain that failure. Prior mutation, seed, page recovery and modified-copy fault runs are separate evidence.

## Reproduction

Build the offline debug probe with testing enabled and Swift profile generation and coverage mapping as in [behavior_run.py](../scripts/behavior_run.py). Set `POSTBOX_SWIFT` to that executable, `POSTBOX_BACKEND=swift`, `POSTBOX_PHASE_TRACE=1`, `CARGO_NET_OFFLINE=true` and `LLVM_PROFILE_FILE=/dev/null`. For each schedule use a separate empty run directory with a copy of `resources/behavior-scope.json` named `scope`. Point `POSTBOX_EXPORT`, `POSTBOX_OBSERVED` and `POSTBOX_RAW_REPLIES` at its empty export, observed and raw_replies subdirectories. Record stdout, stderr and exit code as conformance.log, conformance.err and conformance.status.

```sh
cargo test --locked --offline --test conformance -- --exact phase1_media::encryption_migration_handles_cross_device_rename_suspension_and_secondary_link_failure phase2_index_counters_c::pitr_one_space_primitives_are_apply --test-threads=1
python3 -B scripts/verify_phases.py focused "$FOCUSED"
```

For the full schedule, set `POSTBOX_PROFILES` to its profiles directory. Run `python3 -B scripts/parallel.py` once. Follow the guard, regression, trace, measurement and API profile commands and output names in behavior_run.py. Use `python3 -B scripts/verify_phases.py full "$FULL"` to check that schedule independently. The two CSV files preserve monotonic nanoseconds from each request's entry and the process ID. Run `python3 -B scripts/test_verify_phases.py` for the recorded positive case and five rejection tests covering a missing signal, a reversed callback, a timeout, a different process and a duplicate subscription.

| Input | SHA-256 |
| --- | --- |
| Probe | f0ed0a3f41c1ca818a4b5f1c9523c752fa02186c0151f2535ec8bbc029b0da96 |
| Scope | 16587b7b1dd52744328c7b2989c627576a65a0c9eefa2969a8c9e0ef289a4c3f |
| Corpus | d134339686586f190ab99692d9250524f8a2f1b81fe49c1933d866ea7097c590 |
