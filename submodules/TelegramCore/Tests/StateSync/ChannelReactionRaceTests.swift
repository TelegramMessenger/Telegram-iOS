import Foundation
import XCTest
import Postbox
import TelegramApi
@testable import TelegramCore

final class ChannelReactionRaceTests: StateSyncTestCase {
    private func selectedReaction() -> ReactionsMessageAttribute {
        return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])
    }

    private func seedSelectedReaction(_ id: MessageId) {
        let reaction = self.selectedReaction()
        let _ = self.fixture.transaction { transaction in
            transaction.updateMessage(id, update: { message in
                return .update(StoreMessage(updating: message, attributes: message.attributes + [reaction], tags: message.tags))
            })
        }
    }

    private func pushEdit(channelId: Int64, includeReactionUpdate: Bool) {
        let message = StateSyncApi.channelPost(id: 10, channelId: channelId, date: self.baseDate, text: "edited")
        var updates: [Api.Update] = [.updateEditChannelMessage(.init(message: message, pts: 51, ptsCount: 1))]
        if includeReactionUpdate {
            let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "👍"))
            let reactions: Api.MessageReactions = .messageReactions(.init(flags: 0, results: [.reactionCount(.init(flags: 1, chosenOrder: 0, reaction: reaction, count: 1))], recentReactions: nil, topReactors: nil))
            updates.append(.updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerChannel(channelId), msgId: 10, topMsgId: nil, savedPeerId: nil, reactions: reactions)))
        }
        self.server.push(StateSyncApi.updates(updates, chats: [StateSyncApi.broadcastChannel(id: channelId)], date: self.baseDate + 2, seq: 0))
        self.drainOperationQueue()
    }

    func testReplayOfStaleEditKeepsTheReactionAlreadyAppliedFromTheSamePush() {
        let snapshot = self.state(pts: 100)
        self.fixture.seedAccount(state: snapshot)
        let channel = self.seedChannel(312, pts: 50, storedMessageId: 10)
        let id = self.messageId(channel, 10)
        self.seedSelectedReaction(id)
        let initial = AccountInitialState(state: snapshot, peerIds: Set(), peerIdsRequiringLocalChatState: Set(), channelStates: [:], peerChatInfos: [:], locallyGeneratedMessageTimestamps: [:], channelsToPollExplicitely: Set())
        var state = AccountMutableState(initialState: initial, initialPeers: [:], initialReferencedReplyMessageIds: ReferencedReplyMessageIds(), initialReferencedGeneralMessageIds: Set(), initialStoredMessages: Set(), initialStoredStories: [:], initialReadInboxMaxIds: [:], storedMessagesByPeerIdAndTimestamp: [:], initialSentScheduledMessageIds: Set())
        let staleEdit = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "edited", attributes: [], media: [])
        state.editMessage(id, message: staleEdit)
        let finalState = AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
        let replayer = FinalStateReplayer(accountManager: self.fixture.accountManager, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, encryptionProvider: UnusedEncryptionProvider(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), messagesRemovedContext: MessagesRemovedContext())
        let result = self.fixture.transaction { transaction in
            return replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: [:], transaction: transaction, preservingReactionMessageIds: [id]) != nil
        }
        XCTAssertEqual(result, true)
        XCTAssertEqual(self.fixture.message(id)?.text, "edited")
        XCTAssertEqual(self.fixture.message(id)?.reactionsAttribute?.reactions.first?.isSelected, true)
    }

    func testLaterStandaloneEditIsNotProtectedByEarlierPush() {
        let channel = StateSyncFixture.channelPeerId(313)
        let id = self.messageId(channel, 10)
        let message = StateSyncApi.channelPost(id: 10, channelId: 313, date: self.baseDate, text: "edited")
        let edit: Api.Update = .updateEditChannelMessage(.init(message: message, pts: 51, ptsCount: 1))
        let reaction: Api.Reaction = .reactionEmoji(.init(emoticon: "👍"))
        let reactions: Api.MessageReactions = .messageReactions(.init(flags: 0, results: [.reactionCount(.init(flags: 1, chosenOrder: 0, reaction: reaction, count: 1))], recentReactions: nil, topReactors: nil))
        let reactionUpdate: Api.Update = .updateMessageReactions(.init(flags: 0, peer: StateSyncApi.peerChannel(313), msgId: 10, topMsgId: nil, savedPeerId: nil, reactions: reactions))
        let paired = SyncCoreGroupsBox(groups: [.withDate(updates: [edit, reactionUpdate], date: self.baseDate, users: [], chats: [])])
        let standalone = SyncCoreGroupsBox(groups: [.withDate(updates: [edit], date: self.baseDate + 1, users: [], chats: [])])
        let reversed = SyncCoreGroupsBox(groups: [.withDate(updates: [reactionUpdate, edit], date: self.baseDate, users: [], chats: [])])
        XCTAssertEqual(syncCoreReactionMessageIds(sources: [paired], peerId: channel), [id])
        XCTAssertEqual(syncCoreReactionMessageIds(sources: [reversed], peerId: channel), [id])
        XCTAssertEqual(syncCoreReactionMessageIds(sources: [paired, standalone], peerId: channel), [])
        XCTAssertEqual(syncCoreReactionMessageIds(sources: [standalone, paired], peerId: channel), [id])
    }

    func testHistoryFetchKeepsReactionAddedAfterTheRecordedEdit() {
        let channel = self.seedChannel(314, pts: 50, storedMessageId: 10)
        let id = self.messageId(channel, 10)
        let edit = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "edited", attributes: [], media: [])
        let _ = self.fixture.transaction { transaction in
            transaction.recordMessageEdit(edit, appliedToStoredMessage: true)
        }
        self.seedSelectedReaction(id)
        let result = self.fixture.transaction { transaction in
            return fetchedMessagesWithRecentEdits(transaction: transaction, messages: [edit], since: 0, logTag: "Test", logPrefix: "history")
        }
        let reaction = result?.first?.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first
        XCTAssertEqual(reaction?.reactions.first?.isSelected, true)
    }

    func testHistoryFetchDoesNotRestoreReactionRemovedAfterTheRecordedEdit() {
        let channel = self.seedChannel(315, pts: 50, storedMessageId: 10)
        let id = self.messageId(channel, 10)
        let edit = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "edited", attributes: [self.selectedReaction()], media: [])
        let _ = self.fixture.transaction { transaction in
            transaction.recordMessageEdit(edit, appliedToStoredMessage: true)
        }
        let result = self.fixture.transaction { transaction in
            return fetchedMessagesWithRecentEdits(transaction: transaction, messages: [edit], since: 0, logTag: "Test", logPrefix: "history")
        }
        XCTAssertFalse(result?.first?.attributes.contains(where: { $0 is ReactionsMessageAttribute }) ?? true)
    }

    func testHistoryFetchUsesRecordedReactionsWhenTheEditWasNotAppliedToAStoredMessage() {
        let channel = self.seedChannel(316, pts: 50, storedMessageId: nil)
        let id = self.messageId(channel, 10)
        let edit = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 1, timestamp: self.baseDate, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "edited", attributes: [self.selectedReaction()], media: [])
        let _ = self.fixture.transaction { transaction in
            transaction.recordMessageEdit(edit)
        }
        self.fixture.storeMessage(peerId: channel, id: 10, timestamp: self.baseDate, authorId: nil, text: "older")
        let result = self.fixture.transaction { transaction in
            return fetchedMessagesWithRecentEdits(transaction: transaction, messages: [edit], since: 0, logTag: "Test", logPrefix: "history")
        }
        let reaction = result?.first?.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first
        XCTAssertEqual(reaction?.reactions.first?.isSelected, true)
    }

    func testReactionUpdateAndStaleChannelEditInSamePushKeepTheReaction() {
        let channel = self.seedChannel(310, pts: 50, storedMessageId: 10)
        let id = self.messageId(channel, 10)
        self.seedSelectedReaction(id)
        self.launchIdle()
        self.pushEdit(channelId: 310, includeReactionUpdate: true)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.fixture.message(id)?.text, "edited")
        XCTAssertEqual(self.fixture.message(id)?.reactionsAttribute?.reactions.first?.isSelected, true)
    }

    func testChannelEditWithoutReactionUpdateCanRemoveReactions() {
        let channel = self.seedChannel(311, pts: 50, storedMessageId: 10)
        let id = self.messageId(channel, 10)
        self.seedSelectedReaction(id)
        self.launchIdle()
        self.pushEdit(channelId: 311, includeReactionUpdate: false)
        XCTAssertEqual(self.fixture.channelState(channel)?.pts, 51)
        XCTAssertEqual(self.fixture.message(id)?.text, "edited")
        XCTAssertNil(self.fixture.message(id)?.reactionsAttribute)
    }
}
