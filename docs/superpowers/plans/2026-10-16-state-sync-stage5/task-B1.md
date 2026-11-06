# B1: `batchContentAndDeferStateOperations` and `StateAdvance` replace `optimizedOperations`

Stage 5, task 5 of 7 (V1 → P1 → C1 → M1 → B1 → F1 → S1). Runs on the tree M1 leaves. Binding design: `design.md`
sections 1.1 (after C1, after B1), 1.5 (the dispatcher and the `+StateAdvance` head), 1.6, 2/B1, 5.2, 7.3-7.5, 7.11.

## Goal

Spec 4.2 `applyStateAdvance` ("operations are partitioned up front into content and a typed `StateAdvance` (account
`State`, per-channel pts / `invalidatedPts` / `synchronizedUntil`, last value wins, today's emission order), applied
after all content as now") and spec 4.3 ("`optimizedOperations` becomes `batchContentAndDeferStateOperations`").

Today `optimizedOperations` batches the content operations and then appends the four state operations it collected
(`.UpdateState`, `.UpdateChannelState`, `.UpdateChannelInvalidationPts`, `.UpdateChannelSynchronizedUntilMessage`) at
the end of the same array, so the dispatcher reaches them after every content operation. B1 returns the two halves
separately: `batchContentAndDeferStateOperations` (new file `Sources/State/Sync/StateReplayBatching.swift`) yields the
content operations, element for element what `optimizedOperations` emitted before its state tail, and a
`StateAdvance` holding the four containers it collected; `ReplayContext.applyStateAdvance` (first method of
`StateReplay+StateAdvance.swift`) applies them where the tail ran, through the same four methods. No behaviour change;
six unit tests pin the batcher.

## Today

On `061f30d1d8` (`submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`):
- `:109-117` `private final class OptimizeAddMessagesState` (the pending batch: `messages`, `location`, an init);
  `:118` `''`.
- `:119-206` `private func optimizedOperations(_:) -> [AccountStateMutationOperation]`; `:207` `''`:
  - `:122-125` the four state containers: `updatedState: AuthorizedAccountState.State?`,
    `updatedChannelStates: [PeerId: AccountStateChannelState]`, `invalidateChannelPts: [PeerId: Int32]`,
    `updateChannelSynchronizedUntilMessage: [PeerId: MessageId.Id]`; `:127-129` the three pending batches;
  - `:132-145` the long label (79 constructors, at 8 spaces) and its flush body: the pending `AddMessages`,
    `AddScheduledMessages`, `AddQuickReplyMessages` (each when not empty, in that order), then the operation itself;
  - `:146-153` the four state arms: subscript writes into the containers, no flush;
  - `:154-174` the three `Add*` arms (merge, or start a batch; a new `AddMessages` location first flushes the pending
    `AddMessages` only);
  - `:177-187` the three trailing flushes; `:189-203` the state tail: `.UpdateState` when set, then one
    `.UpdateChannelState(peerId, state.pts)` per entry of `updatedChannelStates`, then the invalidation pts, then the
    synchronized-until ids, each in its dictionary's iteration order; `:205` `return result`.
- `:578` `for operation in optimizedOperations(finalState.state.operations) {`, `:579`
  `walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))` for every operation.
- `:1167-1189` the four state case bodies; `:1685-1687` `.UpdateAttachMenuBots`, whose comment says
  `(see optimizedOperations)`.
- `TelegramEngine/Wallet/WalletTonConnect.swift:384-396`: `walletTonConnectEvents(operation:)` returns events only for
  `.UpdateWalletTonConnectEvent`, `.AddMessages` and `.EditMessage`; `default: return []`.

On the tree M1 leaves (texts design 1.1 and 1.5 fix; B1's anchors are exactly these):
- `replayFinalState`'s body ends `    let context = ReplayContext(…)`, `    context.applyContentOperations()`,
  `    context.finalize()`, `    return context.buildResult()`, `}`; the function has no doc comment.
- `ReplayContext.applyContentOperations()` (in `StateReplay.swift`, inside `final class ReplayContext {`):

```swift
    /// Applies the final state's operations in the order `optimizedOperations` batches them: each case calls its
    /// method in `StateReplay+<Family>.swift`, and the cases keep the order of the switch they come from. The two
    /// operations with no replay effect stay here.
    func applyContentOperations() {
        for operation in optimizedOperations(finalState.state.operations) {
            walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))
            switch operation {
                …
                case let .UpdateState(innerState):
                    self.applyUpdateState(innerState)
                case let .UpdateChannelState(peerId, pts):
                    self.applyUpdateChannelState(peerId, pts)
                case let .UpdateChannelInvalidationPts(peerId, pts):
                    self.applyUpdateChannelInvalidationPts(peerId, pts)
                case let .UpdateChannelSynchronizedUntilMessage(peerId, id):
                    self.applyUpdateChannelSynchronizedUntilMessage(peerId, id)
                …
                case .UpdateAttachMenuBots:
                    // No replay effect: the operation exists as a batching barrier between AddMessages runs (see optimizedOperations).
                    break
                …
            }
        }
    }
```

- `StateReplay+StateAdvance.swift`: the import block, `''`, the two `///` lines of design 1.5, `extension ReplayContext {`,
  then `applyUpdateState`, `applyUpdateChannelState`, `applyUpdateChannelInvalidationPts`,
  `applyUpdateChannelSynchronizedUntilMessage` (the base bodies `:1168-1174`, `:1176-1179`, `:1181-1184`, `:1186-1189`
  at base indentation − 8), separated by `'    '`, `}`.
- `OptimizeAddMessagesState` and `optimizedOperations` are untouched by V1, P1, C1 and M1 (design 5.2: B1 owns
  `:109-207`).

## Design

### New file `Sources/State/Sync/StateReplayBatching.swift` (design 1.6, placeholders filled; exact text)

The design's three placeholders are the base's `:132-145`, `:154-174` (with `OptimizeAddMessagesState(` →
`PendingMessageBatch(`, three occurrences) and `:177-187`, copied by the generator from the base by structure. Their
non-blank lines are verbatim; their two whitespace-only lines (`:180`, `:184`, `'    '` in the base) are written `''`
(design 5.3.5: every whitespace-only line a task writes is `''`), and so are the file's other blank lines. The base's
indentation — the long label at 8, the other labels at 12 — is kept.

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
        case .DeleteMessages, .DeleteMessagesWithGlobalIds, .EditMessage, .UpsertEphemeralReplacement, .DeleteEphemeralMessages, .UpdateMessagePoll, .UpdateMessageReactions, .UpdateMedia, .MergeApiChats, .MergeApiUsers, .MergePeerPresences, .UpdatePeer, .ReadInbox, .ReadOutbox, .ResetReadState, .ResetIncomingReadState, .UpdatePeerChatUnreadMark, .ResetMessageTagSummary, .UpdateNotificationSettings, .UpdateGlobalNotificationSettings, .UpdateSecretChat, .AddSecretMessages, .ReadSecretOutbox, .AddPeerInputActivity, .AddPeerLiveTypingDraftUpdate, .AddPeerLiveTypingDraftStop, .UpdateCachedPeerData, .UpdatePinnedItemIds, .UpdatePinnedSavedItemIds, .UpdatePinnedTopic, .UpdatePinnedTopicOrder, .ReadMessageContents, .UpdateMessageImpressionCount, .UpdateInstalledStickerPacks, .UpdateRecentGifs, .UpdateChatInputState, .UpdateCall, .AddCallSignalingData, .UpdateLangPack, .UpdateMinAvailableMessage, .UpdatePeerChatInclusion, .UpdateTheme, .SyncChatListFilters, .UpdateChatListFilter, .UpdateChatListFilterOrder, .UpdateReadThread, .UpdateMessagesPinned, .UpdateGroupCallParticipants, .UpdateGroupCall, .UpdateGroupCallChainBlocks, .UpdateGroupCallMessage, .UpdateGroupCallOpaqueMessage, .UpdateAutoremoveTimeout, .UpdateAttachMenuBots, .UpdateAudioTranscription, .UpdateConfig, .UpdateExtendedMedia, .ResetForumTopic, .UpdateStory, .UpdateReadStories, .UpdateStoryStealthMode, .UpdateStorySentReaction, .UpdateNewAuthorization, .UpdateNewBotConnection, .UpdateWebBrowserSettings, .UpdateWebBrowserException, .UpdateWallpaper, .UpdateStarsBalance, .UpdateStarsRevenueStatus, .UpdateStarsReactionsDefaultPrivacy, .ReportMessageDelivery, .UpdateMonoForumNoPaidException, .UpdateReadFeed, .UpdateStarGiftAuctionState, .UpdateStarGiftAuctionMyState, .UpdateEmojiGameInfo, .UpdateWalletState, .UpdateWalletTransfer, .UpdateWalletTonConnectEvent:
                if let currentAddMessages = currentAddMessages, !currentAddMessages.messages.isEmpty {
                    result.append(.AddMessages(currentAddMessages.messages, currentAddMessages.location))
                }
                if let currentAddScheduledMessages = currentAddScheduledMessages, !currentAddScheduledMessages.messages.isEmpty {
                    result.append(.AddScheduledMessages(currentAddScheduledMessages.messages))
                }
                if let currentAddQuickReplyMessages = currentAddQuickReplyMessages, !currentAddQuickReplyMessages.messages.isEmpty {
                    result.append(.AddQuickReplyMessages(currentAddQuickReplyMessages.messages))
                }
                currentAddMessages = nil
                currentAddScheduledMessages = nil
                currentAddQuickReplyMessages = nil
                result.append(operation)
            case let .UpdateState(state):
                stateAdvance.accountState = state
            case let .UpdateChannelState(peerId, pts):
                stateAdvance.channelStates[peerId] = AccountStateChannelState(pts: pts)
            case let .UpdateChannelInvalidationPts(peerId, pts):
                stateAdvance.invalidatedChannelPts[peerId] = pts
            case let .UpdateChannelSynchronizedUntilMessage(peerId, id):
                stateAdvance.channelSynchronizedUntilMessageIds[peerId] = id
            case let .AddMessages(messages, location):
                if let currentAddMessages = currentAddMessages, currentAddMessages.location == location {
                    currentAddMessages.messages.append(contentsOf: messages)
                } else {
                    if let currentAddMessages = currentAddMessages, !currentAddMessages.messages.isEmpty {
                        result.append(.AddMessages(currentAddMessages.messages, currentAddMessages.location))
                    }
                    currentAddMessages = PendingMessageBatch(messages: messages, location: location)
                }
            case let .AddScheduledMessages(messages):
                if let currentAddScheduledMessages = currentAddScheduledMessages {
                    currentAddScheduledMessages.messages.append(contentsOf: messages)
                } else {
                    currentAddScheduledMessages = PendingMessageBatch(messages: messages, location: .Random)
                }
            case let .AddQuickReplyMessages(messages):
                if let currentAddQuickReplyMessages = currentAddQuickReplyMessages {
                    currentAddQuickReplyMessages.messages.append(contentsOf: messages)
                } else {
                    currentAddQuickReplyMessages = PendingMessageBatch(messages: messages, location: .Random)
                }
        }
    }
    if let currentAddMessages = currentAddMessages, !currentAddMessages.messages.isEmpty {
        result.append(.AddMessages(currentAddMessages.messages, currentAddMessages.location))
    }

    if let currentAddScheduledMessages = currentAddScheduledMessages, !currentAddScheduledMessages.messages.isEmpty {
        result.append(.AddScheduledMessages(currentAddScheduledMessages.messages))
    }

    if let currentAddQuickReplyMessages = currentAddQuickReplyMessages, !currentAddQuickReplyMessages.messages.isEmpty {
        result.append(.AddQuickReplyMessages(currentAddQuickReplyMessages.messages))
    }

    return BatchedReplayOperations(content: result, stateAdvance: stateAdvance)
}
```

### `applyStateAdvance` (design 1.6, exact text), inserted as the first method of `StateReplay+StateAdvance.swift`

```swift
extension ReplayContext {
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
    
