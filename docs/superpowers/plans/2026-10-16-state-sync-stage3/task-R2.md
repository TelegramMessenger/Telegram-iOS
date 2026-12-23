# Task R2: One FinalStateReplayer.applyReplay for the six replay sites (seam 5, part 2)

## Goal

Every replay of a final state goes through one helper, `FinalStateReplayer.applyReplay(_:policy:
removePossiblyDeliveredMessagesUniqueIds:transaction:)`, which does what each of the six sites spelled out by hand:
call `replayFinalState`, record the messages it deleted in `MessagesRemovedContext`, and log a replay slower than a
second. Each site keeps its own transaction, its own policy, its own delivered-ids read and whatever else it does in
that transaction.

## Today (HEAD 9911eafe4a, all in `Sources/State/AccountStateManager.swift`; line numbers before R1)

Each site captures the replay's constants as locals (`accountManager`, `postbox`, `accountPeerId`, `mediaBox`,
`network`, `auxiliaryMethods`, `messagesRemovedContext`), then inside a Postbox transaction calls `replayFinalState`,
adds `result.deletedMessageIds` to `messagesRemovedContext` (both `addIsMessagesDeletedInteractively` and
`…Remotely`) when non-empty, and logs `"replayFinalState took \(deltaTime)s"` when the call took over 1.0 s.

| # | site | transaction | other work in it | delivered ids (`removePossiblyDeliveredMessagesUniqueIds`) | policy (R1) | slow log | timed window |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 1 | `checkChannelOperationsCompletion` `:737-776` | `self.postbox.transaction` `:746` | `setState(withInvalidatedChannels([]))` first `:747-749` | `[:]` `:765` | `.unverifiedChannelReset` | **none** | — |
| 2 | `.pollDifference` `:836-842`, `:935-952` | `postbox.transaction` `:935` | returns the 4-tuple (O rewrites it) | `self?.… ?? Dictionary()` read on the queue `:934` | `.verified` | `:938-941` | replay only |
| 3 | `.processUpdateGroups` `:1079-1086`, `:1101-1119` | `postbox.transaction` `:1101` | `if finalState.discard { return nil }` first `:1102-1103` | `self?.… ?? Dictionary()` `:1099` | `.verified` | `:1113-1116` | replay **and** bookkeeping |
| 4 | `.replayAsynchronouslyBuiltFinalState` `:1393-1415` | `self.postbox.transaction` `:1401` | — | `self.…` at operation start `:1399` | `.verified` | `:1404-1407` | replay only |
| 5 | `standaloneReplayAsynchronouslyBuiltFinalState` `:1445-1468` | `self.postbox.transaction` `:1454` | — | `self.…` at the call `:1451` | `.verified` | `:1463-1466` | replay **and** bookkeeping |
| 6 | `standalonePollDifference` `:1477-1483`, `:1545-1576` | `postbox.transaction` `:1545` | returns the 3-tuple (O rewrites it) | `self?.… ?? Dictionary()` `:1544` | `.verifiedKeepingStoredDate` | `:1566-1569` | replay **and** bookkeeping |

Sites 2 and 6 nest the bookkeeping under `if let replayedState` (`:943-947`, `:1561-1564`), the others under
`if let result = result, !result.deletedMessageIds.isEmpty`: the same condition. `mediaBox` is `postbox.mediaBox` (or
`self.postbox.mediaBox`) at every site. Every site records deleted ids; none dispatches; all run inside the Postbox
transaction on the Postbox queue.

B3's confirmation-deletion plumbing (`noteStoredMessageConfirmationDeletions` `:2310-2322`, `notifyConfirmedDeletions`
`:1932-1937`) is not at any replay site and is untouched.

## Design

In `Sources/State/Sync/StateReplayPolicy.swift` (created by R1), beside `ReplayPolicy`:

