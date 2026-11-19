#!/usr/bin/env python3
"""Stage 5, task M1: one method per replayed operation, in StateReplay+<Family>.swift.

Usage: python3 move_M1.py <repo root> [--dry-run]

Runs on the tree after C1 (move_C1.py). It finds everything by structure and by exact text, never by line number,
in submodules/TelegramCore/Sources/State/Sync/StateReplay.swift:
  - `final class ReplayContext {` (once, at depth 0), and in it `func applyContentOperations() {` (once, at depth 1),
    directly under C1's two doc lines;
  - its body: the loop `for operation in optimizedOperations(finalState.state.operations) {` (depth 3 inside it), the
    `walletTonConnectEventBatch.append(...)` line and `switch operation {` (depth 4), and nothing after the switch;
  - the switch's labels: the lines at brace depth 4 of the file that start with `case `. A case body is the lines
    between two labels (the last ends at the switch's closing brace).
It reads `enum AccountStateMutationOperation` (Sources/Account/AccountIntermediateState.swift) for the associated
value types.

What it writes (design 1.5 and section 3):
  - StateReplay.swift: applyContentOperations' doc becomes design 1.5's three lines; each of the 84 method cases'
    body becomes one line, `self.apply<Case>(<bindings but _>)` at 20 spaces; the two dispatcher-only cases
    (.UpdateAttachMenuBots, .UpdateWalletTonConnectEvent) keep their bodies; every label stays, in order. Nothing
    else in the file changes.
  - 12 new files Sources/State/Sync/StateReplay+<Family>.swift: StateReplay.swift's import block, '', the family's
    `///` lines, `extension ReplayContext {`, the family's methods in switch order separated by one line of four
    spaces (design 1.5, as stage 3's family files), `}`. A method is `    func apply<Case>(<params>) {`, the case body
    re-indented by -12 (from 20 to 8; whitespace-only lines are written ''), `    }`.
The three `private` helpers the moved bodies call are made internal by tasks-M.json (run after this script).

Checks before anything is written: the structure above (C1 ran; no family file and no `extension ReplayContext`
exists yet); the 86 labels equal design section 3's, in order; the partition is exact (84 methods in 12 families with
the design's counts, 2 dispatcher-only); each method's signature and call, derived from the label's bindings and the
enum's types, equal section 3's; per body: no leading or trailing blank line, smallest indentation exactly 20, braces
balance, no `#if`, no multi-line string literal; control transfers: no `return` outside a closure, no `continue`/`fallthrough`, no
`break` that leaves a method body (the 18 `break`s are 2 case-level ones in the dispatcher-only bodies, 8 to inner
switches, 2 to inner loops, 2 `break inner`, 4 `break loop`; the 47 `return`s are all in closures); a dispatcher-only
body is comment lines and one `break`; the loop variable `operation` is read only by the body whose label binds that
name; the file-scope private names the moved bodies read are exactly the three tasks-M.json makes internal, and no
other file declares a top-level function of those names; the closure-read check (design 5.4) per body is table D rows
1-3 and nothing else; no generated method name occurs as a bare identifier anywhere in ReplayContext's text. Then on
the output: StateReplay.swift is rebuilt line for line from the new files (each call replaced by its method's body
re-indented +12, the doc put back); the labels are unchanged and in order; each body occurs once, contiguously, framed
by its method; each method is declared once and called once; the multiset of non-blank stripped lines is preserved
once the generated lines are accounted for; every file's braces balance; the texts later tasks anchor on (B1: the doc,
header and loop header, the `.UpdateState` label, `(see optimizedOperations)`, the +StateAdvance head) occur once.

Prints `verified: 86 labels, 84 methods in 12 files, 2 kept in the dispatcher`. A second run is refused (a family file
exists). Python 3 standard library only.
"""
import collections
import os
import re
import sys

TARGET = 'submodules/TelegramCore/Sources/State/Sync/StateReplay.swift'
ENUM_FILE = 'submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift'
SOURCES = 'submodules/TelegramCore/Sources'
FAMILY_DIR = 'submodules/TelegramCore/Sources/State/Sync'
ENUM_LINE = 'enum AccountStateMutationOperation {'
CLASS_LINE = 'final class ReplayContext {'
IMPORTS = [
    'import Foundation',
    'import Postbox',
    'import SwiftSignalKit',
    'internal import TelegramApi',
    'import MtProtoKit',
    'import EncryptionProvider',
]
OLD_APPLY_DOC = [
    "    /// Applies the final state's operations in the order `optimizedOperations` batches them. The switch is the",
    '    /// operation loop of `replayFinalState`, case for case.',
]
NEW_APPLY_DOC = [
    "    /// Applies the final state's operations in the order `optimizedOperations` batches them: each case calls its",
    '    /// method in `StateReplay+<Family>.swift`, and the cases keep the order of the switch they come from. The two',
    '    /// operations with no replay effect stay here.',
]
APPLY_LINE = '    func applyContentOperations() {'
LOOP_LINE = '        for operation in optimizedOperations(finalState.state.operations) {'
WALLET_LINE = '            walletTonConnectEventBatch.append(contentsOf: walletTonConnectEvents(operation: operation))'
SWITCH_LINE = '            switch operation {'
LABEL_INDENT = 16
BODY_INDENT = 20
METHOD_BODY_INDENT = 8
SHIFT = BODY_INDENT - METHOD_BODY_INDENT
CALL_INDENT = 20
SEPARATOR = '    '
EXTENSION_LINE = 'extension ReplayContext {'
LOOP_VARIABLE = 'operation'
DOC_WIDTH = 120

# C1's stored properties (design tables A, B, C), in the class's order, and its methods.
MEMBERS = [
    'accountManager', 'postbox', 'accountPeerId', 'mediaBox', 'encryptionProvider', 'transaction', 'finalState',
    'removePossiblyDeliveredMessagesUniqueIds', 'policy',
    'peerActivityTimestamps', 'holesFromPreviousStateMessageIds', 'readInboxCloudMessageIds',
    'addedConferenceInvitationMessagesIds', 'wasScheduledMessageIds', 'addedIncomingMessageIds', 'mappedWalletMessageIds',
    'peerIdsWithAddedSecretMessages', 'updatedTypingActivities', 'updatedIncomingThreadReadStates',
    'updatedOutgoingThreadReadStates', 'updatedSecretChatTypingActivities', 'updatedWebpages', 'updatedCalls',
    'addedCallSignalingData', 'updatedGroupCallParticipants', 'groupCallMessageUpdates', 'storyUpdates',
    'stickerPackOperations', 'recentlyUsedStickers', 'slowModeLastMessageTimeouts', 'recentlyUsedGifs', 'syncRecentGifs',
    'langPackDifferences', 'pollLangPacks', 'updatedThemes', 'updatedWallpapers', 'delayNotificatonsUntil',
    'syncChatListFilters', 'deletedMessageIds', 'updateConfig', 'updatedStarsBalance', 'updatedTonBalance',
    'walletTransferApiUpdates', 'walletTonConnectEventBatch', 'updatedWalletState', 'updatedStarsRevenueStatus',
    'updatedStarsReactionsDefaultPrivacy', 'reportMessageDelivery', 'updatedStarGiftAuctionState',
    'updatedStarGiftAuctionMyState', 'updatedEmojiGameInfo', 'recentlyUsedGuestChatBots', 'webBrowserSettingsUpdates',
    'liveTypingDraftUpdates', 'addedReactionEvents', 'invalidateGroupStats', 'topUpperHistoryBlockMessages',
    'messageThreadStatsDifferences', 'isPremiumUpdated', 'addedSecretMessageIds', 'addedSecretMessageAuthorIds',
]
CLASS_METHODS = ['addMessageThreadStatsDifference', 'applyContentOperations', 'finalize', 'buildResult']

# The file-scope `private` helpers of StateReplay.swift that moved bodies call; tasks-M.json drops their `private`.
UNPRIVATED = ['reactionGeneratedEvent', 'upsertEphemeralReplacement', 'deleteEphemeralMessages']