    func applyUpdateState(_ innerState: AuthorizedAccountState.State) {
```

The line after the method's `}` is `'    '`, the family files' method separator (design 1.5 and 1.6 fix it; the one
whitespace-only line B1 writes that is not `''`).

### `StateReplay.swift` after B1

The entry point (design 1.1 "after B1"; the doc goes directly above `func replayFinalState(`, the signature is
unchanged):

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

`applyContentOperations`' doc, header and loop header (design 1.6), replacing M1's three `///` lines, its header and
its loop header:

```swift
    /// Applies the content operations, in order: each case calls its method in `StateReplay+<Family>.swift`, and the
    /// cases keep the order of the switch they come from. The two operations with no replay effect stay here.
    /// `walletTonConnectEvents(operation:)` runs for every content operation first; it finds nothing in the four state
    /// operations, which `applyStateAdvance` applies afterwards.
    func applyContentOperations(_ operations: [AccountStateMutationOperation]) {
        for operation in operations {
```

Directly above `                case let .UpdateState(innerState):` (design 1.6; ruling 5 keeps the four state labels,
in order, so the switch stays exhaustive with no `default`):

```swift
                // Never reached: batchContentAndDeferStateOperations keeps the four state operations out of the content
                // operations, and applyStateAdvance applies them. The cases keep the switch exhaustive.
```

In the `.UpdateAttachMenuBots` body, `(see optimizedOperations)` → `(see batchContentAndDeferStateOperations)` (the
only word that changes; the line was already over 120 columns in the base and stays one line).

`private final class OptimizeAddMessagesState`, `private func optimizedOperations` and the blank line after it are
deleted: after B1, line `:43`'s `''` (after `reactionGeneratedEvent`) is followed directly by P1's
`func recordPeerActivityTimestamp(`.

### Site mapping (old → new) and why each is identical

| Old | New | Why identical |
| --- | --- | --- |
| `OptimizeAddMessagesState` (`:109-117`) | `PendingMessageBatch` (private, same file as its only user) | renamed only: same two `var`s, same init, still a `final class`, so `currentAddMessages.messages.append(…)` through the `if let` binding mutates the pending batch in place, as before |
| `:120` `var result` | the same line | same type, same writes |
| `:122-125` four locals | `var stateAdvance = StateAdvance()`: four stored properties of the same types, with the same initial values (`nil`, `[:]`) | a struct held in a local `var`; `stateAdvance.channelStates[peerId] = …` mutates the property in place (no copy: the storage is uniquely referenced), so each dictionary gets the same subscript writes in the same order as the local did |
| `:132-145` long label + flush body | verbatim | same 79 constructors, same three flushes in the same order, same `result.append(operation)` |
| `:146-153` state arms | `stateAdvance.accountState = state`, `stateAdvance.channelStates[peerId] = AccountStateChannelState(pts: pts)`, `stateAdvance.invalidatedChannelPts[peerId] = pts`, `stateAdvance.channelSynchronizedUntilMessageIds[peerId] = id` | the same writes into containers of the same types; none touches a pending batch (a state operation still ends no batch) |
| `:154-174` `Add*` arms | verbatim, `OptimizeAddMessagesState(` → `PendingMessageBatch(` | renamed type only |
| `:177-187` trailing flushes | verbatim (blank lines `''`) | same three flushes, same order, same emptiness tests |
| `:189-203` the state tail | none here: `BatchedReplayOperations(content: result, stateAdvance: stateAdvance)` | `content` is therefore `optimizedOperations`' result without its tail, element for element |
| `:205` `return result` | `return BatchedReplayOperations(…)` | — |
| the loop `for operation in optimizedOperations(finalState.state.operations) {` (in `applyContentOperations()`) | `let operations = batchContentAndDeferStateOperations(finalState.state.operations)` in `replayFinalState`, then `for operation in operations {` over `operations.content` | the batcher is pure; it ran when the loop started (after the context's pure construction, before the first operation) and now runs right before `applyContentOperations` (after the same construction, before the same first operation); no transaction call lies between those two points |
| the tail's `.UpdateState(updatedState)` → dispatcher `self.applyUpdateState(innerState)` | `if let accountState = stateAdvance.accountState { self.applyUpdateState(accountState) }` | the same method with the same value, once, when set |
| `for (peerId, state) in updatedChannelStates { result.append(.UpdateChannelState(peerId, state.pts)) }` → `self.applyUpdateChannelState(peerId, pts)` | `for (peerId, state) in stateAdvance.channelStates { self.applyUpdateChannelState(peerId, state.pts) }` | the same dictionary (same type, same writes), iterated once in its own order, as the tail iterated it to build `result` and the loop then walked `result` in that order |
| the same for `.UpdateChannelInvalidationPts` and `.UpdateChannelSynchronizedUntilMessage` | the two other loops, in the same order | as above |
| `walletTonConnectEvents(operation:)` for each of the four state operations | not called for them | it returns `[]` for them (`default: return []`), so `walletTonConnectEventBatch.append(contentsOf: [])` was a no-op; it still runs for every content operation, first, as before |

### Subtle points

- **Transaction call order: unchanged** (hazard 7.3). The state operations still run after the last content
  operation and before `finalize()`'s first step, in the same order (account state; channel pts; invalidation pts;
  synchronized-until), each through the same method with the same arguments. The batcher reads no transaction.
- **Dictionary iteration order** (hazard 7.11): each of the three channel containers keeps its type and its sequence
  of writes. It reaches `applyStateAdvance` by value (`BatchedReplayOperations.stateAdvance`, then the parameter):
  a copy shares the storage, so it is iterated in the order the tail iterated the batcher's local. (The per-process,
  per-allocation hash seed already makes that order vary between runs; what is preserved is that the same container
  sees the same writes.)
- **Exhaustiveness without a trap** (ruling 5): the dispatcher keeps all 86 labels in source order; the four state
  labels now never match and say so. No `default`, no `assertionFailure`.
- **Name resolution.** `operations` is `applyContentOperations`' parameter: `ReplayContext` has no member of that name
  (design 1.4 tables A-C), and the dispatcher's case bodies are calls or comment-and-`break`, none reading a bare
  `operations`. In `replayFinalState`, `operations` shadows nothing (no parameter of that name) and is read twice. In
  `applyStateAdvance`, `accountState`, `peerId`, `state`, `pts` and `id` are locals no member shares, and every call is
  `self.`-qualified. The dispatcher's `.UpdateInstalledStickerPacks(operation)` still shadows the loop variable, as
  before.
- **`.UpdateAttachMenuBots` stays a barrier:** it is in the long label, so the batcher still flushes on it; only its
  comment's reference changes.
- **No closure, no escaping, no capture** is added; no `[weak]` (the Swift 6.4 shape cannot arise). `applyStateAdvance`
  takes the `StateAdvance` by value, so no member access overlaps another (exclusivity).
- **`break`/`return` binding:** the batcher has none inside its switch; `applyStateAdvance` has none.
- **Visibility:** `StateAdvance`, `BatchedReplayOperations`, `batchContentAndDeferStateOperations` and
  `applyStateAdvance` are internal; `PendingMessageBatch` is `private` at file scope (fileprivate), used only for
  locals of the internal function, which Swift allows, as `OptimizeAddMessagesState` was for the private function.
  Nothing public changes.
- **`StateAdvance()`** is the implicit no-argument initializer: every stored property has a default (the optional
  `var` defaults to nil). `BatchedReplayOperations(content:stateAdvance:)` is the implicit memberwise initializer.
- **`-warnings-as-errors`:** `result`, `stateAdvance` and the three pending batches are all mutated; `operations` is
  read; no unused binding.
- **Log strings:** none touched. The four state bodies (with their `apply … state` logs) are M1's, unchanged.
- **Telegram-Mac:** new internal file under `Sources/`, Foundation + Postbox only.

## Edits

`tasks-VB.json`, entry `B1` (JSON only, no move script):
- 7 production replacements, in this order:
  1. `StateReplay.swift`: delete `:109-207` (from `private final class OptimizeAddMessagesState {` to
     `optimizedOperations`' closing `}` and the `''` after it; the anchor stops before the next line, which P1 has
     changed to `func recordPeerActivityTimestamp(`);
  2. `StateReplay.swift`: `\nfunc replayFinalState(\n` → the same with the five `///` lines inserted (unique: the only
     `func replayFinalState(`);
  3. `StateReplay.swift`: `    context.applyContentOperations()\n` → the three lines (`let operations`,
     `applyContentOperations(operations.content)`, `applyStateAdvance(operations.stateAdvance)`);
  4. `StateReplay.swift`: M1's three `///` lines + `    func applyContentOperations() {` +
     `        for operation in optimizedOperations(finalState.state.operations) {` → design 1.6's six lines;
  5. `StateReplay.swift`: `                case let .UpdateState(innerState):\n` → the two comment lines + the same line;
  6. `StateReplay.swift`: `(see optimizedOperations)` → `(see batchContentAndDeferStateOperations)`;
  7. `StateReplay+StateAdvance.swift`: `extension ReplayContext {\n    func applyUpdateState(_ innerState:
     AuthorizedAccountState.State) {\n` → `extension ReplayContext {\n` + `applyStateAdvance` + `'    '` + the
     `func applyUpdateState(` line.
  The anchors are disjoint, and each occurs exactly once at B1's turn (anchors 2-7 are texts design 1.1 and 1.5 fix for
  C1 and M1; anchor 1 is base text no earlier task touches).
