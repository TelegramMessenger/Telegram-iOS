import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

private let getReplies = "messages.getReplies"

/// An open comment thread's view (`.external(.thread)`, a megagroup's reply thread or a post's comments) over the holes
/// `ReplyThreadHoleTracker` keeps, the code the app's `ReplyThreadHistoryContext` runs (rule 31, docs/state-sync.md): a
/// comment stored out of order above missing ones is never shown beside the last one loaded, and a comment delivered in
/// order shows at once. Both paths: on the core path the history machine fills the thread's hole.
final class ReplyThreadHoleTrackerTests: StateSyncTestCase {
    private let groupId: Int64 = 440
    private let trackerQueue = Queue()
    private var tracker: ReplyThreadHoleTracker?
    private let trackedHoles = Promise<IndexSet>()

    override func tearDown() {
        self.trackerQueue.sync {
            self.tracker?.dispose()
            self.tracker = nil
        }
        super.tearDown()
    }

    /// Megagroup 440 at pts 20, its anchor 10: the root post 5 and thread 5's replies 6...10 stored, nothing holed but,
    /// with `staleTopHole`, the thread's hole above 10 that an open around an older comment leaves.
    private func seedThread(staleTopHole: Bool) -> PeerId {
        let group = StateSyncFixture.channelPeerId(self.groupId)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: group, accessHash: 1, title: "M440", isBroadcast: false), state: ChannelState(pts: 20, invalidatedPts: nil, synchronizedUntilMessageId: 10))
        self.fixture.seedChat(peerId: group)
        self.storeHistoryFillMessages(peerId: group, ids: [5])
        self.storeHistoryFillMessages(peerId: group, ids: Array(6 ... 10), threadId: 5)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: group, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.closeHistoryRange(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            if staleTopHole {
                transaction.addHole(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 11 ... (Int32.max - 1))
            }
            setHistoryAnchor(transaction: transaction, peerId: group, anchor: .id(10))
        }
        return group
    }

    /// Thread 5's view at its bottom, as the app opens it: its holes `ReplyThreadHoleTracker`'s, with the open's newest
    /// comment `maxMessageId`.
    private func openThreadView(_ group: PeerId, maxMessageId: Int32?) -> SignalRecorder<MessageHistoryView> {
        let holes = self.trackedHoles
        let (postbox, network, stateManager) = (self.fixture.postbox!, self.network!, self.stateManager!)
        let maxMessage = maxMessageId.map { MessageId(peerId: group, namespace: Namespaces.Message.Cloud, id: $0) }
        self.trackerQueue.sync {
            self.tracker = ReplyThreadHoleTracker(queue: self.trackerQueue, postbox: postbox, network: network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager, pendingReferences: nil, peerId: group, threadId: 5, maxMessage: maxMessage, initialFilledHoles: IndexSet(), updated: { value in
                holes.set(.single(value))
            })
        }
        let input = holes.get() |> map { indices in
            return MessageHistoryViewExternalInput(content: .thread(peerId: group, id: 5, holes: [Namespaces.Message.Cloud: indices]), maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
        }
        return self.fixture.observe(postbox.aroundMessageHistoryViewForLocation(.thread(peerId: group, threadId: 5, data: input), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
    }

    /// The replies a view shows.
    private func replies(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }.filter { $0 > 5 }
    }

    private func reply(_ id: Int32) -> Api.Message {
        return StateSyncApi.channelPost(id: id, channelId: self.groupId, date: self.baseDate + id, replyToMessageId: 5)
    }

    /// Comment 13 stored out of order (a counter confirmation's or a chat-list page's top, holed below down to the anchor:
    /// 11 and 12 in the thread too) while the view shows 6...10: the view never shows 10 beside 13; the thread's fill
    /// brings 11 and 12, and the view shows 6...13.
    func testACommentStoredAboveMissingOnesIsNeverShownBesideTheLastLoaded() {
        let group = self.seedThread(staleTopHole: false)
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.on(getReplies, .hold)
        let views = self.openThreadView(group, maxMessageId: 10)
        views.wait { values in values.last.map { self.replies($0) == [6, 7, 8, 9, 10] } ?? false }

        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([StoreMessage(id: self.messageId(group, 13), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: 5, timestamp: self.baseDate + 13, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: group, text: "c13", attributes: [], media: [])], location: .Random)
        }
        XCTAssertTrue(self.server.waitForRequest(getReplies), "the thread's new hole was not asked for: \(self.server.requestNames)")
        XCTAssertTrue(self.server.release(getReplies, with: .result(StateSyncApi.channelMessages(pts: 20, [self.reply(13), self.reply(12), self.reply(11)], chats: [TruthApi.megagroup(self.groupId)]))))
        views.wait { values in values.last.map { self.replies($0) == Array(6 ... 13) } ?? false }

        let besideAGap = views.values.map { self.replies($0) }.filter { $0.contains(10) && $0.contains(13) && !$0.contains(11) }
        XCTAssertEqual(besideAGap, [], "the view showed 10 beside 13 over the missing 11 and 12")
    }

    // MARK: - A too-long answer after the open (review 2's R-I2: the thread's fill mark)

    /// Megagroup 440 with no anchor (its state names no synchronized message and its main history is one hole, as a
    /// discussion group the account is not in) at pts 20.
    private func seedStatelessGroup() -> PeerId {
        let group = StateSyncFixture.channelPeerId(self.groupId)
        self.fixture.seedChannel(StateSyncFixture.makeChannel(id: group, accessHash: 1, title: "M440", isBroadcast: false), state: ChannelState(pts: 20, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        self.fixture.seedChat(peerId: group)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: group, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        return group
    }

    /// A fill of thread 5 in `direction` answered with `replies`, as the opener's: the history machine's on the core path.
    private func fillThread(_ group: PeerId, direction: MessageHistoryViewRelativeHoleDirection, count: Int = 40) -> FetchMessageHistoryHoleResult? {
        let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: group, namespace: Namespaces.Message.Cloud, threadId: 5)), direction: direction, space: .everywhere, count: count, userId: nil)
        let result: FetchMessageHistoryHoleResult??
        if StateSyncFixture.useLeanSyncCore {
            result = self.fixture.wait(self.stateManager.fillOpenerHole(entry, occupied: true), timeout: 10.0)
        } else {
            result = self.fixture.wait(fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: group, threadId: 5), namespace: Namespaces.Message.Cloud, direction: direction, space: .everywhere, count: count), timeout: 10.0)
        }
        return result ?? nil
    }

    private func threadHoles(_ group: PeerId) -> IndexSet {
        return self.fixture.transaction { $0.getThreadIndexHoles(peerId: group, threadId: 5, namespace: Namespaces.Message.Cloud) } ?? IndexSet()
    }

    /// The view's poll of the group, answered too long: the group's top is 50, a post elsewhere (the push of 51 at pts
    /// 31 over 20 asks for it).
    private func answerThePollTooLong(_ group: PeerId) {
        self.server.on(Name.getChannelDifference, .result(StateSyncApi.channelDifferenceTooLong(
            dialog: StateSyncApi.dialog(peer: StateSyncApi.peerChannel(self.groupId), topMessage: 50, pts: 30),
            messages: [StateSyncApi.channelPost(id: 50, channelId: self.groupId, date: self.baseDate + 50)],
            chats: [TruthApi.megagroup(self.groupId)]
        )))
        self.server.always(Name.getChannelDifference, { _ in .result(StateSyncApi.channelDifferenceEmpty(pts: 31)) })
        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(StateSyncApi.channelPost(id: 51, channelId: self.groupId, date: self.baseDate + 51), pts: 31)], chats: [TruthApi.megagroup(self.groupId)], date: self.baseDate + 51, seq: 0))
        XCTAssertTrue(self.server.waitForRequest(Name.getChannelDifference), "no poll asked: \(self.server.requestNames)")
        self.drainOperationQueue()
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 50)), "the too-long answer was not applied")
        self.trackerQueue.sync {}
        self.managerQueueRoundTrip()
    }

    /// A cold open of a post's comments: the opener's fill of thread 5 loads replies 6...10, the thread's newest (every
    /// later `getReplies` is answered empty: nothing below 6, nothing new). The view's poll then gets a too-long answer,
    /// whose hole, from 1 without an anchor, goes into every thread: in thread 5 it starts above what the thread's fill
    /// saw (10), so the open view's holes stay as they were and the thread is asked nothing again.
    func testATooLongAnswerAfterTheOpenersFillAsksTheThreadNothingAgain() {
        let group = self.seedStatelessGroup()
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.on(getReplies, .result(StateSyncApi.channelMessages(pts: 20, (6 ... 10).reversed().map { self.reply($0) }, chats: [TruthApi.megagroup(self.groupId)])))
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [TruthApi.megagroup(self.groupId)])) })

        XCTAssertNotNil(self.fillThread(group, direction: .range(start: self.messageId(group, Int32.max - 1), end: self.messageId(group, 1))), "the opener's fill ended without a result")
        let views = self.openThreadView(group, maxMessageId: 10)
        views.wait { values in values.last.map { self.replies($0) == [6, 7, 8, 9, 10] && !$0.isLoading } ?? false }
        // The opener's downward fill closes from its lowest reply up; the view's own fill of 1...5 (answered empty)
        // closes the rest.
        self.fixture.eventually(timeout: 5.0) {
            return self.threadHoles(group).intersection(IndexSet(integersIn: 1 ... 10)).isEmpty
        }
        self.trackerQueue.sync {}
        self.managerQueueRoundTrip()
        let before = self.threadHoles(group)
        let askedBefore = self.server.requestNames.filter { $0 == getReplies }.count

        self.answerThePollTooLong(group)

        let after = self.threadHoles(group)
        XCTAssertEqual(after.intersection(IndexSet(integersIn: 1 ... 10)), before.intersection(IndexSet(integersIn: 1 ... 10)), "the too-long answer holed what the thread's fill had loaded: \(before) -> \(after)")
        XCTAssertTrue(after.isSuperset(of: IndexSet(integersIn: 11 ... 49)), "the too-long answer left thread 5 without a hole over what it skipped: \(after)")
        XCTAssertFalse(self.server.waitForRequest(getReplies, count: askedBefore + 1, timeout: 2.0), "the thread was asked again after the too-long answer: \(self.server.requestNames)")
        XCTAssertEqual(views.values.last.map { self.replies($0) }, [6, 7, 8, 9, 10])
    }

    /// The same for a post with no comments: the opener's fill answers nothing, and the view, with no comment known,
    /// takes no hole; the too-long answer asks the thread nothing again either.
    func testATooLongAnswerAfterAnEmptyThreadsOpenAsksItNothingAgain() {
        let group = self.seedStatelessGroup()
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, [], chats: [TruthApi.megagroup(self.groupId)])) })

        let _ = self.fillThread(group, direction: .range(start: self.messageId(group, Int32.max - 1), end: self.messageId(group, 1)))
        let views = self.openThreadView(group, maxMessageId: nil)
        views.wait { values in values.last.map { !$0.isLoading } ?? false }
        self.trackerQueue.sync {}
        self.managerQueueRoundTrip()
        let askedBefore = self.server.requestNames.filter { $0 == getReplies }.count

        self.answerThePollTooLong(group)

        XCTAssertFalse(self.server.waitForRequest(getReplies, count: askedBefore + 1, timeout: 2.0), "the empty thread was asked again after the too-long answer: \(self.server.requestNames)")
    }

    /// A comment link's page above unseen comments: thread 5 was loaded to its top (replies 6...10, the group's anchor
    /// 10), then comments 11...17 were made unseen (the group behind) and the link's fill around comment 20 stores
    /// 18...22. That page says nothing of 11...17, so its store holes them in the thread (Postbox's `.Fill` below its
    /// page); the thread's fill mark rises over them only because they are holed, and the next too-long answer leaves
    /// them holed.
    func testACommentLinksPageAboveUnseenCommentsHolesThemInTheThread() {
        let group = self.seedThread(staleTopHole: false)
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, (18 ... 22).reversed().map { self.reply($0) }, chats: [TruthApi.megagroup(self.groupId)])) })

        XCTAssertNotNil(self.fillThread(group, direction: .aroundId(self.messageId(group, 20)), count: 5), "the link's fill ended without a result")
        XCTAssertNotNil(self.fixture.message(self.messageId(group, 22)))
        XCTAssertTrue(self.threadHoles(group).isSuperset(of: IndexSet(integersIn: 11 ... 17)), "the link's page stands above the unseen 11...17 with no hole below it in the thread: \(self.threadHoles(group))")
        XCTAssertTrue(self.threadHoles(group).intersection(IndexSet(integersIn: 6 ... 10)).isEmpty, "the link's page holed comments the thread had loaded: \(self.threadHoles(group))")

        self.answerThePollTooLong(group)

        XCTAssertTrue(self.threadHoles(group).isSuperset(of: IndexSet(integersIn: 11 ... 17)), "the too-long answer left the unseen 11...17 unholed in the thread: \(self.threadHoles(group))")
    }

    /// The same link's page, then the thread's view at its bottom: it never shows 10 beside 18 over the unseen 11...17,
    /// asks for them once, and ends showing 6...22.
    func testACommentLinksPageAboveUnseenCommentsIsNeverShownBesideTheLastLoaded() {
        let group = self.seedThread(staleTopHole: false)
        self.launchIdle()
        self.server.always(Name.channelsGetMessages, { _ in .result(StateSyncApi.channelMessages(pts: 20, [])) })
        self.server.on(getReplies, .result(StateSyncApi.channelMessages(pts: 20, (18 ... 22).reversed().map { self.reply($0) }, chats: [TruthApi.megagroup(self.groupId)])))
        self.server.always(getReplies, { _ in .result(StateSyncApi.channelMessages(pts: 20, (6 ... 17).reversed().map { self.reply($0) }, chats: [TruthApi.megagroup(self.groupId)])) })

        XCTAssertNotNil(self.fillThread(group, direction: .aroundId(self.messageId(group, 20)), count: 5), "the link's fill ended without a result")
        let views = self.openThreadView(group, maxMessageId: 22)
        views.wait { values in values.last.map { self.replies($0) == Array(6 ... 22) } ?? false }

        let besideAGap = views.values.map { self.replies($0) }.filter { $0.contains(10) && $0.contains(18) && !$0.contains(11) }
        XCTAssertEqual(besideAGap, [], "the view showed 10 beside 18 over the unseen 11...17")
        self.trackerQueue.sync {}
        self.managerQueueRoundTrip()
        XCTAssertEqual(self.server.requestNames.filter { $0 == getReplies }.count, 2, "the unseen comments were not asked for once: \(self.server.requestNames)")
    }

    /// Comment 11 pushed in order (pts 21 over 20) while the view shows 6...10 over the thread's stale hole above 10: it
    /// shows at once, nothing loading and nothing fetched.
    func testACommentDeliveredInOrderShowsAtOnce() {
        let group = self.seedThread(staleTopHole: true)
        self.launchIdle()
        let views = self.openThreadView(group, maxMessageId: 10)
        views.wait { values in values.last.map { self.replies($0) == [6, 7, 8, 9, 10] } ?? false }
        let before = views.values.count

        self.server.push(StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(self.reply(11), pts: 21)], chats: [TruthApi.megagroup(self.groupId)], date: self.baseDate + 11, seq: 0))
        self.drainOperationQueue()
        views.wait { values in values.last.map { self.replies($0) == Array(6 ... 11) } ?? false }

        let flickers = views.values.dropFirst(before).filter { $0.isLoading || !self.replies($0).contains(10) }
        XCTAssertEqual(flickers.map { self.replies($0) }, [], "the view flickered into loading for a comment delivered in order")
        XCTAssertFalse(self.server.requestNames.contains(getReplies), "the comment delivered in order was fetched: \(self.server.requestNames)")
    }
}