# Design section 3's family files, in order of first appearance, with their `///` text. The lines are the text
# wrapped greedily at a word boundary to at most 120 columns (checked); for StateAdvance that is design 1.5's two
# lines exactly.
FAMILIES = [
    ('Messages',
     'Messages: added (to a history, scheduled, quick replies), edited and deleted, and ephemeral replacements; what hangs off a message: polls, media and web pages, pins, views, reactions, transcriptions, extended media; drafts and delivery reports.',
     ['/// Messages: added (to a history, scheduled, quick replies), edited and deleted, and ephemeral replacements; what hangs',
      '/// off a message: polls, media and web pages, pins, views, reactions, transcriptions, extended media; drafts and',
      '/// delivery reports.']),
    ('ChatList',
     'The chat list: chat inclusion, pinned chats and pinned saved chats, chat folders.',
     ['/// The chat list: chat inclusion, pinned chats and pinned saved chats, chat folders.']),
    ('ReadStates',
     'Read states: inbox and outbox maxima, read-state resets, unread marks, unseen-tag summaries, read message contents and the feed.',
     ['/// Read states: inbox and outbox maxima, read-state resets, unread marks, unseen-tag summaries, read message contents',
      '/// and the feed.']),
    ('Threads',
     "Message threads: thread read states, pinned forum topics, reset forum topics and a monoforum thread's paid-message exception.",
     ["/// Message threads: thread read states, pinned forum topics, reset forum topics and a monoforum thread's paid-message",
      '/// exception.']),
    ('StateAdvance',
     "The account and channel state operations: the account state (pts, qts, date, seq) and each channel's pts, invalidated pts and synchronized-until message id. They run after every content operation of a final state.",
     ["/// The account and channel state operations: the account state (pts, qts, date, seq) and each channel's pts,",
      '/// invalidated pts and synchronized-until message id. They run after every content operation of a final state.']),
    ('Settings',
     'Account settings: notification settings, installed sticker packs and saved GIFs, language packs, themes, the app config, authorizations, bot connections and the in-app browser.',
     ['/// Account settings: notification settings, installed sticker packs and saved GIFs, language packs, themes, the app',
      '/// config, authorizations, bot connections and the in-app browser.']),
    ('Peers',
     'Peers and their cached data: merged chats and users, peer updates, presences, auto-delete timers and wallpapers.',
     ['/// Peers and their cached data: merged chats and users, peer updates, presences, auto-delete timers and wallpapers.']),
    ('SecretChats',
     'Secret chats: the chat itself, its incoming encrypted messages (queued here, decrypted by `finalize`) and its read outbox.',
     ['/// Secret chats: the chat itself, its incoming encrypted messages (queued here, decrypted by `finalize`) and its read',
      '/// outbox.']),
    ('Typing',
     'Typing activity and live typing drafts.',
     ['/// Typing activity and live typing drafts.']),
    ('Calls',
     'Calls and group calls.',
     ['/// Calls and group calls.']),
    ('Stories',
     'Stories.',
     ['/// Stories.']),
    ('Payments',
     'Stars and TON balances, the wallet, stars revenue, the paid-reaction default privacy, gift auctions and the emoji game.',
     ['/// Stars and TON balances, the wallet, stars revenue, the paid-reaction default privacy, gift auctions and the emoji',
      '/// game.']),
]
FAMILY_COUNTS = {'Messages': 18, 'ChatList': 6, 'ReadStates': 8, 'Threads': 5, 'StateAdvance': 4, 'Settings': 11,
                 'Peers': 7, 'SecretChats': 3, 'Typing': 3, 'Calls': 7, 'Stories': 4, 'Payments': 8}
DISPATCHER_ONLY = 2
# Design 1.5: +StateAdvance.swift after the import block and ''.
STATE_ADVANCE_HEAD = [
    "/// The account and channel state operations: the account state (pts, qts, date, seq) and each channel's pts,",
    '/// invalidated pts and synchronized-until message id. They run after every content operation of a final state.',
    'extension ReplayContext {',
    '    func applyUpdateState(_ innerState: AuthorizedAccountState.State) {',
]
# Table D rows 1-3: the content closures that read a member, by method (stripped opening line, member names).
EXPECTED_READS = {
    'applyEditMessage': [('transaction.updateMessage(id, update: { previousMessage in', ('transaction',))],
    'applyUpdateChatListFilterOrder': [('let _ = updateChatListFiltersState(transaction: transaction, { state in', ('syncChatListFilters',))],
    'applyUpdateChatListFilter': [('let _ = updateChatListFiltersState(transaction: transaction, { state in', ('syncChatListFilters',))],
}
# Design 7.1: every control transfer in the switch's bodies.
EXPECTED_TRANSFERS = collections.Counter({
    'case-level break (dispatcher-only body)': 2,
    'break -> an inner switch': 8,
    'break -> an inner loop': 2,
    'break inner': 2,
    'break loop': 4,
    'return inside a closure': 47,
})
# Texts the later tasks anchor on (design 1.6, B1's JSON), each once in its file after M1.
B1_ANCHORS_REPLAY = [
    '\n'.join(NEW_APPLY_DOC + [APPLY_LINE, LOOP_LINE]) + '\n',
    '                case let .UpdateState(innerState):\n',
    '(see optimizedOperations)',
]
B1_ANCHOR_STATE_ADVANCE = 'extension ReplayContext {\n    func applyUpdateState(_ innerState: AuthorizedAccountState.State) {\n'

