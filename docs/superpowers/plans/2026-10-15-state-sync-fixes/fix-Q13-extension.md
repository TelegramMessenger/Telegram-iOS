# Fix Q13-extension (nse group)

Machine-readable edits for this fix are in `stage7_fixes.json` (entry `Q13-extension`) and are applied by
`apply_fix.py`. This page is the human-readable version: read it before applying.

## Today

standalonePollDifference (AccountStateManager.swift:1387-1502 at HEAD) has this shape: `stateView |> take(1) |> mapToSignal { getDifference … initialStateWithDifference |> mapToSignal { finalStateWithDifference(…) |> deliverOn(queue) (:1438) |> mapToSignal { postbox.transaction { replayFinalState } } } } |> deliverOn(self.queue) (:1487) |> mapToSignal { difference -> Bool } (:1489-1501)`.

The inner deliverOn puts finalState's value and its completion on the manager queue as two blocks queued back to back (V1, then C1). V1 starts the replay transaction on the Postbox thread. Suppose the replay commits and its result reaches the trailing deliverOn before the queue runs C1. The result is then dispatched to the queue (V2), and C1 completes the whole chain inline on the queue: every mapToSignal sees nothing executing, and Queue.async runs inline. The trailing deliverOn therefore completes the subscriber before V2 runs, and the terminated Subscriber drops V2.

The caller gets a completion and no Bool. NotificationService.swift:2050-2058 treats a missing value as `.complete()`, so after a differenceSlice the extension stops paging early, with the replay committed. Nothing wedges, because the extension has no operation queue.

Boundary 1 does not exist in this function: no other branch passes through the manager queue upstream. In the AUTH_KEY_DUPLICATED, no-state, mismatch and tooLong branches, value and completion both reach the trailing deliverOn from other threads, in order.

## Design

Delete the trailing `|> deliverOn(self.queue)` (edit A). The last mapToSignal then delivers its Bool through an explicit hop inside its inner signal: `Signal { subscriber in queue.async { subscriber.putNext(result); subscriber.putCompletion() }; return EmptyDisposable }` (edit B).

The value is captured in the same block that completes. SwiftSignalKit's mapToSignal (switchToLatest) does not complete while its inner signal is executing (Signal_Meta.swift beginCompletion/headCompleted). An outer completion that reaches the queue first (C1) therefore only marks the outer terminated, and the value then arrives with its completion.

This is option (a) of the Q13 report, adapted to a function that returns its signal instead of starting it: there is no trailing deliverOn for a completion to overtake, and the result reaches the caller. The delivery queue (the manager queue) and Queue.async's inline semantics are unchanged. The safety argument is the same as for processUpdateGroups, whose last deliverOn is inside the inner signal.

Alternatives rejected:
(1) Delete the trailing deliverOn and nothing else. This is the literal analogue of option (a) and equally safe: the Bool is then emitted synchronously on the Postbox or engine thread inside the inner's putNext, before the inner can complete. But it moves the Bool's delivery thread for AccountStateManager.standalonePollDifference and for the extension's timeout/afterCompleted chain. It stays the fallback if the owner prefers fewer lines.
(2) `.single(result) |> deliverOn(queue)` inside the last mapToSignal. Equally safe: both events are dispatched from one thread at start time, in FIFO order. Rejected only because the explicit block states the invariant that value and completion travel together.
(3) An order-preserving deliverOn in SwiftSignalKit (option (b)). Too broad for this fix.

## Behaviour change

The Bool always reaches the caller. If a differenceSlice's replay races the queue, the extension now gets `false` and restarts the poll (restartIfError) instead of stopping on a partially synced database. After the final difference it gets `true`.

The delivery queue is unchanged: the manager queue, one hop after the replay as before. The completion now arrives in the same block as the value. Before, it came in a later block, or in the race ahead of the value.

The no-state, state-mismatch and AUTH_KEY_DUPLICATED results now hop through this block instead of the trailing deliverOn: same queue, same order.

Unchanged: requests, stored state, isUpdating (the extension never touches it) and events (dropped as before).

## RED (before the production change)

There is no deterministic RED through the real code. Forcing boundary 2 needs the manager queue stalled between two of its own blocks: after V1, which starts the replay, and before C1, which is queued right behind it. ScriptedServer cannot express that (followups.md says the same), and a production test seam is outside this fix's scope.

pinFlips is empty: no characterization assertion pins the extension variant. PollResultLossCharacterizationTests pins only boundary 1 of the main path.

The new testHopInsideTheLastInnerSignalKeepsTheValue pins the operator contract the fix relies on, under the exact interleaving that drops the value in testCompletionOnTheTargetQueueOvertakesADispatchedValue. It does not call production code, so it is green before and after the change.

Evidence for the production change comes from a scratch-only diagnostic that is NOT proposed for commit: a copy of standalonePollDifference that sleeps 0.1 s on the manager queue right after starting the replay transaction.
- HEAD's shape: NotificationExtensionPollCharacterizationTests.testStandalonePollSendsMaxDateAndKeepsStoredDate fails 10 of 10 runs with `XCTAssertEqual failed: ("nil") is not equal to ("Optional(false)")` and the same for `Optional(true)`. All its state and message assertions pass, so both replays committed (pts 200) and both results were dropped.
- Fixed shape with the same stall: passes 10 of 10.

## Risks

