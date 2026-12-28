# Three linked failures at 3c1574a8b6

**Behavioral sign-off remains blocked.** The [previous failure record](../fill/README.md) remains separate. The [new source pins](snapshot.json) bind this run to the previous input digest, the same 4,420 linked IDs, the local manifest, all 1,593 tracked TelegramCore files, generated sources, and the Rust probes. The [discard schedules](discard/probe.rs) were frozen separately when the confirmation gate alone failed. No production implementation, deadlines or dependency manifests changed.

## Fresh linked execution

The [ledger](record/execution.csv) records **4,418 of 4,420 passes** across 4,388 of 4,390 ordinary tests, 29 of 29 trap tests and the 1,220.69-second idle-worker test. All three previously failing IDs passed in this run. The focused failures below still block sign-off. No prior pass was substituted for a failure.

All 5,503 full-run profiles were nonempty and reconciled by phase. Four supplemental range profiles were checked separately. One additional focused call process crashed before writing its profile. The empty file is recorded in [focused evidence](record/focused.json) and was never part of the full-run denominator. The [combined diagnostic](record/linked-lines.csv) recorded 201,484 hits and 2,083 misses among 203,567 instrumented lines. Nine files were omitted and the [measurement](record/measurement.json) flags 34 untrusted counters. Line execution does not establish behavior.

The two new full-run failures are separate from the three cases investigated here.

