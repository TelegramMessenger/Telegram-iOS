# P1: `ReplayPrepass.prepare` holds what the replay does before its first operation

Area C, task 1 of 2 (stage 5 task 2 of 7, after V1). Mechanism: `move_P1.py` (the move and the new file), then two
exact edits and the new test file from `tasks-C.json` (entry `P1`). The design is `design.md` sections 1.1, 1.3,
2/P1, 5.2-5.3 and 7.3, 7.6, 7.11, 7.13; this page does not re-decide anything they fix.

## Goal

Spec 4.2, `prepare` returns `ReplayPrepass` (previous-state hole lower bounds, incoming ids not yet stored, read
maxima, wallet ids). Everything `replayFinalState` reads, and writes, before its first operation moves, verbatim and
in its order, into `static func prepare(transaction:finalState:)` of a new `struct ReplayPrepass`. The function gets the
seven values back under their old names (design ruling 3), so no line that reads them changes.

## Today (061f30d1d8, `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`)

`replayFinalState` is `:325-2634`; its body starts with the verify block `:337-343`, which V1 replaces with the
four-line `if policy.verifiesTransaction, ReplayRejection.verify(…) != nil { … }` (design 1.1). On the tree after V1
every line number below is 68 lower (V1 deletes `verifyTransaction`, `:44-108`, and shortens the block by 3).

The prologue, `:344-577`, between the verify block and the content loop
`:578 for operation in optimizedOperations(finalState.state.operations) {`, interleaves pure declarations with the
work done before any operation:

| # | Base | Statement | What it does |
|---|---|---|---|
| 1 | 367 | `var peerActivityTimestamps: [PeerId: Int32] = [:]` | pure; filled by 9, then by `.ReadOutbox` (`:975`), persisted at `:2032-2034` |
| 2 | 385 | `var holesFromPreviousStateMessageIds: [MessageId] = []` | pure; filled by 4, read at `:1988` |
| 3 | 387-395 | `for (id, story) in finalState.state.preCachedStories {` | **writes**: `transaction.setStory` (`:391`, `:394`) |
| 4 | 397-415 | `for (peerId, namespaces) in finalState.state.namespacesWithHolesFromPreviousState {` | **reads**: `getPeerChatState` (`:400`), `getTopPeerMessageId` (`:406`) |
| 5 | 417 | `var wasOperationScheduledMessageIds: [MessageId] = []` | pure |
| 6 | 419 | `var readInboxCloudMessageIds: [PeerId: Int32] = [:]` | pure; filled by 9, read by `.AddMessages` (`:629`) |
| 7 | 421 | `var addedOperationIncomingMessageIds: [MessageId] = []` | pure |
| 8 | 422 | `var addedConferenceInvitationMessagesIds: [MessageId] = []` | pure; filled by 9, an event (`:2629`) |
| 9 | 452-522 | `for operation in finalState.state.operations {` | the pure scan of the operations **as built** (not batched); calls `recordPeerActivityTimestamp` (`:470`) |
| 10 | 523 | `var wasScheduledMessageIds:[MessageId] = []` | pure; filled by 12, an event (`:2595`) |
| 11 | 524 | `var addedIncomingMessageIds: [MessageId] = []` | pure; filled by 13, appended to at `:2424`, an event (`:2593`) |
| 12 | 527-534 | `if !wasOperationScheduledMessageIds.isEmpty {` | **reads**: `filterStoredMessageIds` (`:528`) |
| 13 | 535-542 | `if !addedOperationIncomingMessageIds.isEmpty {` | **reads**: `filterStoredMessageIds` (`:536`) |
| 14 | 576 | `let mappedWalletMessageIds = applyWalletTransferMessageIds(transaction: transaction, mappings: finalState.state.updatedOutgoingUniqueMessageIds)` | **reads and writes** pending wallet transfers (`TelegramEngine/Wallet/WalletPendingTransferMessages.swift:120-135`); read at `:2426` |

