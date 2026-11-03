import XCTest
import CoreGraphics
import ChatMessageItemCommon

/// The loading placeholder hands over to loaded messages only once their rows are on screen: a placeholder that faded
/// out before the rows were shown left the chat empty for a moment (a forum topic, issue #113). Any other hand-off (an
/// empty chat, or loading again) happens at once, and a wait never outlasts the timeout.
final class ChatLoadingPlaceholderHandOffTests: XCTestCase {
    private let bounds = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)

    func testMessagesWithoutDisplayedRowsKeepThePlaceholder() {
        XCTAssertFalse(chatLoadingPlaceholderMayHandOff(awaitsRows: true, displayedRowFrames: [], historyBounds: self.bounds, waitedSeconds: 0.0))
    }

    func testMessagesWithADisplayedRowHandOff() {
        let row = CGRect(x: 0.0, y: 700.0, width: 402.0, height: 60.0)
        XCTAssertTrue(chatLoadingPlaceholderMayHandOff(awaitsRows: true, displayedRowFrames: [row], historyBounds: self.bounds, waitedSeconds: 0.0))
    }

    func testRowsOutsideTheHistoryKeepThePlaceholder() {
        let above = CGRect(x: 0.0, y: -200.0, width: 402.0, height: 60.0)
        let empty = CGRect(x: 0.0, y: 400.0, width: 402.0, height: 0.0)
        XCTAssertFalse(chatLoadingPlaceholderMayHandOff(awaitsRows: true, displayedRowFrames: [above, empty], historyBounds: self.bounds, waitedSeconds: 0.1))
    }

    func testTheWaitEndsAtTheTimeout() {
        XCTAssertFalse(chatLoadingPlaceholderMayHandOff(awaitsRows: true, displayedRowFrames: [], historyBounds: self.bounds, waitedSeconds: chatLoadingPlaceholderHandOffTimeout - 0.01))
        XCTAssertTrue(chatLoadingPlaceholderMayHandOff(awaitsRows: true, displayedRowFrames: [], historyBounds: self.bounds, waitedSeconds: chatLoadingPlaceholderHandOffTimeout))
    }

    func testAHandOffThatAwaitsNoRowsHappensAtOnce() {
        XCTAssertTrue(chatLoadingPlaceholderMayHandOff(awaitsRows: false, displayedRowFrames: [], historyBounds: self.bounds, waitedSeconds: 0.0))
    }
}

/// Loading again keeps a placeholder that is shown, but replaces one that is already handing over: that one is fading
/// out and is removed when its fade ends, so kept, the history would reload with no placeholder (issue #113).
final class ChatLoadingPlaceholderOnLoadingTests: XCTestCase {
    func testNoPlaceholderIsCreated() {
        XCTAssertEqual(chatLoadingPlaceholderActionOnLoading(.none), .create)
    }

    func testAShownPlaceholderIsKept() {
        XCTAssertEqual(chatLoadingPlaceholderActionOnLoading(.shown), .keep)
    }

    func testAPlaceholderHandingOverIsReplaced() {
        XCTAssertEqual(chatLoadingPlaceholderActionOnLoading(.handingOver), .replace)
    }
}
