import XCTest
import CoreGraphics
@testable import ChatControllerInteraction

final class ChatHistoryEndScrollTests: XCTestCase {
    // A rotated list 800 high with a 100 inset at either end: the visible area runs from 100 (the input panel) to 700 (the
    // top of the screen), 600 high.
    private let visibleTop: CGFloat = 700.0
    private let visibleHeight: CGFloat = 600.0

    private func landsAtTop(_ frame: CGRect?) -> Bool {
        return chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: frame, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight)
    }

    private func row(top: CGFloat, height: CGFloat) -> CGRect {
        return CGRect(x: 0.0, y: top - height, width: 320.0, height: height)
    }

    // A streamed reply still coming in (a live draft) is read at the newest edge it grows past, not from its start: the
    // button takes the reader there in one tap, as it does in an agent chat while the reply streams.
    func testALiveDraftNewestMessageGoesToTheEnd() {
        XCTAssertFalse(chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: self.row(top: 300.0, height: 900.0), newestMessageIsLiveDraft: true, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight))
        XCTAssertFalse(chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: nil, newestMessageIsLiveDraft: true, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight))
    }

    // After a scroll aimed at the newest message's top before its height was known: a row that fits, or a live draft,
    // goes on to the end.
    func testTheLandingGoesOnToTheEndForARowThatFitsOrALiveDraft() {
        XCTAssertTrue(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 400.0, newestMessageIsLiveDraft: false, visibleHeight: self.visibleHeight))
        XCTAssertFalse(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 900.0, newestMessageIsLiveDraft: false, visibleHeight: self.visibleHeight))
        XCTAssertTrue(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 900.0, newestMessageIsLiveDraft: true, visibleHeight: self.visibleHeight))
    }

    func testANewestMessageNotLoadedLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(nil))
    }

    // Its start is not on screen: below the input panel.
    func testATallNewestMessageWhoseTopIsBelowTheVisibleAreaLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(self.row(top: -300.0, height: 900.0)))
        // Just off screen, under the input panel.
        XCTAssertTrue(self.landsAtTop(self.row(top: 99.0, height: 900.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 100.0, height: 900.0)))
        // Rounding at the input panel's edge.
        XCTAssertTrue(self.landsAtTop(self.row(top: 100.5, height: 900.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 101.0, height: 900.0)))
    }

    // The first message of a day: its row's top (the rotated list's maxY) is its date header's, 34 above the message.
    func testATallNewestMessageWhoseDateHeaderAloneIsVisibleLandsAtItsTop() {
        XCTAssertTrue(chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: self.row(top: 130.0, height: 900.0), newestMessageDateHeaderInset: 34.0, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight))
        XCTAssertFalse(chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: self.row(top: 140.0, height: 900.0), newestMessageDateHeaderInset: 34.0, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight))
        // Landed by the first tap, with the header at the top: the second goes to the end.
        XCTAssertFalse(chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageFrame: self.row(top: 700.0, height: 900.0), newestMessageDateHeaderInset: 34.0, visibleTop: self.visibleTop, visibleHeight: self.visibleHeight))
    }

    // Its start is already on screen (#162): one tap goes to the end, not a few points to the start and a second tap
    // to the end.
    func testATallNewestMessageWhoseTopIsVisibleNearTheBottomGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 101.5, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 102.0, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 150.0, height: 900.0)))
    }

    func testATallNewestMessageWhoseTopIsVisibleNearTheTopGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 680.0, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 698.0, height: 900.0)))
    }

    func testATallNewestMessageWhoseTopIsReachedGoesToTheEnd() {
        // Landed by the first tap: the second goes to the end.
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0)))
        // Rounding of the landing.
        XCTAssertFalse(self.landsAtTop(self.row(top: 699.5, height: 900.0)))
        // Scrolled into it.
        XCTAssertFalse(self.landsAtTop(self.row(top: 1000.0, height: 900.0)))
    }

    func testANewestMessageThatFitsGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 200.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 600.0)))
        // Below the visible area too.
        XCTAssertFalse(self.landsAtTop(self.row(top: 50.0, height: 600.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 50.0, height: 601.0)))
    }

    func testFitsVisibleArea() {
        XCTAssertTrue(chatHistoryRowFitsVisibleArea(height: 600.0, visibleHeight: 600.0))
        XCTAssertFalse(chatHistoryRowFitsVisibleArea(height: 600.5, visibleHeight: 600.0))
    }
}
