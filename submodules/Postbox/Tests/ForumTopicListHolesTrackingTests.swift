import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A topic-list view's hole is tracked as soon as the view is added. Adding a saved-messages index view tracked nothing
/// until the next transaction that changed something, so a saved-messages list opened on a quiet account was not asked
/// for (TelegramCore's M5c, L-9); a forum's thread index view was tracked at once.
final class ForumTopicListHolesTrackingTests: XCTestCase {
    func testCombinedViewsTrackHistoryAndListHolesOnlyWhileNeeded() {
        let fixture = PostboxFixture(name: "CombinedViewHolesTrackingTests")
        defer { fixture.close() }
        let peerId = MessageHistoryTableFixture.peerId(920)
        fixture.transaction { transaction in
            transaction.addHole(peerId: peerId, threadId: nil, namespace: 0, space: .everywhere, range: 1 ... 100)
        }
        let history = fixture.observe(fixture.postbox.messageHistoryHolesView())
        let topics = fixture.observe(fixture.postbox.forumTopicListHolesView())
        history.waitForValues(count: 1)
        topics.waitForValues(count: 1)

        func subscribe(_ keys: [PostboxViewKey]) -> Disposable {
            let ready = self.expectation(description: "combined view")
            let disposable = fixture.postbox.combinedView(keys: keys).start(next: { _ in
                ready.fulfill()
            })
            self.wait(for: [ready], timeout: 5.0)
            return disposable
        }

        let key = PostboxViewKey.historyView(.init(
            peerId: peerId, threadId: nil, clipHoles: false, trackHoles: true, anchor: .upperBound,
            appendMessagesFromTheSameGroup: false, namespaces: .just([0]), count: 15
        ))
        let both = subscribe([key, .savedMessagesIndex(peerId: peerId)])
        XCTAssertEqual(history.values.last?.entries.count, 1)
        XCTAssertEqual(topics.values.last?.entries.first?.peerId, peerId)

        // The second view still needs the same history, but no longer needs the list.
        let historyOnly = subscribe([key])
        both.dispose()
        fixture.queue.sync {}
        XCTAssertEqual(history.values.last?.entries.count, 1)
        XCTAssertEqual(topics.values.last?.entries.count, 0)

        historyOnly.dispose()
        fixture.queue.sync {}
        XCTAssertEqual(history.values.last?.entries.count, 0)
    }

    func testAddingASavedMessagesIndexViewTracksItsHole() {
        let fixture = PostboxFixture(name: "ForumTopicListHolesTrackingTests")
        defer {
            fixture.close()
        }
        let peerId = MessageHistoryTableFixture.peerId(920)
        let holes = fixture.observe(fixture.postbox.forumTopicListHolesView())
        holes.waitForValues(count: 1)

        let _ = fixture.observe(fixture.postbox.combinedView(keys: [.savedMessagesIndex(peerId: peerId)]))
        let deadline = Date().addingTimeInterval(2.0)
        while Date() < deadline && !holes.values.contains(where: { view in view.entries.contains(where: { $0.peerId == peerId }) }) {
            Thread.sleep(forTimeInterval: 0.02)
        }

        XCTAssertTrue(holes.values.contains(where: { view in view.entries.contains(where: { $0.peerId == peerId && $0.index == nil }) }), "the saved-messages list's hole was not tracked when its view was added")
    }
}