# Design section 3, all 86 labels in switch order: (label as written, family or None, method signature, dispatcher call).
# None: the case stays in the dispatcher with its body (design ruling 6).
CASES = [
    ('case let .AddMessages(messages, location):', 'Messages', 'func applyAddMessages(_ messages: [StoreMessage], _ location: AddMessagesLocation)', 'self.applyAddMessages(messages, location)'),  # 1, base :581
    ('case let .AddScheduledMessages(messages):', 'Messages', 'func applyAddScheduledMessages(_ messages: [StoreMessage])', 'self.applyAddScheduledMessages(messages)'),  # 2, base :832
    ('case let .AddQuickReplyMessages(messages):', 'Messages', 'func applyAddQuickReplyMessages(_ messages: [StoreMessage])', 'self.applyAddQuickReplyMessages(messages)'),  # 3, base :842
    ('case let .UpsertEphemeralReplacement(anchorMessageId, message):', 'Messages', 'func applyUpsertEphemeralReplacement(_ anchorMessageId: MessageId, _ message: StoreMessage)', 'self.applyUpsertEphemeralReplacement(anchorMessageId, message)'),  # 4, base :852
    ('case let .DeleteEphemeralMessages(peerId, ids):', 'Messages', 'func applyDeleteEphemeralMessages(_ peerId: PeerId, _ ids: [Int32])', 'self.applyDeleteEphemeralMessages(peerId, ids)'),  # 5, base :854
    ('case let .DeleteMessagesWithGlobalIds(ids):', 'Messages', 'func applyDeleteMessagesWithGlobalIds(_ ids: [Int32])', 'self.applyDeleteMessagesWithGlobalIds(ids)'),  # 6, base :856
    ('case let .DeleteMessages(ids):', 'Messages', 'func applyDeleteMessages(_ ids: [MessageId])', 'self.applyDeleteMessages(ids)'),  # 7, base :865
    ('case let .UpdateMinAvailableMessage(id):', 'Messages', 'func applyUpdateMinAvailableMessage(_ id: MessageId)', 'self.applyUpdateMinAvailableMessage(id)'),  # 8, base :870
    ('case let .UpdatePeerChatInclusion(peerId, groupId, changedGroup):', 'ChatList', 'func applyUpdatePeerChatInclusion(_ peerId: PeerId, _ groupId: PeerGroupId, _ changedGroup: Bool)', 'self.applyUpdatePeerChatInclusion(peerId, groupId, changedGroup)'),  # 9, base :881
    ('case let .EditMessage(id, message):', 'Messages', 'func applyEditMessage(_ id: MessageId, _ message: StoreMessage)', 'self.applyEditMessage(id, message)'),  # 10, base :902
    ('case let .UpdateMessagePoll(pollId, apiPoll, results):', 'Messages', 'func applyUpdateMessagePoll(_ pollId: MediaId, _ apiPoll: Api.Poll?, _ results: Api.PollResults)', 'self.applyUpdateMessagePoll(pollId, apiPoll, results)'),  # 11, base :920
    ('case let .UpdateMedia(id, media):', 'Messages', 'func applyUpdateMedia(_ id: MediaId, _ media: Media?)', 'self.applyUpdateMedia(id, media)'),  # 12, base :967
    ('case let .ReadInbox(messageId):', 'ReadStates', 'func applyReadInbox(_ messageId: MessageId)', 'self.applyReadInbox(messageId)'),  # 13, base :970
    ('case let .ReadOutbox(messageId, timestamp):', 'ReadStates', 'func applyReadOutbox(_ messageId: MessageId, _ timestamp: Int32?)', 'self.applyReadOutbox(messageId, timestamp)'),  # 14, base :972
    ('case let .UpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage):', 'Threads', 'func applyUpdateReadThread(_ peerId: PeerId, _ threadId: Int64, _ readMaxId: Int32, _ isIncoming: Bool, _ mainChannelMessage: MessageId?)', 'self.applyUpdateReadThread(peerId, threadId, readMaxId, isIncoming, mainChannelMessage)'),  # 15, base :977
    ('case let .ResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread):', 'ReadStates', 'func applyResetReadState(_ peerId: PeerId, _ namespace: MessageId.Namespace, _ maxIncomingReadId: MessageId.Id, _ maxOutgoingReadId: MessageId.Id, _ maxKnownId: MessageId.Id, _ count: Int32, _ markedUnread: Bool?)', 'self.applyResetReadState(peerId, namespace, maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread)'),  # 16, base :1062
    ('case let .ResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts):', 'ReadStates', 'func applyResetIncomingReadState(_ groupId: PeerGroupId, _ peerId: PeerId, _ namespace: MessageId.Namespace, _ maxIncomingReadId: MessageId.Id, _ count: Int32, _ pts: Int32)', 'self.applyResetIncomingReadState(groupId, peerId, namespace, maxIncomingReadId, count, pts)'),  # 17, base :1101
    ('case let .UpdatePeerChatUnreadMark(peerId, threadId, namespace, value):', 'ReadStates', 'func applyUpdatePeerChatUnreadMark(_ peerId: PeerId, _ threadId: Int64?, _ namespace: MessageId.Namespace, _ value: Bool)', 'self.applyUpdatePeerChatUnreadMark(peerId, threadId, namespace, value)'),  # 18, base :1144
    ('case let .ResetMessageTagSummary(peerId, tag, namespace, count, range):', 'ReadStates', 'func applyResetMessageTagSummary(_ peerId: PeerId, _ tag: MessageTags, _ namespace: MessageId.Namespace, _ count: Int32, _ range: MessageHistoryTagNamespaceCountValidityRange)', 'self.applyResetMessageTagSummary(peerId, tag, namespace, count, range)'),  # 19, base :1155
    ('case let .UpdateState(innerState):', 'StateAdvance', 'func applyUpdateState(_ innerState: AuthorizedAccountState.State)', 'self.applyUpdateState(innerState)'),  # 20, base :1167
    ('case let .UpdateChannelState(peerId, pts):', 'StateAdvance', 'func applyUpdateChannelState(_ peerId: PeerId, _ pts: Int32)', 'self.applyUpdateChannelState(peerId, pts)'),  # 21, base :1175
    ('case let .UpdateChannelInvalidationPts(peerId, pts):', 'StateAdvance', 'func applyUpdateChannelInvalidationPts(_ peerId: PeerId, _ pts: Int32)', 'self.applyUpdateChannelInvalidationPts(peerId, pts)'),  # 22, base :1180
    ('case let .UpdateChannelSynchronizedUntilMessage(peerId, id):', 'StateAdvance', 'func applyUpdateChannelSynchronizedUntilMessage(_ peerId: PeerId, _ id: MessageId.Id)', 'self.applyUpdateChannelSynchronizedUntilMessage(peerId, id)'),  # 23, base :1185
    ('case let .UpdateNotificationSettings(subject, notificationSettings):', 'Settings', 'func applyUpdateNotificationSettings(_ subject: AccountStateNotificationSettingsSubject, _ notificationSettings: TelegramPeerNotificationSettings)', 'self.applyUpdateNotificationSettings(subject, notificationSettings)'),  # 24, base :1190
    ('case let .UpdateGlobalNotificationSettings(subject, notificationSettings):', 'Settings', 'func applyUpdateGlobalNotificationSettings(_ subject: AccountStateGlobalNotificationSettingsSubject, _ notificationSettings: MessageNotificationSettings)', 'self.applyUpdateGlobalNotificationSettings(subject, notificationSettings)'),  # 25, base :1209
    ('case let .MergeApiChats(chats):', 'Peers', 'func applyMergeApiChats(_ chats: [Api.Chat])', 'self.applyMergeApiChats(chats)'),  # 26, base :1248
    ('case let .MergeApiUsers(users):', 'Peers', 'func applyMergeApiUsers(_ users: [Api.User])', 'self.applyMergeApiUsers(users)'),  # 27, base :1251
    ('case let .UpdatePeer(id, f):', 'Peers', 'func applyUpdatePeer(_ id: PeerId, _ f: @escaping (Peer?) -> Peer?)', 'self.applyUpdatePeer(id, f)'),  # 28, base :1261
    ('case let .UpdateCachedPeerData(id, f):', 'Peers', 'func applyUpdateCachedPeerData(_ id: PeerId, _ f: @escaping (CachedPeerData?) -> CachedPeerData?)', 'self.applyUpdateCachedPeerData(id, f)'),  # 29, base :1273
    ('case let .UpdateMessagesPinned(messageIds, pinned):', 'Messages', 'func applyUpdateMessagesPinned(_ messageIds: [MessageId], _ pinned: Bool)', 'self.applyUpdateMessagesPinned(messageIds, pinned)'),  # 30, base :1277
    ('case let .MergePeerPresences(statuses, explicit):', 'Peers', 'func applyMergePeerPresences(_ statuses: [PeerId: UpdatedApiPresence], _ explicit: Bool)', 'self.applyMergePeerPresences(statuses, explicit)'),  # 31, base :1300
    ('case let .UpdateSecretChat(chat, _):', 'SecretChats', 'func applyUpdateSecretChat(_ chat: Api.EncryptedChat)', 'self.applyUpdateSecretChat(chat)'),  # 32, base :1321
    ('case let .AddSecretMessages(messages):', 'SecretChats', 'func applyAddSecretMessages(_ messages: [Api.EncryptedMessage])', 'self.applyAddSecretMessages(messages)'),  # 33, base :1323
    ('case let .ReadSecretOutbox(peerId, maxTimestamp, actionTimestamp):', 'SecretChats', 'func applyReadSecretOutbox(_ peerId: PeerId, _ maxTimestamp: Int32, _ actionTimestamp: Int32)', 'self.applyReadSecretOutbox(peerId, maxTimestamp, actionTimestamp)'),  # 34, base :1329
    ('case let .AddPeerInputActivity(chatPeerId, peerId, activity):', 'Typing', 'func applyAddPeerInputActivity(_ chatPeerId: PeerActivitySpace, _ peerId: PeerId?, _ activity: PeerInputActivity?)', 'self.applyAddPeerInputActivity(chatPeerId, peerId, activity)'),  # 35, base :1331
    ('case let .AddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content):', 'Typing', 'func applyAddPeerLiveTypingDraftUpdate(_ peerAndThreadId: PeerAndThreadId, _ id: Int64, _ timestamp: Int32, _ authorId: PeerId, _ canStop: Bool, _ keepOnStop: Bool, _ content: PeerLiveTypingDraftUpdateContent)', 'self.applyAddPeerLiveTypingDraftUpdate(peerAndThreadId, id, timestamp, authorId, canStop, keepOnStop, content)'),  # 36, base :1341
    ('case let .AddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp):', 'Typing', 'func applyAddPeerLiveTypingDraftStop(_ peerAndThreadId: PeerAndThreadId, _ randomId: Int64, _ timestamp: Int32)', 'self.applyAddPeerLiveTypingDraftStop(peerAndThreadId, randomId, timestamp)'),  # 37, base :1369
    ('case let .UpdatePinnedItemIds(groupId, pinnedOperation):', 'ChatList', 'func applyUpdatePinnedItemIds(_ groupId: PeerGroupId, _ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation)', 'self.applyUpdatePinnedItemIds(groupId, pinnedOperation)'),  # 38, base :1381
    ('case let .UpdatePinnedSavedItemIds(pinnedOperation):', 'ChatList', 'func applyUpdatePinnedSavedItemIds(_ pinnedOperation: AccountStateUpdatePinnedItemIdsOperation)', 'self.applyUpdatePinnedSavedItemIds(pinnedOperation)'),  # 39, base :1417
    ('case let .UpdatePinnedTopic(peerId, threadId, isPinned):', 'Threads', 'func applyUpdatePinnedTopic(_ peerId: PeerId, _ threadId: Int64, _ isPinned: Bool)', 'self.applyUpdatePinnedTopic(peerId, threadId, isPinned)'),  # 40, base :1455
    ('case let .UpdatePinnedTopicOrder(peerId, threadIds):', 'Threads', 'func applyUpdatePinnedTopicOrder(_ peerId: PeerId, _ threadIds: [Int64])', 'self.applyUpdatePinnedTopicOrder(peerId, threadIds)'),  # 41, base :1465
    ('case let .ReadMessageContents(peerIdAndMessageIds, date):', 'ReadStates', 'func applyReadMessageContents(_ peerIdAndMessageIds: (PeerId?, Int64?, [Int32]), _ date: Int32?)', 'self.applyReadMessageContents(peerIdAndMessageIds, date)'),  # 42, base :1467
    ('case let .UpdateMessageImpressionCount(id, count):', 'Messages', 'func applyUpdateMessageImpressionCount(_ id: MessageId, _ count: Int32)', 'self.applyUpdateMessageImpressionCount(id, count)'),  # 43, base :1479
    ('case let .UpdateInstalledStickerPacks(operation):', 'Settings', 'func applyUpdateInstalledStickerPacks(_ operation: AccountStateUpdateStickerPacksOperation)', 'self.applyUpdateInstalledStickerPacks(operation)'),  # 44, base :1494
    ('case .UpdateRecentGifs:', 'Settings', 'func applyUpdateRecentGifs()', 'self.applyUpdateRecentGifs()'),  # 45, base :1496
    ('case let .UpdateChatInputState(peerId, threadId, inputState):', 'Messages', 'func applyUpdateChatInputState(_ peerId: PeerId, _ threadId: Int64?, _ inputState: SynchronizeableChatInputState?)', 'self.applyUpdateChatInputState(peerId, threadId, inputState)'),  # 46, base :1498
    ('case let .UpdateCall(call):', 'Calls', 'func applyUpdateCall(_ call: Api.PhoneCall)', 'self.applyUpdateCall(call)'),  # 47, base :1500
    ('case let .AddCallSignalingData(callId, data):', 'Calls', 'func applyAddCallSignalingData(_ callId: Int64, _ data: Data)', 'self.applyAddCallSignalingData(callId, data)'),  # 48, base :1502
    ('case let .UpdateGroupCallParticipants(callId, _, participants, version):', 'Calls', 'func applyUpdateGroupCallParticipants(_ callId: Int64, _ participants: [Api.GroupCallParticipant], _ version: Int32)', 'self.applyUpdateGroupCallParticipants(callId, participants, version)'),  # 49, base :1504
    ('case let .UpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars):', 'Calls', 'func applyUpdateGroupCallMessage(_ callId: Int64, _ authorId: PeerId, _ isFromAdmin: Bool, _ messageId: Int32, _ text: Api.TextWithEntities, _ date: Int32, _ paidMessageStars: Int64?)', 'self.applyUpdateGroupCallMessage(callId, authorId, isFromAdmin, messageId, text, date, paidMessageStars)'),  # 50, base :1509
    ('case let .UpdateGroupCallOpaqueMessage(callId, authorId, data):', 'Calls', 'func applyUpdateGroupCallOpaqueMessage(_ callId: Int64, _ authorId: PeerId, _ data: Data)', 'self.applyUpdateGroupCallOpaqueMessage(callId, authorId, data)'),  # 51, base :1515
    ('case let .UpdateGroupCall(peerId, call):', 'Calls', 'func applyUpdateGroupCall(_ peerId: PeerId?, _ call: Api.GroupCall)', 'self.applyUpdateGroupCall(peerId, call)'),  # 52, base :1517
    ('case let .UpdateGroupCallChainBlocks(id, _, subChainId, blocks, nextOffset):', 'Calls', 'func applyUpdateGroupCallChainBlocks(_ id: Int64, _ subChainId: Int32, _ blocks: [Data], _ nextOffset: Int32)', 'self.applyUpdateGroupCallChainBlocks(id, subChainId, blocks, nextOffset)'),  # 53, base :1579
    ('case let .UpdateAutoremoveTimeout(peer, autoremoveValue):', 'Peers', 'func applyUpdateAutoremoveTimeout(_ peer: Api.Peer, _ autoremoveValue: CachedPeerAutoremoveTimeout.Value?)', 'self.applyUpdateAutoremoveTimeout(peer, autoremoveValue)'),  # 54, base :1584
    ('case let .UpdateLangPack(langCode, difference):', 'Settings', 'func applyUpdateLangPack(_ langCode: String, _ difference: Api.LangPackDifference?)', 'self.applyUpdateLangPack(langCode, difference)'),  # 55, base :1600
    ('case let .UpdateTheme(theme):', 'Settings', 'func applyUpdateTheme(_ theme: TelegramTheme)', 'self.applyUpdateTheme(theme)'),  # 56, base :1609
    ('case let .UpdateWallpaper(peerId, wallpaper):', 'Peers', 'func applyUpdateWallpaper(_ peerId: PeerId, _ wallpaper: TelegramWallpaper?)', 'self.applyUpdateWallpaper(peerId, wallpaper)'),  # 57, base :1611
    ('case .SyncChatListFilters:', 'ChatList', 'func applySyncChatListFilters()', 'self.applySyncChatListFilters()'),  # 58, base :1613
    ('case let .UpdateChatListFilterOrder(order):', 'ChatList', 'func applyUpdateChatListFilterOrder(_ order: [Int32])', 'self.applyUpdateChatListFilterOrder(order)'),  # 59, base :1615
    ('case let .UpdateChatListFilter(id, filter):', 'ChatList', 'func applyUpdateChatListFilter(_ id: Int32, _ filter: Api.DialogFilter?)', 'self.applyUpdateChatListFilter(id, filter)'),  # 60, base :1636
    ('case let .UpdateMessageReactions(messageId, _, reactions, _):', 'Messages', 'func applyUpdateMessageReactions(_ messageId: MessageId, _ reactions: Api.MessageReactions)', 'self.applyUpdateMessageReactions(messageId, reactions)'),  # 61, base :1653
    ('case .UpdateAttachMenuBots:', None, None, None),  # 62, base :1685
    ('case let .UpdateAudioTranscription(messageId, id, isPending, text):', 'Messages', 'func applyUpdateAudioTranscription(_ messageId: MessageId, _ id: Int64, _ isPending: Bool, _ text: String)', 'self.applyUpdateAudioTranscription(messageId, id, isPending, text)'),  # 63, base :1688
    ('case .UpdateConfig:', 'Settings', 'func applyUpdateConfig()', 'self.applyUpdateConfig()'),  # 64, base :1725
    ('case let .UpdateExtendedMedia(messageId, apiExtendedMedia):', 'Messages', 'func applyUpdateExtendedMedia(_ messageId: MessageId, _ apiExtendedMedia: [Api.MessageExtendedMedia])', 'self.applyUpdateExtendedMedia(messageId, apiExtendedMedia)'),  # 65, base :1727
    ('case let .ResetForumTopic(topicId, data, _):', 'Threads', 'func applyResetForumTopic(_ topicId: PeerAndBoundThreadId, _ data: StoreMessageHistoryThreadData)', 'self.applyResetForumTopic(topicId, data)'),  # 66, base :1755
    ('case let .UpdateStory(peerId, story):', 'Stories', 'func applyUpdateStory(_ peerId: PeerId, _ story: Api.StoryItem)', 'self.applyUpdateStory(peerId, story)'),  # 67, base :1766
    ('case let .UpdateReadStories(peerId, maxId):', 'Stories', 'func applyUpdateReadStories(_ peerId: PeerId, _ maxId: Int32)', 'self.applyUpdateReadStories(peerId, maxId)'),  # 68, base :1825
    ('case let .UpdateStoryStealthMode(data):', 'Stories', 'func applyUpdateStoryStealthMode(_ data: Api.StoriesStealthMode)', 'self.applyUpdateStoryStealthMode(data)'),  # 69, base :1836
    ('case let .UpdateStorySentReaction(peerId, id, reaction):', 'Stories', 'func applyUpdateStorySentReaction(_ peerId: PeerId, _ id: Int32, _ reaction: Api.Reaction)', 'self.applyUpdateStorySentReaction(peerId, id, reaction)'),  # 70, base :1840
    ('case let .UpdateNewAuthorization(isUnconfirmed, hash, date, device, location):', 'Settings', 'func applyUpdateNewAuthorization(_ isUnconfirmed: Bool, _ hash: Int64, _ date: Int32, _ device: String, _ location: String)', 'self.applyUpdateNewAuthorization(isUnconfirmed, hash, date, device, location)'),  # 71, base :1916
    ('case let .UpdateNewBotConnection(confirmed, botId, date, device, location):', 'Settings', 'func applyUpdateNewBotConnection(_ confirmed: Bool, _ botId: PeerId, _ date: Int32?, _ device: String?, _ location: String?)', 'self.applyUpdateNewBotConnection(confirmed, botId, date, device, location)'),  # 72, base :1930
    ('case let .UpdateWebBrowserSettings(openExternalBrowser):', 'Settings', 'func applyUpdateWebBrowserSettings(_ openExternalBrowser: Bool)', 'self.applyUpdateWebBrowserSettings(openExternalBrowser)'),  # 73, base :1942
    ('case let .UpdateWebBrowserException(openExternalBrowser, delete, exception):', 'Settings', 'func applyUpdateWebBrowserException(_ openExternalBrowser: Bool?, _ delete: Bool, _ exception: AccountWebBrowserException)', 'self.applyUpdateWebBrowserException(openExternalBrowser, delete, exception)'),  # 74, base :1946
    ('case let .UpdateStarsBalance(peerId, currency, balance):', 'Payments', 'func applyUpdateStarsBalance(_ peerId: PeerId, _ currency: CurrencyAmount.Currency, _ balance: StarsAmount)', 'self.applyUpdateStarsBalance(peerId, currency, balance)'),  # 75, base :1950
    ('case let .UpdateWalletTransfer(update):', 'Payments', 'func applyUpdateWalletTransfer(_ update: Api.Update)', 'self.applyUpdateWalletTransfer(update)'),  # 76, base :1957
    ('case .UpdateWalletTonConnectEvent:', None, None, None),  # 77, base :1959
    ('case let .UpdateWalletState(state):', 'Payments', 'func applyUpdateWalletState(_ state: Api.WalletState)', 'self.applyUpdateWalletState(state)'),  # 78, base :1961
    ('case let .UpdateStarsRevenueStatus(peerId, status):', 'Payments', 'func applyUpdateStarsRevenueStatus(_ peerId: PeerId, _ status: StarsRevenueStats.Balances)', 'self.applyUpdateStarsRevenueStatus(peerId, status)'),  # 79, base :1963
    ('case let .UpdateStarsReactionsDefaultPrivacy(value):', 'Payments', 'func applyUpdateStarsReactionsDefaultPrivacy(_ value: TelegramPaidReactionPrivacy)', 'self.applyUpdateStarsReactionsDefaultPrivacy(value)'),  # 80, base :1965
    ('case let .ReportMessageDelivery(messageIds):', 'Messages', 'func applyReportMessageDelivery(_ messageIds: [MessageId])', 'self.applyReportMessageDelivery(messageIds)'),  # 81, base :1967
    ('case let .UpdateMonoForumNoPaidException(peerId, threadId, isFree):', 'Threads', 'func applyUpdateMonoForumNoPaidException(_ peerId: PeerId, _ threadId: Int64, _ isFree: Bool)', 'self.applyUpdateMonoForumNoPaidException(peerId, threadId, isFree)'),  # 82, base :1969
    ('case let .UpdateReadFeed(filterId, maxPosition):', 'ReadStates', 'func applyUpdateReadFeed(_ filterId: Int32, _ maxPosition: EngineFeedPosition)', 'self.applyUpdateReadFeed(filterId, maxPosition)'),  # 83, base :1977
    ('case let .UpdateStarGiftAuctionState(giftId, state):', 'Payments', 'func applyUpdateStarGiftAuctionState(_ giftId: Int64, _ state: GiftAuctionContext.State.AuctionState)', 'self.applyUpdateStarGiftAuctionState(giftId, state)'),  # 84, base :1979
    ('case let .UpdateStarGiftAuctionMyState(giftId, state):', 'Payments', 'func applyUpdateStarGiftAuctionMyState(_ giftId: Int64, _ state: GiftAuctionContext.State.MyState)', 'self.applyUpdateStarGiftAuctionMyState(giftId, state)'),  # 85, base :1981
    ('case let .UpdateEmojiGameInfo(info):', 'Payments', 'func applyUpdateEmojiGameInfo(_ info: EmojiGameInfo)', 'self.applyUpdateEmojiGameInfo(info)'),  # 86, base :1983
]


