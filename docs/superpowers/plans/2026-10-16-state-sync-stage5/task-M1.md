# M1: one method per replayed operation, in `StateReplay+<Family>.swift`

Area M, its only task (stage 5 task 4 of 7, after C1, before B1). Mechanism: `move_M1.py` does the move; then
`tasks-M.json`'s entry (`"moveScript": "move_M1.py"`) makes the three file-scope helpers the moved bodies call internal.
The design is `design.md` sections 0 (rulings 5, 6, 10), 1.5, 2/M1, 3 (the case → family table), 5.2-5.4 and 7; this
page does not re-decide anything they fix. Two wrapping points of the family `///` lines are recorded under "Design
deviations".

## Goal

Spec 4.2 `applyContentOperations`: "the loop and switch, case bodies moved verbatim into per-family methods". Every
one of the switch's 86 labels stays in `ReplayContext.applyContentOperations()`, in order; 84 bodies become one method
each, `apply<Case>`, in one of 12 `extension ReplayContext` files `StateReplay+<Family>.swift`, and the label's body
becomes one call. The two operations with no replay effect keep their bodies in the dispatcher (ruling 6).

## Today (061f30d1d8, `submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`)

- The operation loop of `replayFinalState` (`:325`):
  `:578` `for operation in optimizedOperations(finalState.state.operations) {`,
  `:579` `walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))`, `:580`
  `switch operation {`, 86 labels from `:581` (`case let .AddMessages(messages, location):`) to `:1983`
  (`case let .UpdateEmojiGameInfo(info):`), no `default`; the switch closes at `:1985`, the loop at `:1986`. Labels are
  at 12 spaces, bodies at 16.
- After C1 (the tree this task runs on) the loop is the whole body of `ReplayContext.applyContentOperations()`
  (`:496-1908` there: C1's two doc lines `:496-497`, the header `:498`, the loop `:499`, the wallet line `:500`,
  `switch operation {` `:501`, labels `:502-1904` at 16 spaces, bodies at 20). The bodies hold 1,257 significant
  lines: 1,254 in the 84 method cases, 3 in the two dispatcher-only ones.
- Three `private` file-scope helpers are called from case bodies: `reactionGeneratedEvent` (`:8`; called at `:912` in
  `.EditMessage`'s `transaction.updateMessage` closure), `upsertEphemeralReplacement` (`:218`; `:853`,
  `.UpsertEphemeralReplacement`) and `deleteEphemeralMessages` (`:270`; `:855`, `.DeleteEphemeralMessages`). The other
  file-scope private names (`OptimizeAddMessagesState`, `optimizedOperations`) are read by no body.
- The payload types come from `enum AccountStateMutationOperation` (`Account/AccountIntermediateState.swift:75-161`).
- Control transfers in the bodies (design 7.1): 18 `break`s — 2 case-level (`:1687` `.UpdateAttachMenuBots`, after its
  comment; `:1960` `.UpdateWalletTonConnectEvent`), 8 to inner `switch`es, 2 to inner `for`s, 2 `break inner`, 4
  `break loop` (3 of them inside `transaction.updateMessage` closures); 47 `return`s, all inside closures; no
  `continue`, no `fallthrough`.
- The loop variable `operation` is read by one body only: `.UpdateInstalledStickerPacks(operation)` (`:1494`), whose
  label binds that name and so shadows the loop variable.

## Design

### The dispatcher (exact text after M1)

