import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A comment thread's view (`.external(.thread)`, its holes otherwise from its input) holds a newer comment back as a peer
/// view does (the no-hidden-gap design's R6): a hole of its thread added after it was made, with a comment stored beyond
/// it in the same transaction, keeps the comment out until the hole is removed.
final class MessageHistoryExternalThreadViewHoldBackTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let namespace = MessageHistoryTableFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "external-thread-hold-back", seedConfiguration: MessageHistoryTableFixture.makeSeedConfiguration(threadHoles: true))
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    private func comment(_ id: Int32) -> StoreMessage {
        return MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: self.peer, namespace: self.namespace, id: id), timestamp: id * 10, threadId: 5)
    }

    private func ids(_ view: MessageHistoryView) -> [Int32] {
        return view.entries.map { $0.message.id.id }
    }

    func testACommentThreadViewHoldsBackACommentBeyondANewHole() {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages((1 ... 5).map(self.comment), location: .Random)
            transaction.closeHistoryRange(peerId: peer, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let input = MessageHistoryViewExternalInput(content: .thread(peerId: peer, id: 5, holes: [:]), maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
        let views = self.fixture.observe(self.fixture.postbox.aroundMessageHistoryViewForLocation(.thread(peerId: peer, threadId: 5, data: .single(input)), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: []) |> map { $0.0 })
        XCTAssertEqual(self.ids(views.waitForValues(count: 1).last!), Array(1 ... 5))

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 6 ... 8)
            let _ = transaction.addMessages([self.comment(9)], location: .Random)
        }
        XCTAssertEqual(self.ids(views.waitForValues(count: 2).last!), Array(1 ... 5), "the view shows 9 beside 5 over the thread's hole 6...8")

        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 6 ... 8)
        }
        XCTAssertEqual(self.ids(views.waitForValues(count: 3).last!), [1, 2, 3, 4, 5, 9])
    }
}