- new production file `Sources/State/Sync/StateReplayBatching.swift` (above);
- new test file `Tests/StateSync/ReplayBatchingTests.swift` (below).

Commands (worktree root):

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . B1 --check
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . B1 --tests
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . B1 --prod
bash docs/superpowers/plans/2026-10-14-state-sync-foundation/run-make.sh test
```

No suite run after `--tests` alone: the new tests name `batchContentAndDeferStateOperations` and `StateAdvance`, which
only `--prod` adds (design section 2).

## Tests

`submodules/TelegramCore/Tests/StateSync/ReplayBatchingTests.swift` (new, +6): pure (`XCTestCase`, no Postbox, no
fixture), operations built from `StoreMessage`s with cloud ids in one user chat (`StateSyncFixture.storeMessage`'s
initializer shape) and compared through a descriptor. The containers are compared with dictionary `==`, which ignores
order.

```swift
import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// `batchContentAndDeferStateOperations` (stage 5, task B1), the pure split `replayFinalState` applies a final state's
/// operations by: the content operations, in order, with adjacent message additions batched, and the account and
/// channel state they advance, the last value of each winning. Content is compared through `describe`, which names
/// each operation with the ids of the messages it carries.
final class ReplayBatchingTests: XCTestCase {
    private let peerId = StateSyncFixture.userPeerId(2000)