Design 1.5's doc replaces C1's two doc lines; the method's header, loop header, wallet line and `switch` line are
C1's, unchanged. Each label is C1's line (16 spaces); each method case's body is one call at 20 spaces,
`self.<method>(<bindings except _, in order>)`, `()` when the label binds nothing; the two dispatcher-only bodies are
C1's lines, unchanged:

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
                case let .AddQuickReplyMessages(messages):
                    self.applyAddQuickReplyMessages(messages)
                case let .UpsertEphemeralReplacement(anchorMessageId, message):
                    self.applyUpsertEphemeralReplacement(anchorMessageId, message)
                case let .DeleteEphemeralMessages(peerId, ids):
                    self.applyDeleteEphemeralMessages(peerId, ids)
                case let .DeleteMessagesWithGlobalIds(ids):
                    self.applyDeleteMessagesWithGlobalIds(ids)
                case let .DeleteMessages(ids):
                    self.applyDeleteMessages(ids)
                case let .UpdateMinAvailableMessage(id):
                    self.applyUpdateMinAvailableMessage(id)
                case let .UpdatePeerChatInclusion(peerId, groupId, changedGroup):
                    self.applyUpdatePeerChatInclusion(peerId, groupId, changedGroup)
                case let .EditMessage(id, message):
                    self.applyEditMessage(id, message)
                case let .UpdateMessagePoll(pollId, apiPoll, results):
                    self.applyUpdateMessagePoll(pollId, apiPoll, results)
                case let .UpdateMedia(id, media):
                    self.applyUpdateMedia(id, media)
                case let .ReadInbox(messageId):
                    self.applyReadInbox(messageId)
                case let .ReadOutbox(messageId, timestamp):
                    self.applyReadOutbox(messageId, timestamp)
                case let .UpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage):
                    self.applyUpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage)
                case let .ResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread):
                    self.applyResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread)
                case let .ResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts):
                    self.applyResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts)
                case let .UpdatePeerChatUnreadMark(peerId, threadId, namespace, value):
                    self.applyUpdatePeerChatUnreadMark(peerId, threadId, namespace, value)
                case let .ResetMessageTagSummary(peerId, tag, namespace, count, range):
                    self.applyResetMessageTagSummary(peerId, tag, namespace, count, range)
                case let .UpdateState(innerState):
                    self.applyUpdateState(innerState)
                case let .UpdateChannelState(peerId, pts):
                    self.applyUpdateChannelState(peerId, pts)
                case let .UpdateChannelInvalidationPts(peerId, pts):
                    self.applyUpdateChannelInvalidationPts(peerId, pts)
                case let .UpdateChannelSynchronizedUntilMessage(peerId, id):
                    self.applyUpdateChannelSynchronizedUntilMessage(peerId, id)
                case let .UpdateNotificationSettings(subject, notificationSettings):
                    self.applyUpdateNotificationSettings(subject, notificationSettings)
                case let .UpdateGlobalNotificationSettings(subject, notificationSettings):
                    self.applyUpdateGlobalNotificationSettings(subject, notificationSettings)
                case let .MergeApiChats(chats):
                    self.applyMergeApiChats(chats)
                case let .MergeApiUsers(users):
                    self.applyMergeApiUsers(users)
                case let .UpdatePeer(id, f):
                    self.applyUpdatePeer(id, f)
                case let .UpdateCachedPeerData(id, f):
                    self.applyUpdateCachedPeerData(id, f)
                case let .UpdateMessagesPinned(messageIds, pinned):
                    self.applyUpdateMessagesPinned(messageIds, pinned)
                case let .MergePeerPresences(statuses, explicit):
                    self.applyMergePeerPresences(statuses, explicit)
                case let .UpdateSecretChat(chat, _):
                    self.applyUpdateSecretChat(chat)
                case let .AddSecretMessages(messages):
                    self.applyAddSecretMessages(messages)
                case let .ReadSecretOutbox(peerId, maxTimestamp, actionTimestamp):
                    self.applyReadSecretOutbox(peerId, maxTimestamp, actionTimestamp)
                case let .AddPeerInputActivity(chatPeerId, peerId, activity):
                    self.applyAddPeerInputActivity(chatPeerId, peerId, activity)
                case let .AddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content):
                    self.applyAddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content)
                case let .AddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp):
                    self.applyAddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp)
                case let .UpdatePinnedItemIds(groupId, pinnedOperation):
                    self.applyUpdatePinnedItemIds(groupId, pinnedOperation)
                case let .UpdatePinnedSavedItemIds(pinnedOperation):
                    self.applyUpdatePinnedSavedItemIds(pinnedOperation)
                case let .UpdatePinnedTopic(peerId, threadId, isPinned):
                    self.applyUpdatePinnedTopic(peerId, threadId, isPinned)
                case let .UpdatePinnedTopicOrder(peerId, threadIds):
                    self.applyUpdatePinnedTopicOrder(peerId, threadIds)
                case let .ReadMessageContents(peerIdAndMessageIds, date):
                    self.applyReadMessageContents(peerIdAndMessageIds, date)
                case let .UpdateMessageImpressionCount(id, count):
                    self.applyUpdateMessageImpressionCount(id, count)
                case let .UpdateInstalledStickerPacks(operation):
                    self.applyUpdateInstalledStickerPacks(operation)
                case .UpdateRecentGifs:
                    self.applyUpdateRecentGifs()
                case let .UpdateChatInputState(peerId, threadId, inputState):
                    self.applyUpdateChatInputState(peerId, threadId, inputState)
                case let .UpdateCall(call):
                    self.applyUpdateCall(call)
                case let .AddCallSignalingData(callId, data):
                    self.applyAddCallSignalingData(callId, data)
                case let .UpdateGroupCallParticipants(callId, _, participants, version):
                    self.applyUpdateGroupCallParticipants(callId, participants, version)
                case let .UpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars):
                    self.applyUpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars)
                case let .UpdateGroupCallOpaqueMessage(callId, authorId, data):
                    self.applyUpdateGroupCallOpaqueMessage(callId, authorId, data)
                case let .UpdateGroupCall(peerId, call):
                    self.applyUpdateGroupCall(peerId, call)
                case let .UpdateGroupCallChainBlocks(id, _, subChainId, blocks, nextOffset):
                    self.applyUpdateGroupCallChainBlocks(id, subChainId, blocks, nextOffset)
                case let .UpdateAutoremoveTimeout(peer, autoremoveValue):
                    self.applyUpdateAutoremoveTimeout(peer, autoremoveValue)
                case let .UpdateLangPack(langCode, difference):
                    self.applyUpdateLangPack(langCode, difference)
                case let .UpdateTheme(theme):
                    self.applyUpdateTheme(theme)
                case let .UpdateWallpaper(peerId, wallpaper):
                    self.applyUpdateWallpaper(peerId, wallpaper)
                case .SyncChatListFilters:
                    self.applySyncChatListFilters()
                case let .UpdateChatListFilterOrder(order):
                    self.applyUpdateChatListFilterOrder(order)
                case let .UpdateChatListFilter(id, filter):
                    self.applyUpdateChatListFilter(id, filter)
                case let .UpdateMessageReactions(messageId, _, reactions, _):
                    self.applyUpdateMessageReactions(messageId, reactions)
                case .UpdateAttachMenuBots:
                    // No replay effect: the operation exists as a batching barrier between AddMessages runs (see optimizedOperations).
                    break
                case let .UpdateAudioTranscription(messageId, id, isPending, text):
                    self.applyUpdateAudioTranscription(messageId, id, isPending, text)
                case .UpdateConfig:
                    self.applyUpdateConfig()
                case let .UpdateExtendedMedia(messageId, apiExtendedMedia):
                    self.applyUpdateExtendedMedia(messageId, apiExtendedMedia)
                case let .ResetForumTopic(topicId, data, _):
                    self.applyResetForumTopic(topicId, data)
                case let .UpdateStory(peerId, story):
                    self.applyUpdateStory(peerId, story)
                case let .UpdateReadStories(peerId, maxId):
                    self.applyUpdateReadStories(peerId, maxId)
                case let .UpdateStoryStealthMode(data):
                    self.applyUpdateStoryStealthMode(data)
                case let .UpdateStorySentReaction(peerId, id, reaction):
                    self.applyUpdateStorySentReaction(peerId, id, reaction)
                case let .UpdateNewAuthorization(isUnconfirmed, hash, date, device, location):
                    self.applyUpdateNewAuthorization(isUnconfirmed, hash, date, device, location)
                case let .UpdateNewBotConnection(confirmed, botId, date, device, location):
                    self.applyUpdateNewBotConnection(confirmed, botId, date, device, location)
                case let .UpdateWebBrowserSettings(openExternalBrowser):
                    self.applyUpdateWebBrowserSettings(openExternalBrowser)
                case let .UpdateWebBrowserException(openExternalBrowser, delete, exception):
                    self.applyUpdateWebBrowserException(openExternalBrowser, delete, exception)
                case let .UpdateStarsBalance(peerId, currency, balance):
                    self.applyUpdateStarsBalance(peerId, currency, balance)
                case let .UpdateWalletTransfer(update):
                    self.applyUpdateWalletTransfer(update)
                case .UpdateWalletTonConnectEvent:
                    break
                case let .UpdateWalletState(state):
                    self.applyUpdateWalletState(state)
                case let .UpdateStarsRevenueStatus(peerId, status):
                    self.applyUpdateStarsRevenueStatus(peerId, status)
                case let .UpdateStarsReactionsDefaultPrivacy(value):
                    self.applyUpdateStarsReactionsDefaultPrivacy(value)
                case let .ReportMessageDelivery(messageIds):
                    self.applyReportMessageDelivery(messageIds)
                case let .UpdateMonoForumNoPaidException(peerId, threadId, isFree):
                    self.applyUpdateMonoForumNoPaidException(peerId, threadId, isFree)
                case let .UpdateReadFeed(filterId, maxPosition):
                    self.applyUpdateReadFeed(filterId, maxPosition)
                case let .UpdateStarGiftAuctionState(giftId, state):
                    self.applyUpdateStarGiftAuctionState(giftId, state)
                case let .UpdateStarGiftAuctionMyState(giftId, state):
                    self.applyUpdateStarGiftAuctionMyState(giftId, state)
                case let .UpdateEmojiGameInfo(info):
                    self.applyUpdateEmojiGameInfo(info)
            }
        }
    }
