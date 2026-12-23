#!/usr/bin/env python3
"""Stage 1 of the state-sync refactor: delete the audit's dead code (docs/state-sync-audit-2026-10.md, section 10).

Usage: python3 stage1_dead_code.py <worktree root> [--only GROUP[,GROUP...] | --skip GROUP[,GROUP...]] [--list]
       python3 stage1_dead_code.py <worktree root> --check-gone

--only applies just the named groups (one commit per group). --check-gone writes nothing and verifies that every
removed symbol is gone; run it after the last group.

Every edit is an exact text replacement with an expected occurrence count; the script fails (and writes nothing)
if any count differs. Groups can be skipped to split the stage into several commits. Written against 171825ce49.

Deliberately NOT done here (see the research notes):
- the replay -> AccountReplayedFinalState -> AccountFinalStateEvents `delayNotificatonsUntil` field: it takes part in
  `AccountFinalStateEvents.isEmpty`, so deleting it changes whether an own-presence-only pushed batch queues a
  processEvents operation (which emits [] on notificationMessages / reactionNotifications). Only the Impl's
  write-only Atomic, its swap and the uncalled getter are deleted (group `delay`).
- `AccountMutableState.updatedMaxMessageId` and `AccountFinalStateEvents.updatedMaxMessageId` (same `isEmpty` reason).
- narrowing `standalonePollDifference`'s result tuple (stage 3 `DifferenceOutcome` replaces it).
- `HoleFromPreviousState.validateChannelPts` itself (becomes write-only after group `holes`; removing it cascades into
  `setNeedsHoleFromPreviousState` and three call sites).
- `ContactSyncManager.addIsContactUpdates` / `.updateIsContact` (become unreachable after group `isContact`; outside
  state sync).
"""
import os
import sys

M = 'submodules/TelegramCore/Sources/State/AccountStateManager.swift'
U = 'submodules/TelegramCore/Sources/State/AccountStateManagementUtils.swift'
I = 'submodules/TelegramCore/Sources/Account/AccountIntermediateState.swift'
A = 'submodules/TelegramCore/Sources/Account/Account.swift'
S = 'submodules/TelegramCore/Sources/State/UpdateMessageService.swift'
CHANNEL_STATE = 'submodules/TelegramCore/Sources/State/ChannelState.swift'
# The stage-0 harness builds the manager with the `addIsContactUpdates:` argument that group `isContact` removes.
FIXTURE = 'submodules/TelegramCore/Tests/StateSync/StateSyncFixture.swift'


def L(*lines):
    return '\n'.join(lines) + '\n'


def W(n):
    return ' ' * n


LOGGER_LINE = '//Logger.shared.log("State", "channel \\(peerId) (\\((updatedState.peers[peerId] as? TelegramChannel)?.title ?? "nil")) state unknown")'