- Moving a `deliverOn(queue)` back after the last mapToSignal, or the Bool mapping back in front of a deliverOn, brings the loss back. Only the shape test and the code comment guard against that. A permanent end-to-end RED pin would need a production test seam, for example an internal hook that stalls the queue after the replay starts; that is an owner decision. The diagnostic shows such a pin would be deterministic.
- Deleting the trailing deliverOn alone is equally correct; the chosen shape was picked to keep the delivery queue. When stage 3 merges this function with pollDifference into fetchAndApplyDifference(policy:), it must keep either this inner hop or option (a)'s start(next:) hop, never a trailing deliverOn.
- The explicit Signal returns EmptyDisposable. If the NSE's timeout disposes the signal after the block is dispatched but before it runs, the block still calls putNext on a terminated subscriber, which ignores it. deliverOn behaves the same way.

## Test code to INSERT BY HAND (apply_fix.py does not do these)

### Into `submodules/TelegramCore/Tests/StateSync/PollResultLossCharacterizationTests.swift`

Placement: Inside DeliverOnOrderingCharacterizationTests, immediately after the end of testInnerFinishingAfterTheOuterCompletionKeepsTheValue and before the `/// One value and the completion, delivered on` doc comment of the private outerDeliveredOn helper. Insert right after this anchor, which is unique and verbatim: "        XCTAssertEqual(done.wait(timeout: .now() + 10.0), .success)\n        XCTAssertEqual(values.with { $0 }, [42])\n        disposable.dispose()\n    }\n". The code starts with an empty line.

```swift

    /// Q13, the shape `standalonePollDifference` delivers its result with since the fix: the hop to `queue`
    /// is made inside the last inner signal, value and completion in one block, instead of by a
    /// `deliverOn(queue)` in front of the last `mapToSignal`. Under the interleaving that drops the value in
    /// `testCompletionOnTheTargetQueueOvertakesADispatchedValue` (the inner work has finished on `other`
    /// before `queue` runs the outer completion), the value arrives: the outer completion reaches the
    /// last `mapToSignal` while its inner signal is still running, and that inner signal completes only in
    /// the block that delivers the value. This pins the operator contract the fix relies on; no test reaches
    /// the extension's own boundary through the real code, which needs the manager queue stalled between
    /// two of its own blocks while the replay transaction runs.
    func testHopInsideTheLastInnerSignalKeepsTheValue() {
        let queue = Queue(name: "DeliverOnOrdering.target")
        let other = Queue(name: "DeliverOnOrdering.other")
        let values = Atomic<[Int]>(value: [])
        let completed = Atomic<Bool>(value: false)

        let signal = self.outerDeliveredOn(queue)
        |> mapToSignal { _ -> Signal<Int, NoError> in
            // As above: answers and completes on `other` before the first block on `queue` returns.
            return Signal { subscriber in
                other.sync {
                    subscriber.putNext(42)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
        |> mapToSignal { value -> Signal<Int, NoError> in
            return Signal { subscriber in
                queue.async {
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
        }
        let disposable = signal.start(next: { value in
            let _ = values.modify { $0 + [value] }
        }, completed: {
            let _ = completed.swap(true)
        })
        // The first round trip may be queued before the hop's block (dispatched from the first block); the
        // second is queued after it.
        queue.sync {
        }
        queue.sync {
        }

        XCTAssertTrue(completed.with { $0 })
        XCTAssertEqual(values.with { $0 }, [42])
        disposable.dispose()
    }

```

## Production edits applied by `apply_fix.py --prod`

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
                    return .single((nil, nil, false))
                }
            }
            |> deliverOn(self.queue)

```

with:

```swift
                    return .single((nil, nil, false))
                }
            }

```

### `submodules/TelegramCore/Sources/State/AccountStateManager.swift`

Replace:

```swift
            return signal
            |> mapToSignal { difference, _, _ -> Signal<Bool, NoError> in
                if let difference = difference {
                    switch difference {
                    case .differenceSlice:
                        return .single(false)
                    default:
                        return .single(true)
                    }
                } else {
                    return .single(true)
                }
            }

```

with:

```swift
            return signal
            |> mapToSignal { difference, _, _ -> Signal<Bool, NoError> in
                let result: Bool
                if let difference = difference {
                    switch difference {
                    case .differenceSlice:
                        result = false
                    default:
                        result = true
                    }
                } else {
                    result = true
                }
                // Q13: the hop to `queue` is made here, inside the last inner signal, with the value and
                // the completion in one block. A `deliverOn(queue)` in front of this mapToSignal could
                // lose the value: after a replay, the chain can complete inline on `queue` (through the
                // `deliverOn(queue)` after `finalStateWithDifference`) while the result, dispatched there
                // from the Postbox thread, is still waiting, and the completed subscriber drops it; the
                // extension then stops paging a differenceSlice early. Here the outer completion cannot
                // end the signal first, because mapToSignal waits for this inner signal to complete.
                return Signal { subscriber in
                    queue.async {
                        subscriber.putNext(result)
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }
            }

```

## Commit message

```
TelegramCore: deliver standalonePollDifference's result inside its last inner signal (Q13, extension)

The notification extension's getDifference poll ended with `|> deliverOn(queue)` in front of the
mapping to its Bool. After a replay, the completion of `finalStateWithDifference |> deliverOn(queue)`
can end the chain inline on the manager queue while the replay's result, dispatched there from the
Postbox thread, still waits; the completed subscriber then drops it, and the extension stops paging a
differenceSlice early with the replay committed. The hop is now made inside the last inner signal,
value and completion in one block, so mapToSignal cannot complete before the value is delivered. The
delivery queue is unchanged.

DeliverOnOrderingCharacterizationTests gains the operator-level check of that shape; the extension's
own interleaving needs the manager queue stalled between two of its blocks and has no harness pin.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
