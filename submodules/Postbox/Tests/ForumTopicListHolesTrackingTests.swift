import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// A topic-list view's hole is tracked as soon as the view is added. Adding a saved-messages index view tracked nothing
/// until the next transaction that changed something, so a saved-messages list opened on a quiet account was not asked
/// for (TelegramCore's M5c, L-9); a forum's thread index view was tracked at once.
final class ForumTopicListHolesTrackingTests: XCTestCase {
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