    /// Cloud messages with these ids in one user chat, in the shape `StateSyncFixture.storeMessage` stores.
    private func messages(_ ids: [Int32]) -> [StoreMessage] {
        return ids.map { id -> StoreMessage in
            return StoreMessage(id: MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1_700_000_000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: self.peerId, text: "m\(id)", attributes: [], media: [])
        }
    }

    private func state(pts: Int32) -> AuthorizedAccountState.State {
        return AuthorizedAccountState.State(pts: pts, qts: 5, date: 1_700_000_000, seq: 10)
    }

    private func ids(_ messages: [StoreMessage]) -> [Int32] {
        return messages.map { message -> Int32 in
            if case let .Id(id) = message.id {
                return id.id
            } else {
                return -1
            }
        }
    }

    /// `"AddMessages([1, 2], .UpperHistoryBlock)"`, `"AddScheduledMessages([3])"`, `"AddQuickReplyMessages([4])"`,
    /// `"UpdateAttachMenuBots"`; `"state"` for the four state operations and `"other"` for every other operation.
    private func describe(_ operations: [AccountStateMutationOperation]) -> [String] {
        return operations.map { operation -> String in
            switch operation {
            case let .AddMessages(messages, location):
                return "AddMessages(\(self.ids(messages)), \(location == .UpperHistoryBlock ? ".UpperHistoryBlock" : ".Random"))"
            case let .AddScheduledMessages(messages):
                return "AddScheduledMessages(\(self.ids(messages)))"
            case let .AddQuickReplyMessages(messages):
                return "AddQuickReplyMessages(\(self.ids(messages)))"
            case .UpdateAttachMenuBots:
                return "UpdateAttachMenuBots"
            case .UpdateState, .UpdateChannelState, .UpdateChannelInvalidationPts, .UpdateChannelSynchronizedUntilMessage:
                return "state"
            default:
                return "other"
            }
        }
    }

