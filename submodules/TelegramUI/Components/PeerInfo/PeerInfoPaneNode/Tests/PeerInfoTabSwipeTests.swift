import XCTest
import UIKit
import PeerInfoPaneNode

/// Where an interactive swipe between the profile's tabs is heading (the profile reads it for the chat tabs' wallpaper).
/// `transitionFraction` is the container's translation over its width:
/// negative brings in the next tab.
final class PeerInfoTabSwipeTests: XCTestCase {
    private let panes: [PeerInfoPaneKey] = [.media, .savedMessages, .files]

    func testADragLeftSwipesTowardTheNextTab() {
        XCTAssertEqual(peerInfoTabSwipe(availablePanes: self.panes, currentKey: .savedMessages, transitionFraction: -0.25), PeerInfoTabSwipe(neighbour: .files, fraction: 0.25))
    }

    func testADragRightSwipesTowardThePreviousTab() {
        XCTAssertEqual(peerInfoTabSwipe(availablePanes: self.panes, currentKey: .savedMessages, transitionFraction: 0.4), PeerInfoTabSwipe(neighbour: .media, fraction: 0.4))
    }

    func testNoSwipeAtRest() {
        XCTAssertNil(peerInfoTabSwipe(availablePanes: self.panes, currentKey: .savedMessages, transitionFraction: 0.0))
    }

    func testNoSwipePastTheEnds() {
        XCTAssertNil(peerInfoTabSwipe(availablePanes: self.panes, currentKey: .files, transitionFraction: -0.3))
    }

    func testTheChatTabsAreSavedAndPolls() {
        XCTAssertTrue(PeerInfoPaneKey.savedMessages.isChat)
        XCTAssertTrue(PeerInfoPaneKey.polls.isChat)
        XCTAssertFalse(PeerInfoPaneKey.savedMessagesChats.isChat)
        XCTAssertFalse(PeerInfoPaneKey.media.isChat)
        XCTAssertFalse(PeerInfoPaneKey.groupsInCommon.isChat)
    }
}