```

Nothing else in `StateReplay.swift` changes in the move (it goes from 2,561 to 1,331 lines); the JSON then drops three
`private`s (below). The doc's two sentences stay true after B1 (`applyStateAdvance` applies the state operations), so
B1 replaces only the doc's lines together with the header and loop header, as design 1.6 fixes.

### The family files

Each file is `submodules/TelegramCore/Sources/State/Sync/StateReplay+<Family>.swift`, exactly: `StateReplay.swift`'s
import block (`:1-6`: `import Foundation`, `import Postbox`, `import SwiftSignalKit`, `internal import TelegramApi`,
`import MtProtoKit`, `import EncryptionProvider`), `''`, the family's `///` lines, `extension ReplayContext {`, the
methods in switch order, consecutive methods separated by one line of four spaces (`'    '`), `}`. A method is
`    func <signature> {` (section 3's signature), the case body with 12 leading spaces removed from every non-blank line
(C1's 20 → 8; whitespace-only lines inside a body are written `''`), `    }`. No method gets a `///` line (design 1.5
gives none; B1's anchor `extension ReplayContext {\n    func applyUpdateState(` relies on it), and none is `mutating`,
`private` or `@discardableResult`.

**The separator is the one whitespace-only line any task writes that is not `''`.** Design 5.3 rule 5 makes every
written whitespace-only line `''`; design 1.5 fixes the family-file separator as `'    '` "as stage 3's family files"
(`UpdateInterpreter+*.swift`, measured: 104 such lines), and B1's `applyStateAdvance` text ends with that separator.
1.5 is the specific rule; blank lines inside moved bodies stay `''`.

| File | `///` lines (exact) | Methods, in order (section 3 row) | Lines |
|---|---|---|---|
| `StateReplay+Messages.swift` | `/// Messages: added (to a history, scheduled, quick replies), edited and deleted, and ephemeral replacements; what hangs`<br>`/// off a message: polls, media and web pages, pins, views, reactions, transcriptions, extended media; drafts and`<br>`/// delivery reports.` | `applyAddMessages` (1), `applyAddScheduledMessages` (2), `applyAddQuickReplyMessages` (3), `applyUpsertEphemeralReplacement` (4), `applyDeleteEphemeralMessages` (5), `applyDeleteMessagesWithGlobalIds` (6), `applyDeleteMessages` (7), `applyUpdateMinAvailableMessage` (8), `applyEditMessage` (10), `applyUpdateMessagePoll` (11), `applyUpdateMedia` (12), `applyUpdateMessagesPinned` (30), `applyUpdateMessageImpressionCount` (43), `applyUpdateChatInputState` (46), `applyUpdateMessageReactions` (61), `applyUpdateAudioTranscription` (63), `applyUpdateExtendedMedia` (65), `applyReportMessageDelivery` (81) | 554 |
| `StateReplay+ChatList.swift` | `/// The chat list: chat inclusion, pinned chats and pinned saved chats, chat folders.` | `applyUpdatePeerChatInclusion` (9), `applyUpdatePinnedItemIds` (38), `applyUpdatePinnedSavedItemIds` (39), `applySyncChatListFilters` (58), `applyUpdateChatListFilterOrder` (59), `applyUpdateChatListFilter` (60) | 156 |
| `StateReplay+ReadStates.swift` | `/// Read states: inbox and outbox maxima, read-state resets, unread marks, unseen-tag summaries, read message contents`<br>`/// and the feed.` | `applyReadInbox` (13), `applyReadOutbox` (14), `applyResetReadState` (16), `applyResetIncomingReadState` (17), `applyUpdatePeerChatUnreadMark` (18), `applyResetMessageTagSummary` (19), `applyReadMessageContents` (42), `applyUpdateReadFeed` (83) | 152 |
| `StateReplay+Threads.swift` | `/// Message threads: thread read states, pinned forum topics, reset forum topics and a monoforum thread's paid-message`<br>`/// exception.` | `applyUpdateReadThread` (15), `applyUpdatePinnedTopic` (40), `applyUpdatePinnedTopicOrder` (41), `applyResetForumTopic` (66), `applyUpdateMonoForumNoPaidException` (82) | 136 |
| `StateReplay+StateAdvance.swift` | design 1.5's two lines (below) | `applyUpdateState` (20), `applyUpdateChannelState` (21), `applyUpdateChannelInvalidationPts` (22), `applyUpdateChannelSynchronizedUntilMessage` (23) | 41 |
| `StateReplay+Settings.swift` | `/// Account settings: notification settings, installed sticker packs and saved GIFs, language packs, themes, the app`<br>`/// config, authorizations, bot connections and the in-app browser.` | `applyUpdateNotificationSettings` (24), `applyUpdateGlobalNotificationSettings` (25), `applyUpdateInstalledStickerPacks` (44), `applyUpdateRecentGifs` (45), `applyUpdateLangPack` (55), `applyUpdateTheme` (56), `applyUpdateConfig` (64), `applyUpdateNewAuthorization` (71), `applyUpdateNewBotConnection` (72), `applyUpdateWebBrowserSettings` (73), `applyUpdateWebBrowserException` (74) | 141 |
| `StateReplay+Peers.swift` | `/// Peers and their cached data: merged chats and users, peer updates, presences, auto-delete timers and wallpapers.` | `applyMergeApiChats` (26), `applyMergeApiUsers` (27), `applyUpdatePeer` (28), `applyUpdateCachedPeerData` (29), `applyMergePeerPresences` (31), `applyUpdateAutoremoveTimeout` (54), `applyUpdateWallpaper` (57) | 91 |
| `StateReplay+SecretChats.swift` | `/// Secret chats: the chat itself, its incoming encrypted messages (queued here, decrypted by `` `finalize` ``) and its read`<br>`/// outbox.` | `applyUpdateSecretChat` (32), `applyAddSecretMessages` (33), `applyReadSecretOutbox` (34) | 26 |
| `StateReplay+Typing.swift` | `/// Typing activity and live typing drafts.` | `applyAddPeerInputActivity` (35), `applyAddPeerLiveTypingDraftUpdate` (36), `applyAddPeerLiveTypingDraftStop` (37) | 65 |
| `StateReplay+Calls.swift` | `/// Calls and group calls.` | `applyUpdateCall` (47), `applyAddCallSignalingData` (48), `applyUpdateGroupCallParticipants` (49), `applyUpdateGroupCallMessage` (50), `applyUpdateGroupCallOpaqueMessage` (51), `applyUpdateGroupCall` (52), `applyUpdateGroupCallChainBlocks` (53) | 107 |
| `StateReplay+Stories.swift` | `/// Stories.` | `applyUpdateStory` (67), `applyUpdateReadStories` (68), `applyUpdateStoryStealthMode` (69), `applyUpdateStorySentReaction` (70) | 167 |
| `StateReplay+Payments.swift` | `/// Stars and TON balances, the wallet, stars revenue, the paid-reaction default privacy, gift auctions and the emoji`<br>`/// game.` | `applyUpdateStarsBalance` (75), `applyUpdateWalletTransfer` (76), `applyUpdateWalletState` (78), `applyUpdateStarsRevenueStatus` (79), `applyUpdateStarsReactionsDefaultPrivacy` (80), `applyUpdateStarGiftAuctionState` (84), `applyUpdateStarGiftAuctionMyState` (85), `applyUpdateEmojiGameInfo` (86) | 47 |

The `///` lines are each family's text from design section 3, word for word, wrapped greedily at a word boundary to
at most 120 columns; the script checks the wrap and the column limit. (The SecretChats line holds a literal
`` `finalize` ``.) Kept in the dispatcher: `.UpdateAttachMenuBots` (row 62) and `.UpdateWalletTonConnectEvent` (row 77).

`StateReplay+StateAdvance.swift` starts, after the import block and `''`, exactly as design 1.5 fixes:

```swift
/// The account and channel state operations: the account state (pts, qts, date, seq) and each channel's pts,
/// invalidated pts and synchronized-until message id. They run after every content operation of a final state.
extension ReplayContext {
    func applyUpdateState(_ innerState: AuthorizedAccountState.State) {
```

A whole file, as generated (`StateReplay+SecretChats.swift`; the two separator lines are four spaces each):

```swift
import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
import EncryptionProvider

/// Secret chats: the chat itself, its incoming encrypted messages (queued here, decrypted by `finalize`) and its read
/// outbox.
extension ReplayContext {
    func applyUpdateSecretChat(_ chat: Api.EncryptedChat) {
        updateSecretChat(encryptionProvider: encryptionProvider, accountPeerId: accountPeerId, transaction: transaction, mediaBox: mediaBox, chat: chat, requestData: nil)
    }
    
    func applyAddSecretMessages(_ messages: [Api.EncryptedMessage]) {
        for message in messages {
            let peerId = message.peerId
            transaction.operationLogAddEntry(peerId: peerId, tag: OperationLogTags.SecretIncomingEncrypted, tagLocalIndex: .automatic, tagMergedIndex: .none, contents: SecretChatIncomingEncryptedOperation(message: message))
            peerIdsWithAddedSecretMessages.insert(peerId)
        }
    }
    
    func applyReadSecretOutbox(_ peerId: PeerId, _ maxTimestamp: Int32, _ actionTimestamp: Int32) {
        applyOutgoingReadMaxIndex(transaction: transaction, index: MessageIndex.upperBound(peerId: peerId, timestamp: maxTimestamp, namespace: Namespaces.Message.Local), beginCountdownAt: actionTimestamp)
    }
}
```

### How each signature is derived (no judgement per case)

Method name: `apply` + the case name as written. Parameters: one per label binding that is not `_`, in order, named
like the binding, external label `_`, typed by the associated value at that position in the enum (the enum's own
labels, such as `value:` of `.UpdateAutoremoveTimeout`, are dropped: the binding's name, `autoremoveValue`, is the
parameter's). A function type gets `@escaping`: only `.UpdatePeer`'s and `.UpdateCachedPeerData`'s `f`
(`(Peer?) -> Peer?`, `(CachedPeerData?) -> CachedPeerData?`). The script derives each signature and call from the
label and the enum, which it reads (splitting associated values at top-level commas; `->` is not a bracket), and
stops unless both equal section 3's row, which it carries as data. The five labels with `_` bindings (six positions)
drop them: `.UpdateSecretChat(chat, _)`, `.UpdateGroupCallParticipants(callId, _, …)`,
`.UpdateGroupCallChainBlocks(id, _, …)`, `.ResetForumTopic(topicId, data, _)`,
`.UpdateMessageReactions(messageId, _, reactions, _)`.

### The JSON (tasks-M.json): three `private`s dropped

The moved bodies of `applyEditMessage`, `applyUpsertEphemeralReplacement` and `applyDeleteEphemeralMessages` live in
`StateReplay+Messages.swift`, where a `private` declaration of `StateReplay.swift` is not visible. Ruling 10 makes
exactly these three internal (each `old` is the whole declaration line with its newline, base text no earlier task
touches; P1's entry has the same shape):

| Base | Old | New |
|---|---|---|
| `:8` | `private func reactionGeneratedEvent(_ previousReactions: …) -> (…)? {` | `func reactionGeneratedEvent(…` (the rest unchanged) |
| `:218` | `private func upsertEphemeralReplacement(transaction: Transaction, anchorMessageId: MessageId, message: StoreMessage) {` | `func upsertEphemeralReplacement(transaction: Transaction, anchorMessageId: MessageId, message: StoreMessage) {` |
| `:270` | `private func deleteEphemeralMessages(transaction: Transaction, peerId: PeerId, ids: [Int32]) {` | `func deleteEphemeralMessages(transaction: Transaction, peerId: PeerId, ids: [Int32]) {` |

The script runs first and does not need them (it only checks that the private names the bodies read are these
three); the module compiles only with both halves. Measured: the tree after `move_M1.py` without the JSON fails the
typecheck with exactly three errors, all in `StateReplay+Messages.swift`, one per helper ("is inaccessible due to
'private' protection level"); with it, clean. No other file declares a top-level function of these names (the script
checks; `AccountMutableState`'s `mutating func upsertEphemeralReplacement(anchorId:message:)` and
`deleteEphemeralMessages(peerId:ids:)` are methods with other labels, always called qualified, design 7.9).

### Why behaviour is identical

1. **Same code, same order, same thread.** Each case's body runs as one synchronous method call in its place, on the
   same thread, inside the same transaction; nothing runs between the label and the call. The loop still iterates
   `optimizedOperations(finalState.state.operations)` and still runs the wallet line first for every operation. No
   `Queue.async`, `deliverOn`, signal or dispatch is added or removed: every one in a body moves with it, byte for byte
   (equivalence check 6). The transaction calls therefore happen in today's order. The only runtime difference is one
   stack frame per operation; the replay is not recursive.
2. **Parameters are the bindings.** A pattern binding was an immutable copy of the payload; a parameter is too, with
   the same name and type (from the enum), so no body line changes. Reference payloads (`StoreMessage`, `Api.*`
   classes, the two closures) are the same references; values are copies, as the bindings were. `_` positions were
   never bound and are not passed. Shadowing is unchanged: `var messages = messages` (base `:650`) is at the top level
   of `applyAddMessages` and shadows the parameter as it shadowed the case binding (a parameter, like a case pattern
   binding, sits in the scope enclosing the body; lines before it read the parameter, lines after it the var); the
   other locals named like a binding (`if let apiPoll = apiPoll`, `if let peerId {`, `let threadId = …` in
   `applyUpdateReadThread`, …) are in nested scopes, as before. No binding is named like a member.
3. **`@escaping`** on the two `f` parameters states the payload closure's own type (an enum payload closure is
   escaping); the bodies call `f` directly or inside the non-escaping closures of `updatePeersCustom` and
   `transaction.updatePeerCachedData`. Measured: the typecheck is also clean without it, so it is not a compile
   requirement here; it is kept because the design fixes it, and a non-escaping parameter would be a narrower type than
   the value it carries. Passing an escaping closure to an escaping parameter copies nothing and changes nothing.
4. **Name resolution under implicit self.** A body was in a method of `ReplayContext` and is in a method of
   `ReplayContext` again, in an extension in the same module: same `self`, same members (all internal, so visible from
   another file; the script checks the class has no `private` member), same nested types named unqualified
   (`LiveTypingDraftUpdate`, `PeerIdAndMessageNamespace`, `MessageThreadStatsRecord`), same module-level names, same
   imports (the block is copied). What a body could lose by leaving `StateReplay.swift` is that file's `private`
   names: the three it reads become internal (the JSON) and it reads no other (the script checks every file-scope
   `private`/`fileprivate` declaration). What it could gain is a new member shadowing a global it calls: no generated
   method name occurs as a bare identifier anywhere in `ReplayContext`'s text (the script checks; the names like
   `applyOutgoingReadMaxIndex` and `applyFeedReadState` that bodies call are other names), and no other
   `extension ReplayContext` exists. The one function-local name of `applyContentOperations()` a body could read is the
   loop variable `operation`; only `.UpdateInstalledStickerPacks(operation)` reads it, through its own binding, which
   the dispatcher passes on, so no method takes the switch subject.
5. **Control flow.** No body returns or transfers out of its case: the 47 `return`s are inside closures; every
   unlabelled `break` but the two case-level ones binds to a `switch` or `for` inside its body; the labelled ones
   (`break inner` ×2, `break loop` ×4) name labels declared in their own body (statement labels are per function, so
   several methods of one file reusing `loop:` and `inner:` is legal); no `continue` or `fallthrough`. The two
   case-level `break`s end the switch and are kept in the dispatcher with their bodies (ruling 6), so `break` keeps its
   meaning. A case-level `break` moved into a method would not compile; there is none.
6. **Closures and captures.** The same closures capture the same names; a captured parameter is a captured immutable
   value exactly as a captured binding was. The closures that read a member are table D rows 1-3 (`applyEditMessage`:
   `transaction`; `applyUpdateChatListFilterOrder` and `applyUpdateChatListFilter`: `syncChatListFilters`, written),
   all non-escaping (`Postbox.swift:626`, `ChatListFiltering.swift:1256`), so implicit `self` there is allowed and
   reads the context synchronously, as in C1. `.DeleteMessages`' escaping callback calls
   `self.addMessageThreadStatsDifference` (C1's rewrite) and moves verbatim. No `[weak …]`/`[unowned …]` list exists
   (Swift 6.4 shape: none added).
7. **Exclusivity and iteration order.** The dispatcher holds no access to a member while it calls a method (it
   iterates a temporary array; `operation` is a local). The `inout` uses of members inside bodies
   (`into: &peerActivityTimestamps`, `into: &updatedWebpages`) move verbatim. Every container keeps its type and its
   sequence of writes: the bodies are the same statements in the same order.
8. **`-warnings-as-errors`.** Every non-`_` binding was read in its body (the base compiles), so every parameter is
   read; an unused parameter would not warn anyway. Nothing else is new. The module typecheck with the build's flags
   is clean (Verified).
9. **Logs, visibility, persistence, platforms.** Log strings are byte-identical (moved verbatim; 9
   `Logger.shared.log(` lines before and after). The extension and its 84 methods are internal; the three helpers go
   from `private` to internal (ruling 10); nothing is `public`. No persisted encoding is involved. The new files are
   under `Sources/**` (Bazel's `glob` in `submodules/TelegramCore/BUILD:8`, SwiftPM's `Sources` path), import no
   UIKit/Display and use no availability-gated API. `PostboxImportCheck` exempts `submodules/TelegramCore/`
   (`build-system/Make/PostboxImportCheck.py:38`), so the allow-lists are not edited.

## Edits

From the worktree root:

```
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_M1.py . --dry-run   # writes nothing
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/move_M1.py .
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . M1 --check   # 3 replacements apply cleanly
python3 docs/superpowers/plans/2026-10-16-state-sync-stage5/apply_task.py . M1 --prod
git add submodules/TelegramCore/Sources/State/Sync/StateReplay+*.swift
```

The script prints, on the tree after C1:

```
verified: 86 labels, 84 methods in 12 files, 2 kept in the dispatcher
  StateReplay+Messages.swift: 18 method(s), 455 significant body lines
  StateReplay+ChatList.swift: 6 method(s), 129 significant body lines
  StateReplay+ReadStates.swift: 8 method(s), 113 significant body lines
  StateReplay+Threads.swift: 5 method(s), 105 significant body lines
  StateReplay+StateAdvance.swift: 4 method(s), 19 significant body lines
  StateReplay+Settings.swift: 11 method(s), 96 significant body lines
  StateReplay+Peers.swift: 7 method(s), 59 significant body lines
  StateReplay+SecretChats.swift: 3 method(s), 7 significant body lines
  StateReplay+Typing.swift: 3 method(s), 47 significant body lines
  StateReplay+Calls.swift: 7 method(s), 75 significant body lines
  StateReplay+Stories.swift: 4 method(s), 136 significant body lines
  StateReplay+Payments.swift: 8 method(s), 13 significant body lines
  kept in the dispatcher: UpdateAttachMenuBots, UpdateWalletTonConnectEvent
  helpers tasks-M.json makes internal, read by: reactionGeneratedEvent (applyEditMessage); upsertEphemeralReplacement (applyUpsertEphemeralReplacement); deleteEphemeralMessages (applyDeleteEphemeralMessages)
  control transfers: 2 case-level break (dispatcher-only body), 8 break -> an inner switch, 2 break -> an inner loop, 2 break inner, 4 break loop, 47 return inside a closure
OK: wrote submodules/TelegramCore/Sources/State/Sync/StateReplay.swift and 12 new files (StateReplay+Messages.swift, …, StateReplay+Payments.swift)
```

(`--dry-run` prints the same and ends `dry run: nothing written`.) Before writing anything, the script checks:
- C1 ran: `final class ReplayContext {` once at depth 0, holding exactly C1's 61 stored properties in order and its
  four methods, no `private` member; `func applyContentOperations() {` once, directly under C1's two doc lines; its
  only statement the loop, which starts with the wallet line and `switch operation {` and holds nothing after the
  switch; the file starts with the import block; no family file and no `extension ReplayContext` exists (this also
  refuses a second run);
- the 86 labels (lines at depth 4 starting with `case `, all at 16 spaces) equal section 3's, in order, with no
  `default`; the enum has 86 cases and the switch covers each once;
- the partition: 84 methods in the 12 families with section 3's counts (18/6/8/5/4/11/7/3/3/7/4/8), 2 dispatcher-only,
  the families' order of first appearance equal to the file list;
- per row: the binding count equals the enum's, and the derived signature and call equal section 3's;
- per body: not empty, no leading or trailing blank line, whitespace-only lines already `''`, smallest indentation
  exactly 20 (spaces), braces balance, no `#if`, no multi-line string literal; the control transfers above, exactly;
  a dispatcher-only body is comment lines and one `break`; `operation` read only where the label binds it; the
  file-scope private names read are exactly the three of the JSON, and no other file declares a top-level function of
  those names; the closure-read set (design 5.4's classifier, members = the 61 stored properties and the 4 methods)
  is table D rows 1-3 for their three methods and empty for the other 81; no generated name occurs as a bare
  identifier in the class's text or collides with a member;
- on the output: the old `StateReplay.swift` is rebuilt line for line from the new files (each call replaced by its
  method's body re-indented +12, the doc put back); the labels are unchanged and in order, each dispatcher body is
  exactly its call (or its kept body); each method's framed block (header, body, closing brace) occurs once in all
  the files, in its family's file; each method is declared once and called once; the closure-read set is recomputed on
  the family files; the multiset of non-blank stripped lines equals the old file's minus C1's two doc lines, once the
  generated lines (imports, family docs, extension lines, headers, closing braces, calls, the new doc) are taken out;
  every file's braces balance; the text outside the doc and the switch is unchanged; the texts later tasks anchor on
  occur once (B1: the doc + header + loop header block, `                case let .UpdateState(innerState):`,
  `(see optimizedOperations)`, and in `+StateAdvance.swift` `extension ReplayContext {\n    func applyUpdateState(`
  directly after design 1.5's two `///` lines); M1 writes no tab and no whitespace-only line but `''` and the
  separator.

## Tests

None added: a verbatim move (design 2: 0). The harness is the equivalence check: every test that replays anything
goes through the dispatcher. Cases reached (design 6): `.AddMessages` (most tests), `.DeleteMessages`
(`ChatListRecentDeletionTests`, `ChannelSyncCharacterizationTests.testDeleteForChannelWithoutStatePollsChannelDifference`,
`FinalStateReplayerTests.testAnAppliedReplayRecordsWhatItDeleted`), `.MergeApiUsers`/`.MergeApiChats` (any batch with
users or chats), the four state cases (every pts/qts/seq/channel assertion), `.UpdatePinnedItemIds`
(`PushCharacterizationTests.testDialogPinnedFolderIsSkippedAndTheRestOfTheBatchApplies`,
`…testPinnedDialogsOrderWithAFolderReordersTheChats`), `.UpdatePinnedTopicOrder`
(`PinnedForumTopicsPeerTests.testPinnedForumTopicsOrderForAnUnstoredChannelIsReplayedWithoutAPoll`, asserted),
`.AddPeerInputActivity` (`PushCharacterizationTests`, `SeqContainerEdgeTests`), `.MergePeerPresences`
(`PushOrderingPinTests.testOwnPresenceOnlyBatchStillQueuesProcessEvents`,
`…testAnotherUsersPresenceOnlyBatchQueuesNoProcessEvents`), `.AddSecretMessages`
(`PushOrderingPinTests.testOutOfOrderQtsUpdatesInOneBatchAreAppliedInQtsOrder`,
`…testAppliedQtsIsAcknowledgedWithOneReceivedQueue`,
`DifferenceCharacterizationTests.testDifferenceTooLongFollowUpFetchesTheGapsEncryptedMessage`), `.UpdateStory`
(`StoryUpdateEventTests`), `.ResetReadState` (the channel resets), `.EditMessage`
(`ChannelPollSiteTests.testEditForChannelWithoutStatePollsChannelDifference`, stored text asserted). The other cases
are harness-dark (design 6 lists them); the reviewers read their bodies against the dispatcher, which the script's
rebuild check makes mechanical. A reviewer who wants the exact set reached can add, in a scratch edit, one
`Logger.shared.log("State", "replay-case <method>")` before each dispatcher call, run the suite with
`STATE_SYNC_LOG=1`, grep the log and revert.

## Expected count

TelegramCoreTests **539** (unchanged from C1), 0 failures.

## Equivalence checks

Run from the worktree root after the task (both halves). "Before" is the tree after C1: every grep below was run on a
scratch git repository of the composition `061f30d1d8` + V1 + P1 + C1 and shown to detect what it claims, then rerun
after M1. The 12 new files are untracked until `git add`, so the greps pass `--untracked`. `$R` is
`submodules/TelegramCore/Sources/State/Sync/StateReplay.swift`, `$F` is
`'submodules/TelegramCore/Sources/State/Sync/StateReplay+*.swift'` (quoted, a git pathspec), and
`sum` is `awk -F: '{ s += $NF } END { print s+0 }'`.

1. **Calls.** `git grep --untracked -cP '^ {20}self\.apply[A-Z]\w*\(.*\)$' -- $R` — before: none (exit 1); after: 84.
   `git grep -cP '^ {20}self\.apply\w+\(.*\boperation\b' -- $R` — before: none; after: 1
   (`self.applyUpdateInstalledStickerPacks(operation)`, the label's own binding).
2. **Methods.** `git grep --untracked -cP '^    func apply[A-Z]\w*\(' -- "$F"` — before: none (exit 1); after:
   Calls 7, ChatList 6, Messages 18, Payments 8, Peers 7, ReadStates 8, SecretChats 3, Settings 11, StateAdvance 4,
   Stories 4, Threads 5, Typing 3 (84). `git grep --untracked -c '^extension ReplayContext {$' -- submodules/TelegramCore/Sources | sum`
   — before: 0; after: 12.
3. **Labels unchanged, in order.**
   `sed -n '/^        for operation in optimizedOperations(finalState.state.operations) {$/,/^        }$/p' $R | grep -E '^                case .*:$' | sed 's/^ *//' | md5`
   — before and after: 86 lines, `b4c4d5d7aea2ca77d0a6c39dae3a36df` (the digest C1's check 5 gives). Before M1 the
   range is the loop with its bodies; after, the dispatcher.
4. **Visibility.** `git grep -c '^private func' -- $R` — before: 4; after: 1 (`optimizedOperations`, which B1
   deletes). `git grep -cP '^(private )?func (reactionGeneratedEvent|upsertEphemeralReplacement|deleteEphemeralMessages)\(' -- $R`
   — 3 before and after. `git grep --untracked -cP '(?<![\w.])(public|open)\s' -- $R "$F" | sum` — 0 before and after.
5. **`@escaping`.** `git grep --untracked -c '@escaping' -- $R "$F"` — before: none (exit 1); after:
   `StateReplay+Peers.swift:2`.
6. **Hops, logs and transfers, unchanged in sum.**
   `git grep --untracked -cP '\.start\(\)|\.transaction \{|removeCachedResources' -- $R "$F" | sum` — 8 before and
   after; `git grep --untracked -c 'Logger.shared.log(' -- $R "$F" | sum` — 9 and 9;
   `git grep --untracked -cP '(?<![\w.])break(?!\w)' -- $R "$F" | sum` — 25 and 25;
   `git grep --untracked -cP '(?<![\w.])return(?!\w)' -- $R "$F" | sum` — 85 and 85;
   `git grep --untracked -cP '(?<![\w.])(continue|fallthrough)(?!\w)' -- $R "$F" | sum` — 3 and 3 (all outside the
   switch); `git grep --untracked -cP '\[(weak|unowned) ' -- $R "$F" | sum` — 0 and 0.
7. **The `StoreMessage(` sites (S1's table).** `git grep --untracked -c 'StoreMessage(' -- $R "$F"` — before:
   `StateReplay.swift:8`; after: `StateReplay.swift:2` (the two helpers), `StateReplay+Messages.swift:5`,
   `StateReplay+Threads.swift:1`.
8. **Moved text identical.**
   `diff <(git show HEAD:$R | sed 's/^ *//' | grep -v '^$' | sort) <(cat $R submodules/TelegramCore/Sources/State/Sync/StateReplay+*.swift | sed 's/^ *//' | grep -v '^$' | sort)`
   — removes exactly 5 lines (C1's two doc lines and the three `private func` lines) and adds exactly 374: the 3 new
   doc lines, 84 calls, 72 import lines, 20 family `///` lines, 12 `extension ReplayContext {`, 84 method headers,
   96 `}` (84 methods, 12 extensions) and the 3 helper declarations without `private`.
9. **The texts B1 anchors on.** `git grep -c '^                case let \.UpdateState(innerState):$' -- $R` and
   `git grep -cF '(see optimizedOperations)' -- $R` — 1 and 1, before and after;
   `grep -n -B3 -A1 '^    func applyContentOperations() {$' $R` shows design 1.5's three doc lines, the header and
   `        for operation in optimizedOperations(finalState.state.operations) {`;
   `sed -n '8,11p' submodules/TelegramCore/Sources/State/Sync/StateReplay+StateAdvance.swift` prints design 1.5's four
   head lines. (Measured on the scratch composition: B1's 7 JSON replacements, then `move_F1.py` and S1's 8 JSON
   replacements, all apply on M1's output and every file parses.)
10. `git diff --color-moved=dimmed-zebra --color-moved-ws=allow-indentation-change HEAD` (after `git add`) shows every
    body as moved; the new lines in `StateReplay.swift` are the 84 calls and the 3 doc lines.
11. Read the 84 calls against their labels (same bindings, same order, `_` dropped), and the two `@escaping`
    parameters in `StateReplay+Peers.swift`.

## Design deviations

1. **The Messages `///` line wraps to three lines, not two.** Design section 3 says "(wrap at 120 as two `///`
   lines)", but its text is 244 characters and two lines of at most 120 columns hold at most 233 after the `/// `
   prefixes, so two lines are impossible. Minimal fix: the same words, wrapped greedily at 120 columns, which takes
   three lines (`… what hangs` / `off a message: … drafts and` / `delivery reports.`).
2. **Five other family `///` lines wrap to two lines.** Design section 3 gives ReadStates, Threads, Settings,
   SecretChats and Payments each as one `///` line and mentions wrapping only for Messages; as one line they are 132,
   129, 180, 126 and 123 columns. Minimal fix: each wraps by the same rule (greedy, at a word boundary, at most 120
   columns) into two lines; the words are unchanged. The rule reproduces design 1.5's exact two StateAdvance lines,
   which the script also checks against 1.5's text. The architect ratifies both wraps or names another rule.

Not a deviation, recorded for the reviewers: the two `@escaping` parameters are not needed by today's bodies (a
typecheck without them is clean, point 3); they are kept as the design fixes them.

## Commit message

```
TelegramCore: one method per replayed operation, in StateReplay+<Family>.swift

Each case body of ReplayContext.applyContentOperations() moves verbatim into its own method,
apply<Case>, in one of twelve extension ReplayContext files (Messages, ChatList, ReadStates,
Threads, StateAdvance, Settings, Peers, SecretChats, Typing, Calls, Stories, Payments). The
switch keeps all 86 labels in their order; each of the 84 moved cases now calls its method with
the label's bindings, typed as the operation enum declares them. UpdateAttachMenuBots and
UpdateWalletTonConnectEvent have no replay effect and keep their bodies in the dispatcher.

reactionGeneratedEvent, upsertEphemeralReplacement and deleteEphemeralMessages lose their private,
because their callers now live in StateReplay+Messages.swift. No statement changes and none moves
relative to another: each operation's body runs as one synchronous call in its old place.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
```

## Verified (drafting, 2026-10-16)

On a scratch composition (`git archive 061f30d1d8` of TelegramCore and the two Postbox allow-lists, then V1 from
`tasks-VB.json`, `move_P1.py` + P1's JSON and `move_C1.py`, by Area C's `compose.sh`), then M1 exactly as "Edits"
says (`scratchpad/s5/m/compose_m1.sh`); no Bazel build or test run:
- `--dry-run` and the real run print the lines above; a second run of the script and of the JSON both refuse;
- `xcrun swiftc -parse` passes on `StateReplay.swift`, the 12 family files, `StateReplayPrepass.swift` and
  `StateReplayVerification.swift`;
- the module typecheck (`check/tc/typecheck.py`, the build's flags with `-warnings-as-errors`): 765 files (C1's 753 +
  12), exit 0, no diagnostic; `--sil`: exit 0; `--emit` then `--tests`: exit 0, with only the 6 pre-existing test
  warnings C1's run shows (these ran on a first composition; the final `m/composed`, recomposed after a comment-only
  change to the script, has byte-identical Sources, and the `@escaping` control copied from the first one differs
  from it only in those two tokens);
- negative controls: the tree after the script without the JSON fails with exactly three errors, the three helpers in
  `StateReplay+Messages.swift`; with `@escaping` removed the typecheck stays clean (point 3);
- mutation checks of the script (scratch `m/tools/negatives.py`, 16 cases): the tree before C1, a family file already
  present, another `extension ReplayContext`, C1's doc changed, a label changed, an enum type changed, a top-level
  `return`, a case-level `break` and a `continue` in a method body, a body reading `operation`, a body reading another
  file-private name, an extra closure reading a member, a generated name already in the class, a body line below
  indentation 20, another file declaring a helper's name, and a dispatcher-only body with a statement each stop it
  with a FAIL and nothing written;
- the greps above, measured before and after on a scratch git repository; the static test count is 539;
- downstream: B1's JSON (7 replacements), `move_F1.py` and S1's JSON (8 replacements) apply on M1's output, and every
  file parses.
