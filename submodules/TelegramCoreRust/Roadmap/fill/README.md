# Sparse history, abort profiles and linked verification

This report covers the same 4,420 linked IDs as the [earlier measurement](../current-results.md) at `3c1574a8b6`. The [input pins](freeze.json) reconstruct its input digest by substituting the three prior file hashes. Every other test input, the local TelegramCore manifest, 1,593 tracked source files and generated Swift source are checked before execution. The earlier standalone, simulator and stress runs remain separate. No replacement backend was tested.

## Fresh result

**Behavioral sign-off remains blocked.** The [execution ledger](record/evidence.csv) contains 4,417 passes and three failures across exactly 4,420 discovered IDs. The [strict check](verify.py) reconciles all IDs and profile counts, then exits nonzero on these failures. The [measurement](record/measurement.json) preserves the failed assertions, partial observations, timers, phase exits, fatal diagnostics, file sizes, digests and counters. The original failed sparse wait and original empty profiles remain in the [earlier receipt](../current/measurement.json).

| Phase | Passed | Failed | Raw profiles | Empty |
|---|---:|---:|---:|---:|
| Five-thread ordinary | 4,387 | 3 | 5,180 | 0 |
| Serial traps | 29 | 0 | 322 | 0 |
| Real idle deadline, 1,220.49 seconds | 1 | 0 | 1 | 0 |
| Full measurement | 4,417 | 3 | 5,503 | 0 |

The full sparse test passed. Its first callback took 11.24 ms from submission and its second arrived 2.19 ms into the post-release completion wait. Both callbacks ran once. Each of the two fatal profiles was 11,665,408 bytes and had one hit on each target line. A separate four-process diagnostic reproduced these results. All 33 existing Python checks and seven verifier tests passed.

The [combined line report](record/linked-lines.csv) recorded 201,495 hits on 203,567 instrumented lines, 2,072 missed lines and nine omitted files. These counters include failed processes and crashes. The measurement records 33 untrusted counter entries. This is diagnostic line coverage only.

Three independent failures remain in the five-thread run.