# ---------------------------------------------------------------------------------------------------------------
# Readers copied verbatim from move_C1.py (design 5.4: stage 3's brace classifier with the label and `)` fixes).

def fail(message):
    print('FAIL: ' + message)
    print('nothing written')
    sys.exit(1)


def code_only(text):
    """`text` with comments and string-literal contents (and interpolation delimiters) replaced by spaces,
    newlines kept, so braces, parentheses and identifiers can be scanned by position. Handles `//`, nested
    `/* */`, "..." with escapes and \\( ) interpolation (whose contents stay code), and #"..."# raw strings.
    Multi-line string literals are refused."""
    out = list(text)
    n = len(text)
    i = 0
    # Stack entries: ['code', paren_depth, is_interpolation] / ['string', hashes] / ['block', nesting].
    stack = [['code', 0, False]]

    def blank(a, b):
        for k in range(a, b):
            if out[k] != '\n':
                out[k] = ' '

    while i < n:
        top = stack[-1]
        c = text[i]
        if top[0] == 'code':
            if text.startswith('//', i):
                j = text.find('\n', i)
                j = n if j < 0 else j
                blank(i, j)
                i = j
                continue
            if text.startswith('/*', i):
                stack.append(['block', 1])
                blank(i, i + 2)
                i += 2
                continue
            if text.startswith('"""', i):
                fail('multi-line string literal at offset {}; not supported'.format(i))
            m = re.match(r'(#+)"', text[i:i + 12])
            if m:
                hashes = len(m.group(1))
                stack.append(['string', hashes])
                i += hashes + 1
                continue
            if c == '"':
                stack.append(['string', 0])
                i += 1
                continue
            if top[2]:
                if c == '(':
                    top[1] += 1
                elif c == ')':
                    if top[1] == 0:
                        blank(i, i + 1)
                        stack.pop()
                        i += 1
                        continue
                    top[1] -= 1
            i += 1
        elif top[0] == 'string':
            hashes = top[1]
            if c == '\\' and text[i + 1:i + 1 + hashes] == '#' * hashes:
                j = i + 1 + hashes
                if j < n and text[j] == '(':
                    blank(i, j + 1)
                    stack.append(['code', 0, True])
                    i = j + 1
                    continue
                blank(i, min(j + 1, n))
                i = j + 1
                continue
            if c == '"' and text[i + 1:i + 1 + hashes] == '#' * hashes:
                stack.pop()
                i += 1 + hashes
                continue
            if c == '\n':
                fail('unterminated string literal before offset {}'.format(i))
            blank(i, i + 1)
            i += 1
        else:
            if text.startswith('/*', i):
                top[1] += 1
                blank(i, i + 2)
                i += 2
                continue
            if text.startswith('*/', i):
                top[1] -= 1
                blank(i, i + 2)
                i += 2
                if top[1] == 0:
                    stack.pop()
                continue
            blank(i, i + 1)
            i += 1
    if len(stack) != 1:
        fail('unbalanced string/comment state at end of file')
    return ''.join(out)


