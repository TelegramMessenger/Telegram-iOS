# Task O1: `DifferenceOutcome` — what a getDifference attempt came to, handled by one exhaustive switch

## Goal

Seam 3 of the spec (section 2, "Typed seams"), for the main app's poll. The signal of `pollDifference` (the
`.pollDifference` case of `startFirstOperation`) stops emitting the tuple
`(difference: Api.updates.Difference?, finalStatte: AccountReplayedFinalState?, skipBecauseOfError: Bool, resetState: Bool)`
and emits a `DifferenceOutcome`; its completion (`handleResult`) becomes one `switch` with no `default`, one arm per
branch it has today. That makes "every chain ends" a property of the type (the parked `DifferenceOutcome` finding in
`2026-10-14-state-sync-foundation/followups.md`): `finishPollCycle` stays the cycle's single end, and the one branch
that polls again without ending the cycle (state changed meanwhile / replay rejected / no inner state) is an explicit
arm over three named cases instead of the tuple's fall-through `else`. No behaviour change.

The extension's `standalonePollDifference` adopts the same type in O2; `AccountFinalState.followUp` is O3.

## Today (HEAD 9911eafe4a; S1-S3 do not touch these files)

`submodules/TelegramCore/Sources/State/AccountStateManager.swift`, `startFirstOperation()` (`:822`),
`case let .pollDifference(_, currentEvents)` (`:832`):

- `:846` `ptsTotalLimitBox` (LIM, the per-poll `Atomic`), filled by the state transaction `:848-872`, read at `:879`.
- `:874` `mapToSignal { [weak self] state, invalidatedChannels, disableParallelChannelReset -> Signal<(4-tuple), NoError>`.
  - `:882-890` the chain log (LOG): `DifferenceChainLog(startPts:)` when none, `noteRequest(pts:)`; async channel resets
    of invalidated channels.
  - `:894-903` getDifference; `catch` maps 406 AUTH_KEY_DUPLICATED to `nil`; `retryRequest`.
  - `:906-909` `nil` → `(nil, nil, true, false)` (AUTH_KEY_DUPLICATED).
  - `:910` `logDifferenceAnswer` (LOG).
  - `:912-914` `.differenceTooLong` → `(difference, nil, false, true)`.
  - `:918-920` `initialStateWithDifference` read a state `!= authorizedState` → log, `(nil, nil, false, false)`.
  - `:922-953` `finalStateWithDifference` → pre-cached resources → replay transaction: replayed →
    `(difference, replayedState, false, false)` (`:949`); refused → `(nil, nil, false, false)` (`:951`).
  - `:959-975` no inner state: `updates.getState`, stored into the account state if there is one,
    `(nil, nil, false, false)` (`:971`).
