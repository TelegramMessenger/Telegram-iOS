import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// The chat list and the thread index carry the counter index's stats (`ChatListEntrySummaryComponents.counterKinds`,
/// the entries' `messageCounters`): the chat's key in a chat list row, the topic's in a thread index item. A folder's
/// counter test (`ChatListFilterPredicate.messageCounterKind`) reads the chat's key, and a change of its stats alone
/// re-checks the chat.
final class ChatListViewCounterTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let chatId = MessageHistoryTableFixture.peerId(950)
    private let forumId = MessageHistoryTableFixture.peerId(951)
    private let namespace = PostboxFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "ChatListViewCounterTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func message(peerId: PeerId, _ id: Int32, threadId: Int64? = nil) -> StoreMessage {
        return StoreMessage(id: MessageId(peerId: peerId, namespace: self.namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 1000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m\(id)", attributes: [], media: [])
    }

    private func key(_ peerId: PeerId, _ kind: MessageCounterKind, thread threadId: Int64? = nil) -> MessageCounterKey {
        return MessageCounterKey(peerId: peerId, threadId: threadId, kind: kind)
    }

    /// A chat with messages 1-3, nothing unread in its read state.
    private func seedChat() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.chatId, title: "Chat")], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.chatId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(peerId: self.chatId, 1), self.message(peerId: self.chatId, 2), self.message(peerId: self.chatId, 3)], location: .Random)
        }
    }

    private func reset(_ key: MessageCounterKey, count: Int32) {
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(key, holeUpperBound: 3, count: count, confirmed: true, answerMessageIds: [])
        }
    }

    private func observeChatList(filterPredicate: ChatListFilterPredicate? = nil, counterKinds: MessageCounterKind) -> PostboxFixture.Recorder<ChatListView> {
        return self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, filterPredicate: filterPredicate, count: 10, summaryComponents: ChatListEntrySummaryComponents(counterKinds: counterKinds)) |> map { $0.0 })
    }

    private func row(_ peerId: PeerId, in view: ChatListView?) -> ChatListEntry.MessageEntryData? {
        for entry in view?.entries ?? [] {
            if case let .MessageEntry(data) = entry, data.index.messageIndex.id.peerId == peerId {
                return data
            }
        }
        return nil
    }

    // MARK: - Chat list

    /// A row carries the chat's key of each kind asked for, none of the others.
    func testAChatListEntryCarriesItsCounters() {
        self.seedChat()
        self.reset(self.key(self.chatId, .mention), count: 2)
        self.reset(self.key(self.chatId, .reaction), count: 1)
        self.reset(self.key(self.chatId, .pollVote), count: 5)

        let recorder = self.observeChatList(counterKinds: [.mention, .reaction])

        let row = self.row(self.chatId, in: recorder.waitForValues(count: 1).last)
        XCTAssertEqual(row?.messageCounters[.mention]?.count, 2)
        XCTAssertEqual(row?.messageCounters[.reaction]?.count, 1)
        XCTAssertNil(row?.messageCounters[.pollVote], "a kind not asked for")
    }

    /// A change of the key's stats alone (a mention learned above its hole) reaches the row.
    func testAStatsChangeUpdatesTheEntry() {
        self.seedChat()
        let key = self.key(self.chatId, .mention)
        self.reset(key, count: 2)
        let recorder = self.observeChatList(counterKinds: [.mention])
        XCTAssertEqual(self.row(self.chatId, in: recorder.waitForValues(count: 1).last)?.messageCounters[.mention]?.count, 2)

        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(key, id: 10, isMember: true)
        }

        XCTAssertEqual(self.row(self.chatId, in: recorder.waitForValues(count: 2).last)?.messageCounters[.mention]?.count, 3)
    }

    /// A folder of unread chats (`excludeRead`: unread, or a mention counted) keeps a read chat while its mention key
    /// counts one, and drops it when the count goes to 0, with nothing else of the chat changing.
    func testAFolderOfUnreadChatsKeepsAChatWithAMention() {
        self.seedChat()
        let key = self.key(self.chatId, .mention)
        self.reset(key, count: 1)
        let predicate = ChatListFilterPredicate(includePeerIds: [], excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: .mention, includeAdditionalPeerGroupIds: [], include: { _, _, isUnread, _, hasCounted in
            return isUnread || hasCounted == true
        })
        let recorder = self.observeChatList(filterPredicate: predicate, counterKinds: [])
        XCTAssertNotNil(self.row(self.chatId, in: recorder.waitForValues(count: 1).last), "a read chat with a mention")

        self.reset(key, count: 0)

        XCTAssertNil(self.row(self.chatId, in: recorder.waitForValues(count: 2).last), "its mention read")
    }

    // MARK: - Thread index

    /// A topic's item carries the topic's key, not the chat's; a change of the topic's stats reaches it.
    func testAThreadIndexEntryCarriesItsTopicsCounters() {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.forumId, title: "Forum", isForum: true)], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.forumId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            let _ = transaction.addMessages([self.message(peerId: self.forumId, 1, threadId: 1), self.message(peerId: self.forumId, 2, threadId: 2)], location: .Random)
            for threadId: Int64 in [1, 2] {
                transaction.setMessageHistoryThreadInfo(peerId: self.forumId, threadId: threadId, info: StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data("t\(threadId)".utf8)), summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
            }
            transaction.setPeerThreadCombinedState(peerId: self.forumId, state: StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 1, messageId: 1)))
            transaction.resetMessageCounter(self.key(self.forumId, .mention), holeUpperBound: 2, count: 9, confirmed: true, answerMessageIds: [])
            transaction.resetMessageCounter(self.key(self.forumId, .mention, thread: 1), holeUpperBound: 2, count: 4, confirmed: true, answerMessageIds: [])
        }
        let viewKey = PostboxViewKey.messageHistoryThreadIndex(id: self.forumId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention]))
        let recorder = self.fixture.observe(viewKey, as: MessageHistoryThreadIndexView.self)
        func item(_ view: MessageHistoryThreadIndexView?, _ threadId: Int64) -> MessageHistoryThreadIndexItem? {
            return view?.items.first(where: { $0.id == threadId })
        }

        let first = recorder.waitForValues(count: 1).last
        XCTAssertEqual(item(first, 1)?.messageCounters[.mention]?.count, 4)
        XCTAssertNil(item(first, 2)?.messageCounters[.mention], "a topic without stats")

        self.fixture.transaction { transaction in
            transaction.setUnstoredMessageCounterMembership(self.key(self.forumId, .mention, thread: 1), id: 20, isMember: true)
        }

        XCTAssertEqual(item(recorder.waitForValues(count: 2).last, 1)?.messageCounters[.mention]?.count, 5)
    }
}