# (group, file, old, new, expected count). 'old' strings that are whole lines start with '\n' so a deeper-indented
# copy of the same line can never match by suffix.
EDITS = [
    # --- M:851-863: pts_total_limit was never sent (`if !"".isEmpty`), then reset to 0/nil.
    ('ptsTotalLimit', M, L(
        W(24) + 'var flags: Int32 = 0',
        W(24) + 'var ptsTotalLimit: Int32?',
        W(24),
        W(24) + 'if !"".isEmpty {',
        W(28) + 'flags |= 1 << 0',
        W(28) + 'ptsTotalLimit = 1000',
        W(24) + '}',
        W(24),
        W(24) + 'flags = 0',
        W(24) + 'ptsTotalLimit = nil',
    ), L(
        W(24) + 'let flags: Int32 = 0',
        W(24) + 'let ptsTotalLimit: Int32? = nil',
    ), 1),

    # --- M:217 operationDisposable: never assigned a disposable; set(nil)/dispose() on an empty MetaDisposable.
    ('operationDisposable', M, '\n' + W(8) + 'private let operationDisposable = MetaDisposable()\n', '\n', 1),
    ('operationDisposable', M, '\n' + W(12) + 'self.operationDisposable.dispose()\n', '\n', 1),
    ('operationDisposable', M, '\n' + W(16) + 'self.operationDisposable.set(nil)\n', '\n', 1),

    # --- M:385-386, 449-487, 1201-1203: the max-message-id half of the applied-values pipeline always completes.
    ('maxMessageId', M, L(
        '',
        W(8) + 'private let appliedMaxMessageIdPromise = Promise<Int32?>(nil)',
        W(8) + 'private let appliedMaxMessageIdDisposable = MetaDisposable()',
    ), '\n', 1),
    ('maxMessageId', M, '\n' + W(12) + 'self.appliedMaxMessageIdDisposable.dispose()\n', '\n', 1),
    ('maxMessageId', M, L(
        '',
        W(16) + 'let appliedValues: [(MetaDisposable, Signal<Int32?, NoError>, Bool)] = [',
        W(20) + '(self.appliedMaxMessageIdDisposable, self.appliedMaxMessageIdPromise.get(), true),',
        W(20) + '(self.appliedQtsDisposable, self.appliedQtsPromise.get(), false)',
        W(16) + ']',
        W(16),
        W(16) + 'for (disposable, value, isMaxMessageId) in appliedValues {',
        W(20) + 'let network = self.network',
        W(20) + 'disposable.set((combineLatest(queue: self.queue, self.shouldKeepOnlinePresence, value)',
        W(20) + '|> mapToSignal { shouldKeepOnlinePresence, value -> Signal<Int32, NoError> in',
        W(24) + 'guard let value = value else {',
        W(28) + 'return .complete()',
        W(24) + '}',
        W(24) + 'if !shouldKeepOnlinePresence {',
        W(28) + 'return .complete()',
        W(24) + '}',
        W(24) + 'return .single(value)',
        W(20) + '}',
        W(20) + '|> distinctUntilChanged',
        W(20) + '|> mapToSignal { value -> Signal<Never, NoError> in',
        W(24) + 'if isMaxMessageId {',
        W(28) + 'return .complete()',
        W(28) + '/*return network.request(Api.functions.messages.receivedMessages(maxId: value))',
        W(28) + '|> ignoreValues',
        W(28) + '|> `catch` { _ -> Signal<Never, NoError> in',
        W(32) + 'return .complete()',
        W(28) + '}*/',
        W(24) + '} else {',
        W(28) + 'if value == 0 {',
        W(32) + 'return .complete()',
        W(28) + '} else {',
        W(32) + 'return network.request(Api.functions.messages.receivedQueue(maxQts: value))',
        W(32) + '|> ignoreValues',
        W(32) + '|> `catch` { _ -> Signal<Never, NoError> in',
        W(36) + 'return .complete()',
        W(32) + '}',
        W(28) + '}',
        W(24) + '}',
        W(20) + '}).start())',
        W(16) + '}',
    ), L(
        '',
        W(16) + 'let network = self.network',
        W(16) + 'self.appliedQtsDisposable.set((combineLatest(queue: self.queue, self.shouldKeepOnlinePresence, self.appliedQtsPromise.get())',
        W(16) + '|> mapToSignal { shouldKeepOnlinePresence, value -> Signal<Int32, NoError> in',
        W(20) + 'guard let value = value else {',
        W(24) + 'return .complete()',
        W(20) + '}',
        W(20) + 'if !shouldKeepOnlinePresence {',
        W(24) + 'return .complete()',
        W(20) + '}',
        W(20) + 'return .single(value)',
        W(16) + '}',
        W(16) + '|> distinctUntilChanged',
        W(16) + '|> mapToSignal { value -> Signal<Never, NoError> in',
        W(20) + 'if value == 0 {',
        W(24) + 'return .complete()',
        W(20) + '} else {',
        W(24) + 'return network.request(Api.functions.messages.receivedQueue(maxQts: value))',
        W(24) + '|> ignoreValues',
        W(24) + '|> `catch` { _ -> Signal<Never, NoError> in',
        W(28) + 'return .complete()',
        W(24) + '}',
        W(20) + '}',
        W(16) + '}).start())',
    ), 1),
    ('maxMessageId', M, L(
        '',
        W(28) + 'if let updatedMaxMessageId = events.updatedMaxMessageId {',
        W(32) + 'strongSelf.appliedMaxMessageIdPromise.set(.single(updatedMaxMessageId))',
        W(28) + '}',
    ), '\n', 1),

    # --- M:173 ChannelOperationsContext.associatedDifferenceId: written once, never read.
    ('associatedDifferenceId', M, L(
        W(8) + 'private final class ChannelOperationsContext {',
        W(12) + 'let associatedDifferenceId: Int32',
        W(12),
    ), L(
        W(8) + 'private final class ChannelOperationsContext {',
    ), 1),
    ('associatedDifferenceId', M, L(
        '',
        W(12),
        W(12) + 'init(associatedDifferenceId: Int32) {',
        W(16) + 'self.associatedDifferenceId = associatedDifferenceId',
        W(12) + '}',
    ), '\n', 1),
    ('associatedDifferenceId', M,
        'guard let operation = self.operations.first, case let .pollDifference(initialId, _) = operation.content else {',
        'guard let operation = self.operations.first, case .pollDifference = operation.content else {', 1),
    ('associatedDifferenceId', M,
        'channelOperationsContext = ChannelOperationsContext(associatedDifferenceId: initialId)',
        'channelOperationsContext = ChannelOperationsContext()', 1),

    # --- M:202 Impl.transformOutgoingMessageMedia (never read or written) and the outer commented-out copy (M:1926).
    ('transformOutgoingMessageMedia', M, '\n' + W(8) + 'var transformOutgoingMessageMedia: TransformOutgoingMessageMedia?\n', '\n', 1),
    ('transformOutgoingMessageMedia', M, '\n' + W(4) + '//var transformOutgoingMessageMedia: TransformOutgoingMessageMedia?\n', '\n', 1),

    # --- delayNotificatonsUntil: only the Impl end of the chain (Atomic written, getter never called).
    ('delay', M, '\n' + W(8) + 'private let delayNotificatonsUntil = Atomic<Int32?>(value: nil)\n', '\n', 1),
    ('delay', M, L(
        '',
        W(16) + 'if events.delayNotificatonsUntil != nil {',
        W(20) + 'let _ = self.delayNotificatonsUntil.swap(events.delayNotificatonsUntil)',
        W(16) + '}',
        W(16),
    ), '\n', 1),
    ('delay', M, L(
        '',
        W(8) + 'public func getDelayNotificatonsUntil() -> Int32? {',
        W(12) + 'return self.delayNotificatonsUntil.with { $0 }',
        W(8) + '}',
        W(8),
    ), '\n', 1),

    # --- AccountFinalState.missingUpdatesFromChannels: always Set() (the interpreter's local of the same name stays).
    ('missingUpdatesFromChannels', I, '\n' + W(4) + 'var missingUpdatesFromChannels: Set<PeerId>\n', '\n', 1),
    ('missingUpdatesFromChannels', M, '\n' + W(28) + 'missingUpdatesFromChannels: Set(),\n', '\n', 1),
    ('missingUpdatesFromChannels', M,
        'if finalState.incomplete || !finalState.missingUpdatesFromChannels.isEmpty {',
        'if finalState.incomplete {', 1),
    ('missingUpdatesFromChannels', U, ', missingUpdatesFromChannels: Set(), discard:', ', discard:', 3),

    # --- M:1428 a map whose value ignoreValues discards.
    ('standaloneReplayMap', M, L(
        '',
        W(12) + '|> map({ ($0, finalState) })',
        W(12) + '|> deliverOn(self.queue)',
    ), L(
        '',
        W(12) + '|> deliverOn(self.queue)',
    ), 1),

    # --- U:207-219 associatedStoredStories: both overloads return [:].
    ('storedStories', U, L(
        'private func associatedStoredStories(_ groups: [UpdateGroup]) -> [StoryId: UpdatesStoredStory] {',
        W(4) + 'var storedStories: [StoryId: UpdatesStoredStory] = [:]',
        W(4) + 'storedStories.removeAll()',
        W(4),
        W(4) + 'return storedStories',
        '}',
        '',
        'private func associatedStoredStories(_ difference: Api.updates.Difference) -> [StoryId: UpdatesStoredStory] {',
        W(4) + 'var storedStories: [StoryId: UpdatesStoredStory] = [:]',
        W(4) + 'storedStories.removeAll()',
        W(4),
        W(4) + 'return storedStories',
        '}',
        '',
    ), '', 1),
    ('storedStories', U, 'storedStories: associatedStoredStories(groups))', 'storedStories: [:])', 1),
    ('storedStories', U, 'storedStories: associatedStoredStories(difference))', 'storedStories: [:])', 1),

    # --- U:359-374, 386-401: re-inserting what peerIdsRequiringLocalChatStateFromUpdates already inserted.
    ('duplicatedLoops', U, L(
        W(12) + 'peerIds.formUnion(peerIdsRequiringLocalChatStateFromUpdates(otherUpdates))',
        W(12) + 'for update in otherUpdates {',
        W(16) + 'if let messageId = update.messageId {',
        W(20) + 'peerIds.insert(messageId.peerId)',
        W(16) + '}',
        W(16) + 'switch update {',
        W(16) + 'case let .updateChannelTooLong(updateChannelTooLongData):',
        W(20) + 'let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(updateChannelTooLongData.channelId))',
        W(20) + 'peerIds.insert(peerId)',
        W(16) + 'case let .updatePinnedForumTopics(updatePinnedForumTopicsData):',
        W(20) + 'if updatePinnedForumTopicsData.order == nil {',
        W(24) + 'peerIds.insert(updatePinnedForumTopicsData.peer.peerId)',
        W(20) + '}',
        W(16) + 'default:',
        W(20) + 'break',
        W(16) + '}',
        W(12) + '}',
    ), L(
        W(12) + 'peerIds.formUnion(peerIdsRequiringLocalChatStateFromUpdates(otherUpdates))',
    ), 2),

    # --- U:595, 598: ptsUpdates()/qtsUpdates() already sort by the same key (UpdateGroup.swift:149, 171).
    ('resort', U, L(
        '',
        W(4) + 'var currentPtsUpdates = ptsUpdates(groups)',
        W(4) + 'currentPtsUpdates.sort(by: { $0.ptsRange.0 < $1.ptsRange.0 })',
    ), L(
        '',
        W(4) + 'let currentPtsUpdates = ptsUpdates(groups)',
    ), 1),
    ('resort', U, L(
        '',
        W(4) + 'var currentQtsUpdates = qtsUpdates(groups)',
        W(4) + 'currentQtsUpdates.sort(by: { $0.qtsRange.0 < $1.qtsRange.0 })',
    ), L(
        '',
        W(4) + 'let currentQtsUpdates = qtsUpdates(groups)',
    ), 1),

    # --- U:2899-2900 missingPeers: written, never read.
    ('missingPeers', U, L(
        '',
        W(8) + 'var missingPeers = false',
        W(8) + 'let _ = missingPeers',
        W(8),
    ), '\n', 1),
    ('missingPeers', U, L(
        '',
        W(12) + '} else {',
        W(16) + 'missingPeers = true',
        W(12) + '}',
    ), L(
        '',
        W(12) + '}',
    ), 2),

    # --- U:3511-3516, 3657-3662: both branches assign pts.
    ('identicalIfElse', U, L(
        '',
        W(16) + 'let channelPts: Int32',
        W(16) + 'if let _ = updatedState.channelStates[peer.id] {',
        W(20) + 'channelPts = pts',
        W(16) + '} else {',
        W(20) + 'channelPts = pts',
        W(16) + '}',
    ), L(
        '',
        W(16) + 'let channelPts: Int32 = pts',
    ), 2),

    # --- commented-out loggers at three of the seven G1 sites (U:985, 1023, 1496).
    ('commentedLoggers', U, '\n' + W(24) + LOGGER_LINE + '\n', '\n', 2),
    ('commentedLoggers', U, '\n' + W(28) + LOGGER_LINE + '\n', '\n', 1),

    # --- U:3776+ replay: syncAttachMenuBots (consumer commented out). The UpdateAttachMenuBots op stays: it is an
    # AddMessages batching barrier in optimizedOperations.
    ('syncAttachMenuBots', U, '\n' + W(4) + 'var syncAttachMenuBots = false\n', '\n', 1),
    ('syncAttachMenuBots', U, L(
        '',
        W(12) + 'case .UpdateAttachMenuBots:',
        W(16) + 'syncAttachMenuBots = true',
    ), L(
        '',
        W(12) + 'case .UpdateAttachMenuBots:',
        W(16) + 'break',
    ), 1),
    ('syncAttachMenuBots', U, L(
        '',
        W(4) + 'if syncAttachMenuBots {',
        '//        addSynchronizeAttachMenuBotsOperation(transaction: transaction)',
        W(4) + '}',
        W(4),
    ), '\n', 1),

    # --- U:4121, 4134-4137, 5795-5826: clearHolesFromPreviousStateForChannelMessagesWithPts feeds only commented code.
    ('holes', U, '\n' + W(4) + 'var clearHolesFromPreviousStateForChannelMessagesWithPts: [PeerIdAndMessageNamespace: Int32] = [:]\n', '\n', 1),
    ('holes', U, L(
        '',
        W(8) + 'for (namespace, namespaceState) in namespaces {',
        W(12) + 'if let pts = namespaceState.validateChannelPts {',
        W(16) + 'clearHolesFromPreviousStateForChannelMessagesWithPts[PeerIdAndMessageNamespace(peerId: peerId, namespace: namespace)] = pts',
        W(12) + '}',
        W(12),
    ), L(
        '',
        W(8) + 'for (namespace, _) in namespaces {',
    ), 1),
    ('holes', U, L(
        '',
        '//TODO Please do not forget fix holes space.',
        W(4),
        W(4) + '// could be the reason for unbounded slowdown, needs investigation',
        '//    for (peerIdAndNamespace, pts) in clearHolesFromPreviousStateForChannelMessagesWithPts {',
        '//        var upperMessageId: Int32?',
        '//        var lowerMessageId: Int32?',
        '//        transaction.scanMessageAttributes(peerId: peerIdAndNamespace.peerId, namespace: peerIdAndNamespace.namespace, limit: 200, { id, attributes in',
        '//            for attribute in attributes {',
        '//                if let attribute = attribute as? ChannelMessageStateVersionAttribute {',
        '//                    if attribute.pts >= pts {',
        '//                        if upperMessageId == nil {',
        '//                            upperMessageId = id.id',
        '//                        }',
        '//                        if let lowerMessageIdValue = lowerMessageId {',
        '//                            lowerMessageId = min(id.id, lowerMessageIdValue)',
        '//                        } else {',
        '//                            lowerMessageId = id.id',
        '//                        }',
        '//                        return true',
        '//                    } else {',
        '//                        return false',
        '//                    }',
        '//                }',
        '//            }',
        '//            return false',
        '//        })',
        '//        if let upperMessageId = upperMessageId, let lowerMessageId = lowerMessageId {',
        '//            if upperMessageId != lowerMessageId {',
        '//                transaction.removeHole(peerId: peerIdAndNamespace.peerId, namespace: peerIdAndNamespace.namespace, space: .everywhere, range: lowerMessageId ... upperMessageId)',
        '//            }',
        '//        }',
        '//    }',
        W(4),
    ), '\n', 1),

    # --- U:4369-4371, 4379-4381 `assert(true)` blocks.
    ('assertTrue', U, L(
        '',
        W(40) + 'if combinedMaxIncomingReadId == 0 {',
        W(44) + 'assert(true)',
        W(40) + '}',
        W(40),
    ), '\n', 1),
    ('assertTrue', U, L(
        '',
        W(40) + 'if combinedMaxIncomingReadId != data.maxIncomingReadId {',
        W(44) + 'assert(true)',
        W(40) + '}',
        W(40),
    ), '\n', 1),

    # --- U:5426-5432 previousReactions: assigned, never read.
    ('previousReactions', U, L(
        '',
        W(20) + 'var previousReactions: ReactionsMessageAttribute?',
        W(20) + 'let _ = previousReactions',
    ), '\n', 1),
    ('previousReactions', U, '\n' + W(28) + 'previousReactions = attribute\n', '\n', 1),

    # --- U:5524-5526 `let _ = pts`.
    ('resetForumTopicPts', U, L(
        '',
        W(12) + 'case let .ResetForumTopic(topicId, data, pts):',
        W(16) + 'if finalState.state.resetForumTopicLists[topicId.peerId] == nil {',
        W(20) + 'let _ = pts',
    ), L(
        '',
        W(12) + 'case let .ResetForumTopic(topicId, data, _):',
        W(16) + 'if finalState.state.resetForumTopicLists[topicId.peerId] == nil {',
    ), 1),

    # --- ReadGroupFeedInbox: never produced (readGroupFeedInbox has no callers).
    ('readGroupFeedInbox', I, '\n' + W(4) + 'case ReadGroupFeedInbox(PeerGroupId, MessageIndex)\n', '\n', 1),
    ('readGroupFeedInbox', I, L(
        '',
        W(4) + 'mutating func readGroupFeedInbox(groupId: PeerGroupId, index: MessageIndex) {',
        W(8) + 'self.addOperation(.ReadGroupFeedInbox(groupId, index))',
        W(4) + '}',
        W(4),
    ), '\n', 1),
    ('readGroupFeedInbox', I, '.ReadOutbox, .ReadGroupFeedInbox, .MergePeerPresences', '.ReadOutbox, .MergePeerPresences', 1),
    ('readGroupFeedInbox', U, '.ReadOutbox, .ReadGroupFeedInbox, .ResetReadState', '.ReadOutbox, .ResetReadState', 1),
    ('readGroupFeedInbox', U, L(
        '',
        W(12) + 'case .ReadGroupFeedInbox:',
        W(16) + 'break',
    ), '\n', 1),

    # --- UpdateMessageForwardsCount: its only producer is commented out (U:1735-1736).
    ('forwardsCount', I, '\n' + W(4) + 'case UpdateMessageForwardsCount(MessageId, Int32)\n', '\n', 1),
    ('forwardsCount', I, L(
        '',
        W(4) + 'mutating func addUpdateMessageForwardsCount(id: MessageId, count: Int32) {',
        W(8) + 'self.addOperation(.UpdateMessageForwardsCount(id, count))',
        W(4) + '}',
        W(4),
    ), '\n', 1),
    ('forwardsCount', I, '.UpdateMessageImpressionCount, .UpdateMessageForwardsCount, .UpdateInstalledStickerPacks', '.UpdateMessageImpressionCount, .UpdateInstalledStickerPacks', 1),
    ('forwardsCount', U, '.UpdateMessageImpressionCount, .UpdateMessageForwardsCount, .UpdateInstalledStickerPacks', '.UpdateMessageImpressionCount, .UpdateInstalledStickerPacks', 1),
    ('forwardsCount', U, L(
        '',
        W(12) + '/*case let .updateChannelMessageForwards(channelId, id, forwards):',
        W(16) + 'updatedState.addUpdateMessageForwardsCount(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.CloudChannel, id: channelId), namespace: Namespaces.Message.Cloud, id: id), count: forwards)*/',
    ), '\n', 1),
    ('forwardsCount', U, L(
        '',
        W(12) + 'case let .UpdateMessageForwardsCount(id, count):',
        W(16) + 'transaction.updateMessage(id, update: { currentMessage in',
        W(20) + 'var storeForwardInfo: StoreMessageForwardInfo?',
        W(20) + 'if let forwardInfo = currentMessage.forwardInfo {',
        W(24) + 'storeForwardInfo = StoreMessageForwardInfo(authorId: forwardInfo.author?.id, sourceId: forwardInfo.source?.id, sourceMessageId: forwardInfo.sourceMessageId, date: forwardInfo.date, authorSignature: forwardInfo.authorSignature, psaType: forwardInfo.psaType, flags: forwardInfo.flags)',
        W(20) + '}',
        W(20) + 'var attributes = currentMessage.attributes',
        W(20) + 'loop: for j in 0 ..< attributes.count {',
        W(24) + 'if let attribute = attributes[j] as? ForwardCountMessageAttribute {',
        W(28) + 'attributes[j] = ForwardCountMessageAttribute(count: max(attribute.count, Int(count)))',
        W(28) + 'break loop',
        W(24) + '}',
        W(20) + '}',
        W(20) + 'return .update(StoreMessage(id: currentMessage.id, customStableId: nil, globallyUniqueId: currentMessage.globallyUniqueId, groupingKey: currentMessage.groupingKey, threadId: currentMessage.threadId, timestamp: currentMessage.timestamp, flags: StoreMessageFlags(currentMessage.flags), tags: currentMessage.tags, globalTags: currentMessage.globalTags, localTags: currentMessage.localTags, forwardInfo: storeForwardInfo, authorId: currentMessage.author?.id, text: currentMessage.text, attributes: attributes, media: currentMessage.media))',
        W(16) + '})',
    ), '\n', 1),

    # --- UpdateIsContact: never produced (updatePeerIsContact has no callers); the chain ends at Account.swift.
    ('isContact', I, '\n' + W(4) + 'case UpdateIsContact(PeerId, Bool)\n', '\n', 1),
    ('isContact', I, L(
        '',
        W(4) + 'mutating func updatePeerIsContact(_ id: PeerId, isContact: Bool) {',
        W(8) + 'self.addOperation(.UpdateIsContact(id, isContact))',
        W(4) + '}',
        W(4),
    ), '\n', 1),
    ('isContact', I, '.UpdatePeerChatUnreadMark, .UpdateIsContact, .UpdatePeerChatInclusion', '.UpdatePeerChatUnreadMark, .UpdatePeerChatInclusion', 1),
    ('isContact', U, '.UpdateMinAvailableMessage, .UpdateIsContact, .UpdatePeerChatInclusion', '.UpdateMinAvailableMessage, .UpdatePeerChatInclusion', 1),
    ('isContact', U, L(
        '',
        W(12) + 'case let .UpdateIsContact(peerId, value):',
        W(16) + 'isContactUpdates.append((peerId, value))',
    ), '\n', 1),
    ('isContact', U, '\n' + W(4) + 'var isContactUpdates: [(PeerId, Bool)] = []\n', '\n', 1),
    ('isContact', U, '\n' + W(8) + 'isContactUpdates: isContactUpdates,\n', '\n', 1),
    ('isContact', I, '\n' + W(4) + 'let isContactUpdates: [(PeerId, Bool)]\n', '\n', 2),
    ('isContact', I, ' && self.isContactUpdates.isEmpty', '', 1),
    ('isContact', I, 'isContactUpdates: [(PeerId, Bool)] = [], ', '', 1),
    ('isContact', I, '\n' + W(8) + 'self.isContactUpdates = isContactUpdates\n', '\n', 1),
    ('isContact', I, '\n' + W(8) + 'self.isContactUpdates = state.isContactUpdates\n', '\n', 1),
    ('isContact', I, '\n' + W(12) + 'isContactUpdates: self.isContactUpdates + other.isContactUpdates,\n', '\n', 1),
    ('isContact', M, L(
        '',
        W(28) + 'if !events.isContactUpdates.isEmpty {',
        W(32) + 'strongSelf.addIsContactUpdates(events.isContactUpdates)',
        W(28) + '}',
    ), '\n', 1),
    ('isContact', M, '\n' + W(8) + 'private let addIsContactUpdates: ([(PeerId, Bool)]) -> Void\n', '\n', 1),
    ('isContact', M, '\n' + W(12) + 'addIsContactUpdates: @escaping ([(PeerId, Bool)]) -> Void,\n', '\n', 1),
    ('isContact', M, '\n' + W(12) + 'self.addIsContactUpdates = addIsContactUpdates\n', '\n', 1),
    ('isContact', M, '\n' + W(8) + 'addIsContactUpdates: @escaping ([(PeerId, Bool)]) -> Void,\n', '\n', 1),
    ('isContact', M, '\n' + W(16) + 'addIsContactUpdates: addIsContactUpdates,\n', '\n', 1),
    ('isContact', FIXTURE, '\n' + W(12) + 'addIsContactUpdates: { _ in },\n', '\n', 1),
    ('isContact', A, L(
        ', addIsContactUpdates: { [weak self] updates in',
        W(12) + 'self?.contactSyncManager?.addIsContactUpdates(updates)',
    ) + W(8) + '}, shouldKeepOnlinePresence:', ', shouldKeepOnlinePresence:', 1),
    ('isContact', A, L(
        '',
        W(40) + 'addIsContactUpdates: { _ in',
        W(40) + '},',
    ), '\n', 1),

    # --- addDismissedWebView: no callers (it would add UpdateAttachMenuBots).
    ('dismissedWebView', I, L(
        '',
        W(4) + 'mutating func addDismissedWebView(queryId: Int64) {',
        W(8) + 'self.addOperation(.UpdateAttachMenuBots)',
        W(4) + '}',
        W(4),
    ), '\n', 1),

    # --- write-only fields.
    ('cloudReadStates', I, '\n' + W(4) + 'let cloudReadStates: [PeerId: PeerReadState]\n', '\n', 1),
    ('cloudReadStates', I, ', cloudReadStates: [PeerId: PeerReadState], channelsToPollExplicitely: Set<PeerId>) {', ', channelsToPollExplicitely: Set<PeerId>) {', 1),
    ('cloudReadStates', I, '\n' + W(8) + 'self.cloudReadStates = cloudReadStates\n', '\n', 1),
    ('cloudReadStates', U, '\n' + W(4) + 'var cloudReadStates: [PeerId: PeerReadState] = [:]\n', '\n', 1),
    ('cloudReadStates', U, '\n' + W(20) + 'cloudReadStates[peerId] = state\n', '\n', 1),
    ('cloudReadStates', U, 'locallyGeneratedMessageTimestamps: locallyGeneratedMessageTimestamps, cloudReadStates: cloudReadStates, channelsToPollExplicitely:', 'locallyGeneratedMessageTimestamps: locallyGeneratedMessageTimestamps, channelsToPollExplicitely:', 1),
    ('cloudReadStates', U, 'locallyGeneratedMessageTimestamps: [:], cloudReadStates: [:], channelsToPollExplicitely: Set()', 'locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set()', 2),
    ('referencedStoryIds', I, '\n' + W(4) + 'var referencedStoryIds = Set<StoryId>()\n', '\n', 1),
    ('referencedStoryIds', I, L(
        '} else if let attribute = attribute as? ReplyStoryAttribute {',
        W(32) + 'self.referencedStoryIds.insert(attribute.storyId)',
    ) + W(28) + '}', '}', 3),
    ('addedSecretMessageIds', I, '\n' + W(4) + 'let addedSecretMessageIds: [MessageId]\n', '\n', 1),
    ('addedSecretMessageIds', U, '\n' + W(8) + 'addedSecretMessageIds: addedSecretMessageIds,\n', '\n', 1),

    # --- UpdateMessageService: groupUpdates() always returns at least one group (UpdateGroup.swift:229-233).
    ('groupsCount', S, L(
        '',
        W(16) + 'if groups.count != 0 {',
        W(20) + 'self.putNext(groups)',
        W(16) + '}',
    ), L(
        '',
        W(16) + 'self.putNext(groups)',
    ), 5),
]

