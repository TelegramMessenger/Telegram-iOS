import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// An open chat holds a newer message back (the no-hidden-gap design's R6): a history view never shows a message that
/// lies beyond one of its space's holes from what it shows. A message stored while the view is open above a hole the
/// store added (a channel's out-of-order store, a too-long answer) stays out of the view until the hole fills; what the
/// view shows stays. The same holds for the view the chat makes anew on the hole's update, handed what it showed
/// (`keepingMessageIdsUnderHoles`).
final class MessageHistoryViewHoldBackTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let chat = FixturePeer(id: MessageHistoryTableFixture.peerId(730), title: "channel")

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageHistoryViewHoldBackTests")
        self.fixture.transaction { transaction in
            transaction.updatePeersInternal([self.chat], update: { _, updated in updated })
        }
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var namespace: MessageId.Namespace {
        return MessageHistoryTableFixture.messageNamespace
    }

    private func messageId(_ id: Int32) -> MessageId {
        return MessageHistoryTableFixture.messageId(peer: 730, id: id)
    }

    private func message(_ id: Int32) -> StoreMessage {
        return StoreMessage(id: self.messageId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: id * 10, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post \(id)", attributes: [], media: [])
    }

    /// Posts 1 to 5, filled: the fixture's whole-history hole is removed.
    private func storeFilledHistory() {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages((1 ... 5).map(self.message), location: .Random)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    /// Stores `ids` and adds `hole` in one transaction (a store above the anchor with its hole below it, R2).
    private func store(_ ids: [Int32], hole: ClosedRange<Int32>? = nil) {
        self.fixture.transaction { transaction in
            if let hole = hole {
                transaction.addHole(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: hole)
            }
            let _ = transaction.addMessages(ids.map(self.message), location: .Random)
        }
    }

    /// A fill: stores `ids` and removes `hole` in one transaction.
    private func fill(_ ids: [Int32], closing hole: ClosedRange<Int32>) {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages(ids.map(self.message), location: .Random)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: hole)
        }
    }

    /// The view at the bottom of the chat, as an open chat's, with the ids it is handed.
    private func observeBottom(keeping keptIds: [Int32] = []) -> PostboxFixture.Recorder<(MessageHistoryView, ViewUpdateType)> {
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: self.chat.id, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: Set(keptIds.map(self.messageId))) |> map { ($0.0, $0.1) })
    }

    private func ids(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }
    }

    private func waitForReportedHole(containing id: Int32, in holes: PostboxFixture.Recorder<MessageHistoryHolesView>) -> Bool {
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline {
            let reported = holes.values.last?.entries.contains(where: { entry in
                guard case let .peer(hole) = entry.hole, hole.peerId == self.chat.id, case .everywhere = entry.space else {
                    return false
                }
                switch entry.direction {
                case let .aroundId(anchor):
                    return anchor == self.messageId(id)
                case let .range(start, end):
                    return min(start.id, end.id) <= id && id <= max(start.id, end.id)
                }
            }) ?? false
            if reported {
                return true
            }
            Thread.sleep(forTimeInterval: 0.05)
        }
        return false
    }

    /// A view at the bottom showing 1 to 5; one transaction adds a hole 6 to 8 and stores 9: the view shows 1 to 5. A
    /// fill of 8 alone leaves 6 and 7 holed, so 8 and 9 stay out; the fill of 6 and 7 brings both in.
    func testAnOpenViewHoldsBackAMessageBeyondANewHole() {
        self.storeFilledHistory()
        let recorder = self.observeBottom()
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), Array(1 ... 5))

        self.store([9], hole: 6 ... 8)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 2).last!.0), Array(1 ... 5), "the view shows 9 beside 5 over the hole 6...8")

        self.fill([8], closing: 8 ... 8)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 3).last!.0), Array(1 ... 5), "the view shows 8 beside 5 over the hole 6...7")

        self.fill([6, 7], closing: 6 ... 7)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 4).last!.0), Array(1 ... 9))
    }

    /// A too-long answer's shape: its hole covers its own lower message, stored with it. Nothing is missing between what
    /// the view shows and the answer's top, so both show: only an id under the hole and not stored holds a message back.
    func testAMessageAboveAStoredOneUnderTheHoleIsShown() {
        self.storeFilledHistory()
        let recorder = self.observeBottom()
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), Array(1 ... 5))

        self.store([6, 7], hole: 6 ... 6)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 2).last!.0), Array(1 ... 7))
    }

    /// A message stored in order (no hole below it) is shown at once, with nothing loading.
    func testAnOpenChatTakesInOrderMessagesWithoutLoading() {
        self.storeFilledHistory()
        let recorder = self.observeBottom()
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), Array(1 ... 5))

        self.store([6])
        let view = recorder.waitForValues(count: 2).last!.0
        XCTAssertEqual(self.ids(view), Array(1 ... 6))
        XCTAssertFalse(view.isLoading)
    }

    /// The view the chat makes anew after a hole 3 to 4 lands under what it showed, handed 1 to 5: all of them shown.
    func testAHoldBackKeepsWhatTheViewShows() {
        self.storeFilledHistory()
        self.store([], hole: 3 ... 4)
        let view = self.observeBottom(keeping: Array(1 ... 5)).waitForValues(count: 1).last!.0
        XCTAssertEqual(self.ids(view), Array(1 ... 5))
    }

    /// The view the chat makes anew at the bottom, handed 1 to 5, after 9 was stored over a hole 6 to 8 and 8 filled
    /// alone: 8 and 9 lie beyond the hole 6...7 from what it was handed, so it shows 1 to 5, and the hole is still
    /// reported for its fill.
    func testANewViewHandedWhatTheChatShowedHoldsBackTheNewerMessages() {
        self.storeFilledHistory()
        self.store([9], hole: 6 ... 8)
        self.fill([8], closing: 8 ... 8)
        let holes = self.fixture.observe(self.fixture.postbox.messageHistoryHolesView())
        let view = self.observeBottom(keeping: Array(1 ... 5)).waitForValues(count: 1).last!.0
        XCTAssertEqual(self.ids(view), Array(1 ... 5), "the new view shows 8 and 9 beside 5 over the hole 6...7")
        XCTAssertTrue(self.waitForReportedHole(containing: 7, in: holes), "the hole is not reported for its fill: \(holes.values.last?.entries ?? [])")
    }

    /// The view the chat makes anew, handed 1 to 5 under a hole 1 to 6 with 7 stored above it, holds 7 back. 6, stored
    /// afterwards inside the hole (a thread's fill below the anchor adds no hole of its own), is clipped by the hole: it
    /// is not shown, so 7 stays back too until the fill brings both (truth seed 10, after a thread open).
    func testAMessageTheViewClipsUnderAHoleStillHoldsTheNewerOnesBack() {
        self.storeFilledHistory()
        self.store([7], hole: 1 ... 6)
        let recorder = self.observeBottom(keeping: Array(1 ... 5))
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), Array(1 ... 5))

        self.store([6])
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 2).last!.0), Array(1 ... 5), "the view shows 7 beside 5 over 6, which the hole clips")

        self.fill([], closing: 1 ... 6)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 3).last!.0), Array(1 ... 7))
    }

    /// The block grows with what the view shows while a hole added under it stands: a view showing nothing (2 and 4 under
    /// the hole 1...4) takes a too-long answer's top, 14, over the hole 7...13 it adds, and shows 14; then 7 is stored
    /// inside that hole (a thread's fill): 7 stays back, as 8...13 may be missing between it and 14, until the fill of
    /// the hole brings them (truth seed 211, core path, after a too-long answer with a thread's view open).
    func testAMessageStoredBelowWhatTheViewShowsOverAHoleAddedUnderItIsHeldBack() {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([2, 4].map(self.message), location: .Random)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 5 ... (Int32.max - 1))
        }
        let recorder = self.observeBottom()
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), [])

        self.store([14], hole: 7 ... 13)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 2).last!.0), [14])

        self.store([7])
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 3).last!.0), [14], "the view shows 7 beside 14 over the missing 8...13")

        self.fill(Array(8 ... 13), closing: 7 ... 13)
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 4).last!.0), Array(7 ... 14))
    }
}