    func testAdjacentAddMessagesAtOneLocationAreMerged() {
        let batched = batchContentAndDeferStateOperations([
            .AddMessages(self.messages([1, 2]), .UpperHistoryBlock),
            .AddMessages(self.messages([3]), .UpperHistoryBlock)
        ])

        XCTAssertEqual(self.describe(batched.content), ["AddMessages([1, 2, 3], .UpperHistoryBlock)"])
    }

    func testAddMessagesAtAnotherLocationStartANewBatch() {
        let batched = batchContentAndDeferStateOperations([
            .AddScheduledMessages(self.messages([10])),
            .AddMessages(self.messages([1]), .UpperHistoryBlock),
            .AddMessages(self.messages([2]), .Random),
            .AddMessages(self.messages([3]), .Random),
            .AddMessages(self.messages([4]), .UpperHistoryBlock)
        ])

        // A new location ends the pending AddMessages only: the scheduled messages stay pending to the end.
        XCTAssertEqual(self.describe(batched.content), [
            "AddMessages([1], .UpperHistoryBlock)",
            "AddMessages([2, 3], .Random)",
            "AddMessages([4], .UpperHistoryBlock)",
            "AddScheduledMessages([10])"
        ])
    }

    func testAnyOtherContentOperationEndsThePendingBatchesInOrder() {
        let batched = batchContentAndDeferStateOperations([
            .AddQuickReplyMessages(self.messages([3])),
            .AddScheduledMessages(self.messages([2])),
            .AddMessages(self.messages([1]), .UpperHistoryBlock),
            .UpdateAttachMenuBots,
            .AddMessages(self.messages([4]), .UpperHistoryBlock)
        ])

        // The three batches come out in a fixed order, whatever order they were started in, then the barrier.
        XCTAssertEqual(self.describe(batched.content), [
            "AddMessages([1], .UpperHistoryBlock)",
            "AddScheduledMessages([2])",
            "AddQuickReplyMessages([3])",
            "UpdateAttachMenuBots",
            "AddMessages([4], .UpperHistoryBlock)"
        ])
    }

