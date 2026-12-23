# N3: `addOperation` is a direct call with `assert(queue.isCurrent())`

Added by the controller on 2026-10-16, after the drafting workflow: spec 3.2 asks that "internal helpers that are
always called on the queue become synchronous with `assert(queue.isCurrent())`; each conversion is backed by harness
ordering test 14". The drafts left the one candidate out (research-notes "Remaining" 1; `task-N2.md`, "Queue hops").

## Goal

`Impl.addOperation(_:position:)` wraps its body in `self.queue.async { … }`. `Queue.async` runs the block inline when
`queue.isCurrent()` (`submodules/SSignalKit/SwiftSignalKit/Source/Queue.swift:58-64`), and every caller of
`addOperation` already runs on the queue, so the wrapper never dispatches. N3 removes the wrapper and states the
precondition as an assert. No behaviour change: every call ran its body inline before and runs it directly after.

## Today (the tree N2 leaves; `Sources/State/AccountStateManager.swift`)

```swift
        func addOperation(_ content: StateOperation, position: StateOperationQueue.Position) {
            self.queue.async {
                if self.operations.add(content, at: position) {
                    self.startFirstOperation()
                }
            }
        }
```

The queue is `Queue(name: "AccountStateManager")` (`AccountStateManager.swift`, `init`), which sets the queue-specific
key, so `isCurrent()` is true on its dispatch queue and on nothing else.

### Every caller, and why it is on the queue (composed tree, re-checked 2026-10-16 on `8d988ffb25` + Q1..N2)

| Caller | Context | On the queue because |
| --- | --- | --- |
| `AccountStateManager+BatchUpdates.swift` `runBatchUpdates`, `.processBatch(groups), .first` | `SignalKitTimer(…, queue: self.queue)` completion | the timer's `DispatchSource` is made on `self.queue.queue` (`Timer.swift:31`) |
| `AccountStateManager.swift` `addUpdateGroups`, `.batchUpdates(groups), .last` | inside `self.queue.async { … }` | ingress hop |
| `AccountStateManager.swift` `addReplayAsynchronouslyBuiltFinalState`, `.replayPrebuilt` | inside `self.queue.async { … }` | ingress hop |
| `AccountStateManager.swift` `addCustomOperation`, `.custom` | the `Signal` generator under `|> runOn(self.queue)` | `runOn` starts the generator inline when current, else inside `queue.async` (`Signal_Dispatch.swift:54-80`) |
| `AccountStateManager.swift` `postponeStateBarrier`, `.stateBarrier`, `.last` | called by `runStateBarrier` (from `startFirstOperation()`) and by the barrier's `help.test` completion | `startFirstOperation()` reads the asserting `operations` accessor; the completion runs after `|> deliverOn(self.queue)` |
| `AccountStateManager.swift` `addPollCompletion`, `.stateBarrier`, `.last` | `assert(self.queue.isCurrent())` at its top | reached from `pollStateUpdateCompletion`'s `strongSelf.queue.async` |
| `AccountStateManager+ProcessBatch.swift` `runProcessBatch`, `.gapWait`, `.last` | `signal.start(next:)` | the signal ends in `|> deliverOn(queue)` |
| `AccountStateManager+FetchDifference.swift` `.tooLong` arm, `.fetchDifference`, `.first` | `accountResetDisposable.set((resetSignal |> deliverOn(strongSelf.queue)).start(completed:))` | `deliverOn(queue)` |
| `AccountStateManager+FetchDifference.swift` `.applied(isSlice: true)` arm, `.fetchDifference`, `.first` | `handleResult` | its only caller is `queue.async { handleResult(outcome) }` (the Q13 hop) |

Nine call sites; nothing else calls this `addOperation`
(`git grep -nP '\baddOperation\(' -- 'submodules/TelegramCore/Sources/State/AccountStateManager*.swift'`: the nine plus
the declaration, 10 lines; an unscoped grep over TelegramCore also hits other classes' own `addOperation`).

## Design

```swift
        /// Adds `content` and starts the head when the queue says it must. Every caller runs on `queue` (task N3's
        /// caller list), where the `queue.async` this used to be wrapped in ran inline, so the direct call keeps the
        /// order a slice continuation and a reset follow-up depend on: their next attempt is queued first and started
        /// before update groups whose ingress block is already waiting on the queue.
        func addOperation(_ content: StateOperation, position: StateOperationQueue.Position) {
            assert(self.queue.isCurrent())
            if self.operations.add(content, at: position) {
                self.startFirstOperation()
            }
        }
```

**Why identical.** On the queue, `Queue.async(f)` is `f()`. The block captured `self` strongly; the direct call holds
`self` for the duration of the call, as the inline block did. The order of effects inside the body is unchanged, and so
is the order relative to the caller's next statement (`postponeStateBarrier`'s `assertBarrierIsLast()`, the runners'
`startFirstOperation()`), because the inline block had already finished when `async` returned.

**What it costs if a caller were off the queue.** `assert` is compiled out in release. An off-queue caller that the
list above missed would mutate `operations_` off the queue where today the wrapper would have dispatched it. The debug
suite runs every path the harness reaches under the new assert (and under the `operations` accessor's own asserts),
which is the check of the caller list on those paths; the list above is the check of the rest.

**The ordering it relies on** is pinned by harness ordering test 14:
- `DifferenceCharacterizationTests.testSliceContinuationRunsBeforeGroupsPushedMidPoll`;
- `DifferenceCharacterizationTests.testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`.

## Edits

`tasks-N.json`, entry `N3`: one production replacement in `AccountStateManager.swift` (the seven lines above → the doc,
the assert and the unwrapped body). No test changes.

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . N3 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage4/apply_task.py . N3 --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Tests

None added: the two ordering tests above and the whole suite (every operation is queued through `addOperation`) run
under the assert.

## Expected count

529 → **529**, 0 failures.

## Equivalence checks

| Check | Before | After |
| --- | --- | --- |
| `git grep -nP '\baddOperation\(' -- 'submodules/TelegramCore/Sources/State/AccountStateManager*.swift'` | 10 | 10 |
| code lines (not comments) with `queue.async` in `AccountStateManager.swift`: `grep -cP '^\s*[^/\s].*queue\.async' submodules/TelegramCore/Sources/State/AccountStateManager.swift` | 8 | 7 |
| `git grep -nP 'assert\(self\.queue\.isCurrent\(\)\)' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift` (the accessor's two, `addPollCompletion`'s, then `addOperation`'s) | 3 | 4 |

Read: re-run the caller grep on the tree N2 leaves and confirm it still lists exactly the nine sites of the table, each
in the context the table gives. A new caller must be added to the table with its reason, or the task stops.

## Commit message

```
TelegramCore: addOperation runs directly on the state manager's queue

Every caller of Impl.addOperation already runs on the state manager's
queue: the ingress hops, the batch timer, the deliverOn(queue)
completions, the Q13 result hop and the barrier's paths. Its
queue.async wrapper therefore always ran the block inline. The wrapper
goes, and the precondition is an assert (spec 3.2), so the order a
slice continuation and a reset follow-up rely on (their next attempt is
queued first and started before update groups already waiting on the
queue) is stated in the code rather than left to Queue.async's
inline rule. No behaviour change.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