Between and around them stand the 43 accumulator declarations that C1 makes stored properties (`:345`, `:347-366`,
`:368-383`, `:450`, `:525`, `:544`, `:551`, `:557`, `:574`), `enum LiveTypingDraftUpdate` (`:424-448`),
`struct PeerIdAndMessageNamespace` (`:546-549`), `final class MessageThreadStatsRecord` (`:553-556`) and
`func addMessageThreadStatsDifference` (`:558-572`): declarations only, none touches the transaction.

`private func recordPeerActivityTimestamp(` (`:208`) is the one file-private helper the moved statements call (from 9).
`AccountIntermediateState.swift:222-224` documents `namespacesWithHolesFromPreviousState` as read by
`replayFinalState` "after it stores the pre-cached stories and before it applies any operation".

## Design

### The new file, `Sources/State/Sync/StateReplayPrepass.swift`

StateReplay.swift's import block (`:1-6`, copied: `Foundation`, `Postbox`, `SwiftSignalKit`,
`internal import TelegramApi`, `MtProtoKit`, `EncryptionProvider`), `''`, then design 1.3's text exactly:

```swift
/// What `replayFinalState` reads, and writes, before it applies any operation of a final state (`prepare`), in this
/// order: it stores the pre-cached stories, reads where each previous-state hole starts, scans the final state's
/// operations (as built, not batched) for the incoming messages, the read maxima and the conference invitations, asks
/// Postbox which of the incoming and was-scheduled messages are not stored yet, and resolves the pending wallet
/// transfers the final state's outgoing ids map. `ReplayContext` starts from these values.
struct ReplayPrepass {
    /// The latest message time of each author of an incoming, non-automatic message added at the top of its history.
    let peerActivityTimestamps: [PeerId: Int32]
    /// Where each previous-state hole starts: one above the channel's `synchronizedUntilMessageId` (cloud namespace)
    /// or else above the stored top message, 1 when there is neither. Read after the pre-cached stories are stored.
    let holesFromPreviousStateMessageIds: [MessageId]
    /// Each peer's highest cloud read-inbox id over the `.ReadInbox`, `.ResetIncomingReadState` and `.ResetReadState`.
    let readInboxCloudMessageIds: [PeerId: Int32]
    /// The incoming private-chat messages added at the top of their history that carry a conference-call invitation.
    let addedConferenceInvitationMessagesIds: [MessageId]
    /// The scheduled messages, now sent, added at the top of their history and not stored before the replay.
    let wasScheduledMessageIds: [MessageId]
    /// The incoming messages added at the top of their history and not stored before the replay.
    let addedIncomingMessageIds: [MessageId]
    /// The pending wallet transfers whose message id the final state's outgoing ids resolve.
    let mappedWalletMessageIds: [MessageId]

    static func prepare(transaction: Transaction, finalState: AccountFinalState) -> ReplayPrepass {
        <statements 1-14, verbatim, re-indented from 4 to 8>

        return ReplayPrepass(peerActivityTimestamps: peerActivityTimestamps, holesFromPreviousStateMessageIds: holesFromPreviousStateMessageIds, readInboxCloudMessageIds: readInboxCloudMessageIds, addedConferenceInvitationMessagesIds: addedConferenceInvitationMessagesIds, wasScheduledMessageIds: wasScheduledMessageIds, addedIncomingMessageIds: addedIncomingMessageIds, mappedWalletMessageIds: mappedWalletMessageIds)
    }
}
```

Inside `prepare` the statements are separated by one `''` where any line stood between them in the function, and by
nothing where they were adjacent: `1 '' 2 '' 3 '' 4 '' 5 '' 6 '' 7 8 '' 9 10 11 '' 12 13 '' 14`, then `''` and the
`return`. Blank lines inside a statement (4 and 9 have one each) are written `''`. The file is 167 lines.

### The function after P1 (exact head)

