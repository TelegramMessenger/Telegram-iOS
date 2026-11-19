import XCTest
import CoreGraphics
@testable import ChatControllerInteraction

final class ChatHistoryEndScrollTests: XCTestCase {
    // A rotated list 800 high with a 100 inset at either end: the visible area runs from 100 (the list's inset at the input
    // panel) to 700 (the top of the screen), 600 high.
    private let visibleTop: CGFloat = 700.0
    private let visibleHeight: CGFloat = 600.0

    // The space the first message of a day keeps for its date header, and for a date and topic header (a forum's mixed
    // view): `ChatMessageItemLayoutConstants`' timestamp header heights.
    private let dateHeaderInset: CGFloat = 34.0
    private let dateAndTopicHeaderInset: CGFloat = 61.0

    private func landsAtTop(_ rowFrame: CGRect?, dateHeaderInset: CGFloat = 0.0, isLiveDraft: Bool = false, visibleHeight: CGFloat? = nil) -> Bool {
        return chatHistoryEndScrollLandsAtNewestMessageTop(newestMessageRowFrame: rowFrame, newestMessageDateHeaderInset: dateHeaderInset, newestMessageIsLiveDraft: isLiveDraft, visibleTop: self.visibleTop, visibleHeight: visibleHeight ?? self.visibleHeight)
    }

    private func row(top: CGFloat, height: CGFloat) -> CGRect {
        return CGRect(x: 0.0, y: top - height, width: 320.0, height: height)
    }

    // The header's space is at the row's top, its maxY in the rotated list: the message keeps the row's minY.
    func testTheMessageFrameLeavesOutTheDateHeaderAtTheRowsTop() {
        let rowFrame = self.row(top: 700.0, height: 900.0)
        let messageFrame = chatHistoryMessageFrame(rowFrame: rowFrame, dateHeaderInset: self.dateHeaderInset)
        XCTAssertEqual(messageFrame.minY, rowFrame.minY)
        XCTAssertEqual(messageFrame.maxY, 666.0)
        XCTAssertEqual(messageFrame.height, 866.0)
        XCTAssertEqual(messageFrame.width, rowFrame.width)
        XCTAssertEqual(chatHistoryMessageFrame(rowFrame: rowFrame, dateHeaderInset: 0.0), rowFrame)
    }