- The call-confirmation test exceeded its 20-second terminal wait. See the separate reproducer below.
- `r7_folders::foreign_entry_in_the_folder_log_is_dropped_before_the_pull` passed the legacy input. For the core input the [25-second wait](../../SwiftTests/TelegramCoreRustTests/LinkedR7Folders.swift#L9) failed its combined predicate for a dialog-filter pull and removal of the foreign entry. Its returned response did not pass XCTest. The predicate does not identify which condition was missing.
- `secret_out_lifecycle::creating_a_secret_chat_sends_the_public_value_of_the_stored_secret` failed the [exact request check](../../tests/linked/secret_out_lifecycle.rs#L238). The observed request used a 255-byte field where the Rust expectation used 256. The original assertion, byte counts and original trace and measurement digests are preserved. The follow-up removed the synthetic secret and raw request material from this report. No conclusion about which representation is intended is inferred from the mismatch.

## Two completions

The [history scheduler](../../../TelegramCore/SyncCore/SyncCore/History/Step.lean#L157) pauses a completed entry for 20 seconds after both a definite failure and a successful commit. A sparse want cannot bypass that pause. The [host](../../../TelegramCore/Sources/State/Core/SyncCoreHost.swift#L2119) installs the timer before the list reports the first completion. The fixture previously polled an unsynchronized counter on a different queue. Its second 20-second predicate wait included the real pause, request, commit and next polling turn.

[Five simultaneous diagnostics per schedule](record/focused.json) used the original responses and immediate retry. Durations are elapsed monotonic times for those processes. The original failed run had no timestamped events, so its exact callback order remains unknown.

| Schedule | First completion | Second completion | Result |
|---|---|---|---|
| Poll both counters with synchronized reads | 0.71–64.49 ms from submission | 18.85–19.02 seconds from starting its wait | 4 passed, 1 timeout. In process 2 the callback arrived at 19.018 seconds and the failed waiter returned at 23.131 seconds. |
| Signal on the first callback, poll the second | 2.00–4.98 ms from submission | 20.006–20.019 seconds from starting its wait | All five second waits timed out. All five callbacks arrived. |
| Gate the second reply until the observed pause expires and the second request is present | 0.59–19.01 ms from submission | 0.99–11.62 ms after entering the callback wait | 15 of 15 passed in three rounds of five concurrent processes. |

The [Rust case](../../tests/linked/z4_sparse.rs#L395) still submits the retry on the same list and entry immediately after inspecting the first result. It checks the exact positions request, both complete search packets, two unchanged placeholders after the error, one 20,000 ms timer, no premature completion, removal of that timer, no callback until release, empty final state and both final callback counts. Each completion still has a 20-second deadline. The [observer](../../SwiftTests/TelegramCoreRustTests/LinkedZ4Sparse.swift#L192) waits separately for the production timer to disappear, bounded by the scheduled interval plus a 20-second watchdog. No sleep, clock override, retry or reset drives this result. The measured second submission to callback took 21.05–21.19 seconds including the hold. The [timing check](verify.py) independently enforces the interval, matching token, callback order, per-wait budgets and combined 40-second bound.

An intermediate probe counted all timers after an ungated reply. Eight of 15 runs observed a new timer after the successful commit. The final gate prevents that second timer from starting during the checkpoint and retains the zero-timer assertion. The [prior probe](prior/focused.json), [assertion differences and stopped run](prior/issues.json) and [original failure](../current/evidence.csv) remain distinct. The stopped run contributed no profiles or passes to this measurement.

The [negative controls](record/controls.json) replay only the recorded observation against the Rust assertions. The unchanged observation must pass. Each of 15 isolated changes must fail at a Rust equality assertion. These are simulated faults, separate from reference execution.

## Two empty profiles

The album and forward cases each intentionally abort on an unindexed expired file reference. Both use the normal exchange interface. The exit-time writer left empty files after the abort. The [launcher](../../linked.py) now also selects continuous recording for the macOS `linked-laste_crash` suite. It preserves the original fatal-output handling. Each process records an atomic index entry identifying its method, reply, exit, response presence and fatal diagnostic for this suite.

The [profile checker](check_profiles.py) requires a bijection of raw profiles to completed exchanges, rejects empty files and verifies both invalid-reference controls separately. For each abort it merges the individual raw file and checks exactly one hit on each of `PendingMessageManager.swift` lines 1561 and 1562. The [streaming merge](stream.py) only reads closed files, uses LLVM failure mode `any`, and reconciles every raw filename before export. No empty file is discarded. The supplemental four processes are outside the full-run totals. See [root cause](../profile-investigation.md).

## Independent call failure

The unchanged `calls_confirming::a_call_that_cannot_be_confirmed_is_abandoned` failed during the full measurement. [Five concurrent exact runs](prior/calls.json) produced three passes, one 20-second signal timeout and one [reversed state trace](prior/calls-3.jsonl). For call 640, the third state was already dropping with reason hung up. The fourth then reported requesting with ringing enabled. All six confirmation RPCs and four discards were present. The [Rust assertion](../../tests/linked/calls_confirming.rs#L407) requires requesting at index two and remains unchanged.

The [manager](../../../TelegramCore/Sources/State/CallSessionManager.swift#L1451) owns a private queue. Its [accept handler](../../../TelegramCore/Sources/State/CallSessionManager.swift#L1122) starts confirmation with delivery on the main queue and then publishes through `contextUpdated`. The reply callback can call `drop` on the context directly. This permits competing publications. The [observer](../../SwiftTests/TelegramCoreRustTests/LinkedCallsRinging.swift#L413) stores states atomically after conversion. The observation demonstrates ordering visible to a subscriber. It does not establish which publication began first or which individual watch or request timed out. No production changes, relaxed ordering or replacement passes were applied.

## Reproduction

From TelegramCoreRust on SnapBackSSD, use the [existing offline SwiftPM build command](../current-verification.md#reproduce) with a fresh absolute scratch directory `r` and the local dependencies already installed. Then run the following. The linked command finishes export before returning nonzero on test failures. Continue to collect the failed run. Use a new destination for collection to keep the archived record intact.

```sh
export CARGO_TARGET_DIR="$r/cargo"
cargo test --locked --offline --features linked --test linked --no-run
python3 -B Roadmap/fill/freeze.py
python3 -B Roadmap/fill/focus.py "$r"
python3 -B Roadmap/fill/stream.py "$r"
PYTHONPATH=Roadmap/fill python3 -B -c 'import sys; from verify import *; root=Path(sys.argv[1]); collect(root,root/"receipt"); check(root/"receipt")' "$r"
python3 -B Roadmap/fill/verify.py
python3 -B Roadmap/fill/test_verifier.py
python3 -B -m unittest discover
```

For the independent five-process call reproducer use `PYTHONPATH=Roadmap/fill python3 -B -c 'import sys; from calls import *; print(run(Path(sys.argv[1])))' "$r"`. The observed failures are nondeterministic. Raw timing and separate process exits identify the schedules. Keep each result even if a subsequent invocation passes.

The [sparse review](../sparse-audit.md) and [channel review](../channel-audit.md) list additional unverified behaviors. A line hit, test name or passing replay cannot establish complete behavioral coverage.