def code_lines_of(lines):
    return code_only('\n'.join(lines) + '\n')[:-1].split('\n')


def depths(code_lines, what):
    before, after = [], []
    depth = 0
    for line in code_lines:
        before.append(depth)
        depth += line.count('{') - line.count('}')
        if depth < 0:
            fail('{}: brace depth below zero'.format(what))
        after.append(depth)
    if depth != 0:
        fail('{}: braces do not balance'.format(what))
    return before, after


def closing_line(start, depth_after, code_lines):
    """The line closing the block opened on `start`: the first later line whose depth after is one less than
    `start`'s. It must be a bare `}`."""
    target = depth_after[start] - 1
    for j in range(start + 1, len(code_lines)):
        if depth_after[j] == target:
            if code_lines[j].strip() != '}':
                fail('block opened at line {} closes on a line that is not a bare brace: line {}'.format(start + 1, j + 1))
            return j
    fail('no closing brace for line {}'.format(start + 1))


def identifier_re(name):
    return re.compile(r'(?<![\w.$])' + re.escape(name) + r'(?!\w)')


IDENTIFIER_RE = re.compile(r'(?<![\w.$])([A-Za-z_]\w*)(?!\w)')
VAR_RE = re.compile(r'^var\s+(\w+)')
LABEL_DECL_RE = re.compile(r'(?<![\w.$])(\w+):\s*(?:for|while|repeat|switch|do|if)\b')
TRANSFER_RE = re.compile(r'(?<![\w.$])(break|continue|fallthrough|return)(?!\w)(?:[ \t]+(\w+))?')
BLOCK_KEYWORDS = ('if', 'guard', 'else', 'for', 'while', 'repeat', 'switch', 'do', 'catch', 'defer')
DECLARATION_KEYWORDS = ('func', 'init', 'enum', 'struct', 'class', 'final', 'extension', 'protocol', 'deinit')
LABEL_PREFIX_RE = re.compile(r'^\w+:\s*(?=(for|while|repeat|switch|do|if)\b)')


def classify_braces(code_lines):
    """Design 5.4: stage 3's brace classifier with its two fixes (a statement label before a keyword is skipped; a
    `{` at parenthesis depth 0 on a line that starts with `)` takes the kind of the statement that opened the group it
    closes), plus 'decl' for the braces of declarations (func, init, types), which are not closures. Returns, per
    line, the stack of open kinds at its start and the (column, stack after) event of each brace."""
    stack = []
    paren = 0
    saved = []
    starts = []
    events = []
    group_word = None
    saved_group = []
    for line in code_lines:
        starts.append(list(stack))
        line_events = []
        for col, ch in enumerate(line):
            if ch in '([':
                if paren == 0:
                    pre = line.strip()
                    while pre.startswith('}'):
                        pre = pre[1:].strip()
                    pre = LABEL_PREFIX_RE.sub('', pre)
                    w = re.match(r'^(\w+)', pre)
                    group_word = w.group(1) if w else ''
                paren += 1
            elif ch in ')]':
                paren -= 1
            elif ch == '{':
                if paren > 0:
                    kind = 'closure'
                else:
                    prefix = line[:col].strip()
                    while prefix.startswith('}'):
                        prefix = prefix[1:].strip()
                    if prefix.startswith(')') and group_word is not None:
                        word = group_word
                    else:
                        prefix = LABEL_PREFIX_RE.sub('', prefix)
                        w = re.match(r'^(\w+)', prefix)
                        word = w.group(1) if w else ''
                    if word in ('for', 'while', 'repeat'):
                        kind = 'loop'
                    elif word == 'switch':
                        kind = 'switch'
                    elif word in BLOCK_KEYWORDS:
                        kind = 'block'
                    elif word in DECLARATION_KEYWORDS:
                        kind = 'decl'
                    else:
                        kind = 'closure'
                stack.append(kind)
                saved.append(paren)
                saved_group.append(group_word)
                paren = 0
                group_word = None
                line_events.append((col, list(stack)))
            elif ch == '}':
                if not stack:
                    fail('brace classification underflow')
                stack.pop()
                paren = saved.pop()
                group_word = saved_group.pop()
                line_events.append((col, list(stack)))
        events.append(line_events)
    return starts, events


def stack_at(starts, events, line_index, col):
    stack = starts[line_index]
    for event_col, event_stack in events[line_index]:
        if event_col < col:
            stack = event_stack
        else:
            break
    return stack


def closures_reading(code_lines, plain_lines, members):
    """(stripped opening line, sorted member names) for each closure whose braces hold a member name as a bare
    identifier; a nested closure's names count for it and for every enclosing closure."""
    starts, events = classify_braces(code_lines)
    found = []
    member_set = set(members)
    for li, line_events in enumerate(events):
        previous = starts[li]
        for col, stack in line_events:
            if len(stack) > len(previous) and stack[-1] == 'closure':
                depth = len(stack)
                end = None
                for lj in range(li, len(code_lines)):
                    for c2, s2 in events[lj]:
                        if lj == li and c2 <= col:
                            continue
                        if len(s2) < depth:
                            end = (lj, c2)
                            break
                    if end:
                        break
                if end is None:
                    fail('unclosed closure at moved line {}'.format(li + 1))
                names = set()
                for lk in range(li, end[0] + 1):
                    for m in IDENTIFIER_RE.finditer(code_lines[lk]):
                        if lk == li and m.start() <= col:
                            continue
                        if lk == end[0] and m.start() >= end[1]:
                            continue
                        if m.group(1) in member_set:
                            names.add(m.group(1))
                if names:
                    found.append((plain_lines[li].strip(), tuple(sorted(names))))
            previous = stack
    return found



def significant(lines):
    return [l.strip() for l in lines if l.strip() != '']


def blank_out(line):
    return '' if line.strip() == '' else line


def shifted(lines, by):
    return ['' if l.strip() == '' else ' ' * by + l for l in lines]


