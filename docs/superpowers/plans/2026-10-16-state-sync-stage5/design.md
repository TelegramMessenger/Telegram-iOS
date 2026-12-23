# State sync stage 5 (replay phases): binding design

Architect's design for spec section 4 (`docs/superpowers/specs/2026-10-14-state-sync-refactor-design.md`, "4.
`replayFinalState`"). Four drafting areas turn it into task pages, `tasks-<AREA>.json` entries and `move_<ID>.py`
scripts in parallel. **Everything this document fixes is binding**: a drafter does not re-decide a name, a file, an
order, a doc comment or an anchor that appears here. Where the code forces a deviation from the spec, section 9 says so.

- **Base:** `061f30d1d8` (code identical to `91d771782b`). TelegramCoreTests = **530**.
- **Line numbers** are the base's `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift` unless another file is
  named. Every script locates by structure and exact text, never by line number.
- **"Exact text"** blocks are byte-exact (spaces count; indentation is spaces only, the file has no tabs). A blank line
  written by any task is the empty string `''`, never whitespace (the base has 41 `'    '` blank lines and many deeper
  ones inside `replayFinalState`; every line a script moves or regenerates that is whitespace-only is written as `''`).
- **Scratch evidence** (the analysis scripts that produced the counts here):
  `/private/tmp/claude-501/-Users-isaac-build-telegram-telegram-ios/a0709534-864f-48cb-8aa2-557973066435/scratchpad/s5/architect/tools/`
  (`analyze.py`, `analyze2.py`, `classify2.py`, `closures.py`, `decls.py`, `params.py`, `steps.py`, `table.py` and their
  `.out`/`.md` outputs; `i2lib.py` is stage 3's `move_I2.py` with the labelled-statement fix of section 5.4).

---

## 0. Rulings in one place

1. **`ReplayContext` is a `final class`, not a struct.** `.DeleteMessages` (`:866-868`) passes
   `_internal_deleteMessages` a closure for `manualAddMessageThreadStatsDifference: ((MessageThreadKey, Int, Int) ->
   Void)? = nil` (`TelegramEngine/Messages/DeleteMessages.swift:42`). An optional closure parameter is implicitly
   escaping, and the closure calls `addMessageThreadStatsDifference`, which mutates an accumulator. In a struct's
   `mutating` method that is "escaping closure captures mutating 'self' parameter", a SIL error `swiftc -parse` does
   not show, and no rewrite of one line can fix it (a struct method reference cannot be taken either). In a class it
   is a one-token rewrite (`self.`), and the closure is called synchronously and dropped by `_internal_deleteMessages`
   (`:53-67` there), so capturing the context strongly has no lifetime effect. The other closures that read context
   members are non-escaping (Postbox `updateMessage(_:update:)` `Postbox.swift:626`, `updatePreferencesEntry` `:953`,
   `combineTypingDrafts` `:1512`, `updateChatListFiltersState` `ChatListFiltering.swift:1256`, `Array.map`,
   `compactMap`, `Optional.map`), where a class method may use implicit `self`. The two closures that genuinely outlive
   the transaction (the account-manager transactions at `:2339` and `:2390`) get explicit capture lists of value
   copies (ruling 4), so the context and the Postbox `Transaction` it holds are never retained past
   `replayFinalState`.
2. **Task order: V1 → P1 → C1 → M1 → B1 → F1 → S1.** Seven tasks, one commit each. The suggested F2 is folded into C1
   (C1's move already produces `buildResult()` verbatim, so an F2 would be empty). P1 runs before C1, and B1 after M1;
   section 9 gives the reasons.
3. **Prepass values keep their names.** The bodies that read prepass results by bare name keep them unchanged: the
   context stores each prepass result under the local's name (`readInboxCloudMessageIds`, read by `.AddMessages` at
   `:629`, and the other six), initialised from `ReplayPrepass` in `init`. No body line is rewritten for them.
4. **Exactly three rewrites of moved lines in the whole stage outside S1, all in C1:**
   - `:867` `addMessageThreadStatsDifference(threadKey: id, …)` → `self.addMessageThreadStatsDifference(threadKey: id, …)`;
   - `:2339` `let _ = (accountManager.transaction { transaction -> Void in` → the same with the capture list
     `[langPackDifferences = self.langPackDifferences, postbox = self.postbox]` before `transaction`;
   - `:2390` `let _ = accountManager.transaction { transaction in` → the same with `[updatedThemes = self.updatedThemes]`.
   Value copies are identical to today's by-reference captures of the locals: nothing writes `langPackDifferences`,
   `updatedThemes` or `postbox` after `:2339`/`:2390` (last writes are in the content loop, `decls.py`), and the
   account-manager closures run later, on the account manager's queue, against the values the replay ended with.
5. **The content switch stays exhaustive and keeps all 86 labels in source order.** The four state labels stay in the
   dispatcher calling the same methods `applyStateAdvance` calls (B1 adds a comment that they are never reached). No
   `default`, no trap, no `assertionFailure`.
6. **A case whose body is only comment lines and one `break` stays in the dispatcher verbatim** (no method):
   `.UpdateAttachMenuBots` and `.UpdateWalletTonConnectEvent`, the two case-level `break`s.
7. **`ReplayRejection` has the spec's three cases** and today's read-and-log shape: missing peers is checked first and
   returns at once; otherwise the account-state check and every channel check all run and log as today, and the
   account state is the one reported when both fail. `replayFinalState` logs `"failed to verify final state"` exactly as
   `:340` and returns nil. No log string changes anywhere in the stage.
8. **The entry point keeps its signature** (`FinalStateReplayer.applyReplay`, `FinalStateReplayer.swift:25`, is
   untouched). `auxiliaryMethods` stays an unread parameter, as today; the context does not store it.
9. **No dispatch, signal, queue, `Queue.async` or `deliverOn` is added or removed by any task.** The replay stays one
   synchronous call inside the caller's transaction.
10. **Every new type and member is internal.** Four `private` top-level helpers of `StateReplay.swift` become internal
    because their callers move to other files (P1: `recordPeerActivityTimestamp`; M1: `reactionGeneratedEvent`,
    `upsertEphemeralReplacement`, `deleteEphemeralMessages`); nothing else changes visibility.

---

## 1. Types and signatures

### 1.1 The entry point after each task

`replayFinalState`'s signature (`:325-336`) never changes. Its body:

| After | Body (indented 4) |
|---|---|
| base | verify block `:337-343`, then the 2,290 lines of locals, loop and tail |
| V1 | V1's verify block (section 1.2), then the base's lines from `:344` on |
| P1 | V1's block, `''`, the eight lines of section 1.3 (the prepass call and seven bindings), `''`, the remaining prologue, the loop, the tail |
| C1 | exact text below |
| B1 | exact text below; B1 also adds the function's doc comment |

After C1 (exact text from the line after `) -> AccountReplayedFinalState? {` to the function's closing brace):

```swift
    if policy.verifiesTransaction, ReplayRejection.verify(transaction, finalState: finalState.state) != nil {
        Logger.shared.log("State", "failed to verify final state")
        return nil
    }

    let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
    let context = ReplayContext(accountManager: accountManager, postbox: postbox, accountPeerId: accountPeerId, mediaBox: mediaBox, encryptionProvider: encryptionProvider, transaction: transaction, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, policy: policy, prepass: prepass)
    context.applyContentOperations()
    context.finalize()
    return context.buildResult()
}
```

After B1 (the final shape; the doc comment goes directly above `func replayFinalState(`):

```swift
/// Replays `finalState` inside `transaction`, in phases: `ReplayRejection.verify` when `policy` verifies (a rejection
/// returns nil and writes nothing), `ReplayPrepass.prepare`, the content operations
/// (`ReplayContext.applyContentOperations`, batched by `batchContentAndDeferStateOperations`), the account and channel
/// state they advance (`applyStateAdvance`), the steps after them (`finalize`) and the result (`buildResult`).
/// `auxiliaryMethods` is not read. Every caller goes through `FinalStateReplayer.applyReplay`.
func replayFinalState(
    …signature unchanged…
) -> AccountReplayedFinalState? {
    if policy.verifiesTransaction, ReplayRejection.verify(transaction, finalState: finalState.state) != nil {
        Logger.shared.log("State", "failed to verify final state")
        return nil
    }

    let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
    let context = ReplayContext(accountManager: accountManager, postbox: postbox, accountPeerId: accountPeerId, mediaBox: mediaBox, encryptionProvider: encryptionProvider, transaction: transaction, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, policy: policy, prepass: prepass)
    let operations = batchContentAndDeferStateOperations(finalState.state.operations)
    context.applyContentOperations(operations.content)
    context.applyStateAdvance(operations.stateAdvance)
    context.finalize()
    return context.buildResult()
}
```

`!= nil` rather than `if let rejection`: an unused binding is a warning, hence an error; the rejection value is not
logged (ruling 7) and is read only by tests.

### 1.2 `ReplayRejection` (V1) — new file `Sources/State/Sync/StateReplayVerification.swift`, exact text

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

Equivalence against `verifyTransaction` (`:44-107`): the missing-peer loop iterates the same `Set`; the operation scan
builds the same `Set<PeerId>` by the same inserts (so the channel checks run in the same order); `getState()` is read
only when an `.UpdateState` exists, `getPeerChatState` once per moved channel, in the same order; the three log strings
are byte-identical; `accountStateMatches` is `previousState == currentState` when a state is stored, else false;
`channelStateMatches` is the `if let … as? ChannelState, let … { pts == pts } else if both nil { true }` of `:93-99`.

### 1.3 `ReplayPrepass` (P1) — new file `Sources/State/Sync/StateReplayPrepass.swift`

The file starts with `StateReplay.swift`'s import block (`:1-6`, verbatim), then `''`, then exactly:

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
        <the 14 statements of section 2/P1, verbatim, re-indented from 4 to 8>

        return ReplayPrepass(peerActivityTimestamps: peerActivityTimestamps, holesFromPreviousStateMessageIds: holesFromPreviousStateMessageIds, readInboxCloudMessageIds: readInboxCloudMessageIds, addedConferenceInvitationMessagesIds: addedConferenceInvitationMessagesIds, wasScheduledMessageIds: wasScheduledMessageIds, addedIncomingMessageIds: addedIncomingMessageIds, mappedWalletMessageIds: mappedWalletMessageIds)
    }
}
```

The field order is the base's declaration order of the seven locals (`:367`, `:385`, `:419`, `:422`, `:523`, `:524`,
`:576`), and the implicit memberwise initializer follows it. The function's bindings after P1, in the same order,
replacing every moved declaration (exact text, right after the verify block and one `''`):

```swift
    let prepass = ReplayPrepass.prepare(transaction: transaction, finalState: finalState)
    var peerActivityTimestamps = prepass.peerActivityTimestamps
    let holesFromPreviousStateMessageIds = prepass.holesFromPreviousStateMessageIds
    let readInboxCloudMessageIds = prepass.readInboxCloudMessageIds
    let addedConferenceInvitationMessagesIds = prepass.addedConferenceInvitationMessagesIds
    let wasScheduledMessageIds = prepass.wasScheduledMessageIds
    var addedIncomingMessageIds = prepass.addedIncomingMessageIds
    let mappedWalletMessageIds = prepass.mappedWalletMessageIds
```

(`var` for the two the replay goes on writing: `.ReadOutbox` records into `peerActivityTimestamps`, `:975`; `:2424`
appends to `addedIncomingMessageIds`.) Blank lines inside `prepare` and in new files are `''`.

### 1.4 `ReplayContext` (C1) — in `StateReplay.swift`, after `replayFinalState`

Layout (exact structure; every `///` line is from the member table below; one `''` between sections, none between the
members of a section; methods separated by one `''`):

```swift
''
/// One replay of a final state, inside one Postbox transaction (`replayFinalState`). It holds the replay's inputs,
/// what the prepass found (`ReplayPrepass`) and every accumulator the operations fill: `finalize` persists some of
/// them and `buildResult` hands the rest on as events. Its stored properties were the locals of `replayFinalState`;
/// each says who reads it.
///
/// A class, not a struct: an operation's closure that escapes (`_internal_deleteMessages`' thread-stats callback, an
/// optional and therefore escaping parameter) updates an accumulator, which a `mutating` struct method cannot allow.
/// The two closures that outlive the transaction (`finalize`'s account-manager transactions) capture copies of the
/// values they read, never the context, so nothing keeps it, or its transaction, after `replayFinalState` returns.
/// Used once, synchronously, inside the transaction.
final class ReplayContext {
    // MARK: - Inputs
    <9 members, table A>

    // MARK: - From the prepass
    <7 members, table B>

    // MARK: - Accumulators
    <45 members, table C, in that order>

    // MARK: - Local types
    <enum LiveTypingDraftUpdate: base :424-448 verbatim, same indentation (4)>
    ''
    <struct PeerIdAndMessageNamespace: base :546-549 verbatim>
    ''
    <final class MessageThreadStatsRecord: base :553-556 verbatim>

    /// Takes the replay's inputs and the prepass's results; every accumulator starts empty.
    init(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox, accountPeerId: PeerId, mediaBox: MediaBox, encryptionProvider: EncryptionProvider, transaction: Transaction, finalState: AccountFinalState, removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId], policy: ReplayPolicy, prepass: ReplayPrepass) {
        self.accountManager = accountManager
        self.postbox = postbox
        self.accountPeerId = accountPeerId
        self.mediaBox = mediaBox
        self.encryptionProvider = encryptionProvider
        self.transaction = transaction
        self.finalState = finalState
        self.removePossiblyDeliveredMessagesUniqueIds = removePossiblyDeliveredMessagesUniqueIds
        self.policy = policy
        self.peerActivityTimestamps = prepass.peerActivityTimestamps
        self.holesFromPreviousStateMessageIds = prepass.holesFromPreviousStateMessageIds
        self.readInboxCloudMessageIds = prepass.readInboxCloudMessageIds
        self.addedConferenceInvitationMessagesIds = prepass.addedConferenceInvitationMessagesIds
        self.wasScheduledMessageIds = prepass.wasScheduledMessageIds
        self.addedIncomingMessageIds = prepass.addedIncomingMessageIds
        self.mappedWalletMessageIds = prepass.mappedWalletMessageIds
    }

    <func addMessageThreadStatsDifference: base :558-572 verbatim, same indentation (4)>

    /// Applies the final state's operations in the order `optimizedOperations` batches them. The switch is the
    /// operation loop of `replayFinalState`, case for case.
    func applyContentOperations() {
        <base :578-1986, each line +4 spaces>
    }

    /// The steps after every operation: the tail of `replayFinalState`, statement for statement.
    func finalize() {
        <base :1988-2589 without :2288-2289, each line +4 spaces>
    }

    /// The replay's result: the final state and the events that the operations and `finalize` collected. Built last,
    /// inside the transaction: its wallet transfer events read it (`WalletTransaction(apiTransaction:transaction:)`).
    func buildResult() -> AccountReplayedFinalState {
        <base :2591-2633, each line +4 spaces>
    }
}
```

The `// MARK:` sections hold the stored properties only. A member is its `///` line then its declaration line.