- [Sponsored messages](../../tests/linked/messages_ads.rs#L236) issued three fetches. The first subscriber recorded one fetched state without the expected initial blank state. The other two subscribers each recorded one cached state. The original equality failed at line 252.
- [Callback completion](../../SwiftTests/TelegramCoreRustTests/LinkedZ4EngineMisc.swift#L347) exceeded the existing 20-second `cbOk` wait in `z4_engine_misc::polls_callback_password_and_misc_edges`. XCTest rejected the exchange before Rust could record a complete observation. Neither test was changed.

## Focused results

The [81 independent executions](record/focused.json) include the ten initial schedules in three concurrent rounds, eleven additional processes in each of three contention rounds, then two discard schedules with three simultaneous instances of each in three rounds. Counts represent processes. Each process runs one Rust test, which may check several calls, implementations or packets. Failures are retained even if another process passed.

| Schedule | Passed | Outcome |
|---|---:|---|
| Unchanged six-call Rust test | 3/3 | Original assertions and deadlines |
| Immediate confirmations with subscriber events | 14/18 | Three missing dropping notifications and one process crash |
| Confirmation gated until confirming is visible | 5/6 | One missing dropping notification |
| Fresh manager for each call | 5/6 | One missing terminal notification |
| Discard held until dropping is visible | 9/9 | All ordered states, reasons, options and RPC bytes matched |
| Both reply gates | 9/9 | Same checks plus explicit release after publication four |
| Original immediate folder startup, legacy then core | 4/9 | Legacy passed all nine. Core lost the valid pull five times |
| Startup difference released after pull queued | 6/6 | One pull, no foreign entry left |
| Startup difference released after cleanup | 6/6 | One pull, no foreign entry left |
| Direct TL serialization | 3/3 | Eight boundary inputs per execution |
| Provider export then serialization | 3/3 | Four paired inputs per execution |
| Live synthetic account creation | 3/3 | Exact stored state and both complete requests |

The total is 70 passes and 11 failures. The [sensitivity record](record/controls.json) covers five unchanged replays and 19 isolated observation changes. Rust accepted the five unchanged traces and rejected all changed traces at assertions. These controls test assertion sensitivity. They do not count as linked runs or replacement-backend parity.

## Call publication

The [immediate and gated Rust schedules](call.rs) preserve the original 20-second signal deadlines. The observer records entry before conversion and the corresponding append under the buffer lock. The [event dictionary](call.md) describes the sequence, thread flag and relative timestamps. No payloads are in the event records.

- In `stress-events-1-0` and `stress-events-2-1`, the second call timed out at action 11. In `stress-events-1-4` the first call timed out at action 5. The first call in `stress-gated-3-0` timed out at action 7 despite releasing confirmation only after the third state. All four recorded the discard RPC on main and termination off main. The subscriber received requesting twice, then requesting with ringing enabled, then terminated. The fifth expected notification never arrived. Both the entry and append records lack dropping.
- In `stress-fresh-3-0`, isolated case 2 registered the confirmation request, published the confirming state and completed the accepted update. Action 5 then waited for a fourth notification after the scripted busy reply. No terminal callback reached the observer. Registration alone cannot establish reply delivery.
- `stress-events-2-2` exited through SIGSEGV in the XCTest process with no output and a zero-byte profile. No matching crash stack was available. This diagnostic failure is outside the full-run merge. Its cause is unresolved.

The [production confirmation handler](../../../TelegramCore/Sources/State/CallSessionManager.swift#L1122) starts a subscription with main-queue delivery while assigning the confirming state on the manager queue. Its callback checks that state and can call the context directly. The [drop handler](../../../TelegramCore/Sources/State/CallSessionManager.swift#L910) starts discard delivery on the private queue before publishing dropping. The reply can publish termination concurrently. The [publication method](../../../TelegramCore/Sources/State/CallSessionManager.swift#L726) reads the current context. These competing publications explain the observed schedule sensitivity. The tests prove subscriber-visible missing transitions. They do not assign a particular CPU interleaving to the crash or the busy-reply timeout. The earlier reversed-state assertion is preserved [separately](../fill/prior/calls.json).

## Folder startup

The [original ID](../../tests/linked/r7_folders.rs) uses immediate startup. The [observer](../../SwiftTests/TelegramCoreRustTests/LinkedR7Folders.swift) distinguishes log insertion, merged-view removal, first pull dispatch, and durable cleanup under the single 25-second deadline. In each failed core run the queued pull was observed, the foreign entry disappeared, the final raw log was empty, the manager was idle, and there were zero filter RPCs. The startup difference had been requested exactly once. Holding the startup reply through either independent barrier eliminated the failure in these samples. The [outbox source analysis](folder.md) identifies how the oldest item can complete without a request while the whole combined range is removed. The production path remains unchanged.

## Serialized field length

The [direct TL witness](length.rs) proves that the established request constructor preserves the supplied bytes at 253, 254, 255 and 256 bytes, with and without a leading zero. The [provider witness](provider.rs) sends synthetic 256-byte buffers through both the direct writer and the linked provider's byte import and export APIs. Direct serialization always emits a 256-byte field. The provider emits 256, 255, 254 or 253 bytes for zero through three leading zeros. Both 255 and 256 can occupy a 288-byte request because of TL alignment. The [source analysis](length.md) identifies the boundary.

This established a fixture error. The [Rust expectation](../../tests/linked/secret_out_lifecycle.rs#L199) now removes leading zeros from the expected public field before TL encoding. It never reads the observed width to choose the expectation. The packet comparison, stored-state checks and random-ID handling remain intact. The 19 negative controls include changes to field length, content, header and alignment. No secret values are included in this report. The earlier report retains the pre-redaction measurement digest, original observation digest, length mismatch and assertion location. Server acceptance was outside this offline test.

## Reproduction

From TelegramCoreRust, use a fresh absolute directory on SnapBackSSD. Use the [offline native SwiftPM command](../current-verification.md#reproduce) with the local patched manifest, local dependencies and matching instrumented bundle. The following steps assume `r` is that directory. A failing schedule and the strict verifier return nonzero. Preserve each exit code and continue to the independent diagnostics. For a new archive use an isolated copy of the package with an empty Roadmap/isolation/record directory. The two archive commands write to that directory.

```sh
export CARGO_TARGET_DIR="$r/cargo"
python3 -B Roadmap/isolation/snapshot.py
cargo test --locked --offline --features linked --test linked --no-run
python3 -B Roadmap/isolation/compile.py "$r"
python3 -B Roadmap/isolation/focus.py "$r"
python3 -B Roadmap/isolation/contention.py "$r"
python3 -B Roadmap/isolation/discard/run.py "$r"
python3 -B Roadmap/isolation/sensitivity.py --check "$r"
python3 -B Roadmap/isolation/full.py "$r"
python3 -B Roadmap/isolation/evidence.py "$r"
python3 -B Roadmap/isolation/verify.py "$r"
python3 -B Roadmap/isolation/verify.py
python3 -B Roadmap/isolation/test_verifier.py
python3 -B Roadmap/fill/test_verifier.py
python3 -B -m unittest discover
```

The recorded run overlapped the full suite with the later focused schedules. No failing round was replaced. Local scratch holds transient observations for comparisons and is removed after the archive has been verified. Retained evidence consists of redacted outcomes, event sequences, assertion locations, sizes and digests. The run does not measure all public behavior or certify a Rust replacement.
