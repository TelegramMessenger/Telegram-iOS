# Task O3: `AccountFinalState.followUp` drives `processUpdateGroups`' completion

## Goal

Seam 4 of the spec (section 2, "Typed seams"). `AccountFinalState` gains a computed `followUp`
(`.discard`, `.apply`, `.applyThenAwaitGap`, `.applyThenPoll`) derived from its three flags, and the completion of
`processUpdateGroups` (a pushed batch) becomes one switch over it instead of reading `shouldPoll`, `incomplete` and
`discard` in an `if let ..., !shouldPoll { ... if incomplete } else { ... }` chain. No behaviour change.

Spec deviations, both because the code moved on:

- **`missingUpdatesFromChannels` is already gone** from `AccountFinalState`: stage 1 removed it
  (`39bff2a972`, audit section 10). There is nothing left to remove; this task only adds `followUp`.
- **`.applyThenPoll` has no `alertsOnly:` payload.** Q4's fix (`a3c26f327d`) queues the batch's *full* events before
  the forced poll, so the payload would always be `false`. The case's doc says so.

## Today (HEAD 9911eafe4a; S1-S3, which run first, do not touch these lines)

- `submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift:902-907`
  `struct AccountFinalState { state, shouldPoll, incomplete, discard }`.
- Producers (unchanged here): `Sync/UpdateInterpreter.swift:1369` (moves to `Sync/SyncChannelRecovery.swift` in S3)
  `shouldPoll: shouldPoll || hadError || resolveError, incomplete: missingUpdates, discard: resolveError`, where
  `shouldPoll` is `hadReset` from `Sync/SyncSequencing.swift:134` (a `.reset` group: updatesTooLong or a session reset)
  and `missingUpdates` a common pts/qts/seq hole; `hadError` is a failed channel poll (CHANNEL_PRIVATE/INVALID,
  `Sync/ChannelPolling.swift:344-353` in `pollChannel`); `resolveError` is `resolveMissingPeerChatInfos` unable to request a chat info
  (`Sync/SyncResolve.swift:862-875`, G5). `ChannelPolling.swift:48,105` and `AccountStateManager.swift:759` build
  all-false states. So `discard` implies `shouldPoll`.
- Readers: only `processUpdateGroups` in `State/AccountStateManager.swift` (`:1077`); the difference paths ignore all
  three (audit Q10):
  - `:1093` pre-cached resources stored only `if !finalState.discard`;
  - `:1102` the replay transaction returns nil `if finalState.discard`;
  - `:1124-1151` the completion (`signal.start(next:)`):
    ```swift
    if let replayedState = replayedState, !finalState.shouldPoll {
        events → insertProcessEvents (if non-empty)
        if finalState.incomplete { addOperation(.collectUpdateGroups(groups, gapWaitTimeout), position: .last) }
    } else {
        if let replayedState = replayedState { events → insertProcessEvents (if non-empty) }   // Q4
        replaceOperations(with: .pollDifference(id, AccountFinalStateEvents()))
    }
    startFirstOperation()
    ```

## Design

In `AccountIntermediateState.swift`, inside `struct AccountFinalState` (the stored flags stay; their producers belong to
areas S and I):

```swift
enum FollowUp {
    case discard            // not replayed; a getDifference replaces the batch
    case apply              // replayed, events queued
    case applyThenAwaitGap  // replayed, events queued, gap wait at the end of the queue
    case applyThenPoll      // replayed, all events queued (Q4), a getDifference replaces the queued operations
}

var followUp: FollowUp {
    if self.discard {
        return .discard
    } else if self.shouldPoll {
        return .applyThenPoll
    } else if self.incomplete {
        return .applyThenAwaitGap
    } else {
        return .apply
    }
}
```

`FollowUp` has no payloads, so it is `Equatable` without a declaration. In `processUpdateGroups`:

- `:1093` `!finalState.discard` → `finalState.followUp != .discard`;
- `:1102` `finalState.discard` → `finalState.followUp == .discard`;
- the completion:

```swift
if let replayedState = replayedState {
    // A committed replay's events are queued whatever follows (Q4 comment)
    let events = AccountFinalStateEvents(state: replayedState)
    if !events.isEmpty {
        strongSelf.insertProcessEvents(events)
    }
}
switch (finalState.followUp, replayedState != nil) {
case (.apply, true):
    break
case (.applyThenAwaitGap, true):
    strongSelf.addOperation(.collectUpdateGroups(groups, AccountStateManager.gapWaitTimeout), position: .last)
case (.applyThenPoll, _), (.discard, _), (_, false):
    strongSelf.replaceOperations(with: .pollDifference(strongSelf.getNextId(), AccountFinalStateEvents()))
}
strongSelf.startFirstOperation()
```

Why behaviour is identical. `followUp == .discard` ⇔ `discard`, so the two pre-replay reads are the same test. For the
completion, every combination of a replayed state (R = replayed, N = nil) and the flags:

| Case | Today | Now |
| --- | --- | --- |
| R, `!shouldPoll`, `!incomplete` (and `!discard`, since a discard replays nothing) | events | `(.apply, true)`: events |
| R, `!shouldPoll`, `incomplete` | events, then `collectUpdateGroups(.last)` | events, then `(.applyThenAwaitGap, true)`: the same |
| R, `shouldPoll` | else: events, then poll | events, then `(.applyThenPoll, _)`: poll |
| N, any flags (a refused replay, or `.discard`) | else: no events, poll | no events, then `(_, false)` (or `(.discard, _)`): poll |