def contiguous_count(haystack, needle):
    return sum(1 for j in range(len(haystack) - len(needle) + 1) if haystack[j:j + len(needle)] == needle)




# ---------------------------------------------------------------------------------------------------------------
# M1's own readers.

TOP_DECL_RE = re.compile(r'^(private|fileprivate)\s+(?:final\s+)?(?:func|class|struct|enum|let|var|typealias|protocol)\s+(\w+)')
LABEL_RE_BINDING = re.compile(r'^case let \.(\w+)\((.*)\):$')
LABEL_RE_PLAIN = re.compile(r'^case \.(\w+):$')
DIRECTIVE_RE = re.compile(r'^#(if|elseif|else|endif)\b')


def read_lines(path):
    with open(path, encoding='utf-8') as f:
        text = f.read()
    if not text.endswith('\n'):
        fail('{} does not end with a newline'.format(path))
    return text, text[:-1].split('\n')


def wrap_doc(text):
    """`text` as `///` lines, wrapped greedily at a word boundary to at most DOC_WIDTH columns."""
    out = []
    current = None
    for word in text.split(' '):
        candidate = '/// ' + word if current is None else current + ' ' + word
        if current is not None and len(candidate) > DOC_WIDTH:
            out.append(current)
            current = '/// ' + word
        else:
            current = candidate
    out.append(current)
    return out


def split_top(text):
    """`text` split at the commas outside (), [] and <>; `->` is not a bracket."""
    parts, depth, current, i = [], 0, '', 0
    while i < len(text):
        if text.startswith('->', i):
            current += '->'
            i += 2
            continue
        ch = text[i]
        if ch in '([<':
            depth += 1
        elif ch in ')]>':
            depth -= 1
            if depth < 0:
                fail('unbalanced brackets in {!r}'.format(text))
        if ch == ',' and depth == 0:
            parts.append(current.strip())
            current = ''
        else:
            current += ch
        i += 1
    if depth != 0:
        fail('unbalanced brackets in {!r}'.format(text))
    if current.strip():
        parts.append(current.strip())
    return parts


def is_function_type(type_text):
    """A function type: an `->` outside every bracket."""
    depth = 0
    i = 0
    while i < len(type_text):
        if type_text.startswith('->', i):
            if depth == 0:
                return True
            i += 2
            continue
        if type_text[i] in '([<':
            depth += 1
        elif type_text[i] in ')]>':
            depth -= 1
        i += 1
    return False


def read_enum(root):
    path = os.path.join(root, ENUM_FILE)
    if not os.path.exists(path):
        fail('{} not found'.format(ENUM_FILE))
    text, lines = read_lines(path)
    code = code_only(text)[:-1].split('\n')
    before, after = depths(code, ENUM_FILE)
    starts = [k for k, l in enumerate(lines) if before[k] == 0 and l == ENUM_LINE]
    if len(starts) != 1:
        fail('expected one `{}` in {} (found {})'.format(ENUM_LINE, ENUM_FILE, len(starts)))
    end = closing_line(starts[0], after, code)
    cases = collections.OrderedDict()
    for k in range(starts[0] + 1, end):
        if lines[k].strip() == '':
            continue
        m = re.match(r'^    case (\w+)(?:\((.*)\))?$', lines[k])
        if not m:
            fail('cannot read the enum line {} of {}: {!r}'.format(k + 1, ENUM_FILE, lines[k]))
        if m.group(1) in cases:
            fail('the enum declares {} twice'.format(m.group(1)))
        values = []
        for element in (split_top(m.group(2)) if m.group(2) is not None else []):
            lm = re.match(r'^(\w+):\s+(.+)$', element)
            values.append((lm.group(1), lm.group(2)) if lm else (None, element))
        cases[m.group(1)] = values
    return cases


def parse_label(label):
    m = LABEL_RE_BINDING.match(label)
    if m:
        bindings = [b.strip() for b in m.group(2).split(',')]
        for b in bindings:
            if not re.match(r'^(\w+|_)$', b):
                fail('the label {!r} binds {!r}, which is not a name or `_`'.format(label, b))
        return m.group(1), bindings
    m = LABEL_RE_PLAIN.match(label)
    if m:
        return m.group(1), []
    fail('cannot read the label {!r}'.format(label))


def body_transfers(code_lines, dispatcher_only):
    """Every break/continue/fallthrough/return of one case body, classified (design 7.1)."""
    starts, events = classify_braces(code_lines)
    labels = set(LABEL_DECL_RE.findall('\n'.join(code_lines)))
    found = []
    for li, line in enumerate(code_lines):
        for m in TRANSFER_RE.finditer(line):
            keyword, label = m.group(1), m.group(2)
            stack = stack_at(starts, events, li, m.start())
            in_closure = 'closure' in stack
            inner = stack
            if in_closure:
                last = len(stack) - 1 - stack[::-1].index('closure')
                inner = stack[last + 1:]
            if keyword == 'return':
                found.append('return inside a closure' if in_closure else 'return outside a closure')
                continue
            if keyword == 'fallthrough':
                found.append('fallthrough')
                continue
            if label:
                if label not in labels:
                    found.append('{} {} (a label outside the body)'.format(keyword, label))
                else:
                    found.append('{} {}'.format(keyword, label))
                continue
            targets = [kind for kind in inner if kind == 'loop' or (keyword == 'break' and kind == 'switch')]
            if targets:
                found.append('{} -> an inner {}'.format(keyword, targets[-1]))
            elif in_closure:
                found.append('{} with no target in its closure'.format(keyword))
            elif keyword == 'break' and dispatcher_only:
                found.append('case-level break (dispatcher-only body)')
            else:
                found.append('{} leaving the body'.format(keyword))
    return found


def bare_names(code_lines):
    names = collections.Counter()
    for line in code_lines:
        for m in IDENTIFIER_RE.finditer(line):
            names[m.group(1)] += 1
    return names


def swift_files(root):
    base = os.path.join(root, SOURCES)
    for directory, _, files in os.walk(base):
        for name in sorted(files):
            if name.endswith('.swift'):
                yield os.path.join(directory, name)


# ---------------------------------------------------------------------------------------------------------------


