import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// `Transaction.getMessagesHistoryViewState` reads a history view once, inside the transaction. It tracks no holes:
/// the view is disposed before the transaction ends, and a hole it tracked still reached `messageHistoryHolesView`
/// for that instant, where the hole managers take it for an open view's (on TelegramCore's core path, a thread
/// opener's cache check sent a fill of the hole beside its own; M5b).
final class TransactionHistoryViewStateHolesTests: XCTestCase {
    func testAViewReadInATransactionShowsNoHole() {
        let fixture = PostboxFixture(name: "TransactionHistoryViewStateHolesTests")
        defer {
            fixture.close()
        }
        let peerId = MessageHistoryTableFixture.peerId(910)
        let namespace = PostboxFixture.messageNamespace
        fixture.transaction { transaction -> Void in
            transaction.closeHistoryRange(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            transaction.addHole(peerId: peerId, threadId: nil, namespace: namespace, space: .everywhere, range: 1 ... 100)
        }
        let holes = fixture.observe(fixture.postbox.messageHistoryHolesView())
        holes.waitForValues(count: 1)

        let isLoading = fixture.transaction { transaction -> Bool in
            let view = transaction.getMessagesHistoryViewState(input: .single(peerId: peerId, threadId: nil), ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 40, clipHoles: true, anchor: .message(MessageId(peerId: peerId, namespace: namespace, id: 50)), namespaces: .all)
            return view.isLoading
        }
        XCTAssertEqual(isLoading, true, "the read no longer sees the hole it is anchored in")
        // Views are updated as each transaction ends; one more transaction and a moment let any update of the read's
        // land.
        fixture.transaction { _ -> Void in
        }
        Thread.sleep(forTimeInterval: 0.3)

        let shown = holes.values.flatMap { $0.entries }.filter { entry in
            if case let .peer(hole) = entry.hole {
                return hole.peerId == peerId
            }
            return false
        }
        XCTAssertEqual(shown.count, 0, "a view read in a transaction showed its hole: \(shown)")
    }
}
