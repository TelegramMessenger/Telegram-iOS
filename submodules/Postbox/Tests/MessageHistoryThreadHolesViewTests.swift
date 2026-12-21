import Foundation
import XCTest
@testable import Postbox

/// `PostboxViewKey.messageHistoryThreadHoles`: one thread's stored holes and newest stored message, read again as they
/// change (TelegramCore's comment-thread views take their holes from it).
final class MessageHistoryThreadHolesViewTests: XCTestCase {
    private var fixture: PostboxFixture!
    private let namespace = MessageHistoryTableFixture.messageNamespace

    override func setUp() {
        super.setUp()
        self.fixture = PostboxFixture(name: "thread-holes-view", seedConfiguration: MessageHistoryTableFixture.makeSeedConfiguration(threadHoles: true))
    }

    override func tearDown() {
        self.fixture.close()
        self.fixture = nil
        super.tearDown()
    }

    private var peer: PeerId {
        return MessageHistoryTableFixture.peerId(1)
    }

    private func key(_ threadId: Int64) -> PostboxViewKey {
        return .messageHistoryThreadHoles(peerId: self.peer, threadId: threadId, namespace: self.namespace)
    }

    private func store(_ id: Int32, threadId: Int64) {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            let _ = transaction.addMessages([MessageHistoryTableFixture.storeMessage(id: MessageId(peerId: peer, namespace: namespace, id: id), timestamp: id, threadId: threadId)], location: .Random)
        }
    }

    /// A thread filled to its end (no hole) gains a message and a hole: the view shows each as it comes, and nothing of
    /// another thread.
    func testTheViewFollowsTheThreadsHolesAndNewestMessage() {
        let (peer, namespace) = (self.peer, self.namespace)
        self.fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let views = self.fixture.observe(self.key(5), as: MessageHistoryThreadHolesView.self)
        let first = views.waitForValues(count: 1).last
        XCTAssertEqual(first?.holes, IndexSet())
        XCTAssertNil(first?.newestId)

        self.store(7, threadId: 5)
        XCTAssertEqual(views.waitForValues(count: 2).last?.newestId, 7)

        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 5, namespace: namespace, space: .everywhere, range: 3 ... 6)
        }
        XCTAssertEqual(views.waitForValues(count: 3).last?.holes, IndexSet(integersIn: 3 ... 6))

        self.store(9, threadId: 6)
        self.fixture.transaction { transaction -> Void in
            transaction.addHole(peerId: peer, threadId: 6, namespace: namespace, space: .everywhere, range: 1 ... 8)
        }
        self.store(8, threadId: 5)
        let last = views.waitForValues(count: 4).last
        XCTAssertEqual(last?.newestId, 8)
        XCTAssertEqual(last?.holes, IndexSet(integersIn: 3 ... 6), "another thread's hole reached the view")
    }

    /// The view of a thread whose hole index is not initialized reads no holes and does not initialize it (the first read
    /// writes it as one hole).
    func testTheViewDoesNotInitializeTheThreadsHoleIndex() {
        let views = self.fixture.observe(self.key(5), as: MessageHistoryThreadHolesView.self)
        XCTAssertNil(views.waitForValues(count: 1).last?.holes)
        let (peer, namespace) = (self.peer, self.namespace)
        let holes = self.fixture.transaction { transaction -> IndexSet in
            return transaction.getThreadIndexHoles(peerId: peer, threadId: 5, namespace: namespace)
        }
        XCTAssertEqual(holes, IndexSet(integersIn: 1 ..< Int(Int32.max)), "the thread's first read did not make it one hole")
    }
}