    func testStateOperationsNeitherEndABatchNorReachTheContent() {
        let channel = StateSyncFixture.channelPeerId(300)
        let batched = batchContentAndDeferStateOperations([
            .AddMessages(self.messages([1]), .UpperHistoryBlock),
            .UpdateState(self.state(pts: 101)),
            .UpdateChannelState(channel, 41),
            .AddMessages(self.messages([2]), .UpperHistoryBlock)
        ])

        XCTAssertEqual(self.describe(batched.content), ["AddMessages([1, 2], .UpperHistoryBlock)"])
        XCTAssertEqual(batched.stateAdvance.accountState, self.state(pts: 101))
        XCTAssertEqual(batched.stateAdvance.channelStates, [channel: AccountStateChannelState(pts: 41)])
    }

    func testTheLastValueOfEachStateOperationWins() {
        let c = StateSyncFixture.channelPeerId(300)
        let d = StateSyncFixture.channelPeerId(301)
        let batched = batchContentAndDeferStateOperations([
            .UpdateState(self.state(pts: 101)),
            .UpdateChannelState(c, 10),
            .UpdateChannelInvalidationPts(c, 20),
            .UpdateChannelSynchronizedUntilMessage(c, 30),
            .UpdateChannelState(d, 40),
            .UpdateChannelInvalidationPts(d, 50),
            .UpdateChannelSynchronizedUntilMessage(d, 60),
            .UpdateState(self.state(pts: 102)),
            .UpdateChannelState(c, 11),
            .UpdateChannelInvalidationPts(c, 21),
            .UpdateChannelSynchronizedUntilMessage(c, 31),
            .UpdateChannelState(d, 41),
            .UpdateChannelInvalidationPts(d, 51),
            .UpdateChannelSynchronizedUntilMessage(d, 61)
        ])

        XCTAssertTrue(batched.content.isEmpty)
        // Contents and values only: a dictionary's order is not pinned.
        XCTAssertEqual(batched.stateAdvance.accountState, self.state(pts: 102))
        XCTAssertEqual(batched.stateAdvance.channelStates, [c: AccountStateChannelState(pts: 11), d: AccountStateChannelState(pts: 41)])
        XCTAssertEqual(batched.stateAdvance.invalidatedChannelPts, [c: 21, d: 51])
        XCTAssertEqual(batched.stateAdvance.channelSynchronizedUntilMessageIds, [c: 31, d: 61])
    }