```swift
struct FinalStateReplayer {
    let accountManager: AccountManager<TelegramAccountManagerTypes>
    let postbox: Postbox
    let accountPeerId: PeerId
    let encryptionProvider: EncryptionProvider
    let auxiliaryMethods: AccountAuxiliaryMethods
    let messagesRemovedContext: MessagesRemovedContext

    func applyReplay(_ finalState: AccountFinalState, policy: ReplayPolicy, removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId], transaction: Transaction) -> AccountReplayedFinalState? {
        let startTime = CFAbsoluteTimeGetCurrent()
        let result = replayFinalState(accountManager: self.accountManager, postbox: self.postbox, accountPeerId: self.accountPeerId, mediaBox: self.postbox.mediaBox, encryptionProvider: self.encryptionProvider, transaction: transaction, auxiliaryMethods: self.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, policy: policy)
        let deltaTime = CFAbsoluteTimeGetCurrent() - startTime
        if deltaTime > 1.0 {
            Logger.shared.log("State", "replayFinalState took \(deltaTime)s")
        }
        if let result = result, !result.deletedMessageIds.isEmpty {
            self.messagesRemovedContext.addIsMessagesDeletedInteractively(ids: result.deletedMessageIds)
            self.messagesRemovedContext.addIsMessagesDeletedRemotely(ids: result.deletedMessageIds)
        }
        return result
    }
}
```

and in `AccountStateManager.Impl`, after `let messagesRemovedContext`:

```swift
private var replayer: FinalStateReplayer {
    return FinalStateReplayer(accountManager: self.accountManager, postbox: self.postbox, accountPeerId: self.accountPeerId, encryptionProvider: self.network.encryptionProvider, auxiliaryMethods: self.auxiliaryMethods, messagesRemovedContext: self.messagesRemovedContext)
}
```

Each site captures `let replayer = self.replayer` where it captured the constants, drops the constants nothing else
reads (warnings are errors), and calls
`replayer.applyReplay(finalState, policy: …, removePossiblyDeliveredMessagesUniqueIds: …, transaction: transaction)`
where it called `replayFinalState`:

| # | constants removed | constants kept (still read) | call |
| --- | --- | --- | --- |
| 1 | accountManager, postbox, accountPeerId, mediaBox, network, auxiliaryMethods, messagesRemovedContext | events | `return replayer.applyReplay(AccountFinalState(…), policy: .unverifiedChannelReset, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)` after the `setState` |
| 2 | accountManager, auxiliaryMethods, messagesRemovedContext | queue, postbox, network, mediaBox (pre-cached resources), accountPeerId | `let replayedState = replayer.applyReplay(…, policy: .verified, …)`; the `if let replayedState` block keeps only its `return` |
| 3 | accountManager, auxiliaryMethods, mediaBox (its pre-cached resources use `postbox.mediaBox`), messagesRemovedContext | postbox, network, accountPeerId, queue | `return replayer.applyReplay(…, policy: .verified, …)` inside the `else` of the discard check |
| 4 | accountPeerId, accountManager, postbox, mediaBox, network, auxiliaryMethods, messagesRemovedContext | removePossiblyDeliveredMessagesUniqueIds | `return replayer.applyReplay(…, policy: .verified, …)` |
| 5 | same as 4 | removePossiblyDeliveredMessagesUniqueIds | same as 4 |
| 6 | accountManager, auxiliaryMethods, messagesRemovedContext | queue, postbox, network, mediaBox, accountPeerId | `let replayedState = replayer.applyReplay(…, policy: .verifiedKeepingStoredDate, …)` |

### Spec deviation: the transaction stays at the site

The spec says the helper replaces the copies of "transaction + deleted-ids bookkeeping + slow-replay log". It takes the
caller's `transaction` instead, and the six `postbox.transaction { }` boundaries stay byte-identical, because two sites
do other work in the same transaction: site 1 clears the invalidated-channel records before the replay (one atomic
commit), and site 3 decides `discard` inside its transaction. Hoisting that check out of the transaction would delete a
Postbox hop the queue's ordering has today; folding the `setState` into the helper would give it a site-specific flag.
`removePossiblyDeliveredMessagesUniqueIds` stays a parameter for the same reason: the sites read it at different times
(`[:]`; on the queue after the interpreter; at operation start; at the call), and the helper must not read it itself.

