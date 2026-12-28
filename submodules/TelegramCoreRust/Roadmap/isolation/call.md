# Call confirmation isolation

The full linked measurement recorded a 20-second timeout in `calls_confirming::a_call_that_cannot_be_confirmed_is_abandoned`. Five concurrent exact invocations recorded three passes, one terminal wait timeout, and one failure in which the first call's subscriber stored `dropping` ahead of `requesting(ringing: true)`. The reordered run recorded six confirmation requests and four discards. The earlier timer failure identifies the generic signal wait and leaves the specific action unknown. [Measurement summary](../fill/README.md#independent-call-failure) · [Exact runs](../fill/prior/calls.json)

The accepted-update handler starts `phone.confirmCall` with reply delivery on the main queue and publishes the confirming state on the manager queue. A failed RPC can invoke the internal drop path from the main queue. This makes the relative delivery of the two publications a candidate explanation for the swap. The versionless and busy replies go through `updateSession`, so the schedule also distinguishes an immediate RPC error from decoded reply processing. [Call manager](../../../TelegramCore/Sources/State/CallSessionManager.swift#L1080)

## Capturing the original schedule

Set `TELEGRAM_CORE_CALL_ISOLATION=1` for the existing macOS linked runner and select the original test by its exact name. For a simulator run, pass it as `SIMCTL_CHILD_TELEGRAM_CORE_CALL_ISOLATION=1`. The original Rust action sequence and the 20-second waits are unchanged. A completed exchange includes `callEvents` in its observation result. Set `TELEGRAM_CORE_OBSERVATIONS` to collect it through the existing Rust harness. Existing contract observations include raw fixture input and output, so share only the `callEvents` field. A throwing exchange emits a `CALL_ISOLATION` line to stderr with the events recorded through the failure. [Swift observer](../../SwiftTests/TelegramCoreRustTests/LinkedCallsRinging.swift) · [Linked runner](../../linked.py)

Each event is `[sequence, elapsedMicroseconds, onMainThread, kind, fields]`. The sequence is assigned when the observer records the event. Action indexes are zero-based within the input action list. `account.open` includes the case ordinal for fresh-manager schedules. Event fields contain observation indexes, counts, boolean flags, state tags, and allowlisted RPC names.

| Event | Fields and interpretation |
| --- | --- |
| `action.begin`, `action.end`, `action.failed` | Action index and operation. Use `action.failed` to locate the failed action. |
| `wait.watch` | Expected publication count and count when the wait started. Compare with subsequent `watch.append` events from the matching watch action. |
| `wait.rpc` | Method, expected request count, and count when the wait started. `rpc` marks fixture-engine registration for that method. |
| `watch.enter` | Watch action index, state tag, and stable-ID presence. The observer records this before converting the published state. |
| `watch.append` | Watch action index, corresponding `watch.enter` sequence, and one-based stored count. This event is recorded inside the observation buffer lock. |
| `update.complete` | Action index when the manager's update callback runs. |
| `drain.rpc`, `drain.postbox`, `drain.main`, `drain.manager` | Round and, for RPCs, probe index. The last drain marker locates the failed wait within the drain action. |

If callback entry and stored order both show `dropping` before `requesting.ringing`, the reversal was already visible when the subscriber entered. If entry order is correct and append order reverses, the callbacks overlapped before storage. Callback entry and RPC registration mark the observation boundary. A release action opens a scripted gate, and a canceled request may produce no reply callback.

## Controlled schedules

Include [call.rs](call.rs) as the body of a test module whose parent supplies `require_linked_backend` and whose crate supplies `common`. The include brings in the original Rust file and its exact test. The two supplemental tests enable event capture in their own inputs.

| Test | Schedule |
| --- | --- |
| `confirmation_failures_after_confirming_is_published` | One manager handles all six cases. Each scripted confirmation waits behind a gate. The Rust action sequence waits for the third watch publication before releasing the first three replies or issuing the cancellation action for the last three calls. Replies held by cancellation are released after the terminal publication, followed by the existing drain. |
| `confirmation_failures_on_fresh_managers` | Six separate managers each run one original case with its original reply and action ordering. This removes earlier calls from each manager while leaving immediate replies and the original release points in place. |

Both schedules require the complete ordered watch sequence, exact final reasons and options, and byte-for-byte confirmation and discard requests. The diagnostic assertion messages show the event sequence and case ordinal. A clean gated schedule alongside an ungated reversal supports a timing dependency. A fresh-manager reversal establishes that previous calls on the same manager are unnecessary. The coordinator owns the builds and linked runs. The supplemental results are pending.

The [measured outcomes](README.md#call-publication) include a second gate for discard replies. [The controlled Rust probe](discard/probe.rs) requires a fourth publication before releasing each discard.