DELETED_FILES = [('channelStateFile', CHANNEL_STATE)]

# After the edits these must not occur in the named files (a cheap completeness check, not a proof).
GONE = [
    (M, ['associatedDifferenceId', 'operationDisposable', 'appliedMaxMessageId', 'getDelayNotificatonsUntil',
         'self.delayNotificatonsUntil', 'transformOutgoingMessageMedia', 'missingUpdatesFromChannels',
         'addIsContactUpdates', 'isContactUpdates', '"".isEmpty']),
    (U, ['associatedStoredStories', 'cloudReadStates', 'syncAttachMenuBots', 'clearHolesFromPreviousState',
         'assert(true)', 'missingPeers = true', 'UpdateIsContact', 'isContactUpdates', 'ReadGroupFeedInbox',
         'UpdateMessageForwardsCount', 'addedSecretMessageIds: addedSecretMessageIds', 'let _ = pts',
         'let _ = previousReactions', 'missingUpdatesFromChannels: Set()', '//Logger.shared.log']),
    (I, ['ReadGroupFeedInbox', 'UpdateMessageForwardsCount', 'UpdateIsContact', 'isContactUpdates', 'cloudReadStates',
         'referencedStoryIds', 'addedSecretMessageIds', 'addDismissedWebView', 'missingUpdatesFromChannels']),
    (A, ['addIsContactUpdates']),
    (S, ['groups.count != 0']),
    (FIXTURE, ['addIsContactUpdates']),
]


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__)
        sys.exit(2)
    root = args[0]
    all_groups = set(e[0] for e in EDITS) | set(d[0] for d in DELETED_FILES)
    skip = set()
    if '--skip' in args:
        skip = set(args[args.index('--skip') + 1].split(','))
    if '--only' in args:
        only = set(args[args.index('--only') + 1].split(','))
        unknown = only - all_groups
        if unknown:
            print('unknown group(s): {}'.format(', '.join(sorted(unknown))))
            sys.exit(2)
        skip = all_groups - only
    if '--list' in args:
        for group in sorted(all_groups):
            print(group)
        return
    if '--check-gone' in args:
        failures = []
        for path, needles in GONE:
            full = os.path.join(root, path)
            if not os.path.exists(full):
                continue
            with open(full, encoding='utf-8') as f:
                text = f.read()
            for needle in needles:
                if needle in text:
                    failures.append('{} still contains {!r}'.format(path, needle))
        for group, path in DELETED_FILES:
            if os.path.exists(os.path.join(root, path)):
                failures.append('{} still exists'.format(path))
        for failure in failures:
            print('FAIL', failure)
        if failures:
            sys.exit(1)
        print('all removed symbols are gone')
        return
    texts = {}
    for _, path, _, _, _ in EDITS:
        if path not in texts:
            with open(os.path.join(root, path), encoding='utf-8') as f:
                texts[path] = f.read()
    failures = []
    for group, path, old, new, count in EDITS:
        if group in skip:
            continue
        found = texts[path].count(old)
        if found != count:
            failures.append('{}: {}: expected {} occurrence(s), found {}: {!r}'.format(group, path, count, found, old[:120]))
            continue
        texts[path] = texts[path].replace(old, new)
    if failures:
        for failure in failures:
            print('FAIL', failure)
        print('nothing written')
        sys.exit(1)
    if not skip:
        for path, needles in GONE:
            for needle in needles:
                if needle in texts[path]:
                    failures.append('{} still contains {!r}'.format(path, needle))
        if failures:
            for failure in failures:
                print('FAIL', failure)
            print('nothing written')
            sys.exit(1)
    for path, text in texts.items():
        with open(os.path.join(root, path), 'w', encoding='utf-8') as f:
            f.write(text)
    for group, path in DELETED_FILES:
        if group not in skip:
            os.remove(os.path.join(root, path))
    print('applied {} edits{}'.format(sum(1 for e in EDITS if e[0] not in skip), ' (skipped: {})'.format(','.join(sorted(skip))) if skip else ''))


if __name__ == '__main__':
    main()