    // A streamed reply still coming in (a live draft) is read at the newest edge it grows past, not from its start: the
    // button takes the reader there in one tap, as it does in an agent chat while the reply streams.
    func testALiveDraftNewestMessageGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 900.0), isLiveDraft: true))
        XCTAssertFalse(self.landsAtTop(self.row(top: -300.0, height: 900.0), isLiveDraft: true))
        XCTAssertFalse(self.landsAtTop(nil, isLiveDraft: true))
    }

    // After a scroll aimed at the newest message's top before its height was known: a message that fits, or a live draft,
    // goes on to the end.
    func testTheLandingGoesOnToTheEndForAMessageThatFitsOrALiveDraft() {
        XCTAssertTrue(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 400.0, newestMessageIsLiveDraft: false, visibleHeight: self.visibleHeight))
        XCTAssertFalse(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 900.0, newestMessageIsLiveDraft: false, visibleHeight: self.visibleHeight))
        XCTAssertTrue(chatHistoryEndScrollGoesOnToTheEnd(newestMessageHeight: 900.0, newestMessageIsLiveDraft: true, visibleHeight: self.visibleHeight))
    }

    func testANewestMessageNotLoadedLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(nil))
    }

    // None of it is on screen: its top is below the visible area.
    func testATallNewestMessageBelowTheVisibleAreaLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(self.row(top: -300.0, height: 900.0)))
        // Just off the visible area, at the input panel.
        XCTAssertTrue(self.landsAtTop(self.row(top: 99.0, height: 900.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 100.0, height: 900.0)))
        // Rounding at the visible area's edge.
        XCTAssertTrue(self.landsAtTop(self.row(top: 100.5, height: 900.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 101.0, height: 900.0)))
    }

    // The first message of a day: its row's top is its date header's, above the message. The header alone on screen
    // does not show any of the message.
    func testATallNewestMessageWhoseDateHeaderAloneIsVisibleLandsAtItsTop() {
        XCTAssertTrue(self.landsAtTop(self.row(top: 130.0, height: 900.0), dateHeaderInset: self.dateHeaderInset))
        XCTAssertFalse(self.landsAtTop(self.row(top: 140.0, height: 900.0), dateHeaderInset: self.dateHeaderInset))
        XCTAssertTrue(self.landsAtTop(self.row(top: 160.0, height: 900.0), dateHeaderInset: self.dateAndTopicHeaderInset))
        XCTAssertFalse(self.landsAtTop(self.row(top: 170.0, height: 900.0), dateHeaderInset: self.dateAndTopicHeaderInset))
    }

    // Some of it is already on screen (#162): one tap goes to the end, not a few points to its start and a second tap to
    // the end.
    func testATallNewestMessagePartlyOnScreenGoesToTheEnd() {
        // Its top near the bottom of the visible area.
        XCTAssertFalse(self.landsAtTop(self.row(top: 101.5, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 102.0, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 150.0, height: 900.0)))
        // Near the top.
        XCTAssertFalse(self.landsAtTop(self.row(top: 680.0, height: 900.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 698.0, height: 900.0)))
        // Above it: scrolled into the message.
        XCTAssertFalse(self.landsAtTop(self.row(top: 1000.0, height: 900.0)))
    }

    // Landed by the first tap, the row's top at the top of the visible area: the second goes to the end.
    func testATallNewestMessageLandedAtItsTopGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0)))
        // Rounding of the landing.
        XCTAssertFalse(self.landsAtTop(self.row(top: 699.5, height: 900.0)))
        // With the date header at the top.
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0), dateHeaderInset: self.dateHeaderInset))
    }

    // A visible area no taller than the date header (landscape, the keyboard and a reply panel up) shows none of the
    // message once the first tap has landed: the second still goes to the end, and does not land at the top again.
    func testATallNewestMessageLandedInAVisibleAreaNoTallerThanItsHeaderGoesToTheEnd() {
        let visibleHeight: CGFloat = 50.0
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0), dateHeaderInset: self.dateAndTopicHeaderInset, visibleHeight: visibleHeight))
        XCTAssertFalse(self.landsAtTop(self.row(top: 699.5, height: 900.0), dateHeaderInset: self.dateAndTopicHeaderInset, visibleHeight: visibleHeight))
        XCTAssertFalse(self.landsAtTop(self.row(top: 700.0, height: 900.0), dateHeaderInset: self.dateHeaderInset, visibleHeight: 30.0))
        // Before the landing it still lands at the top: the header alone is on screen there.
        XCTAssertTrue(self.landsAtTop(self.row(top: 690.0, height: 900.0), dateHeaderInset: self.dateAndTopicHeaderInset, visibleHeight: visibleHeight))
        // And with none of the row on screen.
        XCTAssertTrue(self.landsAtTop(self.row(top: 640.0, height: 900.0), visibleHeight: visibleHeight))
    }

    func testANewestMessageThatFitsGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 200.0)))
        XCTAssertFalse(self.landsAtTop(self.row(top: 300.0, height: 600.0)))
        // Below the visible area too.
        XCTAssertFalse(self.landsAtTop(self.row(top: 50.0, height: 600.0)))
        XCTAssertTrue(self.landsAtTop(self.row(top: 50.0, height: 601.0)))
    }

    // A first message of a day that fits without its date header's space fits: it goes to the end in one tap, rather than
    // landing with the header at the top and its last points under the input panel.
    func testANewestMessageThatFitsWithoutItsDateHeaderGoesToTheEnd() {
        XCTAssertFalse(self.landsAtTop(self.row(top: 50.0, height: 624.0), dateHeaderInset: self.dateHeaderInset))
        XCTAssertFalse(self.landsAtTop(self.row(top: 50.0, height: 661.0), dateHeaderInset: self.dateAndTopicHeaderInset))
        // The same row without a header does not fit.
        XCTAssertTrue(self.landsAtTop(self.row(top: 50.0, height: 624.0)))
        // Nor does a message taller than the visible area by itself.
        XCTAssertTrue(self.landsAtTop(self.row(top: 50.0, height: 635.0), dateHeaderInset: self.dateHeaderInset))
    }

    func testFitsVisibleArea() {
        XCTAssertTrue(chatHistoryMessageFitsVisibleArea(height: 600.0, visibleHeight: 600.0))
        XCTAssertFalse(chatHistoryMessageFitsVisibleArea(height: 600.5, visibleHeight: 600.0))
    }
}
