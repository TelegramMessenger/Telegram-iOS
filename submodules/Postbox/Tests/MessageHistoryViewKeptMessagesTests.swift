import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A hole added under an open chat (a channel's too-long answer, a reset) leaves the open view as it is: a loaded view
/// clips nothing by a hole added after it was made. The update is a `.FillHole` one, and the chat answers it by making
/// a new view around what it shows, which takes the hole from the table: with its anchor inside, it is empty and
/// loading until the hole is filled, and the chat blinks empty. `keepingMessageIdsUnderHoles` is how the chat hands the
/// new view the messages it was showing: a hole never clips them, and the view still reports the hole for its fill.
final class MessageHistoryViewKeptMessagesTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let chat = FixturePeer(id: MessageHistoryTableFixture.peerId(720), title: "channel")

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "MessageHistoryViewKeptMessagesTests")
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
        return MessageHistoryTableFixture.messageId(peer: 720, id: id)
    }

    private func message(_ id: Int32) -> StoreMessage {
        return StoreMessage(id: self.messageId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: id * 10, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post \(id)", attributes: [], media: [])
    }

    /// Posts 1 to 9, filled: the fixture's whole-history hole is removed.
    private func storeFilledHistory(_ ids: [Int32] = Array(1 ... 9)) {
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages(ids.map(self.message), location: .Random)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }

    /// A channel's too-long answer without an anchor: a hole from 1 to just below the dialog's top message (9).
    private func addTooLongHole() {
        self.fixture.transaction { transaction in
            transaction.addHole(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... 8)
        }
    }

    /// The view the chat makes around post 5 (a navigation to it), with the ids it hands over.
    private func observeAround(keeping keptIds: [Int32] = []) -> PostboxFixture.Recorder<(MessageHistoryView, ViewUpdateType)> {
        let anchor = MessageIndex(id: self.messageId(5), timestamp: 50)
        return self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: self.chat.id, threadId: nil), anchor: .index(anchor), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: Set(keptIds.map(self.messageId))) |> map { ($0.0, $0.1) })
    }

    private func ids(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }
    }

    private func waitForReportedHole(peerHoleContaining id: Int32, in holes: PostboxFixture.Recorder<MessageHistoryHolesView>) -> Bool {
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

    // MARK: why the chat blinks

    func testAnOpenViewKeepsItsEntriesAndReportsTheNewHoleAsAFill() {
        self.storeFilledHistory()
        let recorder = self.observeAround()
        XCTAssertEqual(self.ids(recorder.waitForValues(count: 1).last!.0), Array(1 ... 9))

        self.addTooLongHole()
        let (view, updateType) = recorder.waitForValues(count: 2).last!
        XCTAssertEqual(self.ids(view), Array(1 ... 9))
        XCTAssertEqual(updateType, .FillHole)
    }

    func testANewViewOverTheHoleIsEmpty() {
        self.storeFilledHistory()
        self.addTooLongHole()
        let view = self.observeAround().waitForValues(count: 1).last!.0
        XCTAssertTrue(view.isLoading)
        XCTAssertTrue(view.entries.isEmpty)
    }

    // MARK: the messages the chat hands over

    func testANewViewKeepsTheMessagesItIsGivenUnderTheHole() {
        self.storeFilledHistory()
        self.addTooLongHole()
        let view = self.observeAround(keeping: Array(1 ... 9)).waitForValues(count: 1).last!.0
        XCTAssertFalse(view.isLoading)
        XCTAssertEqual(self.ids(view), Array(1 ... 9))
    }

    func testTheKeptMessagesStillReportTheHoleForItsFill() {
        self.storeFilledHistory()
        self.addTooLongHole()
        let holes = self.fixture.observe(self.fixture.postbox.messageHistoryHolesView())
        let recorder = self.observeAround(keeping: Array(1 ... 9))
        let _ = recorder.waitForValues(count: 1)
        XCTAssertTrue(self.waitForReportedHole(peerHoleContaining: 5, in: holes), "the hole under the kept messages is not reported for its fill: \(holes.values.last?.entries ?? [])")
    }

    /// Only what the chat showed is kept: a post stored under the hole since stays clipped.
    func testMessagesNotHandedOverStayClipped() {
        self.storeFilledHistory([1, 2, 3, 5, 6, 7, 8, 9])
        self.addTooLongHole()
        self.fixture.transaction { transaction in
            let _ = transaction.addMessages([self.message(4)], location: .Random)
        }
        let view = self.observeAround(keeping: [1, 2, 3, 5, 6, 7, 8, 9]).waitForValues(count: 1).last!.0
        XCTAssertEqual(self.ids(view), [1, 2, 3, 5, 6, 7, 8, 9])
    }

    func testADeletionRemovesAKeptMessage() {
        self.storeFilledHistory()
        self.addTooLongHole()
        let recorder = self.observeAround(keeping: Array(1 ... 9))
        let _ = recorder.waitForValues(count: 1)

        self.fixture.transaction { transaction in
            transaction.deleteMessages([self.messageId(3)], forEachMedia: nil)
        }
        let view = recorder.waitForValues(count: 2).last!.0
        XCTAssertFalse(view.isLoading)
        XCTAssertEqual(self.ids(view), [1, 2, 4, 5, 6, 7, 8, 9])
    }

    /// The hole's fill: a post deleted while the channel was behind goes, and the hole is removed.
    func testTheFillReplacesTheKeptMessages() {
        self.storeFilledHistory()
        self.addTooLongHole()
        let recorder = self.observeAround(keeping: Array(1 ... 9))
        let _ = recorder.waitForValues(count: 1)

        self.fixture.transaction { transaction in
            transaction.deleteMessages([self.messageId(6)], forEachMedia: nil)
            transaction.closeHistoryRange(peerId: self.chat.id, threadId: nil, namespace: self.namespace, space: .everywhere, range: 1 ... 8)
        }
        let view = recorder.waitForValues(count: 2).last!.0
        XCTAssertFalse(view.isLoading)
        XCTAssertEqual(self.ids(view), [1, 2, 3, 4, 5, 7, 8, 9])
    }
}