```swift
) -> AccountReplayedFinalState? {
    if policy.verifiesTransaction, ReplayRejection.verify(transaction, finalState: finalState.state) != nil {
        Logger.shared.log("State", "failed to verify final state")
        return nil
    }

    let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
    var peerActivityTimestamps = prepass.peerActivityTimestamps
    let holesFromPreviousStateMessageIds = prepass.holesFromPreviousStateMessageIds
    let readInboxCloudMessageIds = prepass.readInboxCloudMessageIds
    let addedConferenceInvitationMessagesIds = prepass.addedConferenceInvitationMessagesIds
    let wasScheduledMessageIds = prepass.wasScheduledMessageIds
    var addedIncomingMessageIds = prepass.addedIncomingMessageIds
    let mappedWalletMessageIds = prepass.mappedWalletMessageIds

    var peerIdsWithAddedSecretMessages = Set<PeerId>()

    var updatedTypingActivities: [PeerActivitySpace: [PeerId: PeerInputActivity?]] = [:]
```

then, in their order, every prologue line that did not move: the rest of the accumulators (`:348-366`, `:368-383`),
`''`, the enum, `''`, `:450`, `''`, `:525`, `''`, `:544`, `''`, the struct, `''`, `:551`, `''`, the class, `:557`, the
func, `''`, `:574`. Each run of blank lines left by the move is one `''`; the leading `'    '` (`:344`) and the
trailing blanks (`:575`, `:577`) go; one `''`; then `for operation in optimizedOperations(…) {` and everything after
it, untouched (whitespace-only lines there stay as they are: C1 rewrites that region).