    func testEmptyBatchesAreDroppedAndPendingBatchesCloseTheContent() {
        let nothing = batchContentAndDeferStateOperations([])
        XCTAssertTrue(nothing.content.isEmpty)
        XCTAssertNil(nothing.stateAdvance.accountState)
        XCTAssertTrue(nothing.stateAdvance.channelStates.isEmpty)
        XCTAssertTrue(nothing.stateAdvance.invalidatedChannelPts.isEmpty)
        XCTAssertTrue(nothing.stateAdvance.channelSynchronizedUntilMessageIds.isEmpty)

        let batched = batchContentAndDeferStateOperations([
            .AddMessages([], .UpperHistoryBlock),
            .AddScheduledMessages([]),
            .UpdateAttachMenuBots,
            .AddQuickReplyMessages(self.messages([5])),
            .AddScheduledMessages([]),
            .AddMessages(self.messages([6]), .Random),
            .UpdateState(self.state(pts: 101))
        ])

        // The empty batches the barrier ends, and the empty scheduled batch still pending at the end, are dropped. The
        // state operation ends none of the pending batches, which close the content in the fixed order.
        XCTAssertEqual(self.describe(batched.content), [
            "UpdateAttachMenuBots",
            "AddMessages([6], .Random)",
            "AddQuickReplyMessages([5])"
        ])
    }
}
```

What each test pins (for the stage-end mutation check):

| Test | Fails when |
| --- | --- |
| `testAdjacentAddMessagesAtOneLocationAreMerged` | the `AddMessages` arm stops merging at one location |
| `testAddMessagesAtAnotherLocationStartANewBatch` | a location change stops flushing, or starts flushing the scheduled batch too |
| `testAnyOtherContentOperationEndsThePendingBatchesInOrder` | the long label's flush order changes, or the barrier stops flushing |
| `testStateOperationsNeitherEndABatchNorReachTheContent` | a state arm flushes, appends to `content`, or stops writing its container |
| `testTheLastValueOfEachStateOperationWins` | a state arm keeps the first value, or writes the wrong container |
| `testEmptyBatchesAreDroppedAndPendingBatchesCloseTheContent` | an emptiness test is dropped, or the trailing flushes change order or go |

## Expected count

539 → **545** (+6), 0 failures. The harness tests that exercise the deferred state path are design section 6's B1 row
(every `accountState()?.state` and `channelState(...)` assertion, the kept date of
`DifferenceCharacterizationTests.testStandalonePollSendsMaxDateAndKeepsStoredDate`, the invalidated-pts and
synchronized-until assertions of `ResetCharacterizationTests` and `ChannelSyncCharacterizationTests`).

## Equivalence checks

Counts are matching lines on the tree M1 leaves (Before) and on B1's output (After, with the new files `git add`ed:
run after the commit, or pass `--untracked`):

| Check | Before | After |
| --- | --- | --- |
| `git grep -nP '\boptimizedOperations\b' -- submodules/TelegramCore/Sources` (the declaration, M1's doc line, the loop header, the attach-menu-bots comment) | 4 | 0 |
| `git grep -nP '\bOptimizeAddMessagesState\b' -- submodules/TelegramCore/Sources` | 7 | 0 |
| `git grep -nP '\bPendingMessageBatch\b' -- submodules/TelegramCore/Sources` | 0 | 7 |
| `git grep -nP '\bbatchContentAndDeferStateOperations\b' -- submodules/TelegramCore/Sources` (3 in the new file, 4 in `StateReplay.swift`, 1 in `+StateAdvance`) | 0 | 8 |
| `git grep -nP '\bStateAdvance\b' -- submodules/TelegramCore/Sources` | 0 | 4 |
| `git grep -nP 'case let \.UpdateState\(' -- submodules/TelegramCore/Sources/State/Sync` (moves to the new file) | 2 | 2 |
| `git grep -nP 'case let \.UpdateChannel(State\|InvalidationPts\|SynchronizedUntilMessage)\(' -- submodules/TelegramCore/Sources/State/Sync` (3 arms move; `ReplayRejection.statesMoved`'s stays) | 7 | 7 |
| `git grep -nP 'self\.applyUpdate(State\|ChannelState\|ChannelInvalidationPts\|ChannelSynchronizedUntilMessage)\(' -- submodules/TelegramCore/Sources/State/Sync` (the dispatcher's 4, then `applyStateAdvance`'s 4) | 4 | 8 |
| `git grep -nP 'func applyUpdate(State\|ChannelState\|ChannelInvalidationPts\|ChannelSynchronizedUntilMessage)\(' -- submodules/TelegramCore/Sources/State/Sync` | 4 | 4 |
| `git grep -nP 'applyContentOperations\(' -- submodules/TelegramCore/Sources` (the declaration and the one call) | 2 | 2 |
| `git grep -nP 'walletTonConnectEvents\(operation: operation\)' -- submodules/TelegramCore/Sources` | 1 | 1 |
| `git grep -nP '^    context\.' -- submodules/TelegramCore/Sources/State/Sync/StateReplay.swift` (`applyStateAdvance` added) | 2 | 3 |
| `git grep -nP 'result\.append\(' -- submodules/TelegramCore/Sources/State/Sync` (the tail's four go; eight move) | 15 | 11 |
| `git grep -nP '^\s*case [.a-z]' -- submodules/TelegramCore/Sources/State/Sync/StateReplayBatching.swift` (the batcher's 8 labels; `StateReplay.swift` loses the same 8) | — | 8 |
| `git grep -hP 'Logger\.shared\.log\(' -- submodules/TelegramCore/Sources/State/Sync \| sed 's/^ *//' \| sort \| shasum` | X | X (same) |
| `git grep -hP '\b(public\|open)\b' -- submodules/TelegramCore/Sources \| sort \| shasum` | Y | Y (same) |

(In the table `\|` is a literal `|`. X and Y are whatever the tree M1 leaves gives; only their equality is the check.)

The batcher against the function it replaces, as a multiset of non-blank stripped lines (after the commit):

```
git show HEAD~1:submodules/TelegramCore/Sources/State/Sync/StateReplay.swift > /tmp/b1-before.swift
python3 - /tmp/b1-before.swift submodules/TelegramCore/Sources/State/Sync/StateReplayBatching.swift <<'EOF'
import collections, sys
before, after = sys.argv[1:3]
def region(path, first):
    lines = open(path, encoding='utf-8').read().split('\n')
    start = lines.index(first)
    end = next(k for k in range(start + 1, len(lines)) if lines[k] == '}')
    return lines[start:end + 1]
