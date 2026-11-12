import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// The one-time conversion of the old unseen-tag summaries (`SeedConfiguration.legacyMessageCounterTags`) into counter
/// keys (`convertLegacyMessageCountersIfNeeded`, run in Postbox's first transaction at open; the spec's "Migration"):
/// each chat or thread summary becomes its key, unconfirmed, unless the key has stats; the tags leave the stored
/// messages; the summaries, the tag-space holes and the summaries' invalidations go; then the database is marked.
final class MessageCounterConversionTests: XCTestCase {
    private var fixture: PostboxFixture!

    private let chatId = MessageHistoryTableFixture.peerId(960)
    private let namespace = PostboxFixture.messageNamespace
    private let mentionTag = MessageTags(rawValue: 1 << 5)
    private let reactionTag = MessageTags(rawValue: 1 << 11)

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageCounterConversionTests")
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func key(_ kind: MessageCounterKind, thread threadId: Int64? = nil) -> MessageCounterKey {
        return MessageCounterKey(peerId: self.chatId, threadId: threadId, kind: kind)
    }

    private func stats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { $0.getMessageCounterStats(key) } ?? nil
    }

    /// A chat in the list with messages 1-5, `tags` on message 4 (a mention by its media too, when tagged so); a forum,
    /// whose threads keep keys, when `isForum`.
    private func seedChat(tagsOnFour: MessageTags = [], isForum: Bool = false) {
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([FixturePeer(id: self.chatId, title: "Chat", isForum: isForum)], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.chatId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            var messages: [StoreMessage] = []
            for id: Int32 in 1 ... 5 {
                let isMention = id == 4 && tagsOnFour.contains(self.mentionTag)
                let media: [Media] = isMention ? [FixtureMedia(id: MediaId(namespace: 7, id: Int64(id)), label: "counter:mention")] : []
                messages.append(MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: self.chatId, namespace: self.namespace, id: id), timestamp: 1000 + id, media: media, tags: id == 4 ? tagsOnFour : []))
            }
            let _ = transaction.addMessages(messages, location: .Random)
        }
    }

    private func seedSummary(_ tag: MessageTags, thread threadId: Int64? = nil, count: Int32, maxId: Int32) {
        self.fixture.transaction { transaction in
            transaction.replaceMessageTagSummary(peerId: self.chatId, threadId: threadId, tagMask: tag, namespace: self.namespace, customTag: nil, count: count, maxId: maxId)
        }
    }

    private func summary(_ tag: MessageTags, thread threadId: Int64? = nil) -> MessageHistoryTagNamespaceSummary? {
        return self.fixture.transaction { $0.getMessageTagSummary(peerId: self.chatId, threadId: threadId, tagMask: tag, namespace: self.namespace, customTag: nil) } ?? nil
    }

    /// The conversion as the first transaction at open runs it; the fixture's database was marked converted when it
    /// opened (empty), so `fresh` clears the mark first, as on a database from before counters.
    private func convert(fresh: Bool = true) {
        self.fixture.transaction { transaction in
            transaction.runLegacyMessageCounterConversion(asIfUnconverted: fresh)
        }
    }

    // MARK: - Tests

    /// A chat's and a forum thread's summaries become their keys: one hole up to the summary's top (or the chat's newest
    /// stored message, if higher), the summary's count, unconfirmed; the summaries are gone.
    func testOldSummariesBecomeKeys() {
        self.seedChat(isForum: true)
        self.seedSummary(self.mentionTag, count: 2, maxId: 10)
        self.seedSummary(self.reactionTag, thread: 3, count: 1, maxId: 4)

        self.convert()

        XCTAssertEqual(self.stats(self.key(.mention)), MessageCounterStats(count: 2, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterHoles(self.key(.mention)) } ?? [], [1 ... 10])
        XCTAssertEqual(self.stats(self.key(.reaction, thread: 3)), MessageCounterStats(count: 1, knownMembers: 0, lowest: nil, confirmed: false))
        XCTAssertEqual(self.fixture.transaction { $0.getMessageCounterHoles(self.key(.reaction, thread: 3)) } ?? [], [1 ... 5], "up to the chat's newest stored message")
        XCTAssertNil(self.summary(self.mentionTag))
        XCTAssertNil(self.summary(self.reactionTag, thread: 3))
    }

    /// Final review (plan 2b), Critical 1: a thread that keeps no keys (an ordinary reply thread of a chat that is no
    /// forum, `SeedConfiguration.messageCounterKeptKinds`) gets none from its old summary, which goes all the same.
    func testAThreadThatKeepsNoKeysGetsNone() {
        self.seedChat()
        self.seedSummary(self.mentionTag, count: 1, maxId: 5)
        self.seedSummary(self.mentionTag, thread: 3, count: 1, maxId: 4)

        self.convert()

        XCTAssertNotNil(self.stats(self.key(.mention)), "the chat keeps its key")
        XCTAssertNil(self.stats(self.key(.mention, thread: 3)))
        XCTAssertNil(self.summary(self.mentionTag, thread: 3))
    }

    /// A key plan 2a's writers already set keeps what it has.
    func testAKeyWithStatsIsKept() {
        self.seedChat()
        self.fixture.transaction { transaction in
            transaction.resetMessageCounter(self.key(.mention), holeUpperBound: 5, count: 5, confirmed: true, answerMessageIds: [])
        }
        self.seedSummary(self.mentionTag, count: 2, maxId: 5)

        self.convert()

        XCTAssertEqual(self.stats(self.key(.mention)), MessageCounterStats(count: 5, knownMembers: 0, lowest: nil, confirmed: true))
        XCTAssertNil(self.summary(self.mentionTag))
    }

    /// The tags leave the stored messages (their tag index is empty) and their tag-space holes go; the key counts what
    /// the summary did, the message a member by its media as before.
    func testTheTagsAreStripped() {
        self.seedChat(tagsOnFour: self.mentionTag)
        self.seedSummary(self.mentionTag, count: 1, maxId: 5)
        self.fixture.transaction { transaction in
            transaction.addHole(peerId: self.chatId, threadId: nil, namespace: self.namespace, space: .tag(self.mentionTag), range: 1 ... 3)
        }
        XCTAssertNotNil((self.fixture.transaction { $0.getHole(containing: MessageId(peerId: self.chatId, namespace: self.namespace, id: 2)) } ?? [:])[.tag(self.mentionTag)])

        self.convert()

        let message = self.fixture.transaction { $0.getMessage(MessageId(peerId: self.chatId, namespace: self.namespace, id: 4)) } ?? nil
        XCTAssertNotNil(message)
        XCTAssertFalse(message?.tags.contains(self.mentionTag) ?? true)
        XCTAssertEqual(self.fixture.transaction { $0.getMessageIndicesWithTag(peerId: self.chatId, threadId: nil, namespace: self.namespace, tag: self.mentionTag) } ?? [MessageIndex.absoluteLowerBound()], [])
        XCTAssertNil((self.fixture.transaction { $0.getHole(containing: MessageId(peerId: self.chatId, namespace: self.namespace, id: 2)) } ?? [:])[.tag(self.mentionTag)])
        XCTAssertEqual(self.stats(self.key(.mention))?.count, 1)
    }

    /// Once marked, the database is not converted again: a summary written after stays a summary.
    /// Only the main app converts: an extension that opens the database first (the notification extension, for a push
    /// after the update and before the app runs) leaves the summaries, the keys and the mark to the app, so a large
    /// account's conversion never runs within an extension's memory and time limits.
    func testAnotherProcessLeavesTheDatabaseToTheApp() {
        self.fixture.close()
        self.fixture = PostboxFixture(name: "MessageCounterConversionTests", isMainProcess: false)
        self.seedChat()
        self.seedSummary(self.mentionTag, count: 2, maxId: 10)

        let converted = self.fixture.transaction { transaction in
            transaction.runLegacyMessageCounterConversion(asIfUnconverted: true)
        }

        XCTAssertEqual(converted, false, "unmarked, so the app's first open converts")
        XCTAssertNil(self.stats(self.key(.mention)))
        XCTAssertEqual(self.summary(self.mentionTag)?.count, 2)
    }

    /// A mention read here and not acknowledged kept its tag (the old build's local consume left the attribute
    /// unconsumed, pending), so the summary still counted it and the old UI subtracted the pending reads: it comes off the
    /// converted count, which otherwise shows one more until the key is confirmed.
    func testAReadPendingAtTheConversionComesOffTheCount() {
        self.seedChat(tagsOnFour: self.mentionTag)
        self.seedSummary(self.mentionTag, count: 3, maxId: 5)
        self.fixture.transaction { transaction in
            transaction.setPendingMessageAction(type: FixturePendingRead.consumeMention, id: MessageId(peerId: self.chatId, namespace: self.namespace, id: 4), action: FixturePendingRead())
        }

        self.convert()

        XCTAssertEqual(self.stats(self.key(.mention))?.count, 2)
    }

    /// A pending read whose message no longer carries the kind's tag was not in the summary's count: nothing comes off.
    func testAPendingReadOfAnUntaggedMessageLeavesTheCount() {
        self.seedChat()
        self.seedSummary(self.reactionTag, count: 3, maxId: 5)
        self.fixture.transaction { transaction in
            transaction.setPendingMessageAction(type: FixturePendingRead.readReactionOrPollVote, id: MessageId(peerId: self.chatId, namespace: self.namespace, id: 4), action: FixturePendingRead())
        }

        self.convert()

        XCTAssertEqual(self.stats(self.key(.reaction))?.count, 3)
    }

    func testTheConversionRunsOnce() {
        self.seedChat()
        self.convert()
        self.seedSummary(self.mentionTag, count: 2, maxId: 5)

        self.convert(fresh: false)

        XCTAssertNil(self.stats(self.key(.mention)))
        XCTAssertEqual(self.summary(self.mentionTag)?.count, 2)
    }

    /// The chat list shows a converted count at once, before any confirmation.
    func testAConvertedCountShowsBeforeItIsConfirmed() {
        self.seedChat()
        self.seedSummary(self.mentionTag, count: 3, maxId: 5)

        self.convert()

        let recorder = self.fixture.observe(self.fixture.postbox.tailChatListView(groupId: .root, filterPredicate: nil, count: 10, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention])) |> map { $0.0 })
        var row: ChatListEntry.MessageEntryData?
        for entry in recorder.waitForValues(count: 1).last?.entries ?? [] {
            if case let .MessageEntry(data) = entry, data.index.messageIndex.id.peerId == self.chatId {
                row = data
            }
        }
        XCTAssertEqual(row?.messageCounters[.mention], MessageCounterStats(count: 3, knownMembers: 0, lowest: nil, confirmed: false))
    }
}