- `:978-982` the Q13 comment: no trailing `deliverOn(queue)`; the `next` handler hops itself.
- `:983-1051` `handleResult(difference, finalState, skipBecauseOfError, resetState)`:
  - `:987-1014` `if resetState, let difference, case let .differenceTooLong(data) = difference`: RS/RB/B2 —
    `noteTooLong(replyPts:)`, `consecutiveResetCount += 1`, `consecutiveResetDelay`, `_internal_resetAccountState(pts:)`
    (B4's `staleRestarts` stays its default 0), optionally `|> delay`, held in `accountResetDisposable`; on completion
    `removeFirst()` and, if it was the poll, `addOperation(.pollDifference(id, currentEvents), .first)` +
    `startFirstOperation()`.
  - `:1015-1050` else: `consecutiveResetCount = 0`; `if case .pollDifference = operations.removeFirst().content {`
    events = `currentEvents` ∪ the replayed state's events when there is one; then
    - `difference != nil`: `.differenceSlice` → `addOperation(.pollDifference(id, events), .first)`; otherwise
      `logEnd(endPts: finalState?.state.state.state.pts)`, `differenceChainLog = nil`, `finishPollCycle(events:)`;
    - `skipBecauseOfError` → `logEnd(endPts: nil)`, `= nil`, `finishPollCycle(events:)`;
    - else → `logEnd(endPts: nil)`, `= nil`, `insertProcessEvents(events)` if non-empty,
      `replaceOperations(with: .pollDifference(id, AccountFinalStateEvents()))`;
    - then `startFirstOperation()` (inside the `if case`).
- `:1052-1056` `signal.start(next: { ... queue.async { handleResult(...) } })`.

Spec deviations (the spec's case list is the 2026-10-14 snapshot; this design follows the code):

- **`.tooLong` carries the reply's pts and continues the cycle.** The spec predates RS (the reset continues the cycle
  instead of ending it), RB (the consecutive-reset backoff), B2 (the held disposable), LOG (the chain log) and LIM (the
  per-poll limit); the reset arm keeps all of them as they are.
- **`.bootstrappedState` is named `.noInnerState`.** O2 makes the extension produce the same type from its own
  no-inner-state branch, which fetches nothing; a name claiming a bootstrap would be false there. The doc says the main
  app's poll has stored `updates.getState`'s answer when it reports the case.
- **The restart is three named cases grouped in one arm,** the spec's flat case list, rather than one case with a
  nested reason (the wording of followups.md). Each producer `return` then names what happened, and the arm, with its
  comment, is the one explicit place that polls again without ending the cycle.

## Design

New file `submodules/TelegramCore/Sources/State/Sync/DifferenceOutcome.swift` (both build systems glob `Sources/**`):

```swift
enum DifferenceOutcome {
    case applied(AccountReplayedFinalState, isSlice: Bool)
    case tooLong(replyPts: Int32)
    case authKeyDuplicated
    case stateChangedMeanwhile
    case replayRejected
    case noInnerState
}
```

(The file's doc comment groups the cases by what the cycle does; see the JSON.) Mapping of today's producer returns:

| Today | Outcome |
| --- | --- |
| `(nil, nil, true, false)` (AUTH_KEY_DUPLICATED) | `.authKeyDuplicated` |
| `(difference, nil, false, true)` (differenceTooLong) | `.tooLong(replyPts: differenceTooLongData.pts)` |
| `(nil, nil, false, false)` after the state mismatch | `.stateChangedMeanwhile` |
| `(difference, replayedState, false, false)` | `.applied(replayedState, isSlice: isSlice)` |
| `(nil, nil, false, false)` after a refused replay | `.replayRejected` |
| `(nil, nil, false, false)` after `updates.getState` | `.noInnerState` |

`isSlice` is `if case .differenceSlice = difference` evaluated in the `default:` arm of the producer's switch, before
`initialStateWithDifference` (a pure match on an immutable value; today the completion matches the same value).

The completion, `handleResult: (DifferenceOutcome) -> Void`, one switch, no default:

| Arm | Body (today's branch, verbatim apart from the names) |
| --- | --- |
| `case let .tooLong(replyPts)` | the reset branch; `differenceTooLongData.pts` → `replyPts` (3 sites) |
| `case let .applied(replayedState, isSlice: true)` | `if removeFinishedPoll()`: events ∪ replayed, `addOperation(.first)`, `startFirstOperation()` |
| `case let .applied(replayedState, isSlice: false)` | `if removeFinishedPoll()`: events ∪ replayed, `logEnd(endPts: replayedState.state.state.state.pts)`, log = nil, `finishPollCycle`, `startFirstOperation()` |
| `case .authKeyDuplicated` | `if removeFinishedPoll()`: `logEnd(endPts: nil)`, log = nil, `finishPollCycle(events: currentEvents)`, `startFirstOperation()` |
| `case .stateChangedMeanwhile, .replayRejected, .noInnerState` | `if removeFinishedPoll()`: `logEnd(endPts: nil)`, log = nil, `insertProcessEvents(currentEvents)` if non-empty, `replaceOperations(.pollDifference(id, AccountFinalStateEvents()))`, `startFirstOperation()` |

A new private `Impl` method holds the prefix the four non-reset arms shared:

```swift
private func removeFinishedPoll() -> Bool {
    self.consecutiveResetCount = 0
    if case .pollDifference = self.operations.removeFirst().content {
        return true
    } else {
        return false
    }
}
```

Why behaviour is identical:

- **The branches are partitioned the same way.** Today's reset condition holds exactly when the producer returned the
  differenceTooLong tuple; `difference != nil` without a reset only for a replayed difference (the producer never pairs
  a non-nil difference with a nil replayed state otherwise); `skipBecauseOfError` only for AUTH_KEY_DUPLICATED; and the
  three `(nil, nil, false, false)` producers fall to the `else`. Each now has its own case and lands in the same arm.
- **Events.** Today `events` is `currentEvents` unless a replayed state exists. Only the two `.applied` arms have one,
  so they union and the others use `currentEvents`, unchanged. `AccountFinalStateEvents(state:)` and `union` are
  pure, so computing `events` inside the arm (after `removeFinishedPoll()`) is the same order as today (after
  `removeFirst()`).
- **The reset arm** is today's text with `replyPts` for `differenceTooLongData.pts`; it still does not reset
  `consecutiveResetCount`, still removes the poll only in the reset's completion, and its completion still re-reads
  the outer weak `self` (`guard let strongSelf = self`), so B2's disposable holds no cycle.
- **Mismatch handling.** `consecutiveResetCount = 0` still runs before `removeFirst()` and whatever the head was; on a
  head that is not a poll nothing else runs, `startFirstOperation()` included, as today (it sat inside the `if case`).
- **Inline hops.** `addOperation(.first)` still runs inline (`queue.async` on the queue) and still starts the slice's
  poll itself before the arm's redundant `startFirstOperation()` returns early on `isRunning`; nothing is added to or
  removed from the dispatch path: the producer keeps every `deliverOn`, and the `next` handler keeps its explicit
  `queue.async { handleResult(outcome) }` with the Q13 comment.
- **LOG and LIM** are producer-side and do not move: `noteRequest`, `logDifferenceAnswer` and `ptsTotalLimitBox` are
  untouched; `noteTooLong` and the three `logEnd` calls keep their arms and arguments.
- **`AccountFinalStateEvents()`**: still exactly one call site in this case (seam 7, area I, removes the init
  defaults; the count of such sites in `Sources/` stays 5).
- **Swift 6.4 shape.** `handleResult` keeps its `[weak self]` capture list, captures no mutable local (`currentEvents`,
  `postbox`, `network`, `accountPeerId` are `let`s) and escapes (into the `next` closure).

## Edits

`tasks-O.json`, entry `O1`: one new production file and 10 replacements, all in `AccountStateManager.swift`:

1. `removeFinishedPoll()` inserted above `private func startFirstOperation() {`.
2. The `mapToSignal { [weak self] state, invalidatedChannels, disableParallelChannelReset -> ...` signature.
3. The getDifference answer block (`:906-921`): `.authKeyDuplicated`, `.tooLong(replyPts:)`, `isSlice`,
   `.stateChangedMeanwhile`, and the inner `mapToSignal` signature.
4. The `finalState` `mapToSignal` signature; 5. the replay transaction's signature.
6. The replay result: `.applied(replayedState, isSlice: isSlice)` / `.replayRejected`.
7. The getState transaction: signature and `.noInnerState`.
8. `handleResult`'s signature, the comment over the switch, the reset arm's header and `noteTooLong(replyPts:)`.
9. The reset arm's two `_internal_resetAccountState(..., pts: replyPts)`.
10. Today's `else` branch and the `start(next:)` → the four other arms and `start(next: { outcome in ... })`.

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O1 --prod
git grep -n -e finalStatte -e skipBecauseOfError -e 'resetState: Bool' -- submodules/TelegramCore/Sources   # only standalonePollDifference (O2)
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Tests

None new. A pure test of the outcome would have to build an `AccountReplayedFinalState` (29 fields) for the two
`.applied` cases and would only restate the switch; the harness drives every arm end to end:

- `.applied(isSlice: true)`: `DifferenceCharacterizationTests.testSliceChainContinuesFromIntermediateState`,
  `testSliceContinuationRunsBeforeGroupsPushedMidPoll` (the inline ordering contract),
  `testDifferenceTooLongAfterASliceDeliversTheSliceEvents`, `PtsTotalLimitTests.testEverySliceCarriesTheLimit`.
- `.applied(isSlice: false)`: `testLaunchWithEmptyDifference`, `testLaunchWithMessageStoresAndNotifies` and most of
  the suite.
- `.tooLong`: `testDifferenceTooLongResetsAccountAndPollsAgainFromTheNewPts`,
  `testTwoDifferenceTooLongInARowResetTwiceThenFinish`, `testConsecutiveResetCountStartsOverAfterAPollWithoutReset`,
  `testDifferenceTooLongWithDialogsNotModifiedRetriesTheReset`, `testResetFollowUpRunsBeforeGroupsPushedDuringTheReset`,
  `ResetBackoffTeardownTests`.
- `.authKeyDuplicated`: `testAuthKeyDuplicatedEndsTheCycle`.
- The restart arm: `testNoInnerStateBootstrapsWithGetState` (`.noInnerState`). `.stateChangedMeanwhile` and
  `.replayRejected` have no deterministic pin (audit Q6: no trigger found); they share that arm, so the review of the
  producer's mapping (table above) is their check.

## Expected count

Unchanged: 502 (493 at 9911eafe4a, +5 S1, +4 S2, +0 S3), 0 failures.

## Equivalence checks

1. Producer: each `return` maps per the table; `.tooLong` takes `differenceTooLongData.pts` from the same answer
   `logDifferenceAnswer` logged; `isSlice` is computed from the non-optional `difference` of the `default:` arm.
2. The deleted-ids bookkeeping, the slow-replay log and the pre-cached resources of the replay are untouched.
3. `handleResult`'s switch has no `default`; the reset arm differs from today's only in `replyPts`.
4. Each of the four other arms is wrapped in `if strongSelf.removeFinishedPoll() { ... }` and ends with
   `strongSelf.startFirstOperation()` inside it.
5. `.applied(_, isSlice: false)` logs `endPts: replayedState.state.state.state.pts` (today's `finalState?...pts` with a
   non-nil `finalState`); `.authKeyDuplicated` and the restart arm log `endPts: nil`; the slice arm logs nothing.
6. `.authKeyDuplicated` and the restart arm use `currentEvents` (no replay); only the restart arm calls
   `insertProcessEvents` and `replaceOperations`, the latter with `AccountFinalStateEvents()` (empty).
7. `signal.start(next:)` still hops with `queue.async`; no `deliverOn` added or removed anywhere in the case.
8. `removeFinishedPoll()` assigns `consecutiveResetCount = 0` before `removeFirst()`.

## Commit message

```
TelegramCore: pollDifference's result is a DifferenceOutcome (seam 3)

The poll's signal emitted (difference, finalStatte, skipBecauseOfError,
resetState) and its completion decoded it through an if / else-if / else
chain whose last else was three different outcomes. It now emits a
DifferenceOutcome (applied with isSlice, tooLong with the reply's pts,
authKeyDuplicated, stateChangedMeanwhile, replayRejected, noInnerState),
and the completion is one switch with no default: a slice and a reset
continue the chain, an applied final difference and AUTH_KEY_DUPLICATED end
the cycle through finishPollCycle, and the three outcomes that applied
nothing are the one arm that polls again without ending it. The prefix the
four non-reset arms shared is removeFinishedPoll(). No behaviour change: the
reset, its backoff and held disposable, the chain log and the per-poll
pts_total_limit are as they were.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