**Table A — inputs** (generated declarations; types are the signature's):

| Member | Declaration | `///` line |
|---|---|---|
| accountManager | `let accountManager: AccountManager<TelegramAccountManagerTypes>` | `Input. `finalize` starts its language-pack and theme transactions on it.` |
| postbox | `let postbox: Postbox` | `Input. The language-pack fallback transaction and the possibly-delivered deletions use it.` |
| accountPeerId | `let accountPeerId: PeerId` | `Input. The account's own peer, which several operations and steps treat apart.` |
| mediaBox | `let mediaBox: MediaBox` | `Input. Deletions remove cached resources from it; secret chats store media in it.` |
| encryptionProvider | `let encryptionProvider: EncryptionProvider` | `Input. Secret chats only: updating one and decrypting its added messages.` |
| transaction | `let transaction: Transaction` | `Input. The one Postbox transaction every read and write of the replay goes through.` |
| finalState | `let finalState: AccountFinalState` | `Input. The replayed final state: operations, side tables read by cases and steps, and the result's state.` |
| removePossiblyDeliveredMessagesUniqueIds | `let removePossiblyDeliveredMessagesUniqueIds: [Int64: PeerId]` | `Input. Read by `finalize`: confirmed outgoing messages to delete if possibly delivered.` |
| policy | `let policy: ReplayPolicy` | `Input. `.UpdateState` keeps the stored date when it says so (`keepsStoredDate`).` |

**Table B — from the prepass** (declaration generated from the P1 binding; init line as in the init above):

| Member | Declaration | `///` line |
|---|---|---|
| peerActivityTimestamps | `var peerActivityTimestamps: [PeerId: Int32]` | `Prepass, then `.ReadOutbox`. Persisted by `finalize` as the peers' last activity.` |
| holesFromPreviousStateMessageIds | `let holesFromPreviousStateMessageIds: [MessageId]` | `Prepass. Persisted by `finalize`: where each previous-state hole starts.` |
| readInboxCloudMessageIds | `let readInboxCloudMessageIds: [PeerId: Int32]` | `Prepass. Consulted by `.AddMessages`: a thread's unread count moves only above a known read maximum.` |
| addedConferenceInvitationMessagesIds | `let addedConferenceInvitationMessagesIds: [MessageId]` | `Prepass. Event: the added incoming messages that invite to a conference call.` |
| wasScheduledMessageIds | `let wasScheduledMessageIds: [MessageId]` | `Prepass. Event: sent scheduled messages that were not stored before the replay.` |
| addedIncomingMessageIds | `var addedIncomingMessageIds: [MessageId]` | `Prepass, then `finalize` (decrypted secret messages). Event: incoming messages new to Postbox.` |
| mappedWalletMessageIds | `let mappedWalletMessageIds: [MessageId]` | `Prepass. Persisted by `finalize`: the pending wallet transfers to reconcile.` |

**Table C — accumulators**: the declaration is the base line, verbatim and at the same indentation (4), in this order.

| # | Base | Member | `///` line |
|---|---|---|---|
| 1 | 345 | peerIdsWithAddedSecretMessages | `Persisted by `finalize`: the secret chats whose queued encrypted messages it decrypts.` |
| 2 | 347 | updatedTypingActivities | `Event: typing activity. `finalize` adds the secret chats' typing and clears their authors'.` |
| 3 | 348 | updatedIncomingThreadReadStates | `Event: each thread's highest incoming read id.` |
| 4 | 349 | updatedOutgoingThreadReadStates | `Event: each thread's highest outgoing read id.` |
| 5 | 350 | updatedSecretChatTypingActivities | `Turned into typing activities by `finalize`, which reads each secret chat's peer.` |
| 6 | 351 | updatedWebpages | `Event: web pages updated, or resolved to empty (a nil value).` |
| 7 | 352 | updatedCalls | `Event.` |
| 8 | 353 | addedCallSignalingData | `Event.` |
| 9 | 354 | updatedGroupCallParticipants | `Event.` |
| 10 | 355 | groupCallMessageUpdates | `Event.` |
| 11 | 356 | storyUpdates | `Event. Also read by `finalize`: an added story may queue its peer's stories for sync.` |
| 12 | 357 | stickerPackOperations | `Persisted by `finalize`, in order, or as a sync of the namespaces it cannot apply.` |
| 13 | 358 | recentlyUsedStickers | `Persisted by `finalize`: the recent stickers; each keeps its latest message.` |
| 14 | 359 | slowModeLastMessageTimeouts | `Persisted by `finalize`: until when each slow-mode group allows the next message.` |
| 15 | 360 | recentlyUsedGifs | `Persisted by `finalize`: the recent GIFs, unless `syncRecentGifs`.` |
| 16 | 361 | syncRecentGifs | `Persisted by `finalize`: a saved-GIFs sync instead of adding to the recent GIFs.` |
| 17 | 362 | langPackDifferences | `Applied by `finalize` in an account-manager transaction (fire-and-forget), unless a pack is polled.` |
| 18 | 363 | pollLangPacks | `Read by `finalize`: any entry queues a localization sync instead of applying the differences.` |
| 19 | 364 | updatedThemes | `Persisted by `finalize`, and the current theme in an account-manager transaction (fire-and-forget).` |
| 20 | 365 | updatedWallpapers | `Persisted by `finalize`: each peer's wallpaper in its cached data.` |
| 21 | 366 | delayNotificatonsUntil | `Event: the account's own presence delays notifications until then.` |
| 22 | 368 | syncChatListFilters | `Consulted by later chat-folder operations, which stop applying; `finalize` then requests a sync.` |
| 23 | 369 | deletedMessageIds | `Event, also recorded by `FinalStateReplayer.applyReplay` in `messagesRemovedContext`.` |
| 24 | 370 | updateConfig | `Event.` |
| 25 | 371 | updatedStarsBalance | `Event.` |
| 26 | 372 | updatedTonBalance | `Event.` |
| 27 | 373 | walletTransferApiUpdates | `Event, mapped to `WalletTransferUpdate`s by `buildResult`.` |
| 28 | 374 | walletTonConnectEventBatch | `Event: what `walletTonConnectEvents(operation:)` finds in every operation.` |
| 29 | 375 | updatedWalletState | `Event.` |
| 30 | 376 | updatedStarsRevenueStatus | `Event.` |
| 31 | 377 | updatedStarsReactionsDefaultPrivacy | `Persisted by `finalize`.` |
| 32 | 378 | reportMessageDelivery | `Event.` |
| 33 | 379 | updatedStarGiftAuctionState | `Event.` |
| 34 | 380 | updatedStarGiftAuctionMyState | `Event.` |
| 35 | 381 | updatedEmojiGameInfo | `Event.` |
| 36 | 382 | recentlyUsedGuestChatBots | `Persisted by `finalize` as recently used inline bots.` |
| 37 | 383 | webBrowserSettingsUpdates | `Persisted by `finalize`, applied in order to the web browser settings.` |
| 38 | 450 | liveTypingDraftUpdates | `Consulted by later `.AddMessages` (a message cancels its draft); persisted by `finalize`.` |
| 39 | 525 | addedReactionEvents | `Event: new reactions to the account's messages in private chats.` |
| 40 | 544 | invalidateGroupStats | `Persisted by `finalize`: the peer groups whose message stats are synchronized again.` |
| 41 | 551 | topUpperHistoryBlockMessages | `Read by `finalize`: each previous-state hole ends below the batch's top message there.` |
| 42 | 557 | messageThreadStatsDifferences | `Persisted by `finalize`: each thread's reply-count change (`addMessageThreadStatsDifference`).` |
| 43 | 574 | isPremiumUpdated | `Event.` |
| 44 | 2288 | addedSecretMessageIds | `Filled by `finalize`'s decryption; added to `addedIncomingMessageIds`.` |
| 45 | 2289 | addedSecretMessageAuthorIds | `Filled by `finalize`'s decryption; each author's typing is cleared.` |

(In the tables the backquotes inside a `///` line are literal: write e.g. `    /// Persisted by \`finalize\`.` with
real backticks.) Stored property initializers run before `init`'s body; every one is pure (`[]`, `[:]`, `Set()`,
`false`, implicit nil), so moving them from their declaration points to the context's construction is unobservable.

### 1.5 The content methods (M1)

`applyContentOperations()` after M1 (exact text of the method; the 86 label/body pairs follow section 3):

```swift
    /// Applies the final state's operations in the order `optimizedOperations` batches them: each case calls its
    /// method in `StateReplay+<Family>.swift`, and the cases keep the order of the switch they come from. The two
    /// operations with no replay effect stay here.
    func applyContentOperations() {
        for operation in optimizedOperations(finalState.state.operations) {
            walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))
            switch operation {
                case let .AddMessages(messages, location):
                    self.applyAddMessages(messages, location)
                case let .AddScheduledMessages(messages):
                    self.applyAddScheduledMessages(messages)
                …
                case .UpdateAttachMenuBots:
                    // No replay effect: the operation exists as a batching barrier between AddMessages runs (see optimizedOperations).
                    break
                …
                case .UpdateWalletTonConnectEvent:
                    break
                …
            }
        }
    }
```

Each label line is C1's (16 spaces); each call is 20 spaces, `self.<method>(<bindings except _, in order>)`, `()`
when the label binds nothing.