The verify block is found structurally (design 5.3) and copied; `move_P1.py` refuses a tree without V1 ("the verify
block does not end with `return nil`").

### The two exact edits (`tasks-C.json`, `P1`)

1. `StateReplay.swift`: `private func recordPeerActivityTimestamp(peerId: PeerId, timestamp: Int32, into timestamps:
   inout [PeerId: Int32]) {` loses `private` (design ruling 10): `prepare`, in another file, calls it. No other
   declaration named `recordPeerActivityTimestamp` exists in TelegramCore (grep), so nothing becomes ambiguous.
2. `Account/AccountIntermediateState.swift:223-224`, the doc words of design 2/P1, wrapped within 120 columns:

```swift
    /// (`setNeedsHoleFromPreviousState`; `ReplayPrepass.prepare` reads each top after it stores the pre-cached stories,
    /// before the replay applies any operation). Not persisted.
```

### Why behaviour is identical

1. **Transaction call order.** The transaction calls of the prologue are statements 3, 4, 12, 13 and 14; they run
   in `prepare` in the same relative order (`setStory` ×2, `getPeerChatState`/`getTopPeerMessageId` per peer
   namespace, `filterStoredMessageIds` ×2, `applyWalletTransferMessageIds`), still before the content loop: the
   `prepare` call is the function's first statement after the verify block. Only pure declarations moved relative
   to them: the 43 accumulator declarations and the three local types and the local func, all after the prepass now,
   none of which reads or writes anything (`move_P1.py` checks that what remains of the prologue is declarations
   only, each single-line one with a pure initial value, and reads no `transaction`). In particular statement 14 (`:576`) used to run after the declarations of
   `:544-574`; those are pure.
2. **The scan reads the operations as built.** Statement 9 still iterates `finalState.state.operations`, not the
   batched `optimizedOperations(…)`, so it sees the same operations in the same order.
3. **Same values, same names.** Each value is built by the same statements and reaches the function as a copy of a
   value: arrays and dictionaries copy their storage reference (no element is copied until a write), and the first
   write in the function (`.ReadOutbox` into `peerActivityTimestamps`, `:2424` into `addedIncomingMessageIds`) copies
   the storage with its seed and bucket layout, so iteration order is that of the same sequence of writes (design
   7.11). The function binds them under the local names, so the 2,000-odd lines that read them do not change. The
   two the function keeps writing are `var`s; the five others are `let`s, which the compiler confirms nothing
   writes.
4. **Names.** The moved statements read only their own nine declarations and the parameters `transaction` and
   `finalState` (checked by the script against every parameter and every name declared at the function's depth 1).
   Inside `prepare` those two are its own parameters, of the same types (`Transaction`, `AccountFinalState`), and
   `recordPeerActivityTimestamp`, `applyWalletTransferMessageIds`, `Stories.StoredItem`, `CodableEntry` resolve to
   the same module-level declarations (same module, same imports). The two scan-only arrays
   (`wasOperationScheduledMessageIds`, `addedOperationIncomingMessageIds`) are no longer in the function at all.
5. **Control flow.** The moved statements hold `break inner` (statement 9's `inner: for`, labelled inside the
   statement) and one `break` in the scan's `default:`, both binding inside the statement; no `return`,
   `continue` or `fallthrough`.
6. **No dispatch, no closure, no capture.** `prepare` is a synchronous static function called once inside the
   caller's transaction. The moved statements contain no closure, and none is added. No log line moves or changes
   (the prologue has none).
7. **`-warnings-as-errors`.** Every `var` in `prepare` is written (statements 4, 9, 12, 13); every binding in the
   function is read after it (`move_P1.py` checks), the two `var` bindings are written, the five `let`s are not.
8. **Visibility.** `ReplayPrepass` and `prepare` are internal (no modifier); `recordPeerActivityTimestamp` widens
   from file-private to internal only. No public API changes; no persisted encoding is involved.

## Edits

From the worktree root:

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_P1.py . --dry-run   # prints the 14 statements, writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_P1.py .             # verified: 14 statements … 7 bindings / OK
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . P1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . P1 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . P1 --prod
git add submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift submodules/TelegramCore/Tests/StateSync/ReplayPrepassTests.swift
```

The script prints, on the tree after V1:

```
verified: 14 statements (122 significant lines) moved into ReplayPrepass.prepare in their order, what remains of the prologue is 47 declarations, 7 bindings
```

then the 14 statements with their current line ranges and the 47 declarations kept, and `OK: wrote …StateReplay.swift
and …StateReplayPrepass.swift`. Before writing it checks: the function is found once and its first statement is V1's
verify `if` (design 5.3); the content loop is found once at depth 1; each of the 14 first lines occurs exactly once at
depth 1, inside the prologue, in this order, each taken whole to its closing brace; the moved statements declare
exactly their nine names; what remains of the prologue is declarations only (single-line `var`/`let` with a pure
initial value — `[]`, `[:]`, `false`, `Set<T>()`, or none for an optional — and `enum`/`struct`/`final class`/`func`
blocks) and reads no `transaction`; the moved statements read no function-local name but their
own and `transaction`, `finalState`; the new function no longer reads `wasOperationScheduledMessageIds` or
`addedOperationIncomingMessageIds`, reads every binding after it, writes both `var`s and none of the `let`s; the
multiset of non-blank stripped lines of the old function equals that of the new function plus the new file minus the
generated lines (the 8 bindings, imports, docs, struct, fields, the `prepare` line, the `return` and two braces);
each moved statement occurs once, verbatim and contiguous (re-indented), in the new file; the verify statement and
everything outside the prologue are unchanged; both files' braces balance; `StateReplayPrepass.swift` does not exist.
A second run is refused (`replayFinalState already calls ReplayPrepass.prepare(`).

Then `tasks-C.json` `P1`: the two production replacements (each `old` occurs once; neither is in text the script
writes) and the new test file. There is no compile-RED cycle after `--tests` (design 2: the suite names
`ReplayPrepass`, which the move introduces): run the suite once, after `--prod`.

## Tests

`submodules/TelegramCore/Tests/StateSync/ReplayPrepassTests.swift` (new, +3). Each calls `ReplayPrepass.prepare`
inside `self.fixture.transaction` on a final state built as `FinalStateReplayerTests` builds one (operations appended
to `state.operations` directly, unbatched, which is what `prepare` scans).

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `ReplayPrepass.prepare`, called directly inside a harness Postbox transaction without a state manager: what
/// `replayFinalState` reads before it applies any operation of a final state. The operations are appended to the final
/// state as built, unbatched, which is what `prepare` scans.
final class ReplayPrepassTests: StateSyncTestCase {
    /// A final state over an empty snapshot holding exactly `operations`, in this order, and a previous-state hole mark
    /// in the cloud namespace of each of `holesFromPreviousState`.
    private func finalState(_ operations: [AccountStateMutationOperation], holesFromPreviousState: [PeerId] = []) -> AccountFinalState {
        let initialState = AccountInitialState(state: self.state(pts: 100), peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initialState, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        state.operations.append(contentsOf: operations)
        for peerId in holesFromPreviousState {
            state.setNeedsHoleFromPreviousState(peerId: peerId, namespace: Namespaces.Message.Cloud)
        }
        return AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
    }

    private func prepare(_ finalState: AccountFinalState) -> ReplayPrepass? {
        return self.fixture.transaction { transaction -> ReplayPrepass in
            return ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
        }
    }

    /// A cloud message `id` in the chat with `peerId`, in `StateSyncFixture.storeMessage`'s shape.
    private func message(_ peerId: PeerId, _ id: Int32, timestamp: Int32, authorId: PeerId?, incoming: Bool) -> StoreMessage {
        let flags: StoreMessageFlags = incoming ? [.Incoming] : []
        return StoreMessage(id: self.messageId(peerId, id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: authorId, text: "m\(id)", attributes: [], media: [])
    }

    func testPrepareTakesEachPeersHighestCloudReadMaximum() {
        let peerId = StateSyncFixture.userPeerId(2000)
        let finalState = self.finalState([
            .ReadInbox(self.messageId(peerId, 5)),
            .ResetReadState(peerId: peerId, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 9, maxOutgoingReadId: 0, maxKnownId: 9, count: 0, markedUnread: nil),
            .ResetIncomingReadState(groupId: .root, peerId: peerId, namespace: Namespaces.Message.Cloud, maxIncomingReadId: 7, count: 0, pts: 1),
            // A higher id in another namespace is not a cloud read maximum.
            .ReadInbox(MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 20))
        ])

        let prepass = self.prepare(finalState)

        XCTAssertEqual(prepass?.readInboxCloudMessageIds, [peerId: 9])
    }

    func testPrepareListsOnlyIncomingTopMessagesThatAreNotStored() {
        let user = self.seedUserChat(2000)
        self.fixture.storeMessage(peerId: user, id: 10, timestamp: self.baseDate + 1, authorId: user, text: "stored")
        let finalState = self.finalState([
            .AddMessages([
                self.message(user, 10, timestamp: self.baseDate + 1, authorId: user, incoming: true),
                self.message(user, 11, timestamp: self.baseDate + 2, authorId: user, incoming: true),
                self.message(user, 12, timestamp: self.baseDate + 3, authorId: StateSyncFixture.accountPeerId, incoming: false)
            ], .UpperHistoryBlock),
            // Not at the top of its history: neither scanned for activity nor reported.
            .AddMessages([self.message(user, 13, timestamp: self.baseDate + 4, authorId: user, incoming: true)], .Random)
        ])

        let prepass = self.prepare(finalState)

        XCTAssertEqual(prepass?.addedIncomingMessageIds, [self.messageId(user, 11)])
        XCTAssertEqual(prepass?.peerActivityTimestamps, [user: self.baseDate + 2])
    }

    func testPrepareStartsEachPreviousStateHoleAboveTheSynchronizedOrStoredTop() {
        let synchronizedChannel = StateSyncFixture.channelPeerId(300)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: synchronizedChannel, accessHash: 1, title: "C300"), state: ChannelState(pts: 50, invalidatedPts: nil, synchronizedUntilMessageId: 20))
        self.fixture.storeMessage(peerId: synchronizedChannel, id: 10, timestamp: self.baseDate, authorId: nil, text: "stored")
        let storedTopChannel = self.seedChannel(301, pts: 50, storedMessageId: 10)
        let emptyUserChat = self.seedUserChat(2000)
        let finalState = self.finalState([], holesFromPreviousState: [synchronizedChannel, storedTopChannel, emptyUserChat])

        let prepass = self.prepare(finalState)

        // A set: the order is the iteration order of `namespacesWithHolesFromPreviousState`.
        XCTAssertEqual(prepass?.holesFromPreviousStateMessageIds.count, 3)
        XCTAssertEqual(prepass.map { Set($0.holesFromPreviousStateMessageIds) }, Set([
            self.messageId(synchronizedChannel, 21),
            self.messageId(storedTopChannel, 11),
            self.messageId(emptyUserChat, 1)
        ]))
    }
}
```

What each pins (each is mutation-checked at the stage end, design 2):
1. the read-maximum scan: the `.ResetReadState` maximum (9) wins over the earlier `.ReadInbox` (5) and is not lowered
   by the later `.ResetIncomingReadState` (7); a non-cloud `.ReadInbox` is ignored. Break the `current < …` test or
   drop a case and the dictionary differs.
2. the incoming scan and the stored filter: only `.UpperHistoryBlock` batches are scanned (13 is `.Random`), only
   incoming messages count (12 is outgoing, and its later date would show in the timestamps), and a stored message
   (10) is filtered out of `addedIncomingMessageIds` while still counting for its author's activity (the maximum of
   10's and 11's dates).
3. the hole starts, read after the stories (none here) from the stored state: the channel's
   `synchronizedUntilMessageId` (20) wins over its stored top (10); without one, the stored top message (10) is used;
   with neither, 1. The extra `count == 3` assertion beside the design's set comparison catches a duplicated start,
   which a set would hide.

The suite is a `StateSyncTestCase` without a state manager: `tearDown`'s Postbox-release check applies and holds
(nothing is left in flight).

## Expected count

TelegramCoreTests **539** (536 after V1, +3), 0 failures. Static count over `Tests/**`: `func test…()` 530 at the base,
536 after V1, 539 after P1 (measured on the scratch composition).

## Equivalence checks

Run from the worktree root after the task (the new files are `git add`ed, or pass `--untracked`). "Before" is the tree
after V1, where each grep was run and shown to detect what it claims (scratch composition `061f30d1d8` + V1).

1. `git grep -nP '^(private )?func recordPeerActivityTimestamp\(' -- submodules/TelegramCore/Sources` — before: one hit,
   `StateReplay.swift:143:private func …`; after: one hit, the same line without `private`.
2. `git grep -c 'ReplayPrepass.prepare(' -- submodules/TelegramCore/Sources` — before: none (exit 1); after:
   `StateReplay.swift:1`.
3. **The prepass's transaction calls, in order.**
   `git grep -nP 'transaction\.(setStory|getTopPeerMessageId|filterStoredMessageIds)\(|applyWalletTransferMessageIds\(' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift`
   — before: 8 hits, all in StateReplay.swift (after V1: `:322`, `:325`, `:338`, `:460`, `:468`, `:508` in the
   prologue; `:1725`, `:1844` in `.UpdateStory`/`.UpdateStorySentReaction`); after: the two story-case hits stay in
   StateReplay.swift and the six prologue hits are in StateReplayPrepass.swift (`:38`, `:41`, `:54`, `:147`, `:155`,
   `:163`), in the same order: `setStory`, `setStory`, `getTopPeerMessageId`, `filterStoredMessageIds` ×2,
   `applyWalletTransferMessageIds`.
4. `git grep -cP '\b(wasOperationScheduledMessageIds|addedOperationIncomingMessageIds)\b' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`
   — before: 10; after: none (exit 1). Both live only in `prepare` now.
5. `git grep -cP '^    (var|let) \w+ = prepass\.\w+$' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`
   — before: none; after: 7.
6. `git grep -nP '^(public |open )?struct ReplayPrepass \{' -- submodules/TelegramCore/Sources` — before: none; after:
   `StateReplayPrepass.swift:13:struct ReplayPrepass {` (internal).
7. **Moved text identical.**
   `diff <(git show HEAD:submodules/TelegramCore/Sources/State/Sync/StateReplay.swift | sed 's/^ *//' | grep -v '^$' | sort) <(cat submodules/TelegramCore/Sources/State/Sync/StateReplay.swift submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift | sed 's/^ *//' | grep -v '^$' | sort)`
   — removes exactly 1 line (the `private func recordPeerActivityTimestamp(` line) and adds exactly 40: that line
   without `private`, the 8 binding lines, and the new file's 31 generated lines (6 imports, 5 struct doc lines, the
   struct line, 8 field doc lines, 7 fields, the `prepare` line, the `return`, 2 closing braces). Nothing else.
8. `git grep -c 'Logger.shared.log(' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift submodules/TelegramCore/Sources/State/Sync/StateReplayPrepass.swift`
   summed — 9 before, 9 after (no log line moved: the prologue has none).
9. `git grep -nF '`ReplayPrepass.prepare` reads each top' -- submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift`
   — before: none; after: line 223.
10. Read the function's new head against "The function after P1" above, and `prepare` against base `:367-576`
    (`git diff --color-moved=dimmed-zebra --color-moved-ws=allow-indentation-change HEAD` shows the statements as
    moved).

## Design deviations

None. One addition, not a change: test 3 also asserts the count (3) beside the design's set comparison.

## Commit message

```
TelegramCore: ReplayPrepass.prepare holds what the replay does before its first operation

replayFinalState's prologue interleaved the accumulator declarations with the work it does before
any operation: storing the pre-cached stories, reading where each previous-state hole starts,
scanning the operations as built for the incoming messages, read maxima and conference
invitations, filtering the incoming and was-scheduled ids against Postbox, and resolving the
pending wallet transfers. Those 14 statements move verbatim, in their order, into
ReplayPrepass.prepare (StateReplayPrepass.swift); the function binds its seven results under the
old names right after the verification, so no line that reads them changes. The transaction calls
keep their order and still precede every operation; only pure declarations moved relative to them.
recordPeerActivityTimestamp becomes internal for prepare's scan. ReplayPrepassTests pins the read
maxima, the incoming and stored filters and the hole starts.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16)

On a scratch `git archive 061f30d1d8` copy of `submodules/TelegramCore` (no Bazel build or test run):
- V1 applied from `tasks-VB.json` with `apply_task.py` (`--check`, `--tests`, `--prod`); its StateReplay.swift and
  `StateReplayVerification.swift` are byte-identical to design 1.1/1.2's text applied by hand;
- `move_P1.py --dry-run`, then the real run (the output above), then `apply_task.py P1 --check/--tests/--prod`; a
  second run refuses; on the base without V1 the script refuses (the verify block);
- `xcrun swiftc -parse` passes on StateReplay.swift, StateReplayPrepass.swift, AccountIntermediateState.swift and
  ReplayPrepassTests.swift;
- the module typecheck (`check/tc/typecheck.py`, the build's flags with `-warnings-as-errors`): 753 files, exit 0, no
  diagnostic; `--sil`: exit 0; `--emit` then `--tests`: exit 0, only the pre-existing test warnings;
- mutation checks of the script (scratch `c/tools/negatives.py`, 11 cases): a `let _ = transaction…` line, an impure
  declaration, a nested type reading `transaction` or a non-declaration left in the prologue, a moved statement
  reading another local, a missing statement (two cases), a `let` binding written, a `var` binding never written, a
  scan-only name still read, and the base without V1 each stop it with a FAIL and nothing written;
- the greps above, measured before and after.