The subtle row is the last: a nil replay polls for *every* flag combination today, `incomplete` included (a refused
replay of a batch with a hole polls at once, it does not gap-wait). The switch encodes that as `(_, false)`, so
`.apply`/`.applyThenAwaitGap` act only on a replayed state. The "impossible" combination (a replayed state with
`discard`; the transaction returns nil for it) behaves as today too: events, then poll. Events are queued before the
follow-up operation in every row, as today; `getNextId()` is still called once and only on the poll path;
`AccountFinalStateEvents()` keeps its one call site here. `discard`-first order in `followUp` matches today's
completion, where `discard` (nil replay) always polls and `shouldPoll` beats `incomplete`.

## Edits

`tasks-O.json`, entry `O3`: 4 production replacements (the struct in `AccountIntermediateState.swift`; the two
`discard` reads and the completion in `AccountStateManager.swift`) and one new test file.

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O3 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O3 --tests
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test      # compile-RED: no member 'followUp' / 'FollowUp'
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . O3 --prod
git grep -nE '\.(discard|shouldPoll|incomplete)\b' -- submodules/TelegramCore/Sources/State/AccountStateManager.swift   # only `.discard` as a FollowUp case
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Tests

New `submodules/TelegramCore/Tests/StateSync/AccountFinalStateFollowUpTests.swift`, a direct unit test of the seam (the
spec allows one), pinning the mapping for all eight flag combinations. It builds the `AccountMutableState` exactly as
`BranchMergeTests.makeState()` does (the public init, which area R's R4 leaves alone).

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `AccountFinalState.followUp`, the seam `processUpdateGroups` switches on after a pushed batch (seam 4 of the
/// state-sync refactor). It maps the interpreter's three flags exactly as the completion's branches did before the
/// seam: `discard` wins, then `shouldPoll`, then `incomplete`.
final class AccountFinalStateFollowUpTests: XCTestCase {
    private func finalState(shouldPoll: Bool, incomplete: Bool, discard: Bool) -> AccountFinalState {
        let initialState = AccountInitialState(state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1_700_000_000, seq: 10), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        let state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        return AccountFinalState(state: state, shouldPoll: shouldPoll, incomplete: incomplete, discard: discard)
    }

    func testFollowUpForEveryFlagCombination() {
        let table: [(shouldPoll: Bool, incomplete: Bool, discard: Bool, followUp: AccountFinalState.FollowUp)] = [
            (false, false, false, .apply),
            (false, true, false, .applyThenAwaitGap),
            (true, false, false, .applyThenPoll),
            (true, true, false, .applyThenPoll),
            (false, false, true, .discard),
            (false, true, true, .discard),
            (true, false, true, .discard),
            (true, true, true, .discard),
        ]
        for row in table {
            let followUp = self.finalState(shouldPoll: row.shouldPoll, incomplete: row.incomplete, discard: row.discard).followUp
            XCTAssertEqual(followUp, row.followUp, "shouldPoll \(row.shouldPoll), incomplete \(row.incomplete), discard \(row.discard)")
        }
    }
}
```

The completion's arms are driven end to end by the harness:

- `(.apply, true)`: `PushCharacterizationTests.testInOrderPushIsAppliedWithoutRequests` and most push tests;
  `PushOrderingPinTests` (own-presence `processEvents`, the qts acknowledgement).
- `(.applyThenAwaitGap, true)`: `testCommonPtsHoleAppliesPrefixThenPollsAfterGapWait`,
  `testGroupsArrivingDuringGapWaitAreDropped`, `SeqContainerEdgeTests`.
- `(.applyThenPoll, _)` with a replay: `testResetInBatchCommitsAndDeliversEvents` (Q4),
  `EventDeliveryOrderTests.testForcedPollEventsOvertakeTheBatchEventsWhenABarrierIsQueued`.
- `.discard` (G5) and a refused push replay have no harness pin; the unit test pins `.discard`'s mapping, and both
  reach the same poll arm as the pinned forced poll.

## Expected count

+1: 503 (502 after O2), 0 failures. RED after `--tests`: a compile error naming `followUp` / `FollowUp`.

## Equivalence checks

1. `followUp` tests `discard`, then `shouldPoll`, then `incomplete`; the stored flags and every producer are untouched.
2. The two pre-replay reads are `!= .discard` / `== .discard`.
3. The completion inserts the replayed state's events (if non-empty) before the switch, for every follow-up, and only
   when there is a replayed state.
4. `.apply` and `.applyThenAwaitGap` act only on `(…, true)`; `(_, false)` polls, so a refused replay never gap-waits.
5. `collectUpdateGroups(groups, AccountStateManager.gapWaitTimeout)` at `.last` is unchanged; the poll is
   `replaceOperations(with: .pollDifference(getNextId(), AccountFinalStateEvents()))` as before; `startFirstOperation()`
   still follows inside the `if case let .processUpdateGroups`.
6. No other reader of `shouldPoll` / `incomplete` / `discard` exists (the difference paths still ignore them, Q10).

## Commit message

```
TelegramCore: AccountFinalState.followUp drives processUpdateGroups (seam 4)

A pushed batch's final state said what should follow through three flags,
and processUpdateGroups decoded them in an if-let / else chain. The state now
has a computed followUp (discard, apply, applyThenAwaitGap, applyThenPoll),
and the completion queues a committed replay's events and then switches on
(followUp, replayed): apply does nothing more, a gap waits, and a forced
poll, a discarded batch or a refused replay polls. applyThenPoll carries no
alertsOnly flag: since Q4 every event of the replay is queued before the
poll. missingUpdatesFromChannels, which the spec also names here, went in
stage 1. No behaviour change; a unit test pins the mapping for all eight
flag combinations.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