def main():
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    root = sys.argv[1]
    dry_run = '--dry-run' in sys.argv[2:]
    path = os.path.join(root, TARGET)
    if not os.path.exists(path):
        fail('{} not found under {}'.format(TARGET, root))

    # Family files: none may exist yet (this also refuses a second run).
    family_paths = collections.OrderedDict()
    for family, _, _ in FAMILIES:
        rel = '{}/StateReplay+{}.swift'.format(FAMILY_DIR, family)
        if os.path.exists(os.path.join(root, rel)):
            fail('{} already exists (M1 already applied?)'.format(rel))
        family_paths[family] = rel
    for family, text, doc_lines in FAMILIES:
        if wrap_doc(text) != doc_lines:
            fail('the `///` lines of {} are not its text wrapped at {} columns'.format(family, DOC_WIDTH))
    if [l for _, _, d in FAMILIES for l in d if len(l) > DOC_WIDTH]:
        fail('a family `///` line is longer than {} columns'.format(DOC_WIDTH))
    if FAMILIES[[f[0] for f in FAMILIES].index('StateAdvance')][2] != STATE_ADVANCE_HEAD[:2]:
        fail('the StateAdvance `///` lines differ from design 1.5')

    text, lines = read_lines(path)
    code = code_only(text)[:-1].split('\n')
    before, after = depths(code, TARGET)
    if lines[:len(IMPORTS)] != IMPORTS or lines[len(IMPORTS)] != '':
        fail('{} does not start with the expected import block and a blank line'.format(TARGET))
    for p in swift_files(root):
        with open(p, encoding='utf-8') as f:
            if re.search(r'^\s*extension\s+ReplayContext\b', f.read(), re.M):
                fail('{} already extends ReplayContext'.format(os.path.relpath(p, root)))

    # The class (C1).
    class_starts = [k for k, l in enumerate(lines) if before[k] == 0 and l == CLASS_LINE]
    if len(class_starts) != 1:
        fail('expected one `{}` at depth 0 in {} (found {}; run C1 first)'.format(CLASS_LINE, TARGET, len(class_starts)))
    class_start = class_starts[0]
    class_end = closing_line(class_start, after, code)
    stored = [m.group(2) for k in range(class_start + 1, class_end)
              if before[k] == 1 and (m := re.match(r'^    (let|var) (\w+)\b', lines[k]))]
    if stored != MEMBERS:
        fail('ReplayContext\'s stored properties are not C1\'s 61 (found {})'.format(len(stored)))
    methods = [m.group(1) for k in range(class_start + 1, class_end)
               if before[k] == 1 and (m := re.match(r'^    func (\w+)\(', lines[k]))]
    if methods != CLASS_METHODS:
        fail('ReplayContext\'s methods are {} (expected C1\'s {})'.format(methods, CLASS_METHODS))
    if any(re.match(r'^(private|fileprivate)\b', lines[k].strip()) for k in range(class_start + 1, class_end)):
        fail('ReplayContext has a private member, which an extension in another file could not read')

    # applyContentOperations, its loop and its switch.
    applies = [k for k in range(class_start + 1, class_end) if before[k] == 1 and lines[k] == APPLY_LINE]
    if len(applies) != 1:
        fail('expected one `{}` in ReplayContext'.format(APPLY_LINE.strip()))
    apply_line = applies[0]
    doc_start = apply_line - len(OLD_APPLY_DOC)
    if lines[doc_start:apply_line] != OLD_APPLY_DOC or lines[doc_start - 1].strip().startswith('///'):
        if lines[apply_line - len(NEW_APPLY_DOC):apply_line] == NEW_APPLY_DOC:
            fail('applyContentOperations already has M1\'s doc (M1 already applied?)')
        fail('applyContentOperations\' doc is not C1\'s two lines')
    apply_end = closing_line(apply_line, after, code)
    inside = [k for k in range(apply_line + 1, apply_end) if lines[k].strip() != '']
    if len(inside) < 4 or lines[inside[0]] != LOOP_LINE or after[inside[0]] != 3:
        fail('applyContentOperations does not start with `{}`'.format(LOOP_LINE.strip()))
    loop_line = inside[0]
    loop_end = closing_line(loop_line, after, code)
    if loop_end != inside[-1]:
        fail('applyContentOperations holds something after its loop')
    if lines[inside[1]] != WALLET_LINE or lines[inside[2]] != SWITCH_LINE or after[inside[2]] != 4:
        fail('the loop does not start with the wallet events line and `switch operation {`')
    switch_line = inside[2]
    switch_end = closing_line(switch_line, after, code)
    if [k for k in range(switch_end + 1, loop_end) if lines[k].strip() != '']:
        fail('the loop holds something after its switch')
    label_lines = [k for k in range(switch_line + 1, switch_end) if before[k] == 4 and code[k].strip().startswith('case ')]
    if any(before[k] == 4 and code[k].strip().startswith('default') for k in range(switch_line + 1, switch_end)):
        fail('the switch has a `default`')
    if not label_lines or [k for k in range(switch_line + 1, label_lines[0]) if lines[k].strip() != '']:
        fail('the switch does not start with a label')
    for k in label_lines:
        if not lines[k].startswith(' ' * LABEL_INDENT + 'case ') or not lines[k].endswith(':'):
            fail('the label on line {} is not at {} spaces or does not end with a colon'.format(k + 1, LABEL_INDENT))
    labels = [lines[k].strip() for k in label_lines]
    if labels != [c[0] for c in CASES]:
        mismatch = next(i for i in range(min(len(labels), len(CASES))) if labels[i] != CASES[i][0]) if len(labels) == len(CASES) else None
        fail('the switch\'s {} labels are not design section 3\'s 86 (first difference at row {})'.format(len(labels), None if mismatch is None else mismatch + 1))

    # The partition and the signatures.
    enum = read_enum(root)
    if len(enum) != len(CASES):
        fail('the enum has {} cases (expected {})'.format(len(enum), len(CASES)))
    family_names = [f[0] for f in FAMILIES]
    counts = collections.Counter(c[1] for c in CASES if c[1] is not None)
    if dict(counts) != FAMILY_COUNTS or sum(1 for c in CASES if c[1] is None) != DISPATCHER_ONLY:
        fail('the partition is not the design\'s')
    first_appearance = []
    for c in CASES:
        if c[1] is not None and c[1] not in first_appearance:
            first_appearance.append(c[1])
    if first_appearance != family_names:
        fail('the families in order of first appearance are {} (expected {})'.format(first_appearance, family_names))
    bounds = label_lines + [switch_end]
    entries = []
    seen_cases = set()
    for i, k in enumerate(label_lines):
        label, family, signature, call = CASES[i]
        name, bindings = parse_label(label)
        if name not in enum:
            fail('{} is not a case of the enum'.format(name))
        if name in seen_cases:
            fail('{} has two labels'.format(name))
        seen_cases.add(name)
        values = enum[name]
        if bindings and len(bindings) != len(values):
            fail('{} binds {} values; the enum gives it {}'.format(name, len(bindings), len(values)))
        params, args = [], []
        for binding, (_, type_text) in zip(bindings, values):
            if binding == '_':
                continue
            params.append('_ {}: {}{}'.format(binding, '@escaping ' if is_function_type(type_text) else '', type_text))
            args.append(binding)
        method = 'apply' + name
        body = list(range(k + 1, bounds[i + 1]))
        body_lines = [lines[j] for j in body]
        entry = {'index': i, 'label': label, 'label_line': k, 'name': name, 'bindings': bindings, 'family': family,
                 'method': method, 'body': body_lines}
        if family is not None:
            derived_signature = 'func {}({})'.format(method, ', '.join(params))
            derived_call = 'self.{}({})'.format(method, ', '.join(args))
            if derived_signature != signature:
                fail('row {}: the derived signature {!r} is not section 3\'s {!r}'.format(i + 1, derived_signature, signature))
            if derived_call != call:
                fail('row {}: the derived call {!r} is not section 3\'s {!r}'.format(i + 1, derived_call, call))
            entry['signature'] = signature
            entry['call'] = call
        entries.append(entry)
    if seen_cases != set(enum):
        fail('the switch does not cover the enum: {}'.format(sorted(set(enum) - seen_cases)))

    # Per body.
    private_names = set()
    for k, l in enumerate(lines):
        if before[k] == 0:
            m = TOP_DECL_RE.match(l)
            if m:
                private_names.add(m.group(2))
    for name in UNPRIVATED:
        declared = [k for k, l in enumerate(lines) if before[k] == 0 and re.match(r'^(private\s+)?func ' + name + r'\(', l)]
        if len(declared) != 1:
            fail('{} is not declared once as a top-level function of {}'.format(name, TARGET))
        for p in swift_files(root):
            if os.path.normpath(p) == os.path.normpath(path):
                continue
            with open(p, encoding='utf-8') as f:
                if re.search(r'^(?:(?:public|internal|private|fileprivate)\s+)?func\s+' + name + r'\s*\(', f.read(), re.M):
                    fail('{} also declares a top-level `func {}`'.format(os.path.relpath(p, root), name))
    generated = [e['method'] for e in entries if e['family'] is not None]
    if len(set(generated)) != len(generated) or set(generated) & set(MEMBERS + CLASS_METHODS):
        fail('the generated method names are not unique, or collide with a member')
    class_code = code[class_start:class_end + 1]
    class_names = bare_names(class_code)
    clashes = [n for n in generated if class_names[n]]
    if clashes:
        fail('generated method names already occur in ReplayContext\'s text: {}'.format(clashes))
    transfers_found = collections.Counter()
    unprivated_readers = collections.defaultdict(list)
    reads_found = {}
    for e in entries:
        body_lines = e['body']
        what = 'row {} ({})'.format(e['index'] + 1, e['name'])
        if not body_lines or body_lines[0].strip() == '' or body_lines[-1].strip() == '':
            fail('{}: the body is empty or has a leading or trailing blank line'.format(what))
        if any(l.strip() == '' and l != '' for l in body_lines):
            fail('{}: a whitespace-only line is not empty (C1 writes them as \'\')'.format(what))
        indent = min(len(l) - len(l.lstrip(' ')) for l in body_lines if l.strip() != '')
        if indent != BODY_INDENT or any('\t' in l[:len(l) - len(l.lstrip())] for l in body_lines):
            fail('{}: the smallest indentation is {} (expected {}, spaces only)'.format(what, indent, BODY_INDENT))
        body_code = code_lines_of(body_lines)
        depth = 0
        for line in body_code:
            depth += line.count('{') - line.count('}')
            if depth < 0:
                fail('{}: braces close below the body'.format(what))
        if depth != 0:
            fail('{}: braces do not balance'.format(what))
        if any(DIRECTIVE_RE.match(c.strip()) for c in body_code):
            fail('{}: a compiler directive in the body'.format(what))
        found = body_transfers(body_code, e['family'] is None)
        transfers_found.update(found)
        names = bare_names(body_code)
        if names[LOOP_VARIABLE] and LOOP_VARIABLE not in e['bindings']:
            fail('{}: reads the loop variable `{}`, which its label does not bind'.format(what, LOOP_VARIABLE))
        if e['family'] is None:
            stripped = [l.strip() for l in body_lines if l.strip() != '']
            if stripped[-1] != 'break' or any(not s.startswith('//') for s in stripped[:-1]):
                fail('{}: a dispatcher-only body must be comment lines and one `break`'.format(what))
            continue
        bad_transfers = [t for t in found if t not in EXPECTED_TRANSFERS or t.startswith('case-level')]
        if bad_transfers:
            fail('{}: control transfers that leave or break the body: {}'.format(what, bad_transfers))
        for n in sorted(private_names):
            if names[n]:
                if n not in UNPRIVATED:
                    fail('{}: reads `{}`, private to {}'.format(what, n, TARGET))
        for n in UNPRIVATED:
            if names[n]:
                unprivated_readers[n].append(e['method'])
        reads_found[e['method']] = closures_reading(body_code, body_lines, MEMBERS + CLASS_METHODS)
    if transfers_found != EXPECTED_TRANSFERS:
        fail('the control transfers are {} (expected {})'.format(dict(transfers_found), dict(EXPECTED_TRANSFERS)))
    if sorted(unprivated_readers) != sorted(UNPRIVATED):
        fail('the moved bodies read {} of the helpers tasks-M.json makes internal (expected all of {})'.format(sorted(unprivated_readers), UNPRIVATED))
    for method, reads in reads_found.items():
        if collections.Counter(reads) != collections.Counter(EXPECTED_READS.get(method, [])):
            fail('{}: the closures reading members are {} (expected {})'.format(method, reads, EXPECTED_READS.get(method, [])))
    if sorted(m for m, r in reads_found.items() if r) != sorted(EXPECTED_READS):
        fail('the methods with closures reading members are not table D rows 1-3\'s')

    # Build the output.
    gen = list(NEW_APPLY_DOC)
    new_lines = lines[:doc_start] + NEW_APPLY_DOC + lines[apply_line:switch_line + 1]
    for e in entries:
        new_lines.append(lines[e['label_line']])
        if e['family'] is None:
            new_lines += e['body']
        else:
            call_line = ' ' * CALL_INDENT + e['call']
            gen.append(call_line)
            new_lines.append(call_line)
    new_lines += lines[switch_end:]
    files = collections.OrderedDict()
    framed = {}
    for family, _, doc_lines in FAMILIES:
        out = IMPORTS + [''] + doc_lines + [EXTENSION_LINE]
        gen += IMPORTS + doc_lines + [EXTENSION_LINE]
        members_of = [e for e in entries if e['family'] == family]
        for index, e in enumerate(members_of):
            if index > 0:
                out.append(SEPARATOR)
            header = '    {} {{'.format(e['signature'])
            moved = ['' if l.strip() == '' else l[SHIFT:] for l in e['body']]
            out.append(header)
            out += moved
            out.append('    }')
            gen += [header, '    }']
            framed[e['method']] = (family, [header] + moved + ['    }'])
        out.append('}')
        gen.append('}')
        files[family] = out

    # Checks on the output.
    new_text = '\n'.join(new_lines) + '\n'
    new_code = code_only(new_text)[:-1].split('\n')
    nb, na = depths(new_code, TARGET + ' (new)')
    file_codes = {}
    for family, out in files.items():
        fcode = code_lines_of(out)
        file_codes[family] = (fcode,) + depths(fcode, family_paths[family])
    # Rebuild the old file from the new ones.
    rebuilt = []
    k = 0
    calls = {' ' * CALL_INDENT + e['call']: e for e in entries if e['family'] is not None}
    while k < len(new_lines):
        if new_lines[k:k + len(NEW_APPLY_DOC)] == NEW_APPLY_DOC and new_lines[k + len(NEW_APPLY_DOC)] == APPLY_LINE:
            rebuilt += OLD_APPLY_DOC
            k += len(NEW_APPLY_DOC)
            continue
        line = new_lines[k]
        if line in calls:
            e = calls[line]
            out = files[e['family']]
            fcode, fb, fa = file_codes[e['family']]
            header = '    {} {{'.format(e['signature'])
            hits = [j for j, l in enumerate(out) if l == header and fb[j] == 1]
            if len(hits) != 1:
                fail('rebuild: {} is not declared once in its file'.format(e['method']))
            end = closing_line(hits[0], fa, fcode)
            rebuilt += ['' if l.strip() == '' else ' ' * SHIFT + l for l in out[hits[0] + 1:end]]
        else:
            rebuilt.append(line)
        k += 1
    if rebuilt != lines:
        diff_at = next((j for j in range(min(len(rebuilt), len(lines))) if rebuilt[j] != lines[j]), min(len(rebuilt), len(lines)))
        fail('rebuild: the old file is not recovered from the new ones (first difference at old line {})'.format(diff_at + 1))
    # The labels, and each dispatcher body.
    new_apply = [j for j, l in enumerate(new_lines) if l == APPLY_LINE and nb[j] == 1]
    new_switch = [j for j, l in enumerate(new_lines) if l == SWITCH_LINE and nb[j] == 3]
    if len(new_apply) != 1 or len(new_switch) != 1:
        fail('the new applyContentOperations or its switch is not found once')
    new_switch_end = closing_line(new_switch[0], na, new_code)
    new_label_lines = [j for j in range(new_switch[0] + 1, new_switch_end) if nb[j] == 4 and new_code[j].strip().startswith('case ')]
    if [new_lines[j].strip() for j in new_label_lines] != labels:
        fail('the dispatcher\'s labels changed')
    new_bounds = new_label_lines + [new_switch_end]
    for i, j in enumerate(new_label_lines):
        e = entries[i]
        body = new_lines[j + 1:new_bounds[i + 1]]
        expected = e['body'] if e['family'] is None else [' ' * CALL_INDENT + e['call']]
        if body != expected:
            fail('the dispatcher body of {} is not {}'.format(e['name'], 'its kept body' if e['family'] is None else 'its call'))
    # Each body once, contiguously, framed by its method (two bodies may be the same text: .AddScheduledMessages and
    # .AddQuickReplyMessages are); each method declared once and called once.
    all_files = [new_lines] + list(files.values())
    all_code = [new_code] + [file_codes[f][0] for f in files]
    for e in entries:
        if e['family'] is None:
            continue
        family, block = framed[e['method']]
        if contiguous_count(files[family], block) != 1 or sum(contiguous_count(f, block) for f in all_files) != 1:
            fail('the body of {} does not occur exactly once, framed by its method'.format(e['method']))
        rx = re.compile(r'(?<![\w$])' + re.escape(e['method']) + r'(?!\w)')
        declarations = sum(1 for fc in all_code for l in fc if re.match(r'^    func ' + re.escape(e['method']) + r'\(', l))
        occurrences = sum(len(rx.findall(l)) for fc in all_code for l in fc)
        call_hits = sum(1 for l in new_code if l.strip() == e['call'])
        if declarations != 1 or call_hits != 1 or occurrences != 2:
            fail('{} is not declared once and called once'.format(e['method']))
    # The closure reads, again on the output.
    for family, out in files.items():
        fcode, fb, fa = file_codes[family]
        for j, l in enumerate(out):
            if fb[j] == 1 and l.startswith('    func '):
                method = re.match(r'^    func (\w+)\(', l).group(1)
                end = closing_line(j, fa, fcode)
                reads = closures_reading(fcode[j + 1:end], out[j + 1:end], MEMBERS + CLASS_METHODS)
                if collections.Counter(reads) != collections.Counter(EXPECTED_READS.get(method, [])):
                    fail('output: the closures reading members in {} changed'.format(method))
    # The multiset of significant lines.
    old = collections.Counter(significant(lines))
    old.subtract(collections.Counter(significant(OLD_APPLY_DOC)))
    old = +old
    new = collections.Counter(significant(new_lines))
    for out in files.values():
        new.update(significant(out))
    new.subtract(collections.Counter(significant(gen)))
    if any(v < 0 for v in new.values()):
        fail('a generated line is missing from the output')
    new = +new
    if old != new:
        fail('the multiset of significant lines changed: missing {} extra {}'.format(list((old - new).items())[:5], list((new - old).items())[:5]))
    if new_lines[:doc_start] != lines[:doc_start] or new_lines[len(new_lines) - (len(lines) - switch_end):] != lines[switch_end:]:
        fail('text outside applyContentOperations\' doc and switch changed')
    # The texts later tasks anchor on.
    for anchor in B1_ANCHORS_REPLAY:
        if new_text.count(anchor) != 1:
            fail('B1\'s anchor {!r} does not occur once in the new {}'.format(anchor[:80], TARGET))
    state_advance = '\n'.join(files['StateAdvance']) + '\n'
    if state_advance.count(B1_ANCHOR_STATE_ADVANCE) != 1 or files['StateAdvance'][:len(IMPORTS) + 1 + len(STATE_ADVANCE_HEAD)] != IMPORTS + [''] + STATE_ADVANCE_HEAD:
        fail('StateReplay+StateAdvance.swift does not start with design 1.5\'s head')
    written = [l for f in files.values() for l in f] + new_lines[doc_start:new_switch_end + 1]
    if any('\t' in l or (l.strip() == '' and l not in ('', SEPARATOR)) for l in written):
        fail('the text M1 writes holds a tab or a whitespace-only line other than \'\' and the separator')
    if any(l == SEPARATOR for l in new_lines[doc_start:new_switch_end + 1]):
        fail('the dispatcher holds a whitespace-only line')

    method_count = sum(1 for e in entries if e['family'] is not None)
    kept = sum(1 for e in entries if e['family'] is None)
    print('verified: {} labels, {} methods in {} files, {} kept in the dispatcher'.format(len(labels), method_count, len(files), kept))
    for family in files:
        members_of = [e for e in entries if e['family'] == family]
        print('  {}: {} method(s), {} significant body lines'.format(os.path.basename(family_paths[family]), len(members_of),
                                                                   sum(len(significant(e['body'])) for e in members_of)))
    print('  kept in the dispatcher: {}'.format(', '.join(e['name'] for e in entries if e['family'] is None)))
    print('  helpers tasks-M.json makes internal, read by: {}'.format(
        '; '.join('{} ({})'.format(n, ', '.join(unprivated_readers[n])) for n in UNPRIVATED)))
    print('  control transfers: {}'.format(', '.join('{} {}'.format(v, k) for k, v in EXPECTED_TRANSFERS.items())))
    if dry_run:
        print('dry run: nothing written')
        return
    for family, out in files.items():
        with open(os.path.join(root, family_paths[family]), 'w', encoding='utf-8') as f:
            f.write('\n'.join(out) + '\n')
    with open(path, 'w', encoding='utf-8') as f:
        f.write(new_text)
    print('OK: wrote {} and {} new files ({})'.format(TARGET, len(files), ', '.join(os.path.basename(p) for p in family_paths.values())))


if __name__ == '__main__':
    main()
