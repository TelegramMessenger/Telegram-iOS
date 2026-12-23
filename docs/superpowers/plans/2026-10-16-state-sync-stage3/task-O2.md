# Task O2: `standalonePollDifference` produces `DifferenceOutcome`; its unused tuple elements go

## Goal

The notification extension's poll (`AccountStateManager.Impl.standalonePollDifference()`) emits the same
`DifferenceOutcome` as the main app's poll (O1) instead of
`(difference: Api.updates.Difference?, finalStatte: AccountReplayedFinalState?, skipBecauseOfError: Bool)`, of which
its last `mapToSignal` read only whether `difference` was a slice (`difference, _, _`). This removes the unused tuple
elements left by stage 1 (audit section 10, "unused tuple elements in `standalonePollDifference` ... left for stage 3's
DifferenceOutcome"; followups.md, "Dead code left after stage 1"). It also prepares stage 4's
`fetchAndApplyDifference(policy:)`, which serves both polls with one outcome type. The public
`standalonePollDifference() -> Signal<Bool, NoError>` is unchanged. No behaviour change.

## Today (HEAD 9911eafe4a)

`submodules/TelegramCore/Sources/State/AccountStateManager.swift`, `standalonePollDifference()` (`:1475-1615`):

- `:1494` `mapToSignal { [weak self] state -> Signal<(3-tuple), NoError>` after `stateView() ... |> take(1)`.
- `:1499-1515` getDifference with `date: Int32.max` and the pts_total_limit read in its own transaction (LIM);
  406 AUTH_KEY_DUPLICATED → `nil`.
- `:1517-1520` `nil` → `(nil, nil, true)`.
- `:1522-1528` `.differenceTooLong` → log "leaving the reset to the app", `(nil, nil, false)` (Q3).
- `:1531-1534` state mismatch → log, `(nil, nil, false)`.
- `:1536-1575` `finalStateWithDifference(asyncResetChannels: nil)` → replay with `ignoreDate: true` → replayed
  `(difference, replayedState, false)` (`:1572`), refused `(nil, nil, false)` (`:1574`).
- `:1582-1584` no inner state → `(nil, nil, false)` (nothing is fetched).
- `:1588-1614` `mapToSignal { difference, _, _ -> Signal<Bool, NoError>`: `result = false` when `difference` is a
  `.differenceSlice`, `true` otherwise (and when `difference` is nil); then the Q13 hop (`queue.async` inside the last
  inner signal, value and completion in one block).

## Design

Every producer `return` maps to the `DifferenceOutcome` case O1 uses for the same branch:

| Today | Outcome |
| --- | --- |
| `(nil, nil, true)` | `.authKeyDuplicated` |
| `(nil, nil, false)` after differenceTooLong | `.tooLong(replyPts: differenceTooLongData.pts)` |
| `(nil, nil, false)` after the mismatch | `.stateChangedMeanwhile` |
| `(difference, replayedState, false)` | `.applied(replayedState, isSlice: isSlice)` |
| `(nil, nil, false)` after a refused replay | `.replayRejected` |
| `(nil, nil, false)` with no inner state | `.noInnerState` |

The last `mapToSignal` becomes:

```swift
|> mapToSignal { outcome -> Signal<Bool, NoError> in
    let result: Bool
    switch outcome {
    case .applied(_, isSlice: true):
        result = false
    case .applied(_, isSlice: false), .tooLong, .authKeyDuplicated, .stateChangedMeanwhile, .replayRejected, .noInnerState:
        result = true
    }
    // Q13 comment and hop, unchanged
```

`DifferenceOutcome`'s doc gains the extension's reading: `.tooLong` resets nothing there (Q3), `.noInnerState` fetched
nothing there.

Why behaviour is identical: today `result` is false exactly when `difference` is a `.differenceSlice`, and `difference`
is non-nil only in the replayed branch, so `result == false` ⇔ a replayed slice ⇔ `.applied(_, isSlice: true)`. The
`differenceTooLong` answer reported `(nil, …)`, so `true`, and `.tooLong` maps to `true`. `isSlice` is the same pure
match O1 uses, computed before `initialStateWithDifference`. The producer's signals, their `deliverOn(queue)` after
`finalStateWithDifference`, the replay (`ignoreDate: true`), its deleted-ids bookkeeping and slow-replay log, and the
Q13 hop are untouched; the switch is exhaustive with no `default`.

## Edits

`tasks-O.json`, entry `O2`: 11 replacements, 8 in `AccountStateManager.swift` (the producer's four signal signatures
and its transaction's, its six returns, `isSlice`, a comment on the no-inner-state return, the final `mapToSignal`)
and 3 in `Sync/DifferenceOutcome.swift` (doc only).

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O2 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O2 --prod
git grep -n -e finalStatte -e skipBecauseOfError -- submodules/TelegramCore/Sources   # expect no output
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Tests

None new. The harness pins the three branches that change `result`:
`DifferenceCharacterizationTests.testStandalonePollSendsMaxDateAndKeepsStoredDate` (slice → false, final → true),
`testDifferenceTooLongEndsThePollAndLeavesTheResetToTheApp` (→ true, nothing written),
`PtsTotalLimitTests` (the extension's four, including slice/final and differenceTooLong). AUTH_KEY_DUPLICATED, the
mismatch, a refused replay and no inner state all return `true` before and after; none is pinned for the extension.
`PollResultLossCharacterizationTests.testHopInsideTheLastInnerSignalKeepsTheValue` pins the Q13 operator shape, which
this task keeps.

## Expected count

Unchanged: 502, 0 failures.

## Equivalence checks

1. Each producer return maps per the table; the `differenceTooLong` arm keeps its Q3 comment and log line.
2. The final switch: `false` only for `.applied(_, isSlice: true)`; every other case listed explicitly, no `default`.
3. The `Signal { subscriber in queue.async { putNext; putCompletion } }` block and its Q13 comment are unchanged; no
   `deliverOn` added or removed.
4. `[weak self]` on the outer `mapToSignal` is still used (`removePossiblyDeliveredMessagesUniqueIds`).
5. After the task, `finalStatte` and `skipBecauseOfError` occur nowhere in `Sources/`.

## Commit message

```
TelegramCore: standalonePollDifference produces a DifferenceOutcome

The notification extension's poll emitted (difference, finalStatte,
skipBecauseOfError) and read only whether the difference was a slice. It
now emits the DifferenceOutcome the app's poll uses, and its result is one
switch: false after an applied slice, true after anything else, as before.
The unused tuple elements stage 1 left for this seam are gone. No behaviour
change; the Q13 hop inside the last inner signal is unchanged.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