### Why behaviour is identical

- **Same work, same place, same thread.** `applyReplay` is a synchronous function called exactly where
  `replayFinalState` was, inside the same transaction closure; no dispatch is added or removed (the `deliverOn`/
  `Queue.async` rule is untouched: no signal operator is edited).
- **Same arguments.** Policy per R1's table; delivered ids passed from the site's unchanged read; `mediaBox` is
  `self.postbox.mediaBox`, the object every site passed (`Postbox.mediaBox` is a `let`); `encryptionProvider` is
  `network.encryptionProvider`, a `let` of a `let` (`Network.swift:907`), now read on the manager's queue when
  `replayer` is built instead of on the Postbox queue: the same object.
- **Same bookkeeping.** Both `MessagesRemovedContext` calls on a non-nil result with non-empty ids, inside the
  transaction, after the replay, at every site (sites 2 and 6 had the same condition nested). `MessagesRemovedContext`
  is lock-protected and its two adds return early on an empty list anyway.
- **Same captures, minus copies.** The transaction closures capture `replayer` (a struct of the same six references)
  instead of the individual constants; none captures `self` (sites 2, 3 and 6 keep their `[weak self]`). The replayer
  holds no reference to `Impl`, so no lifetime grows. No closure gains a capture list, so the Swift 6.4 shape
  (`[weak x]` local closure that also captures a `var`) cannot appear; site 1's escaping transaction closure still
  captures the `var finalMutableState`, as today.
