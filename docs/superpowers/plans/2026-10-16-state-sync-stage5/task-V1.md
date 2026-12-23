# V1: `ReplayRejection` names the three verification checks

Stage 5, task 1 of 7 (V1 → P1 → C1 → M1 → B1 → F1 → S1). Runs on the plan base (code identical to `061f30d1d8`).
Binding design: `design.md` sections 0 (ruling 7), 1.1, 1.2, 2/V1, 5.2, 7.3, 7.12, 9.2-9.4.

## Goal

Spec 4.2 `verify` ("returns `ReplayRejection?` (missing peer / account state changed / channel pts changed), logged;
callers treat a rejection exactly as today's `nil`") and spec 4.3 ("`verifyTransaction`'s three checks become named
predicates"). `private func verifyTransaction(_:finalState:) -> Bool` in `StateReplay.swift` becomes
`enum ReplayRejection` in a new file `Sources/State/Sync/StateReplayVerification.swift`: three cases, a `verify` that
runs the checks in today's order with today's logs, and four named predicates (`missingPeerIds`, `statesMoved`,
`accountStateMatches`, `channelStateMatches`). `replayFinalState` logs `"failed to verify final state"` and returns nil
on any rejection, exactly as today, so `FinalStateReplayer.applyReplay` and its callers do not change (five call
sites; design 9.3's "six callers" counts `DifferencePolicy`'s one site once per poller). No
behaviour change; six unit tests pin the checks, their order and their precedence.

## Today (`061f30d1d8`)

`submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`:
- `:44-107` `private func verifyTransaction(_ transaction: Transaction, finalState: AccountMutableState) -> Bool`,
  `:108` the blank line after it (`''`). In order:
  - `:45-46` `hadUpdateState`, `channelsWithUpdatedStates`;
  - `:48-53` the missing-peer loop over `finalState.initialState.peerIds` (a `Set`), testing `finalState.peers[peerId]`;
  - `:55-58` if any is missing: `Logger.shared.log("State", "missing peers \(missingPeerIds)")` (`:56`), `return false`;
  - `:60-69` the operation scan: `.UpdateChannelState(peerId, _)` inserts into the set, `.UpdateState` sets the flag;
  - `:73-87` only with an `.UpdateState`: `getState()` once, `previousState == currentState` when a state is stored,
    else no match; a mismatch logs `:84` (`".UpdateState previous state \(previousState) doesn't match current state
    \(String(describing: currentState))"`) and sets `failed`;
  - `:89-104` for each channel of the set, in the set's order: `getPeerChatState` once, the pts comparison
    (`if let … as? ChannelState, let previousState { pts == pts } else if both nil { match }`); a mismatch logs `:101`
    and sets `failed`; every channel is checked even after a failure;
  - `:106` `return !failed`.
- `:337-343` the verify block of `replayFinalState`; `:344` is `'    '` (four spaces), then the locals.

```swift
    if policy.verifiesTransaction {
        let verified = verifyTransaction(transaction, finalState: finalState.state)
        if !verified {
            Logger.shared.log("State", "failed to verify final state")
            return nil
        }
    }
```

Comments that name `verifyTransaction`: `StateReplayPolicy.swift:8` and `:24`, `SyncSnapshot.swift:115` and `:418`; two
test doc comments (`PinnedForumTopicsPeerTests.swift:16`, `:51`) stay (design 10.3: prose in tests is stage 6's).

Callers of the replay: `FinalStateReplayer.applyReplay` (`Sync/FinalStateReplayer.swift:23`, the call at `:25`), and
its callers `AccountStateManager.swift:602`, `AccountStateManager+ProcessBatch.swift:37`,
`AccountStateManager+ReplayPrebuilt.swift:21`, `ChannelResetCoordinator.swift:210`, `Sync/DifferencePolicy.swift:117`.
None changes.

## Design

### New file `Sources/State/Sync/StateReplayVerification.swift` (design 1.2, exact text)

```swift
import Foundation
import Postbox

/// Why `replayFinalState` refused a final state built from a snapshot of the stored state (`ReplayPolicy.verified`,
/// `.verifiedKeepingStoredDate`): something the snapshot was taken over has moved since. A refused replay writes
/// nothing; `replayFinalState` returns nil for it, and `FinalStateReplayer.applyReplay`'s callers handle that nil
/// (a getDifference follows).
enum ReplayRejection: Equatable {
    /// Peers the snapshot was taken for (`initialState.peerIds`) that the final state's `peers` does not hold, in the
    /// set's iteration order. Checked first: when one is missing, no stored state is read.
    case missingPeers([PeerId])
    /// The replay moves the account state (an `.UpdateState`) and the stored account state is not the snapshot's, or
    /// there is none. Reported over `.channelStateChanged` when both hold; every channel is still checked and logged.
    case accountStateChanged
    /// Channels whose state the replay moves (an `.UpdateChannelState`) whose stored pts is not the snapshot's, or
    /// with a stored state the snapshot had not, or the reverse; in the order they were checked.
    case channelStateChanged([PeerId])

    /// The three checks, in this order and with these logs: the missing peers; then, when the replay moves the account
    /// state, the stored account state against the snapshot's; then each channel whose state the replay moves. nil:
    /// the replay may go ahead.
    static func verify(_ transaction: Transaction, finalState: AccountMutableState) -> ReplayRejection? {
        let missingPeerIds = ReplayRejection.missingPeerIds(finalState.initialState.peerIds, in: finalState.peers)
        if !missingPeerIds.isEmpty {
            Logger.shared.log("State", "missing peers \(missingPeerIds)")
            return .missingPeers(missingPeerIds)
        }

        let moved = ReplayRejection.statesMoved(by: finalState.operations)

        var accountStateChanged = false
        if moved.accountState {
            let currentState = (transaction.getState() as? AuthorizedAccountState)?.state
            let previousState = finalState.initialState.state
            if !ReplayRejection.accountStateMatches(stored: currentState, snapshot: previousState) {
                Logger.shared.log("State", ".UpdateState previous state \(previousState) doesn't match current state \(String(describing: currentState))")
                accountStateChanged = true
            }
        }

        var changedChannelIds: [PeerId] = []
        for peerId in moved.channels {
            let currentState = transaction.getPeerChatState(peerId)
            let previousState = finalState.initialState.channelStates[peerId]
            if !ReplayRejection.channelStateMatches(stored: currentState, snapshot: previousState) {
                Logger.shared.log("State", ".UpdateChannelState for \(peerId), previous state \(String(describing: previousState)) doesn't match current state \(String(describing: currentState))")
                changedChannelIds.append(peerId)
            }
        }

        if accountStateChanged {
            return .accountStateChanged
        } else if !changedChannelIds.isEmpty {
            return .channelStateChanged(changedChannelIds)
        } else {
            return nil
        }
    }

    /// The ids of `peerIds` that `peers` does not hold, in `peerIds`' iteration order.
    static func missingPeerIds(_ peerIds: Set<PeerId>, in peers: [PeerId: Peer]) -> [PeerId] {
        var missingPeerIds: [PeerId] = []
        for peerId in peerIds {
            if peers[peerId] == nil {
                missingPeerIds.append(peerId)
            }
        }
        return missingPeerIds
    }

    /// Whether `operations` move the account state (an `.UpdateState`), and the channels whose state they move (an
    /// `.UpdateChannelState`), inserted in operation order.
    static func statesMoved(by operations: [AccountStateMutationOperation]) -> (accountState: Bool, channels: Set<PeerId>) {
        var hadUpdateState = false
        var channelsWithUpdatedStates = Set<PeerId>()
        for operation in operations {
            switch operation {
                case let .UpdateChannelState(peerId, _):
                    channelsWithUpdatedStates.insert(peerId)
                case .UpdateState:
                    hadUpdateState = true
                default:
                    break
            }
        }
        return (hadUpdateState, channelsWithUpdatedStates)
    }

    /// The stored account state is the snapshot's. No stored state never matches.
    static func accountStateMatches(stored: AuthorizedAccountState.State?, snapshot: AuthorizedAccountState.State) -> Bool {
        if let stored = stored {
            return snapshot == stored
        } else {
            return false
        }
    }

    /// The stored channel state has the snapshot's pts, or neither has a state. A stored state that is not a
    /// `ChannelState` never matches.
    static func channelStateMatches(stored: PeerChatState?, snapshot: AccountStateChannelState?) -> Bool {
        if let stored = stored as? ChannelState, let snapshot = snapshot {
            return stored.pts == snapshot.pts
        } else if stored == nil && snapshot == nil {
            return true
        } else {
            return false
        }
    }
}
```

### The caller (`replayFinalState`, design 1.1 "V1"), exact text replacing `:337-343`

```swift
    if policy.verifiesTransaction, ReplayRejection.verify(transaction, finalState: finalState.state) != nil {
        Logger.shared.log("State", "failed to verify final state")
        return nil
    }
```

followed by the base's `:344` (`'    '`) and the rest of the function, untouched. P1 and C1 locate this block
structurally (design 5.3.3: the body's first statement, an `if` whose first stripped line starts with
`if policy.verifiesTransaction` and whose block ends with `return nil`) and copy it as text. `!= nil`, not
`if let rejection`: an unused binding is a warning, hence an error under `-warnings-as-errors`; the value is not logged
(ruling 7) and is read only by the tests.

### Site mapping (old → new) and why each is identical

| Old (`StateReplay.swift`) | New (`StateReplayVerification.swift`) | Why identical |
| --- | --- | --- |
| `:45-46` the two scan locals | `statesMoved(by:)`'s two locals | same types, same initial values; built after the missing-peer check, as before (both pure, so their relative order is not observable either) |
| `:48-53` missing-peer loop | `missingPeerIds(_:in:)` | iterates the same `Set<PeerId>` (`finalState.initialState.peerIds`, passed by value: the copy shares the set's storage, so the order is the same), the same subscript test on the same dictionary (passed by value) and the same appends |
| `:55-58` log and `return false` | `verify`'s first `if`: the same log, `return .missingPeers(missingPeerIds)` | same string, same interpolated `[PeerId]`; returns before any transaction read, as before; non-nil, so the caller logs and returns nil as it did for `false` |
| `:60-69` the scan | `statesMoved(by:)`, called after the missing-peer check | the same `switch` with the same three arms (the body is verbatim, including its 12/16-space indentation); the set gets the same inserts in the same order, so the channel loop runs in the same order |
| `:73-87` the account check | `if moved.accountState { … }` | `getState()` read only when an `.UpdateState` exists, once; `accountStateMatches` is `previousState == currentState` when a state is stored (`snapshot == stored`: same operands, same order) and `false` otherwise; the log string is byte-identical and interpolates the same two values; `failed = true` becomes `accountStateChanged = true` |
| `:89-104` the channel loop | `for peerId in moved.channels { … }` | the same order of reads per channel (`getPeerChatState(peerId)` first, then `channelStates[peerId]`, a pure read); `channelStateMatches` is the same three-way test (`:93-99`); the same log; every channel is checked and logged whatever the account check said, as before (`failed = true` becomes an append) |
| `:106` `return !failed` | the last `if`: `.accountStateChanged`, else `.channelStateChanged(ids)`, else nil | non-nil exactly when `failed` was true (a mismatch either sets the flag or appends); which case is returned is new information only the tests read |
| `:337-343` the caller | the four-line `if policy.verifiesTransaction, … != nil` | `verifiesTransaction` is still read first and `verify` runs only when it is true (the `,` condition short-circuits like the nested `if`); the same log and `return nil` |

### Subtle points

- **Transaction calls: none moves, none is added.** `getState()` only with an `.UpdateState`, then `getPeerChatState`
  once per moved channel in the set's order — exactly `:75` and `:90`. Nothing is read when a peer is missing.
- **Log strings byte-identical, none added or removed** (ruling 7, hazard 12): the four strings move or stay as they
  are; the rejection itself is not logged (design 10.2).
- **Both-fail precedence (spec deviation 9.2):** today both the account and a channel check can fail in one call and
  both log. The three cases cannot say both, so `verify` reports `.accountStateChanged`; every channel is still checked
  and logged, so the log is the same.
- **The scan's `switch` keeps its odd indentation** (labels at 16 inside a function at 8): verbatim body, re-homed.
  `default: break` binds to the `switch` (no loop label), as before.
- **No escaping closure, no capture**: `verify` and the predicates are `static` and synchronous.
- **`stored == nil` on `PeerChatState?`** (a protocol existential, not `Equatable`) compiles through
  `_OptionalNilComparisonType`, as `:97`'s `currentState == nil` did.
- **Visibility:** `ReplayRejection` and its members are internal (ruling 10); `verifyTransaction` was `private` and is
  deleted, so nothing else in the module named it (grep below). Nothing public changes.
- **`-warnings-as-errors`:** every local is read; the caller's `!= nil` leaves no unused binding; the tuple's labels
  are the return type's (an unlabelled tuple converts to it).
- **Telegram-Mac:** new internal file under `Sources/` (globbed by both builds), Foundation + Postbox only.

## Edits

`tasks-VB.json`, entry `V1`:
- 6 production replacements:
  1. `StateReplay.swift`: delete `:44-108` (`verifyTransaction`, from `private func verifyTransaction(` to its closing
     `}`, and the `''` after it; `:43`'s `''` stays as the one blank line before `private final class
     OptimizeAddMessagesState {`);
  2. `StateReplay.swift`: `:337-343` → the four lines above (`:344` is not part of the anchor);
  3. `StateReplayPolicy.swift:8-11` → the same words with `verifyTransaction` → `ReplayRejection.verify`, rewrapped by
     pushing trailing words down until every line is ≤ 120 (`:8` would be 124): four lines change, `:12` on is as it was;
  4. `StateReplayPolicy.swift:24` → the name only (101 columns);
  5. `SyncSnapshot.swift:115-116` → the name, and `refused` moved down (`:115` would be 123);
  6. `SyncSnapshot.swift:418` → the name only (97 columns).
- new production file `Sources/State/Sync/StateReplayVerification.swift` (above);
- new test file `Tests/StateSync/ReplayRejectionTests.swift` (below).

The comment edits after V1 (exact):

```swift
    /// The final state was built from a snapshot of the stored state: `ReplayRejection.verify` runs first and the
    /// replay is refused (nil, nothing written) unless every peer the snapshot was taken for is in the final state's
    /// `peers`, the stored account state still equals the snapshot's when the replay moves it (`.UpdateState`), and
    /// each channel whose state the replay moves (`.UpdateChannelState`) still has the snapshot's pts, or neither has a
    /// state. The account state is stored as the final state carries it. Used by the operation queue's getDifference
…
    /// Whether `replayFinalState` runs `ReplayRejection.verify` first and returns nil when it fails.
```

```swift
/// refuse the batch: in `peerIds` it did (`ReplayRejection.verify`, "missing peers"), and on the difference path a
/// refused replay polls again at once, from the same pts, to the same refusal.
…
/// in neither Postbox nor the batch's own chats and users (`ReplayRejection.verify`, which reads
```

Commands (worktree root):

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . V1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . V1 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . V1 --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

No suite run after `--tests` alone: the new tests name `ReplayRejection`, which only `--prod` adds, so they cannot
compile before it (design section 2; stage 4's ruling 7).

## Tests

`submodules/TelegramCore/Tests/StateSync/ReplayRejectionTests.swift` (new, +6). The stored state is seeded with
`self.fixture.seedAccount(state:)` and `self.seedChannel(_:pts:storedMessageId:)`; final states are built as in
`FinalStateReplayerTests` (`AccountInitialState` + `AccountMutableState`, operations appended to `state.operations`
directly); `verify` runs inside `self.fixture.transaction` (`T?` with `T = ReplayRejection?`, flattened with `?? nil`).
No state manager is built, so `tearDown`'s Postbox-release check applies as in `FinalStateReplayerTests`.

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `ReplayRejection` (stage 5, task V1): the three checks a verified replay runs before it writes anything, in their
/// order and with their precedence, driven over the harness's Postbox without a state manager; and the predicates
/// they are made of. A final state is built as `FinalStateReplayerTests` builds one, its operations appended directly.
final class ReplayRejectionTests: StateSyncTestCase {
    /// A final state over a snapshot whose account state is `snapshot`, taken for `peerIds` with `channelStates`. It
    /// holds no peers and exactly `operations`.
    private func finalState(snapshot: AuthorizedAccountState.State, peerIds: Set<PeerId> = Set(), channelStates: [PeerId: AccountStateChannelState] = [:], operations: [AccountStateMutationOperation]) -> AccountMutableState {
        let initialState = AccountInitialState(state: snapshot, peerIds: peerIds, peerIdsRequiringLocalChatState: Set(), channelStates: channelStates, peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.operations.append(contentsOf: operations)
        return state
    }

    /// `ReplayRejection.verify` of `finalState`, run in a transaction over the stored state.
    private func verify(_ finalState: AccountMutableState) -> ReplayRejection? {
        return self.fixture.transaction { transaction -> ReplayRejection? in
            return ReplayRejection.verify(transaction, finalState: finalState)
        } ?? nil
    }

    func testMissingPeersAreReportedBeforeAnyStateIsRead() {
        self.fixture.seedAccount(state: self.state(pts: 105))
        let user = StateSyncFixture.userPeerId(2000)
        // The account state moved as well (stored 105, snapshot 100): the missing peer is reported, and only it.
        let finalState = self.finalState(snapshot: self.state(pts: 100), peerIds: [user], operations: [.UpdateState(self.state(pts: 101))])

        XCTAssertEqual(self.verify(finalState), .missingPeers([user]))
    }

    func testAMovedAccountStateIsReportedOverAMovedChannel() {
        self.fixture.seedAccount(state: self.state(pts: 105))
        let channel = self.seedChannel(300, pts: 50, storedMessageId: nil)
        // Both checks fail: the stored account state is 105 against the snapshot's 100, the channel 50 against 40.
        let finalState = self.finalState(snapshot: self.state(pts: 100), channelStates: [channel: AccountStateChannelState(pts: 40)], operations: [.UpdateState(self.state(pts: 101)), .UpdateChannelState(channel, 41)])

        XCTAssertEqual(self.verify(finalState), .accountStateChanged)
    }

    func testChannelsWhosePtsMovedAreReported() {
        self.fixture.seedAccount(state: self.state(pts: 100))
        let moved = self.seedChannel(300, pts: 50, storedMessageId: nil)
        let unmoved = self.seedChannel(301, pts: 60, storedMessageId: nil)
        let finalState = self.finalState(snapshot: self.state(pts: 100), channelStates: [moved: AccountStateChannelState(pts: 40), unmoved: AccountStateChannelState(pts: 60)], operations: [.UpdateState(self.state(pts: 101)), .UpdateChannelState(moved, 41), .UpdateChannelState(unmoved, 61)])

        XCTAssertEqual(self.verify(finalState), .channelStateChanged([moved]))
    }

    func testAStateNothingMovedUnderIsAccepted() {
        // The stored account state moved (105 against 100), but the replay does not move it: no `.UpdateState`.
        self.fixture.seedAccount(state: self.state(pts: 105))
        // A channel with no stored state, and none in the snapshot either.
        let channel = self.seedChannel(300, pts: nil, storedMessageId: nil)
        let finalState = self.finalState(snapshot: self.state(pts: 100), operations: [.UpdateChannelState(channel, 1)])

        XCTAssertNil(self.verify(finalState))
    }

    func testStoredStatesMatchTheSnapshotOnlyWhenEqual() {
        let snapshot = self.state(pts: 100)
        XCTAssertFalse(ReplayRejection.accountStateMatches(stored: nil, snapshot: snapshot))
        XCTAssertTrue(ReplayRejection.accountStateMatches(stored: self.state(pts: 100), snapshot: snapshot))
        XCTAssertFalse(ReplayRejection.accountStateMatches(stored: self.state(pts: 105), snapshot: snapshot))

        let stored = ChannelState(pts: 40, invalidatedPts: nil, synchronizedUntilMessageId: nil)
        XCTAssertTrue(ReplayRejection.channelStateMatches(stored: stored, snapshot: AccountStateChannelState(pts: 40)))
        XCTAssertFalse(ReplayRejection.channelStateMatches(stored: stored, snapshot: AccountStateChannelState(pts: 41)))
        XCTAssertTrue(ReplayRejection.channelStateMatches(stored: nil, snapshot: nil))
        XCTAssertFalse(ReplayRejection.channelStateMatches(stored: nil, snapshot: AccountStateChannelState(pts: 40)))
        XCTAssertFalse(ReplayRejection.channelStateMatches(stored: stored, snapshot: nil))
    }

    func testStatesMovedByCollectsTheStateOperations() {
        let user = StateSyncFixture.userPeerId(2000)
        let c = StateSyncFixture.channelPeerId(300)
        let d = StateSyncFixture.channelPeerId(301)
        let operations: [AccountStateMutationOperation] = [.ReadInbox(self.messageId(user, 5)), .UpdateChannelState(c, 1), .UpdateChannelState(d, 2), .UpdateChannelState(c, 3)]

        let moved = ReplayRejection.statesMoved(by: operations)
        XCTAssertFalse(moved.accountState)
        XCTAssertEqual(moved.channels, [c, d])

        let movedWithAccountState = ReplayRejection.statesMoved(by: operations + [.UpdateState(self.state(pts: 101))])
        XCTAssertTrue(movedWithAccountState.accountState)
        XCTAssertEqual(movedWithAccountState.channels, [c, d])
    }
}
```

What each test pins (for the stage-end mutation check: break the line, see the test fail, revert):

| Test | Fails when |
| --- | --- |
| `testMissingPeersAreReportedBeforeAnyStateIsRead` | the missing-peer check moves after the account check, or stops testing `peers` (`.accountStateChanged` or nil instead) |
| `testAMovedAccountStateIsReportedOverAMovedChannel` | the final `if` reports channels first (`.channelStateChanged`), or the account comparison is lost |
| `testChannelsWhosePtsMovedAreReported` | the pts comparison is inverted or dropped, or a matched channel is appended |
| `testAStateNothingMovedUnderIsAccepted` | the account check runs without an `.UpdateState`, or nil/nil stops matching |
| `testStoredStatesMatchTheSnapshotOnlyWhenEqual` | any branch of the two predicates changes |
| `testStatesMovedByCollectsTheStateOperations` | the scan collects the wrong constructor, or never sets the flag |

## Expected count

530 → **536** (+6), 0 failures.

## Equivalence checks

Counts are matching lines, checked on `061f30d1d8` (Before) and on V1's output (After, on a scratch copy with the new
files `git add`ed; run after the commit, or pass `--untracked`):

| Check | Before | After |
| --- | --- | --- |
| `git grep -nP '\bverifyTransaction\b' -- submodules/TelegramCore` (after: the two test doc comments, design 10.3) | 8 | 2 |
| `git grep -nP 'ReplayRejection\.verify\(' -- submodules/TelegramCore/Sources` (the caller) | 0 | 1 |
| `git grep -nP '\bReplayRejection\b' -- submodules/TelegramCore/Sources` | 0 | 11 |
| `git grep -nP '^    if policy\.verifiesTransaction, ReplayRejection\.verify\(transaction, finalState: finalState\.state\) != nil \{$' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift` | 0 | 1 |
| `git grep -nP '\bverifiesTransaction\b' -- submodules/TelegramCore/Sources` | 3 | 3 |
| `git grep -nP 'transaction\.getState\(\)' -- 'submodules/TelegramCore/Sources/State/Sync/StateReplay*.swift'` (one moved into the new file) | 3 | 3 |
| `git grep -nP 'transaction\.getPeerChatState\(' -- 'submodules/TelegramCore/Sources/State/Sync/StateReplay*.swift'` (one moved) | 8 | 8 |
| `git grep -nP 'Logger\.shared\.log\("State", ' -- 'submodules/TelegramCore/Sources/State/Sync/StateReplay*.swift'` (three moved) | 12 | 12 |
| `git grep -hP 'Logger\.shared\.log\("State", "(failed to verify\|missing peers\|\.UpdateState previous\|\.UpdateChannelState for)' -- submodules/TelegramCore/Sources \| sed 's/^ *//' \| sort \| shasum` (the four lines, stripped) | `e2cdc7bc…` | `e2cdc7bc…` (same) |
| `git grep -hP '\b(public\|open)\b' -- submodules/TelegramCore/Sources \| sort \| shasum` | `3f86690c…` | `3f86690c…` (same) |

(In the table `\|` is a literal `|`: type the commands with plain pipes and alternations.)

Read:
1. The new file against `:44-107` line by line with the site mapping above: the three log lines byte-identical, the
   scan's `switch` verbatim, the two reads in the same places.
2. `StateReplay.swift`'s diff is exactly the deletion of `:44-108` and the seven-to-four-line caller; `:43`'s `''` and
   `:344`'s `'    '` are untouched.
3. The comment diffs change no word other than the name (`git diff --word-diff` shows only
   `[-verifyTransaction-]{+ReplayRejection.verify+}`, plus the moved words at the line breaks).

Verified on a scratch copy of the base (2026-10-16): `--check`, `--tests`, `--prod` succeed; a second `--check`
refuses (the test file exists); `xcrun swiftc -parse` on the five changed/new files; the module typecheck of
`Sources` with the build's flags and `-warnings-as-errors` exits 0, `--sil` exits 0, and the test target typechecks
against the emitted module (exit 0; its only warnings are the two pre-existing ones in
`ResetBackoffTeardownTests.swift:64` and `StateSyncFixture.swift:479`). On V1's output, the real `move_P1.py` (`--dry-run`,
then the run) and P1's JSON, then `move_C1.py`, succeed: both locate V1's verify block structurally and keep it as
written.

## Design deviations

None.

## Commit message

```
TelegramCore: ReplayRejection names replayFinalState's three verification checks

verifyTransaction answered a Bool after running three checks: every peer
the snapshot was taken for is in the final state's peers; when the
replay moves the account state, the stored state is the snapshot's; each
channel whose state the replay moves still has the snapshot's pts.
ReplayRejection (Sync/StateReplayVerification.swift) names them: three
cases, verify running the checks in the same order with the same reads
and the same log lines, and the four predicates it is made of. The
missing peers are still checked first and return at once; the account
state is the one reported when it and a channel both moved, and every
channel is still checked and logged. replayFinalState logs "failed to
verify final state" and returns nil on any rejection, as before, so no
caller changes. No behaviour change; six unit tests pin the checks, their
order and their precedence.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