A family file (exact shape): `StateReplay.swift`'s import block (`:1-6`), `''`, the family's `///` line(s) (section 3),
`extension ReplayContext {`, the methods in switch order separated by one line of four spaces (`'    '`, as stage 3's
family files), `}`. A method is `    func <name>(<params>) {`, the body re-indented uniformly so its smallest
indentation is 8 (C1's bodies are at 20: a shift of 12; equivalently base indentation − 8), `    }`. Methods are not
`mutating` (a class), not `private`, not `@discardableResult`.

`StateReplay+StateAdvance.swift` after M1 starts, after the import block and `''`, with exactly:

```swift
/// The account and channel state operations: the account state (pts, qts, date, seq) and each channel's pts,
/// invalidated pts and synchronized-until message id. They run after every content operation of a final state.
extension ReplayContext {
    func applyUpdateState(_ innerState: AuthorizedAccountState.State) {
```

### 1.6 `StateAdvance`, `BatchedReplayOperations`, `batchContentAndDeferStateOperations`, `applyStateAdvance` (B1)

New file `Sources/State/Sync/StateReplayBatching.swift`, exact text:

```swift
import Foundation
import Postbox

/// The account and channel state a final state advances, as `batchContentAndDeferStateOperations` collects it from
/// the state operations: for each kind, and each channel, the last value wins. `ReplayContext.applyStateAdvance`
/// applies it after every content operation, in this order: the account state, then each channel's pts, invalidated
/// pts and synchronized-until message id, each dictionary iterated once.
struct StateAdvance {
    /// The last `.UpdateState`'s account state; nil when the final state moves none.
    var accountState: AuthorizedAccountState.State?
    /// Each channel's last `.UpdateChannelState` pts.
    var channelStates: [PeerId: AccountStateChannelState] = [:]
    /// Each channel's last `.UpdateChannelInvalidationPts`.
    var invalidatedChannelPts: [PeerId: Int32] = [:]
    /// Each channel's last `.UpdateChannelSynchronizedUntilMessage`.
    var channelSynchronizedUntilMessageIds: [PeerId: MessageId.Id] = [:]
}

/// A final state's operations as `replayFinalState` applies them: `content` first, in order, then `stateAdvance`.
struct BatchedReplayOperations {
    /// Every operation but the four state operations, in order and batched (`batchContentAndDeferStateOperations`).
    let content: [AccountStateMutationOperation]
    let stateAdvance: StateAdvance
}

private final class PendingMessageBatch {
    var messages: [StoreMessage]
    var location: AddMessagesLocation

    init(messages: [StoreMessage], location: AddMessagesLocation) {
        self.messages = messages
        self.location = location
    }
}

/// Splits a final state's operations into the content operations, in order (`content`), and the account and channel
/// state they advance (`stateAdvance`), which `replayFinalState` applies after every content operation. Adjacent
/// `.AddMessages` at one location are merged into one, and so are the `.AddScheduledMessages` and the
/// `.AddQuickReplyMessages` of each run between two other content operations: any other content operation first ends
/// the three pending batches, emitted (when not empty) as `.AddMessages`, `.AddScheduledMessages` and
/// `.AddQuickReplyMessages`, in that order; a state operation ends none of them. The batches still pending at the end
/// close `content`, in the same order.
func batchContentAndDeferStateOperations(_ operations: [AccountStateMutationOperation]) -> BatchedReplayOperations {
    var result: [AccountStateMutationOperation] = []

    var stateAdvance = StateAdvance()

    var currentAddMessages: PendingMessageBatch?
    var currentAddScheduledMessages: PendingMessageBatch?
    var currentAddQuickReplyMessages: PendingMessageBatch?
    for operation in operations {
        switch operation {
        <base :132-145 verbatim: the 79-constructor label and its flush body>
            case let .UpdateState(state):
                stateAdvance.accountState = state
            case let .UpdateChannelState(peerId, pts):
                stateAdvance.channelStates[peerId] = AccountStateChannelState(pts: pts)
            case let .UpdateChannelInvalidationPts(peerId, pts):
                stateAdvance.invalidatedChannelPts[peerId] = pts
            case let .UpdateChannelSynchronizedUntilMessage(peerId, id):
                stateAdvance.channelSynchronizedUntilMessageIds[peerId] = id
        <base :154-174 verbatim, with `OptimizeAddMessagesState(` → `PendingMessageBatch(` (3 occurrences)>
        }
    }
    <base :177-187 verbatim (the three trailing flushes and their blank lines)>

    return BatchedReplayOperations(content: result, stateAdvance: stateAdvance)
}
```

(The `<…>` placeholders are the only places a drafter copies base text; the JSON's `code` carries the full text. The
base's odd indentation — the long label at 8, the other labels at 12 — is kept as it is.)

`applyStateAdvance` (B1 inserts it as the first method of `StateReplay+StateAdvance.swift`; exact text):

```swift
    /// Applies the state operations `batchContentAndDeferStateOperations` deferred, after every content operation:
    /// the account state, then each channel's pts, invalidated pts and synchronized-until message id, each through
    /// the method its operation's case calls, each dictionary iterated once.
    func applyStateAdvance(_ stateAdvance: StateAdvance) {
        if let accountState = stateAdvance.accountState {
            self.applyUpdateState(accountState)
        }
        for (peerId, state) in stateAdvance.channelStates {
            self.applyUpdateChannelState(peerId, state.pts)
        }
        for (peerId, pts) in stateAdvance.invalidatedChannelPts {
            self.applyUpdateChannelInvalidationPts(peerId, pts)
        }
        for (peerId, id) in stateAdvance.channelSynchronizedUntilMessageIds {
            self.applyUpdateChannelSynchronizedUntilMessage(peerId, id)
        }
    }
    
```

(the trailing line is `'    '`, the family files' separator, before `    func applyUpdateState(`). This is
`optimizedOperations`' emission tail (`:189-203`) with each `result.append(.X(…))` replaced by the call the dispatcher
makes for `.X`; the containers are the batcher's, built by the same writes, so each is iterated in the order it was
emitted in.

`applyContentOperations` after B1 (doc, header and loop header; exact text):

```swift
    /// Applies the content operations, in order: each case calls its method in `StateReplay+<Family>.swift`, and the
    /// cases keep the order of the switch they come from. The two operations with no replay effect stay here.
    /// `walletTonConnectEvents(operation:)` runs for every content operation first; it finds nothing in the four state
    /// operations, which `applyStateAdvance` applies afterwards.
    func applyContentOperations(_ operations: [AccountStateMutationOperation]) {
        for operation in operations {
```

and directly above `                case let .UpdateState(innerState):` (exact text):

```swift
                // Never reached: batchContentAndDeferStateOperations keeps the four state operations out of the content
                // operations, and applyStateAdvance applies them. The cases keep the switch exhaustive.
```

### 1.7 `finalize()` and its steps (F1)

`finalize()` after F1 (exact text, in `StateReplay.swift`):

```swift
    /// The steps after every operation, in the order they ran as the tail of `replayFinalState`; each is a method in
    /// `StateReplay+Finalize.swift`.
    ///
    /// Fire-and-forget: work the replay starts inside the transaction that runs after it, on another queue, and is
    /// never waited for. Here, `applyLangPackDifferences` and `applyUpdatedThemes` start an account-manager
    /// transaction each (the first may queue a Postbox transaction from there); among the content operations,
    /// `applyDeleteMessagesWithGlobalIds` and `applyUpdateMinAvailableMessage` start `MediaBox.removeCachedResources`.
    func finalize() {
        self.addHolesFromPreviousState()
        self.applyForumTopicListResets()
        self.applyMessageThreadStatsDifferences()
        self.applyPeerActivityTimestamps()
        self.applyStickerPackOperations()
        self.addRecentlyUsedStickers()
        self.applySlowModeTimeouts()
        self.applyRecentGifs()
        self.addRecentlyUsedGuestChatBots()
        self.invalidatePeerGroupStats()
        self.addSecretChatTypingActivities()
        self.processAddedSecretMessages()
        self.clearTypingOfSecretMessageAuthors()
        // Fire-and-forget: each may start an account-manager transaction that runs after this one.
        self.applyLangPackDifferences()
        self.applyUpdatedThemes()
        self.applyWebBrowserSettingsUpdates()
        self.applyUpdatedWallpapers()
        self.addSecretMessagesToIncomingIds()
        self.reconcileWalletTransferMessages()
        self.deletePossiblyDeliveredMessages()
        self.requestChatListFiltersSyncIfNeeded()
        self.synchronizeStoriesOfFeedPeers()
        self.applyStarsReactionsDefaultPrivacy()
        self.applyLiveTypingDraftUpdates()
    }
```

`StateReplay+Finalize.swift`: the import block, `''`, the line
`/// The steps of \`ReplayContext.finalize\`, after every operation, in its order.`, `extension ReplayContext {`, the 24
methods of section 4 in order, separated by `'    '`, `}`. A method is `    /// <doc>`, `    func <name>() {`, the step's
lines unchanged (they are at 8 in C1's `finalize()` and stay at 8), `    }`.

### 1.8 `buildResult()` (C1)

C1's move of `:2591-2633` (+4). It stays last: its `walletTransferUpdates:` argument builds
`WalletTransaction(apiTransaction:transaction:)`, which reads the transaction (`Wallet.swift:342-354`, through
`WalletTransactionPeer`), in argument order, as today.

### 1.9 `StoreMessage(updating:attributes:tags:)` (S1) — new file `Sources/State/Sync/StoreMessage+Updating.swift`, exact text

```swift
import Foundation
import Postbox

extension StoreMessage {
    /// `message` to store again with `attributes` and `tags` in place of its own and every other field as stored:
    /// no custom stable id, the forward info as `StoreMessageForwardInfo(_:)` builds it, the author's id. For the
    /// replay's `transaction.updateMessage` closures that change only attributes and tags.
    convenience init(updating message: Message, attributes: [MessageAttribute], tags: MessageTags) {
        self.init(id: message.id, customStableId: nil, globallyUniqueId: message.globallyUniqueId, groupingKey: message.groupingKey, threadId: message.threadId, timestamp: message.timestamp, flags: StoreMessageFlags(message.flags), tags: tags, globalTags: message.globalTags, localTags: message.localTags, forwardInfo: message.forwardInfo.flatMap(StoreMessageForwardInfo.init), authorId: message.author?.id, text: message.text, attributes: attributes, media: message.media)
    }
}
```

`StoreMessage` is a `public final class` in Postbox (`Message.swift:922`), so an extension init must be `convenience`
(precedent: `StoreMessage_Telegram.swift:490`, `ProcessSecretChatIncomingDecryptedOperations.swift:572`). `message.id`
is a `MessageId`, which selects the designated `init(id: MessageId, …)` (`Message.swift:939`), as every site does.

---

## 2. Tasks

| # | ID | Title | Area | Mechanism | Tests added | TC after |
|---|---|---|---|---|---|---|
| 1 | V1 | `ReplayRejection` names the three verification checks | VB | JSON | 6 (`ReplayRejectionTests`) | 536 |
| 2 | P1 | `ReplayPrepass.prepare` holds what the replay did before the first operation | C | `move_P1.py` + JSON | 3 (`ReplayPrepassTests`) | 539 |
| 3 | C1 | `ReplayContext` holds `replayFinalState`'s locals; the loop, the tail and the result become its methods | C | `move_C1.py` | 0 | 539 |
| 4 | M1 | One method per replayed operation, in `StateReplay+<Family>.swift` | M | `move_M1.py` + JSON | 0 | 539 |
| 5 | B1 | `batchContentAndDeferStateOperations` and `StateAdvance` replace `optimizedOperations` | VB | JSON | 6 (`ReplayBatchingTests`) | 545 |
| 6 | F1 | `finalize`'s steps become named methods in `StateReplay+Finalize.swift` | FS | `move_F1.py` | 0 | 545 |
| 7 | S1 | `StoreMessage(updating:attributes:tags:)` replaces the identical-field rebuilds | FS | JSON | 1 (`StoreMessageUpdatingTests`) | 546 |

Every task: one commit, TelegramCoreTests green at the count above, 0 failures. New test files go under
`submodules/TelegramCore/Tests/StateSync/` (the test target globs `Tests/**/*.swift`). All four new suites
(`ReplayRejectionTests`, `ReplayPrepassTests`, `ReplayBatchingTests`, `StoreMessageUpdatingTests`) name types or
functions their task introduces, so they cannot compile before its production edits: the executor runs the suite only
after `--prod` (and the move script), with no compile-RED cycle after `--tests` (stage 4's ruling 7). They are new-API
tests, not characterization tests; each is mutation-checked at the stage end (break the pinned line in a scratch edit,
see it fail, revert). Commit subjects:
V1 `TelegramCore: ReplayRejection names replayFinalState's three verification checks`;
P1 `TelegramCore: ReplayPrepass.prepare holds what the replay does before its first operation`;
C1 `TelegramCore: ReplayContext holds replayFinalState's locals`;
M1 `TelegramCore: one method per replayed operation, in StateReplay+<Family>.swift`;
B1 `TelegramCore: batchContentAndDeferStateOperations and StateAdvance replace optimizedOperations`;
F1 `TelegramCore: the replay's steps after the operations become named methods`;
S1 `TelegramCore: StoreMessage(updating:attributes:tags:) for the replay's attribute and tag rebuilds`.

### V1 — `ReplayRejection` names the three verification checks

- **Goal:** spec 4.2 `verify` and 4.3 "`verifyTransaction`'s three checks become named predicates".
- **Owns:** `StateReplay.swift` `:44-108` (`verifyTransaction` and the blank line after it: deleted) and `:337-343`
  (the verify block, replaced); the new `StateReplayVerification.swift` (section 1.2); comment-only edits naming
  `verifyTransaction` → `ReplayRejection.verify` in `StateReplayPolicy.swift:8` and `:24` and `SyncSnapshot.swift:115`
  and `:418` (rewrap to ≤ 120 columns where the longer name needs it; no other words change); the new test file.
- **Leaves (exact):** the verify block of section 1.1 (four lines, at 4 spaces), followed by the base's `:344`
  (`'    '`) and the rest of the function unchanged. P1 and C1 locate this block structurally (section 5.3) and copy it.
- **Tests (`ReplayRejectionTests: StateSyncTestCase`, +6):** final states built as in `FinalStateReplayerTests`
  (`AccountInitialState` + `AccountMutableState`, operations appended to `state.operations` directly), checked inside
  `self.fixture.transaction { ReplayRejection.verify($0, finalState: state) }`:
  1. `testMissingPeersAreReportedBeforeAnyStateIsRead` — snapshot `peerIds: [user 2000]`, `peers` empty, and an
     `.UpdateState` over a stale snapshot (stored pts 105, snapshot 100): `.missingPeers([user 2000])`.
  2. `testAMovedAccountStateIsReportedOverAMovedChannel` — stored pts 105 vs snapshot 100 with `.UpdateState`, and a
     channel stored at pts 50 with snapshot `channelStates[c] = AccountStateChannelState(pts: 40)` and an
     `.UpdateChannelState(c, 41)`: `.accountStateChanged`.
  3. `testChannelsWhosePtsMovedAreReported` — the account state matches; channel `c` mismatched and channel `d`
     matched (both moved): `.channelStateChanged([c])`.
  4. `testAStateNothingMovedUnderIsAccepted` — stored pts 105, snapshot 100 but no `.UpdateState`; an
     `.UpdateChannelState` for a channel with no stored state and no snapshot state: nil.
  5. `testStoredStatesMatchTheSnapshotOnlyWhenEqual` (pure) — `accountStateMatches`: nil stored → false, equal → true,
     different → false; `channelStateMatches`: equal pts → true, different → false, nil/nil → true, nil/snapshot →
     false, stored/nil → false (`ChannelState(pts:invalidatedPts:synchronizedUntilMessageId:)`).
  6. `testStatesMovedByCollectsTheStateOperations` (pure) — `[.ReadInbox(id), .UpdateChannelState(c, 1),
     .UpdateChannelState(d, 2), .UpdateChannelState(c, 3)]` → `(false, [c, d])`; with an `.UpdateState` added →
     `(true, [c, d])`.
  The seeded stored state uses `self.fixture.seedAccount(state:)` and `self.seedChannel(_:pts:storedMessageId:)`.
- **Equivalence:** section 1.2's paragraph; the caller's `!= nil` keeps today's single log line and nil.

### P1 — `ReplayPrepass.prepare` holds what the replay did before the first operation

- **Goal:** spec 4.2 `prepare` returns `ReplayPrepass` (previous-state hole lower bounds, incoming ids not yet stored,
  read maxima, wallet ids).
- **Owns:** `move_P1.py`; `replayFinalState`'s prologue (from after the verify block to before the
  `for operation in optimizedOperations(finalState.state.operations) {` line); the new `StateReplayPrepass.swift`;
  JSON: `private func recordPeerActivityTimestamp(` → `func recordPeerActivityTimestamp(` (`:208`; `prepare` lives in
  another file), and `AccountIntermediateState.swift:223-224`'s doc words "`replayFinalState` reads each top after it
  stores the pre-cached stories and before it applies any operation" → "`ReplayPrepass.prepare` reads each top after it
  stores the pre-cached stories, before the replay applies any operation"; the new test file.
- **`move_P1.py` moves exactly these 14 statements** (located by their exact stripped first line, each once, at the
  function's depth 1, each taken whole to its closing brace), in this order, into `prepare`'s body re-indented +4:

  | # | Base | First line |
  |---|---|---|
  | 1 | 367 | `var peerActivityTimestamps: [PeerId: Int32] = [:]` |
  | 2 | 385 | `var holesFromPreviousStateMessageIds: [MessageId] = []` |
  | 3 | 387-395 | `for (id, story) in finalState.state.preCachedStories {` |
  | 4 | 397-415 | `for (peerId, namespaces) in finalState.state.namespacesWithHolesFromPreviousState {` |
  | 5 | 417 | `var wasOperationScheduledMessageIds: [MessageId] = []` |
  | 6 | 419 | `var readInboxCloudMessageIds: [PeerId: Int32] = [:]` |
  | 7 | 421 | `var addedOperationIncomingMessageIds: [MessageId] = []` |
  | 8 | 422 | `var addedConferenceInvitationMessagesIds: [MessageId] = []` |
  | 9 | 452-522 | `for operation in finalState.state.operations {` |
  | 10 | 523 | `var wasScheduledMessageIds:[MessageId] = []` |
  | 11 | 524 | `var addedIncomingMessageIds: [MessageId] = []` |
  | 12 | 527-534 | `if !wasOperationScheduledMessageIds.isEmpty {` |
  | 13 | 535-542 | `if !addedOperationIncomingMessageIds.isEmpty {` |
  | 14 | 576 | `let mappedWalletMessageIds = applyWalletTransferMessageIds(transaction: transaction, mappings: finalState.state.updatedOutgoingUniqueMessageIds)` |

  In `prepare`, consecutive statements are separated by one `''` when any line stood between them in the function, by
  nothing when they were adjacent (so: 1 '' 2 '' 3 '' 4 '' 5 '' 6 '' 7 8 '' 9 10 11 '' 12 13 '' 14), then `''` and
  the generated `return`.
- **Output in the function (exact):** the verify statement; `''`; the eight lines of section 1.3; `''`; every line of
  the old prologue region that was not moved, in order, with each run of blank lines collapsed to one `''` and
  leading/trailing blanks dropped; `''`; the `for operation in optimizedOperations(…) {` line and everything after,
  untouched. The remaining prologue is then: the 37 accumulator declarations of `:345-383` minus `:367`, the enum
  (`:424-448`), `:450`, `:525`, `:544`, the struct (`:546-549`), `:551`, the class (`:553-556`), `:557`, the func
  (`:558-572`), `:574` — declarations only.
- **Checks before writing:** the function is found once; its first statement is the verify `if` (section 5.3);
  each of the 14 first lines occurs exactly once at depth 1, in this order; after removal the prologue holds only
  declarations (`var`/`let` single lines, `enum`/`struct`/`final class`/`func` blocks) — so no statement with a
  transaction call was left behind; the moved statements read no function-local name other than the ones they declare
  and the parameters `transaction` and `finalState`; the remaining function text reads none of the 7 moved names before
  its binding (trivially true: the bindings are first) and no longer reads `wasOperationScheduledMessageIds` or
  `addedOperationIncomingMessageIds`; the multiset of non-blank stripped lines (old function) equals (new function +
  new file) minus generated lines; braces balance; `StateReplayPrepass.swift` does not exist yet; refuses a second
  run (finds `ReplayPrepass.prepare(` in the function). Prints `verified: 14 statements …, 7 bindings`.
- **Equivalence:** the transaction calls run in today's order and before every operation: `setStory` writes (3), hole
  top reads (4), the pure scan (9), the two `filterStoredMessageIds` reads (12, 13), `applyWalletTransferMessageIds`
  (14, reads and writes). Only pure declarations move relative to them. The scan still iterates
  `finalState.state.operations` (unbatched). The seven values reach the function as the same values (copies of
  values; a dictionary's copy shares, then copies, its storage with layout and seed preserved).
- **Tests (`ReplayPrepassTests: StateSyncTestCase`, +3), each calling `ReplayPrepass.prepare` inside
  `self.fixture.transaction`:**
  1. `testPrepareTakesEachPeersHighestCloudReadMaximum` — `.ReadInbox(cloud 5)`, `.ResetReadState(… maxIncomingReadId:
     9 …)`, `.ResetIncomingReadState(… maxIncomingReadId: 7 …)` for one peer, and a `.ReadInbox` in a non-cloud
     namespace with a higher id: `readInboxCloudMessageIds == [peer: 9]`.
  2. `testPrepareListsOnlyIncomingTopMessagesThatAreNotStored` — a user chat (`seedUserChat`) with incoming message 10
     stored (`fixture.storeMessage`); `.AddMessages([incoming 10 (date d+1), incoming 11 (date d+2), outgoing 12],
     .UpperHistoryBlock)` and `.AddMessages([incoming 13], .Random)`: `addedIncomingMessageIds == [11]` and
     `peerActivityTimestamps == [user: d+2]`.
  3. `testPrepareStartsEachPreviousStateHoleAboveTheSynchronizedOrStoredTop` — a channel with stored message 10 and a
     `ChannelState` whose `synchronizedUntilMessageId` is 20, a second channel with stored message 10 and no
     synchronized id, a user chat with no message; `namespacesWithHolesFromPreviousState` naming the three (cloud):
     `Set(holesFromPreviousStateMessageIds) == [c1: 21, c2: 11, user: 1]` (a set: the order is the dictionary's).

### C1 — `ReplayContext` holds `replayFinalState`'s locals

- **Goal:** spec 4.1 (the context, each member with a one-line reader note) and 4.2's phase skeleton (`buildResult`
  included; the F2 of the suggested decomposition).
- **Owns:** `move_C1.py`; `StateReplay.swift` from `replayFinalState`'s body to the end of the file.
- **Produces:** the entry point of section 1.1 (after C1) and the class of section 1.4.
- **The three rewrites (stripped old → stripped new, each applied exactly once, in moved text):**

  | Base | Old | New |
  |---|---|---|
  | 867 | `addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)` | `self.addMessageThreadStatsDifference(threadKey: id, remove: remove, addedMessagePeer: nil, addedMessageId: nil, isOutgoing: false)` |
  | 2339 | `let _ = (accountManager.transaction { transaction -> Void in` | `let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in` |
  | 2390 | `let _ = accountManager.transaction { transaction in` | `let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in` |

- **What moves where:** the 37 + 6 accumulator declarations and `:2288-2289` → table C (verbatim, at 4); the 8 P1
  binding lines → table B (rewritten declarations + init lines); the three nested types and the func → the class
  (verbatim, at 4); `:578-1986` → `applyContentOperations()` (+4); `:1988-2589` minus `:2288-2289` →
  `finalize()` (+4); `:2591-2633` → `buildResult()` (+4). `:2006` (`resetForumTopicResults`) and `:2290`
  (`keepArchivedUnmuted`) stay locals of `finalize()`: each is read within one F1 step only.
- **Checks before writing:** the structure (function once; verify `if` first; the `let prepass` line and the 7
  bindings in section 1.3's order; the declaration region holds only the expected declarations — 43 single-line
  `var`s with the names of table C rows 1-43, `enum LiveTypingDraftUpdate {`, `struct PeerIdAndMessageNamespace:
  Hashable {`, `final class MessageThreadStatsRecord {`, `func addMessageThreadStatsDifference(threadKey:`; exactly one
  `for operation in optimizedOperations(finalState.state.operations) {` at depth 1; the tail's last statement is
  `return AccountReplayedFinalState(` to the function's closing brace; `:2288-2289`'s two lines occur once at depth 1 in
  the tail); member names are unique and none is referenced in the function before its declaration; no `return`,
  `continue` or unlabelled `break` at the loop's level outside closures and nested loops/switches (there is none);
  the three rewrites apply once each; the **closure-read check** (section 5.4) compares as a **multiset** of
  (stripped opening line, set of member names): the moved text's closures that read a member must be exactly table D's
  12 rows, so the opening line shared by rows 2 and 3 is expected twice (a dict keyed by the line would report 11); the switch's 86 labels are unchanged and in order (depth 4 in the new
  method); the multiset of non-blank stripped lines old = new − generated, with the 3 rewrites and the 8 binding lines
  accounted for; braces balance; refuses a second run (`final class ReplayContext {` exists). Prints `verified: 61
  stored properties (9 inputs, 7 from the prepass, 45 accumulators), 3 types, 1 method, 86 labels, 3 rewrites, 12
  closures reading members`.
- **Table D — every closure in moved text that reads a member** (the closure-read convention of section 5.4; text is
  after C1's rewrites):

  | # | In | Opening line (stripped) | Members read | Escapes? |
  |---|---|---|---|---|
  | 1 | `.EditMessage` | `transaction.updateMessage(id, update: { previousMessage in` | transaction | no (`Postbox.swift:626`) |
  | 2 | `.UpdateChatListFilterOrder` | `let _ = updateChatListFiltersState(transaction: transaction, { state in` | syncChatListFilters (written) | no (`ChatListFiltering.swift:1256`) |
  | 3 | `.UpdateChatListFilter` | the same text as 2 | syncChatListFilters (written) | no |
  | 4 | lang packs | `let _ = (accountManager.transaction { [langPackDifferences = self.langPackDifferences, postbox = self.postbox] transaction -> Void in` | langPackDifferences, postbox, transaction | yes: all three are its capture constants or parameter |
  | 5 | lang packs, inside 4 | `let _ = (postbox.transaction { transaction -> Void in` | transaction | yes: its parameter |
  | 6 | themes | `let themes = entries.map { entry -> TelegramTheme in` | updatedThemes | no (`Array.map`) |
  | 7 | themes | `let _ = accountManager.transaction { [updatedThemes = self.updatedThemes] transaction in` | transaction, updatedThemes | yes: capture constant and parameter |
  | 8 | themes, inside 7 | `transaction.updateSharedData(SharedDataKeys.themeSettings, { current in` | updatedThemes | inside 7: 7's capture constant |
  | 9 | web browser | `transaction.updatePreferencesEntry(key: PreferencesKeys.webBrowserSettings, { current in` | webBrowserSettingsUpdates | no (`Postbox.swift:953`) |
  | 10 | live typing drafts | `transaction.combineTypingDrafts(locations: Set(liveTypingDraftUpdates.keys), update: { key, current in` | liveTypingDraftUpdates, transaction | no (`Postbox.swift:1512`) |
  | 11 | result | `walletTransferUpdates: walletTransferApiUpdates.compactMap { update in` | transaction | no |
  | 12 | result, inside 11 | `return .sentTransaction(WalletSentTransfer(apiTransfer: data), data.transaction.map {` | transaction | no (`Optional.map`) |

  The `.DeleteMessages` closure (`:866`) reads no member after the rewrite (`self.` qualifies the call), so it is not in
  the table. The member `addMessageThreadStatsDifference` (a method) counts as a member for this check.
- **Equivalence:** same statements in the same order on the same thread; the class is a local reference created after
  `prepare`, used synchronously, released at the function's return; implicit `self` resolves every moved name to the
  member that replaced the local of the same name (shadowing is the same: case bindings and body locals shadow members
  exactly as they shadowed the function's locals); `transaction` closure parameters still shadow (rows 4, 5, 7).

### M1 — one method per replayed operation, in `StateReplay+<Family>.swift`

- **Goal:** spec 4.2 `applyContentOperations`: "the loop and switch, case bodies moved verbatim into per-family methods".
- **Owns:** `move_M1.py`; `applyContentOperations()`'s doc and switch; the 12 new family files; JSON: drop `private` from
  `reactionGeneratedEvent` (`:8`), `upsertEphemeralReplacement` (`:218`) and `deleteEphemeralMessages` (`:270`) — their
  callers move to `+Messages`.
- **Rules (no judgement per case):** section 3 is the partition and every signature. Method name = `apply` + the case
  name as written (`AddMessages` → `applyAddMessages`, `UpdateState` → `applyUpdateState`). Parameters: one per binding
  that is not `_`, named like the binding, external label `_`, typed by the associated value's type at that position
  in `enum AccountStateMutationOperation` (`Account/AccountIntermediateState.swift:75-161`, read by the script and
  cross-checked against section 3's signatures); the two closure-typed parameters are `@escaping` (`.UpdatePeer`'s and
  `.UpdateCachedPeerData`'s `f`). Brace depths after C1: `final class ReplayContext {` opens depth 1,
  `func applyContentOperations() {` depth 2, the `for operation in …` loop depth 3, `switch operation {` depth 4; the
  labels are the lines at depth 4 that start with `case `, and a case body is the lines between two labels (the last
  ends at the switch's closing brace). The loop header and the
  `walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))` line are at depth 3,
  outside every body, and stay in the dispatcher unchanged. A body reads the loop variable `operation` only where its
  own label binds that name (`.UpdateInstalledStickerPacks(operation)`, row 44); the script checks that, so no method
  takes the switch subject. Bodies move verbatim, re-indented (section 1.5). The dispatcher keeps every label, in
  order; the two dispatcher-only cases keep their body lines as they are.
- **Leaves (exact):** section 1.5's dispatcher doc and shape, the call format, the family-file shape, and the
  `+StateAdvance.swift` head. Its two `///` lines are final: true before B1 (`optimizedOperations` emits the state
  operations last) and after it (`applyStateAdvance`), so B1 does not edit them.
- **Checks before writing:** after C1 (one `final class ReplayContext {`, one `func applyContentOperations() {` whose
  doc is C1's two lines, the loop, the `walletTonConnectEventBatch.append` line, `switch operation {`, labels at depth
  4 of the file's brace stack); the partition is exact (84 methods + 2 dispatcher-only = 86, every family non-empty);
  each body's signature matches section 3 and the enum; per body: braces balance, no `break`/`continue`/`fallthrough`
  leaves it (all 18 `break`s are accounted for: 2 are the dispatcher-only bodies, the others bind inside — 8 inner
  `switch`, 2 inner `for`, 2 `break inner`, 4 `break loop`), no `return` outside a closure (47 `return`s, all in
  closures), the closure-read check per body equals table D rows 1-3 (`applyEditMessage`: transaction;
  `applyUpdateChatListFilterOrder`, `applyUpdateChatListFilter`: syncChatListFilters) and nothing else; no generated
  method name occurs as a bare identifier anywhere in `ReplayContext`'s text (so a member method cannot shadow a global
  function a body calls); then on the output: dispatcher labels equal the old labels in order, each once; every body
  occurs once, contiguously, framed by its method; each method declared once and called once; the multiset of non-blank
  stripped lines is preserved once generated lines are accounted for; every file's braces balance; no family file
  exists yet. Prints `verified: 86 labels, 84 methods in 12 files, 2 kept in the dispatcher`.
- **Equivalence:** the same code in the same order; each case is one synchronous call; parameters carry the bindings'
  names and types, so no body line changes; inside an extension of the class, members resolve through implicit `self`
  as in the method they came from; `var messages = messages` in `applyAddMessages` shadows the parameter exactly as it
  shadowed the case binding (a pattern binding and a parameter both sit in the scope enclosing the body).

### B1 — `batchContentAndDeferStateOperations` and `StateAdvance` replace `optimizedOperations`

- **Goal:** spec 4.2 `applyStateAdvance` and 4.3's rename.
- **Owns (JSON only):** in `StateReplay.swift`: delete `:109-207` (`OptimizeAddMessagesState`, `optimizedOperations`,
  the blank line after); add the entry point's doc and replace `    context.applyContentOperations()\n` by the three lines
  of section 1.1 (after B1); replace `applyContentOperations`' doc, header and loop header (M1's three doc lines +
  `    func applyContentOperations() {` + `        for operation in optimizedOperations(finalState.state.operations) {`)
  by section 1.6's text; insert section 1.6's comment above `                case let .UpdateState(innerState):`; in the
  `.UpdateAttachMenuBots` body replace `(see optimizedOperations)` by `(see batchContentAndDeferStateOperations)`. In
  `StateReplay+StateAdvance.swift`: insert `applyStateAdvance` (anchor: `extension ReplayContext {\n    func
  applyUpdateState(_ innerState: AuthorizedAccountState.State) {\n`). New: `StateReplayBatching.swift`; the test file.
- **Equivalence:** `content` is `optimizedOperations`' output without its state tail, element for element (the content
  arms and flushes are verbatim; the state arms now write the batcher's own `StateAdvance` containers — the same
  dictionary types, the same subscript writes in operation order, so last value wins and iteration order is the one the
  emission loops had); `applyStateAdvance` runs at the point the tail ran (after the last content operation, before
  the first step of `finalize`), iterates each container once in the emission order, and calls the method the
  dispatcher called for the emitted operation. **`walletTonConnectEvents(operation:)` no longer sees the four state
  operations, which is safe:** it returns `[]` for them (`TelegramEngine/Wallet/WalletTonConnect.swift:384-396`: only
  `.UpdateWalletTonConnectEvent`, `.AddMessages` and `.EditMessage` yield events; `default: return []`). The batcher is
  pure, so computing it before `applyContentOperations` rather than at the loop's head moves no transaction call.
- **Tests (`ReplayBatchingTests: XCTestCase`, pure, +6):** operations built from `StoreMessage`s with cloud ids in one
  user chat (the `fixture.storeMessage` initializer shape) and compared through a descriptor (`"AddMessages([1, 2],
  .UpperHistoryBlock)"`, `"AddScheduledMessages([3])"`, `"UpdateAttachMenuBots"`, …):
  1. `testAdjacentAddMessagesAtOneLocationAreMerged`;
  2. `testAddMessagesAtAnotherLocationStartANewBatch`;
  3. `testAnyOtherContentOperationEndsThePendingBatchesInOrder` (pending AddMessages, AddScheduled and AddQuickReply,
     then `.UpdateAttachMenuBots`: the three batches in that order, then the barrier);
  4. `testStateOperationsNeitherEndABatchNorReachTheContent` (AddMessages, `.UpdateState`, `.UpdateChannelState`,
     AddMessages at the same location → one merged AddMessages; `content` holds no state operation);
  5. `testTheLastValueOfEachStateOperationWins` (two of each kind, two channels; assert the four containers' contents —
     membership and values only, never the dictionaries' order);
  6. `testEmptyBatchesAreDroppedAndPendingBatchesCloseTheContent`.

### F1 — `finalize`'s steps become named methods

- **Goal:** spec 4.2 `finalize`: "today's post-loop steps as named steps, with the fire-and-forget side effects started
  inside the transaction grouped and labelled".
- **Owns:** `move_F1.py`; `finalize()` in `StateReplay.swift`; the new `StateReplay+Finalize.swift`.
- **Rules:** section 4 is the partition: each step starts at its exact first line and runs to the last non-blank line
  before the next step's first line (the last to `finalize`'s closing brace); the step's lines move unchanged (both at
  8); blank lines between steps are dropped; inside a step they are kept (as `''`).
- **Checks before writing:** after C1 (one `func finalize() {` with C1's doc line); every non-blank line of the body is
  in exactly one step, in order, each step's first line as listed; each step is a sequence of complete statements
  (balanced braces); no `break`/`continue`/`return` leaves a step (finalize's top-level transfers are all labelled or
  inside an inner loop or switch: `:2073`, `:2118-2122`, `:2200`, `:2243`, `:2322`, `:2465`); a name declared at a
  step's top level (`resetForumTopicResults`, `keepArchivedUnmuted`) is read by no other step; per step, the closures
  reading members equal table D rows 4-10 (`applyLangPackDifferences`: 4, 5; `applyUpdatedThemes`: 6, 7, 8;
  `applyWebBrowserSettingsUpdates`: 9; `applyLiveTypingDraftUpdates`: 10) and no other; no step name occurs as a bare
  identifier anywhere in `ReplayContext`'s text; the multiset and contiguity checks as M1's. Prints `verified: 24
  steps`.
- **Equivalence:** each step is one synchronous call in the old order; `processAddedSecretMessages` starts with the
  `fetchGlobalPrivacySettings(transaction:)` read, between `addSecretChatTypingActivities`' reads and the decryption
  loop, as `:2290` was; the two fire-and-forget steps are already adjacent (`:2336-2398`), so they are grouped and
  labelled in place, and nothing moves.

### S1 — `StoreMessage(updating:attributes:tags:)` replaces the identical-field rebuilds

- **Goal:** spec 4.4.
- **Owns (JSON only):** the sites of the table below; the new `StoreMessage+Updating.swift` (section 1.9); the test
  file. Family-file text is the base text with 8 fewer spaces (section 1.5); the two helpers are at the base's
  indentation.
- **Classification of every `StoreMessage(` rebuild in replay code** (all set `customStableId: nil` and keep
  `globallyUniqueId`, `groupingKey`, `threadId`, `timestamp`, `StoreMessageFlags(flags)`, `globalTags`, `localTags`,
  `author?.id`, `text`; forward info built as `StoreMessageForwardInfo(_:)` or memberwise with the same seven fields,
  `Message.swift:511-523`, which is the same value):

  | # | Site (after M1) | Base | Rebuilt fields | Verdict | Edit |
  |---|---|---|---|---|---|
  | T1 | `upsertEphemeralReplacement` (`StateReplay.swift`) | 249-265 | attributes new; tags, media as stored | helper | the 17-line `let message = StoreMessage(` … `)` → `let message = StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags)` |
  | T2 | `deleteEphemeralMessages` (`StateReplay.swift`) | 283-299 | attributes new; tags, media as stored | helper | the same at its indentation |
  | T3 | `applyUpdateReadThread` (`+Threads`) | 1018, 1026 | attributes changed; tags, media as stored | helper | delete the `let storeForwardInfo = …` line; the `return .update(StoreMessage(id: …))` line → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
  | T4 | `applyUpdateMessagesPinned` (`+Messages`) | 1280-1284, 1297 | tags changed; attributes, media as stored | helper | delete `var storeForwardInfo…`, the `if let forwardInfo …` block and the blank line after it; the return → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: tags))` (`let attributes` stays, still read) |
  | T5 | `applyUpdateMessageImpressionCount` (`+Messages`) | 1481-1484, 1492 | attributes changed | helper | delete the 4 forward-info lines; return → `…(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
  | T6 | `applyUpdateMessageReactions` (`+Messages`) | 1657, 1683 | attributes and tags changed | helper | delete the `let storeForwardInfo` line; return → `…(updating: currentMessage, attributes: attributes, tags: tags))` |
  | T7 | `applyUpdateAudioTranscription` (`+Messages`) | 1690-1693, 1707-1723 | attributes changed | helper | delete the 4 forward-info lines; the 17-line return → `return .update(StoreMessage(updating: currentMessage, attributes: attributes, tags: currentMessage.tags))` |
  | T8 | `applyUpdateExtendedMedia` (`+Messages`) | 1733-1736, 1753 | **media changed** | stays | add above the return: `// A full rebuild: the media changes, and StoreMessage(updating:attributes:tags:) keeps the stored media.` |

  Removing the forward-info locals is required, not cosmetic: left in place they are unused (`-warnings-as-errors`).
  They were pure reads of the `Message` (no transaction access), so computing the forward info inside the helper, only
  on the `.update` path, is unobservable. No other `StoreMessage(` construction exists in `StateReplay*.swift`
  (`grep -n "StoreMessage(" StateReplay.swift` at the base: exactly `:249`, `:283`, `:1026`, `:1297`, `:1492`, `:1683`,
  `:1707`, `:1753`).
- **Test (`StoreMessageUpdatingTests: StateSyncTestCase`, +1):** `testUpdatingKeepsEveryFieldButTheAttributesAndTags`
  — store (in one `fixture.transaction`) a message with a globally unique id, grouping key, thread id, flags, tags, a
  forward info whose author is a seeded user, text and an attribute; read it back as `Message`; compare every field of
  `StoreMessage(updating: message, attributes: [a2], tags: [.pinned])` with the old sites' full initializer called on
  the same message (`StoreMessage(id: message.id, customStableId: nil, …, forwardInfo:
  message.forwardInfo.flatMap(StoreMessageForwardInfo.init), …)`), field by field (`StoreMessage` is not Equatable).

---

## 3. The case → family table (all 86 labels, switch order)

The dispatcher keeps this order. Within a file, methods keep this relative order. Family files, in order of first
appearance, with their `///` line:

| File | `///` line |
|---|---|
| `StateReplay+Messages.swift` | `Messages: added (to a history, scheduled, quick replies), edited and deleted, and ephemeral replacements; what hangs off a message: polls, media and web pages, pins, views, reactions, transcriptions, extended media; drafts and delivery reports.` (wrap at 120 as two `///` lines) |
| `StateReplay+ChatList.swift` | `The chat list: chat inclusion, pinned chats and pinned saved chats, chat folders.` |
| `StateReplay+ReadStates.swift` | `Read states: inbox and outbox maxima, read-state resets, unread marks, unseen-tag summaries, read message contents and the feed.` |
| `StateReplay+Threads.swift` | `Message threads: thread read states, pinned forum topics, reset forum topics and a monoforum thread's paid-message exception.` |
| `StateReplay+StateAdvance.swift` | section 1.5's two lines |
| `StateReplay+Settings.swift` | `Account settings: notification settings, installed sticker packs and saved GIFs, language packs, themes, the app config, authorizations, bot connections and the in-app browser.` |
| `StateReplay+Peers.swift` | `Peers and their cached data: merged chats and users, peer updates, presences, auto-delete timers and wallpapers.` |
| `StateReplay+SecretChats.swift` | `Secret chats: the chat itself, its incoming encrypted messages (queued here, decrypted by \`finalize\`) and its read outbox.` |
| `StateReplay+Typing.swift` | `Typing activity and live typing drafts.` |
| `StateReplay+Calls.swift` | `Calls and group calls.` |
| `StateReplay+Stories.swift` | `Stories.` |
| `StateReplay+Payments.swift` | `Stars and TON balances, the wallet, stars revenue, the paid-reaction default privacy, gift auctions and the emoji game.` |

Counts: Messages 18, ChatList 6, ReadStates 8, Threads 5, StateAdvance 4, Settings 11, Peers 7, SecretChats 3, Typing 3,
Calls 7, Stories 4, Payments 8; dispatcher-only 2. Total 86.

| # | Base line | Label (as written) | File | Method (signature) | Dispatcher call |
|---|---|---|---|---|---|
| 1 | 581 | `case let .AddMessages(messages, location):` | `+Messages` | `func applyAddMessages(_ messages: [StoreMessage], _ location: AddMessagesLocation)` | `self.applyAddMessages(messages, location)` |
| 2 | 832 | `case let .AddScheduledMessages(messages):` | `+Messages` | `func applyAddScheduledMessages(_ messages: [StoreMessage])` | `self.applyAddScheduledMessages(messages)` |
| 3 | 842 | `case let .AddQuickReplyMessages(messages):` | `+Messages` | `func applyAddQuickReplyMessages(_ messages: [StoreMessage])` | `self.applyAddQuickReplyMessages(messages)` |
| 4 | 852 | `case let .UpsertEphemeralReplacement(anchorMessageId, message):` | `+Messages` | `func applyUpsertEphemeralReplacement(_ anchorMessageId: MessageId, _ message: StoreMessage)` | `self.applyUpsertEphemeralReplacement(anchorMessageId, message)` |
| 5 | 854 | `case let .DeleteEphemeralMessages(peerId, ids):` | `+Messages` | `func applyDeleteEphemeralMessages(_ peerId: PeerId, _ ids: [Int32])` | `self.applyDeleteEphemeralMessages(peerId, ids)` |
| 6 | 856 | `case let .DeleteMessagesWithGlobalIds(ids):` | `+Messages` | `func applyDeleteMessagesWithGlobalIds(_ ids: [Int32])` | `self.applyDeleteMessagesWithGlobalIds(ids)` |
| 7 | 865 | `case let .DeleteMessages(ids):` | `+Messages` | `func applyDeleteMessages(_ ids: [MessageId])` | `self.applyDeleteMessages(ids)` |
| 8 | 870 | `case let .UpdateMinAvailableMessage(id):` | `+Messages` | `func applyUpdateMinAvailableMessage(_ id: MessageId)` | `self.applyUpdateMinAvailableMessage(id)` |
| 9 | 881 | `case let .UpdatePeerChatInclusion(peerId, groupId, changedGroup):` | `+ChatList` | `func applyUpdatePeerChatInclusion(_ peerId: PeerId, _ groupId: PeerGroupId, _ changedGroup: Bool)` | `self.applyUpdatePeerChatInclusion(peerId, groupId, changedGroup)` |
| 10 | 902 | `case let .EditMessage(id, message):` | `+Messages` | `func applyEditMessage(_ id: MessageId, _ message: StoreMessage)` | `self.applyEditMessage(id, message)` |
| 11 | 920 | `case let .UpdateMessagePoll(pollId, apiPoll, results):` | `+Messages` | `func applyUpdateMessagePoll(_ pollId: MediaId, _ apiPoll: Api.Poll?, _ results: Api.PollResults)` | `self.applyUpdateMessagePoll(pollId, apiPoll, results)` |
| 12 | 967 | `case let .UpdateMedia(id, media):` | `+Messages` | `func applyUpdateMedia(_ id: MediaId, _ media: Media?)` | `self.applyUpdateMedia(id, media)` |
| 13 | 970 | `case let .ReadInbox(messageId):` | `+ReadStates` | `func applyReadInbox(_ messageId: MessageId)` | `self.applyReadInbox(messageId)` |
| 14 | 972 | `case let .ReadOutbox(messageId, timestamp):` | `+ReadStates` | `func applyReadOutbox(_ messageId: MessageId, _ timestamp: Int32?)` | `self.applyReadOutbox(messageId, timestamp)` |
| 15 | 977 | `case let .UpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage):` | `+Threads` | `func applyUpdateReadThread(_ peerId: PeerId, _ threadId: Int64, _ readMaxId: Int32, _ isIncoming: Bool, _ mainChannelMessage: MessageId?)` | `self.applyUpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage)` |
| 16 | 1062 | `case let .ResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread):` | `+ReadStates` | `func applyResetReadState(_ peerId: PeerId, _ namespace: MessageId.Namespace, _ maxIncomingReadId: MessageId.Id, _ maxOutgoingReadId: MessageId.Id, _ maxKnownId: MessageId.Id, _ count: Int32, _ markedUnread: Bool?)` | `self.applyResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread)` |
| 17 | 1101 | `case let .ResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts):` | `+ReadStates` | `func applyResetIncomingReadState(_ groupId: PeerGroupId, _ peerId: PeerId, _ namespace: MessageId.Namespace, _ maxIncomingReadId: MessageId.Id, _ count: Int32, _ pts: Int32)` | `self.applyResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts)` |
| 18 | 1144 | `case let .UpdatePeerChatUnreadMark(peerId, threadId, namespace, value):` | `+ReadStates` | `func applyUpdatePeerChatUnreadMark(_ peerId: PeerId, _ threadId: Int64?, _ namespace: MessageId.Namespace, _ value: Bool)` | `self.applyUpdatePeerChatUnreadMark(peerId, threadId, namespace, value)` |
| 19 | 1155 | `case let .ResetMessageTagSummary(peerId, tag, namespace, count, range):` | `+ReadStates` | `func applyResetMessageTagSummary(_ peerId: PeerId, _ tag: MessageTags, _ namespace: MessageId.Namespace, _ count: Int32, _ range: MessageHistoryTagNamespaceCountValidityRange)` | `self.applyResetMessageTagSummary(peerId, tag, namespace, count, range)` |
| 20 | 1167 | `case let .UpdateState(innerState):` | `+StateAdvance` | `func applyUpdateState(_ innerState: AuthorizedAccountState.State)` | `self.applyUpdateState(innerState)` |
| 21 | 1175 | `case let .UpdateChannelState(peerId, pts):` | `+StateAdvance` | `func applyUpdateChannelState(_ peerId: PeerId, _ pts: Int32)` | `self.applyUpdateChannelState(peerId, pts)` |
| 22 | 1180 | `case let .UpdateChannelInvalidationPts(peerId, pts):` | `+StateAdvance` | `func applyUpdateChannelInvalidationPts(_ peerId: PeerId, _ pts: Int32)` | `self.applyUpdateChannelInvalidationPts(peerId, pts)` |
| 23 | 1185 | `case let .UpdateChannelSynchronizedUntilMessage(peerId, id):` | `+StateAdvance` | `func applyUpdateChannelSynchronizedUntilMessage(_ peerId: PeerId, _ id: MessageId.Id)` | `self.applyUpdateChannelSynchronizedUntilMessage(peerId, id)` |
| 24 | 1190 | `case let .UpdateNotificationSettings(subject, notificationSettings):` | `+Settings` | `func applyUpdateNotificationSettings(_ subject: AccountStateNotificationSettingsSubject, _ notificationSettings: TelegramPeerNotificationSettings)` | `self.applyUpdateNotificationSettings(subject, notificationSettings)` |
| 25 | 1209 | `case let .UpdateGlobalNotificationSettings(subject, notificationSettings):` | `+Settings` | `func applyUpdateGlobalNotificationSettings(_ subject: AccountStateGlobalNotificationSettingsSubject, _ notificationSettings: MessageNotificationSettings)` | `self.applyUpdateGlobalNotificationSettings(subject, notificationSettings)` |
| 26 | 1248 | `case let .MergeApiChats(chats):` | `+Peers` | `func applyMergeApiChats(_ chats: [Api.Chat])` | `self.applyMergeApiChats(chats)` |
| 27 | 1251 | `case let .MergeApiUsers(users):` | `+Peers` | `func applyMergeApiUsers(_ users: [Api.User])` | `self.applyMergeApiUsers(users)` |
| 28 | 1261 | `case let .UpdatePeer(id, f):` | `+Peers` | `func applyUpdatePeer(_ id: PeerId, _ f: @escaping (Peer?) -> Peer?)` | `self.applyUpdatePeer(id, f)` |
| 29 | 1273 | `case let .UpdateCachedPeerData(id, f):` | `+Peers` | `func applyUpdateCachedPeerData(_ id: PeerId, _ f: @escaping (CachedPeerData?) -> CachedPeerData?)` | `self.applyUpdateCachedPeerData(id, f)` |
| 30 | 1277 | `case let .UpdateMessagesPinned(messageIds, pinned):` | `+Messages` | `func applyUpdateMessagesPinned(_ messageIds: [MessageId], _ pinned: Bool)` | `self.applyUpdateMessagesPinned(messageIds, pinned)` |
| 31 | 1300 | `case let .MergePeerPresences(statuses, explicit):` | `+Peers` | `func applyMergePeerPresences(_ statuses: [PeerId: UpdatedApiPresence], _ explicit: Bool)` | `self.applyMergePeerPresences(statuses, explicit)` |
| 32 | 1321 | `case let .UpdateSecretChat(chat, _):` | `+SecretChats` | `func applyUpdateSecretChat(_ chat: Api.EncryptedChat)` | `self.applyUpdateSecretChat(chat)` |
| 33 | 1323 | `case let .AddSecretMessages(messages):` | `+SecretChats` | `func applyAddSecretMessages(_ messages: [Api.EncryptedMessage])` | `self.applyAddSecretMessages(messages)` |
| 34 | 1329 | `case let .ReadSecretOutbox(peerId, maxTimestamp, actionTimestamp):` | `+SecretChats` | `func applyReadSecretOutbox(_ peerId: PeerId, _ maxTimestamp: Int32, _ actionTimestamp: Int32)` | `self.applyReadSecretOutbox(peerId, maxTimestamp, actionTimestamp)` |
| 35 | 1331 | `case let .AddPeerInputActivity(chatPeerId, peerId, activity):` | `+Typing` | `func applyAddPeerInputActivity(_ chatPeerId: PeerActivitySpace, _ peerId: PeerId?, _ activity: PeerInputActivity?)` | `self.applyAddPeerInputActivity(chatPeerId, peerId, activity)` |
| 36 | 1341 | `case let .AddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content):` | `+Typing` | `func applyAddPeerLiveTypingDraftUpdate(_ peerAndThreadId: PeerAndThreadId, _ id: Int64, _ timestamp: Int32, _ authorId: PeerId, _ canStop: Bool, _ keepOnStop: Bool, _ content: PeerLiveTypingDraftUpdateContent)` | `self.applyAddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content)` |
| 37 | 1369 | `case let .AddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp):` | `+Typing` | `func applyAddPeerLiveTypingDraftStop(_ peerAndThreadId: PeerAndThreadId, _ randomId: Int64, _ timestamp: Int32)` | `self.applyAddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp)` |
| 38 | 1381 | `case let .UpdatePinnedItemIds(groupId, pinnedOperation):` | `+ChatList` | `func applyUpdatePinnedItemIds(_ groupId: PeerGroupId, _ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation)` | `self.applyUpdatePinnedItemIds(groupId, pinnedOperation)` |
| 39 | 1417 | `case let .UpdatePinnedSavedItemIds(pinnedOperation):` | `+ChatList` | `func applyUpdatePinnedSavedItemIds(_ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation)` | `self.applyUpdatePinnedSavedItemIds(pinnedOperation)` |
| 40 | 1455 | `case let .UpdatePinnedTopic(peerId, threadId, isPinned):` | `+Threads` | `func applyUpdatePinnedTopic(_ peerId: PeerId, _ threadId: Int64, _ isPinned: Bool)` | `self.applyUpdatePinnedTopic(peerId, threadId, isPinned)` |
| 41 | 1465 | `case let .UpdatePinnedTopicOrder(peerId, threadIds):` | `+Threads` | `func applyUpdatePinnedTopicOrder(_ peerId: PeerId, _ threadIds: [Int64])` | `self.applyUpdatePinnedTopicOrder(peerId, threadIds)` |
| 42 | 1467 | `case let .ReadMessageContents(peerIdAndMessageIds, date):` | `+ReadStates` | `func applyReadMessageContents(_ peerIdAndMessageIds: (PeerId?, Int64?, [Int32]), _ date: Int32?)` | `self.applyReadMessageContents(peerIdAndMessageIds, date)` |
| 43 | 1479 | `case let .UpdateMessageImpressionCount(id, count):` | `+Messages` | `func applyUpdateMessageImpressionCount(_ id: MessageId, _ count: Int32)` | `self.applyUpdateMessageImpressionCount(id, count)` |
| 44 | 1494 | `case let .UpdateInstalledStickerPacks(operation):` | `+Settings` | `func applyUpdateInstalledStickerPacks(_ operation: AccountStateUpdateStickerPacksOperation)` | `self.applyUpdateInstalledStickerPacks(operation)` |
| 45 | 1496 | `case .UpdateRecentGifs:` | `+Settings` | `func applyUpdateRecentGifs()` | `self.applyUpdateRecentGifs()` |
| 46 | 1498 | `case let .UpdateChatInputState(peerId, threadId, inputState):` | `+Messages` | `func applyUpdateChatInputState(_ peerId: PeerId, _ threadId: Int64?, _ inputState: SynchronizeableChatInputState?)` | `self.applyUpdateChatInputState(peerId, threadId, inputState)` |
| 47 | 1500 | `case let .UpdateCall(call):` | `+Calls` | `func applyUpdateCall(_ call: Api.PhoneCall)` | `self.applyUpdateCall(call)` |
| 48 | 1502 | `case let .AddCallSignalingData(callId, data):` | `+Calls` | `func applyAddCallSignalingData(_ callId: Int64, _ data: Data)` | `self.applyAddCallSignalingData(callId, data)` |
| 49 | 1504 | `case let .UpdateGroupCallParticipants(callId, _, participants, version):` | `+Calls` | `func applyUpdateGroupCallParticipants(_ callId: Int64, _ participants: [Api.GroupCallParticipant], _ version: Int32)` | `self.applyUpdateGroupCallParticipants(callId, participants, version)` |
| 50 | 1509 | `case let .UpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars):` | `+Calls` | `func applyUpdateGroupCallMessage(_ callId: Int64, _ authorId: PeerId, _ isFromAdmin: Bool, _ messageId: Int32, _ text: Api.TextWithEntities, _ date: Int32, _ paidMessageStars: Int64?)` | `self.applyUpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars)` |
| 51 | 1515 | `case let .UpdateGroupCallOpaqueMessage(callId, authorId, data):` | `+Calls` | `func applyUpdateGroupCallOpaqueMessage(_ callId: Int64, _ authorId: PeerId, _ data: Data)` | `self.applyUpdateGroupCallOpaqueMessage(callId, authorId, data)` |
| 52 | 1517 | `case let .UpdateGroupCall(peerId, call):` | `+Calls` | `func applyUpdateGroupCall(_ peerId: PeerId?, _ call: Api.GroupCall)` | `self.applyUpdateGroupCall(peerId, call)` |
| 53 | 1579 | `case let .UpdateGroupCallChainBlocks(id, _, subChainId, blocks, nextOffset):` | `+Calls` | `func applyUpdateGroupCallChainBlocks(_ id: Int64, _ subChainId: Int32, _ blocks: [Data], _ nextOffset: Int32)` | `self.applyUpdateGroupCallChainBlocks(id, subChainId, blocks, nextOffset)` |
| 54 | 1584 | `case let .UpdateAutoremoveTimeout(peer, autoremoveValue):` | `+Peers` | `func applyUpdateAutoremoveTimeout(_ peer: Api.Peer, _ autoremoveValue: CachedPeerAutoremoveTimeout.Value?)` | `self.applyUpdateAutoremoveTimeout(peer, autoremoveValue)` |
| 55 | 1600 | `case let .UpdateLangPack(langCode, difference):` | `+Settings` | `func applyUpdateLangPack(_ langCode: String, _ difference: Api.LangPackDifference?)` | `self.applyUpdateLangPack(langCode, difference)` |
| 56 | 1609 | `case let .UpdateTheme(theme):` | `+Settings` | `func applyUpdateTheme(_ theme: TelegramTheme)` | `self.applyUpdateTheme(theme)` |
| 57 | 1611 | `case let .UpdateWallpaper(peerId, wallpaper):` | `+Peers` | `func applyUpdateWallpaper(_ peerId: PeerId, _ wallpaper: TelegramWallpaper?)` | `self.applyUpdateWallpaper(peerId, wallpaper)` |
| 58 | 1613 | `case .SyncChatListFilters:` | `+ChatList` | `func applySyncChatListFilters()` | `self.applySyncChatListFilters()` |
| 59 | 1615 | `case let .UpdateChatListFilterOrder(order):` | `+ChatList` | `func applyUpdateChatListFilterOrder(_ order: [Int32])` | `self.applyUpdateChatListFilterOrder(order)` |
| 60 | 1636 | `case let .UpdateChatListFilter(id, filter):` | `+ChatList` | `func applyUpdateChatListFilter(_ id: Int32, _ filter: Api.DialogFilter?)` | `self.applyUpdateChatListFilter(id, filter)` |
| 61 | 1653 | `case let .UpdateMessageReactions(messageId, _, reactions, _):` | `+Messages` | `func applyUpdateMessageReactions(_ messageId: MessageId, _ reactions: Api.MessageReactions)` | `self.applyUpdateMessageReactions(messageId, reactions)` |
| 62 | 1685 | `case .UpdateAttachMenuBots:` | stays in the dispatcher (body kept) | — | — |
| 63 | 1688 | `case let .UpdateAudioTranscription(messageId, id, isPending, text):` | `+Messages` | `func applyUpdateAudioTranscription(_ messageId: MessageId, _ id: Int64, _ isPending: Bool, _ text: String)` | `self.applyUpdateAudioTranscription(messageId, id, isPending, text)` |
| 64 | 1725 | `case .UpdateConfig:` | `+Settings` | `func applyUpdateConfig()` | `self.applyUpdateConfig()` |
| 65 | 1727 | `case let .UpdateExtendedMedia(messageId, apiExtendedMedia):` | `+Messages` | `func applyUpdateExtendedMedia(_ messageId: MessageId, _ apiExtendedMedia: [Api.MessageExtendedMedia])` | `self.applyUpdateExtendedMedia(messageId, apiExtendedMedia)` |
| 66 | 1755 | `case let .ResetForumTopic(topicId, data, _):` | `+Threads` | `func applyResetForumTopic(_ topicId: PeerAndBoundThreadId, _ data: StoreMessageHistoryThreadData)` | `self.applyResetForumTopic(topicId, data)` |
| 67 | 1766 | `case let .UpdateStory(peerId, story):` | `+Stories` | `func applyUpdateStory(_ peerId: PeerId, _ story: Api.StoryItem)` | `self.applyUpdateStory(peerId, story)` |
| 68 | 1825 | `case let .UpdateReadStories(peerId, maxId):` | `+Stories` | `func applyUpdateReadStories(_ peerId: PeerId, _ maxId: Int32)` | `self.applyUpdateReadStories(peerId, maxId)` |
| 69 | 1836 | `case let .UpdateStoryStealthMode(data):` | `+Stories` | `func applyUpdateStoryStealthMode(_ data: Api.StoriesStealthMode)` | `self.applyUpdateStoryStealthMode(data)` |
| 70 | 1840 | `case let .UpdateStorySentReaction(peerId, id, reaction):` | `+Stories` | `func applyUpdateStorySentReaction(_ peerId: PeerId, _ id: Int32, _ reaction: Api.Reaction)` | `self.applyUpdateStorySentReaction(peerId, id, reaction)` |
| 71 | 1916 | `case let .UpdateNewAuthorization(isUnconfirmed, hash, date, device, location):` | `+Settings` | `func applyUpdateNewAuthorization(_ isUnconfirmed: Bool, _ hash: Int64, _ date: Int32, _ device: String, _ location: String)` | `self.applyUpdateNewAuthorization(isUnconfirmed, hash, date, device, location)` |
| 72 | 1930 | `case let .UpdateNewBotConnection(confirmed, botId, date, device, location):` | `+Settings` | `func applyUpdateNewBotConnection(_ confirmed: Bool, _ botId: PeerId, _ date: Int32?, _ device: String?, _ location: String?)` | `self.applyUpdateNewBotConnection(confirmed, botId, date, device, location)` |
| 73 | 1942 | `case let .UpdateWebBrowserSettings(openExternalBrowser):` | `+Settings` | `func applyUpdateWebBrowserSettings(_ openExternalBrowser: Bool)` | `self.applyUpdateWebBrowserSettings(openExternalBrowser)` |
| 74 | 1946 | `case let .UpdateWebBrowserException(openExternalBrowser, delete, exception):` | `+Settings` | `func applyUpdateWebBrowserException(_ openExternalBrowser: Bool?, _ delete: Bool, _ exception: AccountWebBrowserException)` | `self.applyUpdateWebBrowserException(openExternalBrowser, delete, exception)` |
| 75 | 1950 | `case let .UpdateStarsBalance(peerId, currency, balance):` | `+Payments` | `func applyUpdateStarsBalance(_ peerId: PeerId, _ currency: CurrencyAmount.Currency, _ balance: StarsAmount)` | `self.applyUpdateStarsBalance(peerId, currency, balance)` |
| 76 | 1957 | `case let .UpdateWalletTransfer(update):` | `+Payments` | `func applyUpdateWalletTransfer(_ update: Api.Update)` | `self.applyUpdateWalletTransfer(update)` |
| 77 | 1959 | `case .UpdateWalletTonConnectEvent:` | stays in the dispatcher (body kept) | — | — |
| 78 | 1961 | `case let .UpdateWalletState(state):` | `+Payments` | `func applyUpdateWalletState(_ state: Api.WalletState)` | `self.applyUpdateWalletState(state)` |
| 79 | 1963 | `case let .UpdateStarsRevenueStatus(peerId, status):` | `+Payments` | `func applyUpdateStarsRevenueStatus(_ peerId: PeerId, _ status: StarsRevenueStats.Balances)` | `self.applyUpdateStarsRevenueStatus(peerId, status)` |
| 80 | 1965 | `case let .UpdateStarsReactionsDefaultPrivacy(value):` | `+Payments` | `func applyUpdateStarsReactionsDefaultPrivacy(_ value: TelegramPaidReactionPrivacy)` | `self.applyUpdateStarsReactionsDefaultPrivacy(value)` |
| 81 | 1967 | `case let .ReportMessageDelivery(messageIds):` | `+Messages` | `func applyReportMessageDelivery(_ messageIds: [MessageId])` | `self.applyReportMessageDelivery(messageIds)` |
| 82 | 1969 | `case let .UpdateMonoForumNoPaidException(peerId, threadId, isFree):` | `+Threads` | `func applyUpdateMonoForumNoPaidException(_ peerId: PeerId, _ threadId: Int64, _ isFree: Bool)` | `self.applyUpdateMonoForumNoPaidException(peerId, threadId, isFree)` |
| 83 | 1977 | `case let .UpdateReadFeed(filterId, maxPosition):` | `+ReadStates` | `func applyUpdateReadFeed(_ filterId: Int32, _ maxPosition: EngineFeedPosition)` | `self.applyUpdateReadFeed(filterId, maxPosition)` |
| 84 | 1979 | `case let .UpdateStarGiftAuctionState(giftId, state):` | `+Payments` | `func applyUpdateStarGiftAuctionState(_ giftId: Int64, _ state: GiftAuctionContext.State.AuctionState)` | `self.applyUpdateStarGiftAuctionState(giftId, state)` |
| 85 | 1981 | `case let .UpdateStarGiftAuctionMyState(giftId, state):` | `+Payments` | `func applyUpdateStarGiftAuctionMyState(_ giftId: Int64, _ state: GiftAuctionContext.State.MyState)` | `self.applyUpdateStarGiftAuctionMyState(giftId, state)` |
| 86 | 1983 | `case let .UpdateEmojiGameInfo(info):` | `+Payments` | `func applyUpdateEmojiGameInfo(_ info: EmojiGameInfo)` | `self.applyUpdateEmojiGameInfo(info)` |

The switch's label order is not the enum's declaration order (`params.py`: they differ); the dispatcher follows the
switch. The label at 1494 binds `operation`, shadowing the loop variable; its method's parameter takes that name.

---

## 4. The finalize step table (F1)

Each step: base lines (C1 moves them +4 into `finalize()`), exact stripped first line, method name, `///` line.

| # | Base | First line (stripped) | Method | `///` line |
|---|---|---|---|---|
| 1 | 1988-2004 | `for messageId in holesFromPreviousStateMessageIds {` | `addHolesFromPreviousState` | `Adds each previous-state hole, from its start to just below the batch's top message there (to the end when the batch added none), and in the pinned tag from 1.` |
| 2 | 2006-2026 | `var resetForumTopicResults: [LoadMessageHistoryThreadsResult] = []` | `applyForumTopicListResets` | `For each forum whose topic list was reset: re-opens every stored thread's history, then stores the reloaded topics, or clears the forum's thread state when the reload failed.` |
| 3 | 2028-2030 | `for (threadKey, difference) in messageThreadStatsDifferences {` | `applyMessageThreadStatsDifferences` | `Applies each thread's reply-count change collected by the operations.` |
| 4 | 2032-2034 | `if !peerActivityTimestamps.isEmpty {` | `applyPeerActivityTimestamps` | `Updates the last activity of the peers the replay saw active (authors of incoming messages, readers of outgoing ones).` |
| 5 | 2036-2213 | `if !stickerPackOperations.isEmpty {` | `applyStickerPackOperations` | `Applies the installed sticker pack operations in order, or queues a sync of each namespace it cannot apply them to.` |
| 6 | 2215-2224 | `if !recentlyUsedStickers.isEmpty {` | `addRecentlyUsedStickers` | `Moves the stickers the account sent to the top of the recent stickers, oldest first.` |
| 7 | 2226-2251 | `if !slowModeLastMessageTimeouts.isEmpty {` | `applySlowModeTimeouts` | `Stores, for each slow-mode group the account sent to without admin rights, until when it may send again.` |
| 8 | 2253-2266 | `if syncRecentGifs {` | `applyRecentGifs` | `Queues a saved-GIFs sync when one was asked for, or else moves the GIFs the account sent to the top of the recent GIFs.` |
| 9 | 2268-2270 | `for peerId in recentlyUsedGuestChatBots {` | `addRecentlyUsedGuestChatBots` | `Records the authors of incoming guest-chat messages to the account as recently used inline bots.` |
| 10 | 2272-2274 | `for groupId in invalidateGroupStats {` | `invalidatePeerGroupStats` | `Marks the peer groups whose message stats changed for synchronization.` |
| 11 | 2276-2286 | `for chatPeerId in updatedSecretChatTypingActivities {` | `addSecretChatTypingActivities` | `Turns each secret chat's typing notification into a typing activity of the chat's peer.` |
| 12 | 2290-2325 | `let keepArchivedUnmuted = fetchGlobalPrivacySettings(transaction: transaction).keepArchivedUnmuted` | `processAddedSecretMessages` | `Reads the archive privacy setting, then decrypts each secret chat's queued messages until its keychain stops changing, unarchiving a chat that gets one unless archived chats stay muted.` |
| 13 | 2327-2334 | `for (chatPeerId, authorId) in addedSecretMessageAuthorIds {` | `clearTypingOfSecretMessageAuthors` | `Clears the typing activity of each author of a decrypted secret message.` |
| 14 | 2336-2369 | `if !pollLangPacks.isEmpty {` | `applyLangPackDifferences` | `Fire-and-forget: queues a localization sync when a pack must be polled; otherwise applies the differences, oldest first, in an account-manager transaction.` |
| 15 | 2371-2398 | `if !updatedThemes.isEmpty {` | `applyUpdatedThemes` | `Stores the updated cloud themes and, fire-and-forget in an account-manager transaction, the current theme when it is one of them.` |
| 16 | 2400-2408 | `if !webBrowserSettingsUpdates.isEmpty {` | `applyWebBrowserSettingsUpdates` | `Applies the in-app browser settings changes in order.` |
| 17 | 2410-2422 | `if !updatedWallpapers.isEmpty {` | `applyUpdatedWallpapers` | `Stores each peer's updated wallpaper in its cached user data.` |
| 18 | 2424 | `addedIncomingMessageIds.append(contentsOf: addedSecretMessageIds)` | `addSecretMessagesToIncomingIds` | `Adds the decrypted secret messages to the incoming messages the result reports.` |
| 19 | 2426-2430 | `for id in mappedWalletMessageIds {` | `reconcileWalletTransferMessages` | `Reconciles each pending wallet transfer whose message id the final state resolved.` |
| 20 | 2432-2437 | `for (uniqueId, messageIdValue) in finalState.state.updatedOutgoingUniqueMessageIds {` | `deletePossiblyDeliveredMessages` | `Deletes for everyone the confirmed outgoing messages the caller asked to remove if possibly delivered.` |
| 21 | 2439-2441 | `if syncChatListFilters {` | `requestChatListFiltersSyncIfNeeded` | `Requests a chat folder sync when an operation asked for one or could not apply a folder change.` |
| 22 | 2443-2467 | `for update in storyUpdates {` | `synchronizeStoriesOfFeedPeers` | `Queues a stories sync for each peer with an added story that the feed shows: a contact or member, neither hidden nor filtered.` |
| 23 | 2469-2471 | `if let updatedStarsReactionsDefaultPrivacy {` | `applyStarsReactionsDefaultPrivacy` | `Stores the paid-reaction default privacy when an operation changed it.` |
| 24 | 2473-2589 | `if !liveTypingDraftUpdates.isEmpty {` | `applyLiveTypingDraftUpdates` | `Applies the live typing drafts: a real message cancels its chat's draft, the latest update replaces it, a stop ends it.` |

(`///` lines over 116 characters wrap into two `///` lines at a word boundary; the words are fixed.) Steps 2 and 12
hold `finalize`'s two remaining top-level locals. Step 12's first statement is the `fetchGlobalPrivacySettings` read.
Step 23 uses the `if let x {` shorthand on a member; it compiles in a class method (it binds a local copy of
`self.updatedStarsReactionsDefaultPrivacy`) and is already class code after C1.

---

## 5. Areas, ownership and anchoring rules

### 5.1 Areas

| Area | Tasks | Writes |
|---|---|---|
| VB | V1, B1 | `tasks-VB.json` (V1, B1), `task-V1.md`, `task-B1.md`; V1 and B1 test files inside the JSON |
| C | P1, C1 | `move_P1.py`, `move_C1.py`, `tasks-C.json` (P1's two edits and test file; C1 empty), `task-P1.md`, `task-C1.md` |
| M | M1 | `move_M1.py`, `tasks-M.json` (M1's three `private` edits), `task-M1.md` |
| FS | F1, S1 | `move_F1.py`, `tasks-FS.json` (F1 empty; S1's edits, new file, test), `task-F1.md`, `task-S1.md` |

`apply_task.py` is stage 4's, copied unchanged.

### 5.2 Who owns what (no task edits another's region)

| Region | Owner |
|---|---|
| `StateReplay.swift` `:44-108` (`verifyTransaction`) and the verify block | V1 |
| `StateReplay.swift` `:109-207` (`OptimizeAddMessagesState`, `optimizedOperations`) | B1 (deletes) |
| `StateReplay.swift` `:208` `private` | P1 |
| `StateReplay.swift` `:8`, `:218`, `:270` `private` | M1 |
| `StateReplay.swift` `:249-265`, `:283-299` (StoreMessage rebuilds) | S1 |
| `replayFinalState`'s prologue (after the verify block, before the loop) | P1 |
| `replayFinalState`'s body from the prepass line on, and the class | C1 creates; then M1 owns `applyContentOperations()`'s doc and switch bodies; B1 owns the entry point's doc and phase lines, `applyContentOperations`' doc/header/loop header, the state-label comment and the attach-menu-bots comment; F1 owns `finalize()` |
| family files | M1 creates; B1 inserts `applyStateAdvance` into `+StateAdvance`; S1 edits `+Messages` and `+Threads` bodies |
| `StateReplay+Finalize.swift` | F1 |
| `StateReplayVerification.swift`, `StateReplayPrepass.swift`, `StateReplayBatching.swift`, `StoreMessage+Updating.swift` | V1, P1, B1, S1 |
| `StateReplayPolicy.swift`, `SyncSnapshot.swift` comments | V1 |
| `AccountIntermediateState.swift:223-224` comment | P1 |

### 5.3 Anchoring rules for parallel drafting

1. Draft against the virtual tree "base + every earlier task as this document fixes it". Never guess an earlier task's
   output: copy its text from this document. If something needed is not fixed here, ask the checker; do not invent.
2. Scripts locate by structure and by the exact texts this document lists, never by line number. A script that reads
   an earlier task's output checks each assumption and stops, writing nothing, with a message naming it.
3. **The verify block is located structurally** by P1 and C1: the function body's first statement is an `if` whose
   first stripped line starts with `if policy.verifiesTransaction` and whose block's last statement is `return nil`; it
   is copied as text. So V1 can change its exact wording (it does not; it is section 1.1's) without breaking them.
4. JSON anchors (`old`) are either base text this document says no earlier task touches, or text this document fixes
   for an earlier task. Each must occur exactly once in its file at its task's turn; where a base text also occurs in a
   later-generated file, the anchor is only searched in the file named.
5. A whitespace-only line written by any task is `''`. Moved non-blank lines keep their characters; only leading
   spaces change, uniformly per moved region.
6. The checker composes all tasks in order (V1 → S1) on a fresh `git archive 061f30d1d8` copy, runs every `--check`,
   `--dry-run` and real run, `xcrun swiftc -parse` on every changed file, and fixes a collision in the later task.

### 5.4 The closure-read convention (C1, M1, F1)

Brace classification is stage 3's `classify_braces` (`move_I2.py`) with two fixes, both needed on this function:
- a statement label before a keyword (`inner: for`, `loop: for`, `inner: switch`, `inner: while`, `outer: for`) is
  stripped before the keyword is read — without it every labelled loop reads as a closure (`:475`, `:797`, `:1020`,
  `:1067`, `:1077`, `:1486`, `:1660`, `:1696`, `:2051`, `:2232`, `:2293`, `:2340`);
- a `{` at parenthesis depth 0 whose line (after leading `}`) starts with `)` takes the kind of the statement that
  opened the parenthesis group it closes (`)) {` at `:1924`, `:1939`; `}) {` at `:2043` are `if` blocks).
A closure **reads** a member when the member's name occurs as a bare identifier (not after `.`) strictly inside the
closure's braces, argument labels and closure parameters included (so a parameter named like a member counts, which
table D lists). A nested closure's names count for it and for every enclosing closure. `func`/`init` braces inside
moved text (the nested types and the func) are not closures. The reference implementation is the scratch
`classify2.py` + `analyze2.py` (section header); on the base it reports exactly table D's rows before the rewrites, plus
`:866` (`addMessageThreadStatsDifference`).

---

## 6. Harness coverage

By reading the scripted updates of each test (the harness cannot see log lines, and nothing here was instrumented).
A reviewer who wants the exact set after M1 can add, in a scratch edit, one `Logger.shared.log("State", "replay-case
<method>")` before each dispatcher call, run the suite with `STATE_SYNC_LOG=1`, grep the test log and revert.

| Task | Tests that exercise the changed path |
|---|---|
| V1 | Every verified replay passes `verify`: e.g. `DifferenceCharacterizationTests.testLaunchWithMessageStoresAndNotifies`, `PushCharacterizationTests.testInOrderPushIsAppliedWithoutRequests`, `ChannelSyncCharacterizationTests.testInOrderChannelPushIsStored`. A load-only peer does not trip the missing-peer check: `PinnedForumTopicsPeerTests.testPinnedForumTopicsForAnUnstoredChannelInDifferenceIsReplayed`, `…testPinnedForumTopicsOrderForAnUnstoredChannelIsReplayedWithoutAPoll`. Account state changed → nil: `FinalStateReplayerTests.testAVerifiedReplayOfAStaleStateIsRefusedAndTheChannelResetPolicyReplaysIt`. `.verifiedKeepingStoredDate`: `DifferenceCharacterizationTests.testStandalonePollSendsMaxDateAndKeepsStoredDate`, `NotificationExtensionPollOutcomeTests`. (`DifferenceCharacterizationTests.testStateChangedDuringGetDifferenceAppliesNothingAndPollsAgainFromTheNewState` is `.stateChangedMeanwhile`, decided before any replay, `DifferencePolicy.swift:105`: not this path.) Plus the 6 new tests. |
| P1 | Every replay. Previous-state hole starts: the channel resets — `ChannelSyncCharacterizationTests.testUpdateForChannelWithoutStateInDifferenceResetsChannel`, `…testChannelTooLongInDifferenceResetsChannelAfterTheDifference`, `…testChannelResetStoresFetchedReplyTarget`, `…testSynchronousChannelResetRequestsReplyTargetOnce`, `EventDeliveryOrderTests.testPollsQueuedWhileAChannelResetIsPendingReplayItOnce`, `ResetCharacterizationTests.testResetInvalidatesChannelsWhosePtsMoved` (executed; the holes are not asserted). Incoming ids not yet stored: `DifferenceCharacterizationTests.testLaunchWithMessageStoresAndNotifies`, `StateBarrierCharacterizationTests.testBarrierWaitsForRunningPollAndCarriesItsIncomingIds`, every test asserting notifications (`notifiedMessageIds`). Plus the 3 new tests. |
| C1 | Every test that replays anything (all of `Tests/StateSync` except the pure unit suites). The `.DeleteMessages` rewrite: `ChatListRecentDeletionTests` (`updateDeleteMessages`), `ChannelSyncCharacterizationTests.testDeleteForChannelWithoutStatePollsChannelDifference`; `FinalStateReplayerTests.testAnAppliedReplayRecordsWhatItDeleted`. |
| M1 | Cases reached: `.AddMessages` (most tests), `.DeleteMessages` (above), `.MergeApiUsers`/`.MergeApiChats` (any batch with users or chats), the four state cases (every pts/qts/seq/channel assertion), `.UpdatePinnedItemIds` (`PushCharacterizationTests.testDialogPinnedFolderIsSkippedAndTheRestOfTheBatchApplies`, `…testPinnedDialogsOrderWithAFolderReordersTheChats`), `.UpdatePinnedTopicOrder` (`PinnedForumTopicsPeerTests.testPinnedForumTopicsOrderForAnUnstoredChannelIsReplayedWithoutAPoll`, asserted), `.AddPeerInputActivity` (`updateUserTyping`: `PushCharacterizationTests`, `SeqContainerEdgeTests`), `.MergePeerPresences` (`PushOrderingPinTests.testOwnPresenceOnlyBatchStillQueuesProcessEvents`, `…testAnotherUsersPresenceOnlyBatchQueuesNoProcessEvents`), `.AddSecretMessages` (`updateNewEncryptedMessage`: `PushOrderingPinTests.testOutOfOrderQtsUpdatesInOneBatchAreAppliedInQtsOrder`, `…testAppliedQtsIsAcknowledgedWithOneReceivedQueue`, `DifferenceCharacterizationTests.testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`), `.UpdateStory` (`StoryUpdateEventTests`), `.ResetReadState` (the channel resets; the account reset's dialogs), `.EditMessage` (`ChannelPollSiteTests.testEditForChannelWithoutStatePollsChannelDifference`: the polled difference replays the edit, and the stored text is asserted). `ChannelPollSiteTests`' web-page and pinned-messages tests answer with an empty difference, so `.UpdateMedia` and `.UpdateMessagesPinned` are not replayed there. |
| B1 | Account state: every `accountState()?.state` assertion (`DifferenceCharacterizationTests`, `PushCharacterizationTests`, `FinalStateReplayerTests`), the kept date (`testStandalonePollSendsMaxDateAndKeepsStoredDate`). Channel pts: `ChannelSyncCharacterizationTests` (all `channelState(...)?.pts`), `ChannelPollSiteTests`, `PinnedForumTopicsPeerTests.testPinnedForumTopicsWithoutChatsPollsTheStoredChannel`. Invalidated pts: `ResetCharacterizationTests.testResetInvalidatesChannelsWhosePtsMoved`, `ChannelSyncCharacterizationTests.testChannelTooLongInDifferenceResetsChannelAfterTheDifference`. Synchronized-until: `ChannelSyncCharacterizationTests.testChannelPtsGapPollsChannelDifference`, `…testUpdateForChannelWithoutStatePollsChannelDifference`, `…testUpdateForChannelWithoutStateInDifferenceResetsChannel`, `…testChannelTooLongInDifferenceResetsChannelAfterTheDifference`. AddMessages merging: any difference with several new messages. Plus the 6 new tests. |
| F1 | Steps reached: 1 (channel resets; not asserted), 3 (deletes of stored channel posts, which carry thread id 1), 4 (incoming messages from users), 11-13 (`updateNewEncryptedMessage` tests: no secret chat is stored, so nothing is decrypted, and `UnusedEncryptionProvider` would trap if it were), 22 (`StoryUpdateEventTests`). |
| S1 | No harness test reaches any of the eight sites (T4's `.UpdateMessagesPinned` is pushed in `ChannelPollSiteTests` but not replayed); the new unit test pins the helper's fields against the full initializer. |

**Harness-dark (no test reaches them; the reviewers read these):**
- verification: the missing-peer rejection, the channel-pts rejection and the both-fail precedence (V1's new tests
  cover the predicates and `verify` directly, not through a state manager);
- prepass: the pre-cached stories writes, the read maxima as consumed by `.AddMessages` (forum and monoforum threads
  only), conference invitations, the wallet transfer mapping (no test sends `updateMessageID`);
- content cases (M1): `AddScheduledMessages`, `AddQuickReplyMessages`, `UpsertEphemeralReplacement`,
  `DeleteEphemeralMessages`, `DeleteMessagesWithGlobalIds`, `UpdateMinAvailableMessage`, `UpdateMessagePoll`,
  `UpdateMedia` (its `recordUpdatedWebpage` helper is unit-tested in `WebpageUpdateEventsTests`), `UpdateMessagesPinned`,
  `ReadInbox`, `ReadOutbox`, `UpdateReadThread`, `ResetIncomingReadState`, `UpdatePeerChatUnreadMark`,
  `ResetMessageTagSummary`, `UpdateNotificationSettings`, `UpdateGlobalNotificationSettings`, `UpdatePeer`,
  `UpdateCachedPeerData`, `UpdateSecretChat`, `ReadSecretOutbox`, `AddPeerLiveTypingDraftUpdate`,
  `AddPeerLiveTypingDraftStop`, `UpdatePinnedSavedItemIds`, `UpdatePinnedTopic`, `ReadMessageContents`,
  `UpdateMessageImpressionCount`, `UpdateInstalledStickerPacks`, `UpdateRecentGifs`, `UpdateChatInputState`, all seven
  calls cases, `UpdateAutoremoveTimeout`, `UpdateLangPack`, `UpdateTheme`, `UpdateWallpaper`, the three chat-folder
  cases, `UpdateMessageReactions`, `UpdateAudioTranscription`, `UpdateConfig`, `UpdateExtendedMedia`,
  `ResetForumTopic`, `UpdateReadStories`, `UpdateStoryStealthMode`, `UpdateStorySentReaction`,
  `UpdateNewAuthorization`, `UpdateNewBotConnection`, both web-browser cases, all eight payments cases,
  `ReportMessageDelivery`, `UpdateMonoForumNoPaidException`, `UpdateReadFeed`, and `UpdatePeerChatInclusion` unless
  the reset tests produce it; the batching barrier `UpdateAttachMenuBots` (B1's new tests cover the batcher directly);
- finalize steps 2, 5-10, 14-21, 23, 24 — including both fire-and-forget steps and their capture-list rewrites (C1);
- every S1 site.

---

## 7. Hazard resolutions

1. **`break` and `return` in the switch** (verified, `analyze.py` with the 5.4 classifier): 86 labels, no `default`;
   18 `break`s — 2 case-level (`:1687` `.UpdateAttachMenuBots`, after its comment; `:1960`
   `.UpdateWalletTonConnectEvent`), 8 in inner `switch`es (`:615`, `:771`, `:822`, `:895`, `:1092`, `:1128`, `:1313`,
   `:1549`), 2 in inner `for`s (`:780`, `:1130`), 2 `break inner` (`:825`, `:1070`), 4 `break loop` (`:1094`, and
   `:1489`, `:1669`, `:1700` inside `transaction.updateMessage` closures); 47 `return`s, all inside closures; no
   `continue` or `fallthrough`. Rule: the two case-level-`break` cases stay in the dispatcher with their bodies (ruling
   6); every other `break`/`return` binds inside its body and moves verbatim; statement labels are per body, so several
   methods in one file reusing `loop:`/`inner:` is legal. Scripts assert these counts.
2. **Local types and the local func** (`:424`, `:546`, `:553`, `:558`): nested in `ReplayContext`, verbatim, under
   "Local types"; `addMessageThreadStatsDifference` becomes a method, verbatim (it reads `messageThreadStatsDifferences`
   through implicit `self`). Extension methods in other files name the types unqualified, as before. No module-level
   type has these names (grep).
3. **Transaction call order**, per task. V1: none moves (`getState` only with an `.UpdateState`, then `getPeerChatState`
   per moved channel in the set's order). P1: the stories writes, hole reads, the two filter reads and the wallet mapping
   keep their relative order and stay before every operation; only pure declarations move. C1: none (prepare → pure
   context construction → loop → tail → result). M1: none. B1: none (the state operations still run after the last
   content operation and before `finalize`, in the same order; the pure batcher moves before the loop). F1: none
   (`fetchGlobalPrivacySettings` stays first in step 12, after step 11's `getPeer` reads). S1: none (the forward-info
   computations removed were pure reads of a `Message`).
4. **`walletTonConnectEvents(operation:)` for every operation** (`:579`): it returns `[]` for the four state
   operations (`WalletTonConnect.swift:384-396`, `default: return []`), so after B1 the content loop may stop seeing
   them; it still runs for every content operation, first, as before.
5. **State operations do not flush batches; `StateAdvance` holds the batcher's containers.** The four state arms of the
   batcher never touch the pending batches (as `:146-153`); their values go into `StateAdvance`'s fields of the same
   types (`AuthorizedAccountState.State?`, `[PeerId: AccountStateChannelState]`, `[PeerId: Int32]`,
   `[PeerId: MessageId.Id]`) by the same writes; `applyStateAdvance` iterates each once, in `:189-203`'s order, at the
   point the tail ran, through the same case bodies. Unit tests assert contents and last-wins, never dictionary order.
6. **Mid-function declarations.** `:417-422`, `:523-524`, `:576` go into `prepare` in their original relative order
   (`:576`'s initializer is the wallet mapping, which stays last); `:525`, `:544-574` become stored properties with
   their pure initializers; `:2288-2289` become stored properties (pure); `:2290` stays the first statement of step
   12; `:2006` stays the first statement of step 2.
7. **Value vs reference.** Ruling 1. Additionally, class stored properties are enforced for exclusivity at run time
   where today's locals were checked statically. No access overlaps: the only `inout` uses of members are
   `recordPeerActivityTimestamp(… into: &peerActivityTimestamps)` (`:975`) and
   `recordUpdatedWebpage(…, into: &updatedWebpages)` (`:968`), whose other arguments do not read the same member;
   `for … in member` iterates a copy; non-escaping closures that write a member (`syncChatListFilters`, table D 2-3) run
   while no other access to it is open.
8. **`StoreMessage(updating:)` per site:** section 2/S1's table.
9. **Private helpers across files:** four `private` free functions become internal (ruling 10). No other free
   function in TelegramCore has these names (`upsertEphemeralReplacement`/`deleteEphemeralMessages` exist as
   `AccountMutableState` methods with other labels, called qualified, `UpdateInterpreter+Messages.swift:88/109/129`;
   no conflict).
10. **Name resolution inside the class.** A member shadows a module-level name for every method of the class, where a
    local shadowed it only after its declaration. Verified: no member name is used in the function before its
    declaration (`decls.py`: every `early=[]`). Generated method and step names must not occur as bare identifiers in
    any moved text (M1 and F1 check), so no body's call to a global function can resolve to a new method.
11. **Dictionary iteration order.** Every container keeps its type and its sequence of writes. The prepass's
    dictionaries reach the context by value: a copy shares storage, and the first write copies it with the same seed
    and bucket layout. (Swift's per-process random hashing already makes the order differ between runs; what the
    refactor preserves is that each container sees the same operations as before.)
12. **Logs:** byte-identical; no log line added or removed (V1 keeps all four strings).
13. **`-warnings-as-errors`:** the caller tests `!= nil` (no unused binding); every P1 binding is read and the two
    `var`s are written; S1 deletes the forward-info locals it makes unused; unused stored properties and parameters do
    not warn; capture lists bind names that are read.
14. **Swift 6.4 miscompile shape** (a local `let` closure with `[weak x]` that captures a mutable local and never
    escapes): none is added; the capture lists are value captures on escaping closures.
15. **Telegram-Mac / SwiftPM:** new files are under `Sources/**` (globbed); nothing public, no UIKit, no availability.

---

## 8. Equivalence-review focus (for the stage's reviewers)

- C1's three rewrites: value capture vs today's by-reference capture of `langPackDifferences`/`updatedThemes` (no write
  after the closures form); `self.` capture in `.DeleteMessages`' synchronous callback.
- C1: the order of stored-property initialisation vs the prepass (all pure); `peerActivityTimestamps` and
  `addedIncomingMessageIds` continuing from the prepass values.
- M1: each moved body against its old case body; the parameter types against the enum; the `@escaping` closures.
- B1: `content` against `optimizedOperations`' output minus its tail; `applyStateAdvance` against `:189-203` plus the
  four case bodies; the `walletTonConnectEvents` argument.
- F1: step boundaries; step 12's first statement; the fire-and-forget label.
- S1: each site's fields against the helper's; the deleted forward-info locals.
- The harness-dark list of section 6.

---

## 9. Spec deviations

1. **Task decomposition** (the prompt's suggestion, not the spec): F2 is folded into C1, because C1's verbatim move of
   the return statement is `buildResult()`; P1 runs before C1, because the prepass statements are interleaved with
   the declarations that become members, and any order with C1 first needs a throwaway instance `prepare()` writing
   members plus a placeholder `var` for the `let mappedWalletMessageIds` initialised mid-prologue, which P1 would then
   undo; B1 runs after M1, so the state operations' bodies are moved once (into `+StateAdvance` by M1) and B1 is pure
   JSON over fixed text.
2. **`ReplayRejection` precedence:** today both the account-state and channel checks can fail in one verification;
   the spec's three cases cannot say both. The account state is reported, and every channel is still checked and
   logged (ruling 7).
3. **"callers treat a rejection exactly as today's nil":** `replayFinalState` itself maps a rejection to nil, so
   `FinalStateReplayer.applyReplay` and its six callers do not change.
4. **"logged":** the existing log lines are the log; no new line names the rejection (log strings stay byte-identical,
   as in stages 3-4).
5. **Families:** `+Payments` instead of the spec's `+Wallet` (it holds stars, TON, the wallet, revenue, paid
   reactions, gift auctions and the emoji game — the same grouping as `UpdateInterpreter+Payments.swift`); added
   `+ChatList`, `+SecretChats`, `+Typing` and `+StateAdvance` (the spec's "…").
6. **"grouped and labelled" fire-and-forget:** the two finalize steps that start account-manager transactions are
   already adjacent, so they are grouped and labelled in place (a comment in `finalize()` and the doc's list); the two
   `removeCachedResources` starts belong to content operations and stay in their bodies, named in the same doc.
   Nothing moves, because moving an asynchronous start relative to Postbox writes of the same transaction would change
   when it starts.
7. **"account ids":** the context holds `accountPeerId`, the only account id the replay reads.
8. **`StoreMessage(updating:)` scope:** the two file-level helpers' rebuilds (T1, T2) are included: they are replay code
   with identical fields.
9. **`ReplayContext` is a class** (stage 3's interpreter is a struct): ruling 1.
10. **The four state labels stay in the content switch** (exhaustiveness), commented as unreachable (ruling 5).

---

## 10. Open questions (each with the recommended answer)

1. Should `ReplayRejection` travel up through `applyReplay` (e.g. into `DifferenceOutcome.replayRejected`)?
   **No** — not in the spec, it changes callers, and stage 5 is behaviour-preserving; note it for the optimization task.
2. Should the "failed to verify final state" line name the rejection? **No** (log strings byte-identical).
3. Should test doc comments that name `verifyTransaction` (`PinnedForumTopicsPeerTests.swift:16`, `:51`) be updated by
   V1? **No** — stage 4's ruling 4 leaves prose in tests to stage 6's docs pass; list them in followups.
4. Should `walletStoreMessage` (`TelegramEngine/Wallet/WalletPendingTransferMessages.swift:21`, private, outside the
   replay, same fields with the message's own attributes and tags) use the S1 helper? **No** — outside spec 4.4's
   scope; followups.
5. Should `applyUpdatedThemes` be split so its account-manager start is a step of its own? **No** — it would duplicate
   the `!updatedThemes.isEmpty` test (identical value, but a text change for no behaviour); the step's doc labels it.