old = region(before, 'private final class OptimizeAddMessagesState {') + region(before, 'private func optimizedOperations(_ operations: [AccountStateMutationOperation]) -> [AccountStateMutationOperation] {')
new = region(after, 'private final class PendingMessageBatch {') + region(after, 'func batchContentAndDeferStateOperations(_ operations: [AccountStateMutationOperation]) -> BatchedReplayOperations {')
norm = lambda ls: collections.Counter(l.strip().replace('OptimizeAddMessagesState', 'PendingMessageBatch') for l in ls if l.strip())
removed, added = norm(old) - norm(new), norm(new) - norm(old)
print('only in optimizedOperations (%d):' % sum(removed.values()))
for l, n in sorted(removed.items()): print('  %dx %s' % (n, l))
print('only in batchContentAndDeferStateOperations (%d):' % sum(added.values()))
for l, n in sorted(added.items()): print('  %dx %s' % (n, l))
EOF
```

Expected output (checked on the fragment tree below): only in `optimizedOperations` (22) — its declaration, the four
container declarations, the four state-arm writes, the state tail (`if let updatedState = updatedState {`, the three
`for (peerId, …) in …` heads, the four `result.append(.Update…)`, four `}`) and `return result`; only in the batcher
(7) — its declaration, `var stateAdvance = StateAdvance()`, the four `stateAdvance.…` writes and
`return BatchedReplayOperations(content: result, stateAdvance: stateAdvance)`. Every other line, including the 79-name
label, all three flushes and the three `Add*` arms, is common.

Read:
1. `applyStateAdvance` against `:189-203`: each `result.append(.X(args))` became the call the dispatcher makes for
   `.X` with the same `args`, in the same order, each container iterated once.
2. `content` against `optimizedOperations`' output: the multiset check above plus the arm-by-arm reading (state arms
   never touch `result` or a pending batch).
3. `StateReplay.swift`'s diff: the 99-line deletion, the five doc lines, the two-to-three phase lines, the six-line
   header, the two comment lines, the one comment word; nothing else.

**Verified (2026-10-16), and its limit.** `move_M1.py` did not exist while B1 was drafted (`move_P1.py`,
`move_C1.py` and `tasks-C.json` appeared late), so B1 was verified on two scratch trees, neither of which is M1's real
output:
1. **The real V1 → P1 → C1 composition** of a fresh `git archive 061f30d1d8` (V1's JSON, `move_P1.py`, P1's JSON,
   `move_C1.py`), with only the parts of M1 that B1's anchors touch done by hand, exactly as design 1.5 fixes them:
   M1's three dispatcher `///` lines in place of C1's two, the three `private` drops, and `StateReplay+StateAdvance.swift`
   with design 1.5's head and the four state bodies as methods (the case bodies otherwise stay inline in the switch).
   On it: B1's `--check`, `--tests`, `--prod` succeed; `xcrun swiftc -parse` passes on the four changed/new files; the
   Before/After counts above are the measured ones, except the `self.applyUpdate…` row (0 → 4 there: the inline state
   bodies are not M1's calls yet); the multiset check prints exactly the sets described; and the module typecheck of
   `Sources` with the build's flags and `-warnings-as-errors` exits 0 (755 files), `--sil` exits 0, and the test
   target typechecks against the emitted module (exit 0; only the two pre-existing test warnings,
   `ResetBackoffTeardownTests.swift:64` and `StateSyncFixture.swift:479`). So `applyStateAdvance`, the new header and
   the three phase lines compile against C1's real `ReplayContext`.
2. **A fragment tree built from the design** (`mk_b1_frag.py`): the V1 tree with P1's and M1's four `private` drops,
   `replayFinalState`'s body replaced by design 1.1's text after C1, a `final class ReplayContext {` holding M1's
   `applyContentOperations()` exactly as design 1.5 and section 3 fix it (all 86 labels in order, each with its
   section 3 call; rows 62 and 77 keeping the base body), and the same `+StateAdvance.swift`. On it: B1's `--check`,
   `--tests`, `--prod` succeed, a second `--check` refuses, `-parse` passes, and every count above is the measured one
   (the `self.applyUpdate…` row reads 4 → 8). B1's new code also typechecked on the V1 tree with a stub
   `ReplayContext` (exit 0, `--sil` 0, tests 0).

The composition with M1's real output (V1 → … → B1, and its module typecheck) is the checker's (design 5.3.6); the
one count that tree adds information to is the `self.applyUpdate…` row.

## Design deviations

None.

## Commit message

```
TelegramCore: batchContentAndDeferStateOperations and StateAdvance replace optimizedOperations

optimizedOperations batched a final state's content operations and then
appended the four state operations it had collected (the last account
state, and each channel's last pts, invalidation pts and
synchronized-until id) to the same array, so the dispatcher reached them
after every content operation. batchContentAndDeferStateOperations
(Sync/StateReplayBatching.swift) returns the two halves apart: the
content operations, batched exactly as before, and a StateAdvance
holding the four containers, built by the same writes.
ReplayContext.applyStateAdvance applies them where the tail ran, after
the last content operation and before finalize, through the same four
methods, each dictionary iterated once in its own order. The four state
labels stay in the dispatcher, commented as unreachable, so the switch
stays exhaustive. walletTonConnectEvents(operation:) no longer sees the
state operations, for which it returned nothing. No behaviour change; six
unit tests pin the batcher.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```