- **Log only:** (a) site 1 had no slow-replay log; through the helper it logs one when its replay takes over a second
  (a diagnostic line, not sync behaviour, recorded here as a deliberate deviation from "keep each site's exact
  differences"); (b) sites 3, 5 and 6 timed the replay together with the two lock-and-union bookkeeping calls, sites 2
  and 4 the replay alone; the helper times the replay alone. A difference of microseconds against a 1.0 s threshold.

## Edits

Apply with `apply_task.py . R2 --check`, `--tests`, `--prod` (after R1). `tasks-R.json` entry `R2`: one new test file
and 13 replacements:

1. `AccountStateManager.swift`: `private var replayer` inserted after `let messagesRemovedContext: MessagesRemovedContext`.
2. Site 1: the constants through `return result` (`:737-775`) become `let replayer`, `let events`, the unchanged
   transaction opening and `setState` block, and `return replayer.applyReplay(AccountFinalState(…), policy:
   .unverifiedChannelReset, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)`.
3. Site 2 constants (`:836-842`); 4. site 2 `let startTime` through the log block (`:936-941`) becomes one
   `let replayedState = replayer.applyReplay(…)` line; 5. site 2's nested bookkeeping and the blank line after it
   (`:944-948`) are deleted.
6. Site 3 constants (`:1079-1086`); 7. site 3 `let startTime` through `return result` (`:1105-1117`) becomes one
   `return replayer.applyReplay(…)`.
8. Site 4 constants through `return result` (`:1393-1414`).
9. Site 5 constants through `return result` (`:1445-1467`).
10. Site 6 constants (`:1477-1483`); 11. site 6 `let startTime` through the log block (`:1546-1569`) becomes one
    `let replayedState = replayer.applyReplay(…)` line.
12-13. `StateReplayPolicy.swift`: `import Postbox` and `import EncryptionProvider` after `import Foundation`;
    `FinalStateReplayer` appended after `ReplayPolicy`.

No `move_*.py`: the bodies shrink in place.

## Tests

New file `submodules/TelegramCore/Tests/StateSync/FinalStateReplayerTests.swift`, a direct test of the seam (the
spec allows one): no harness test observes the replay's `MessagesRemovedContext` bookkeeping (the
`synchronouslyIsMessageDeleted…` assertions in `ConfirmationDeletionEventTests` cover B3's confirmation path only),
and none makes a verified replay fail. It drives the helper over the harness's Postbox without a state manager, so it
does not depend on the operation queue.

```swift
import Foundation
import XCTest
import SwiftSignalKit
import Postbox
@testable import TelegramCore

/// `FinalStateReplayer.applyReplay` (state-sync seam 5), the one way a final state is replayed, driven directly over
/// the harness's Postbox without a state manager. An applied replay records the messages it deleted in the
/// `MessagesRemovedContext` it was given, inside its own transaction; a replay that `ReplayPolicy.verifiesTransaction`
/// refuses writes nothing and records nothing, and the channel reset's policy replays the same state unverified.
final class FinalStateReplayerTests: StateSyncTestCase {
    private func makeReplayer(_ messagesRemovedContext: MessagesRemovedContext) -> FinalStateReplayer {
        return FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: messagesRemovedContext)
    }

    /// A final state built over a snapshot whose account state is `snapshot`: it deletes `id` and moves the account
    /// state to the next pts.
    private func finalState(snapshot: AuthorizedAccountState.State, deleting id: MessageId) -> AccountFinalState {
        let initialState = AccountInitialState(state: snapshot, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.deleteMessages([id])
        state.updateState(AuthorizedAccountState.State(pts: snapshot.pts + 1, qts: snapshot.qts, date: snapshot.date, seq: snapshot.seq))
        return AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
    }

    func testAnAppliedReplayRecordsWhatItDeleted() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        let deletedId = self.messageId(channel, 10)
        let removed = MessagesRemovedContext()
        let replayer = self.makeReplayer(removed)
        let finalState = self.finalState(snapshot: self.state(pts: 100), deleting: deletedId)

        let deletedIds = self.fixture.transaction { transaction -> [DeletedMessageId]? in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)?.deletedMessageIds
        } ?? nil

        XCTAssertEqual(deletedIds, [DeletedMessageId.messageId(deletedId)])
        XCTAssertNil(self.fixture.message(deletedId))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 101)
        XCTAssertEqual(removed.synchronouslyIsMessageDeletedRemotely(ids: [deletedId]), [deletedId])
        XCTAssertEqual(removed.synchronouslyIsMessageDeletedInteractively(ids: [deletedId]), [deletedId])
    }

    func testAVerifiedReplayOfAStaleStateIsRefusedAndTheChannelResetPolicyReplaysIt() {
        self.fixture.seedAccount(state: self.state(pts: 105))
        let channel = self.seedChannel(300, pts: 50, storedMessageId: 10)
        let deletedId = self.messageId(channel, 10)
        let removed = MessagesRemovedContext()
        let replayer = self.makeReplayer(removed)
        // Built over pts 100; the stored account state has moved on to 105 since.
        let finalState = self.finalState(snapshot: self.state(pts: 100), deleting: deletedId)

        let refused = self.fixture.transaction { transaction -> Bool in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction) == nil
        }
        XCTAssertEqual(refused, true)
        XCTAssertNotNil(self.fixture.message(deletedId))
        XCTAssertEqual(self.fixture.accountState()?.state?.pts, 105)
        XCTAssertEqual(removed.synchronouslyIsMessageDeletedRemotely(ids: [deletedId]), [])
        XCTAssertEqual(removed.synchronouslyIsMessageDeletedInteractively(ids: [deletedId]), [])

        let deletedIds = self.fixture.transaction { transaction -> [DeletedMessageId]? in
            return replayer.applyReplay(finalState, policy: .unverifiedChannelReset, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction)?.deletedMessageIds
        } ?? nil
        XCTAssertEqual(deletedIds, [DeletedMessageId.messageId(deletedId)])
        XCTAssertNil(self.fixture.message(deletedId))
        XCTAssertEqual(removed.synchronouslyIsMessageDeletedRemotely(ids: [deletedId]), [deletedId])
    }
}
```

Notes for whoever runs it first: the deletion is a channel message (`.DeleteMessages`, named `.messageId(id)` by the
replay, which is also how `synchronouslyIsMessageDeletedRemotely` names a channel id; a user-chat id would be looked up
as `.global`). The refused replay fails `verifyTransaction` on `.UpdateState` (stored pts 105, snapshot 100) before
any write. These tests compile only against R2's production code, so there is no RED run on the old code: they are the
seam's own tests, not characterization pins. `StateSyncTestCase.tearDown` fails a test whose Postbox outlives
`close()`; with only `.DeleteMessages` and `.UpdateState` in the final state the replay's fire-and-forget side work
should all be skipped, but if a first run fails with "the Postbox was still retained", the retainer is a side signal
the replay started inside the transaction, not the helper: find it rather than set `retainedPostboxAtCloseReason`.
The test labels were checked against the tree after S1-S3 and O1-O3 (scratch, 2026-10-16); they were parsed, not
type-checked.

```sh
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R2 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R2 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage3/apply_task.py . R2 --prod
git grep -n "replayFinalState(" -- submodules/TelegramCore/Sources   # the declaration and FinalStateReplayer only
git grep -n "addIsMessagesDeleted" -- submodules/TelegramCore/Sources   # the class, FinalStateReplayer, B3's note only
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

## Expected count

+2 (`FinalStateReplayerTests`: 2): 505 (503 after O3 and R1).

## Equivalence checks

Line by line against the "Today" table:

- Every `postbox.transaction {` / `self.postbox.transaction {` line of the six sites is unchanged in the diff, and so
  is every line that reads `removePossiblyDeliveredMessagesUniqueIds`.
- Site 1: `setState(state.withInvalidatedChannels([]))` still precedes the replay in the same closure; policy
  `.unverifiedChannelReset`; delivered ids `[:]`.
- Site 3: the discard check (`if finalState.discard { return nil }`, `finalState.followUp == .discard` after O3) still
  precedes the replay in the same closure.
- Sites 2 and 6: the `if let replayedState = replayedState { return … } else { return … }` that O owns is unchanged
  apart from losing its nested bookkeeping block.
- The helper's `replayFinalState` call passes the same nine values the site passed (with `policy:` from R1).
- Each removed constant has no other reader in its case/function (a build with warnings-as-errors fails on a kept
  constant nobody reads; a removed constant still read fails to compile). Checked in scratch for all six regions.
- The log text is byte-identical; site 1 gains it (log only); the timed window is the replay alone.
- No new `deliverOn`, `Queue.async`, `start`, capture list or `self` capture anywhere in the diff.

## Cross-area note

R runs after O. This task's anchors in O's closures are the replay blocks only, never the tuple types or `return (…)`
lines: `AccountStateManager.swift:836-842` and `:936-941` + `:944-948` (pollDifference), `:1477-1483` and `:1546-1569`
(standalonePollDifference), as R1 leaves them. If O re-indents or rewrites any of those lines, re-anchor entries 3-5
and 10-11 on O's text; the replacement text itself does not depend on O. Checked in scratch against O1-O3 as drafted
on 2026-10-16: they leave those lines intact, and after R2 the two sites read
`let replayedState = replayer.applyReplay(…)` followed by O's `return .applied(replayedState, isSlice: isSlice)` /
`return .replayRejected`.

## Commit message

```
TelegramCore: one FinalStateReplayer.applyReplay for every replay site

Six places replayed a final state by hand: capture the account's
constants, call replayFinalState, add the deleted ids to
MessagesRemovedContext and log a replay slower than a second.
FinalStateReplayer holds the constants (AccountStateManager.Impl hands
one out) and applyReplay does the three steps inside the caller's
transaction. Each site keeps its transaction, its policy, its delivered
message ids and what else it does there: the channel reset still clears
its invalidated-channel records first, a discarded batch still replays
nothing. The channel reset now also logs a slow replay, and the timing
covers the replay alone at every site; nothing else changes.

FinalStateReplayerTests drives the helper directly: an applied replay
records its deletions, a refused one records nothing, and the channel
reset's policy replays what verification refuses.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
