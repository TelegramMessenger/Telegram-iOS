import XCTest
import CoreGraphics
@testable import DualVideoMessageCamera

/// The recording screen lays its bottom controls out in the chat's input row: the row of the panel's buttons, which
/// keeps the panel's side insets, not the panel's frame, which is the window's width.
final class DualVideoMessageInputRowTests: XCTestCase {
    func testRunsFromTheAttachButtonToTheVideoButton() {
        // A 402 pt phone: the attach button 26 pt in, the video button's right edge 26 pt from the right.
        let row = DualVideoMessageCameraScreen.Host.inputRow(
            attachButton: CGRect(x: 26.0, y: 806.0, width: 40.0, height: 40.0),
            field: CGRect(x: 72.0, y: 806.0, width: 258.0, height: 40.0),
            videoButtonCenter: CGPoint(x: 356.0, y: 826.0)
        )
        XCTAssertEqual(row, CGRect(x: 26.0, y: 806.0, width: 350.0, height: 40.0))
    }

    func testStartsAtTheFieldWithoutAnAttachButton() {
        let row = DualVideoMessageCameraScreen.Host.inputRow(
            attachButton: nil,
            field: CGRect(x: 26.0, y: 806.0, width: 304.0, height: 40.0),
            videoButtonCenter: CGPoint(x: 356.0, y: 826.0)
        )
        XCTAssertEqual(row, CGRect(x: 26.0, y: 806.0, width: 350.0, height: 40.0))
    }

    func testIsOnTheVideoButtonUnderATallField() {
        // A field of three lines: the attach pill and the field are taller, the video button stays at the bottom.
        let row = DualVideoMessageCameraScreen.Host.inputRow(
            attachButton: CGRect(x: 26.0, y: 762.0, width: 40.0, height: 84.0),
            field: CGRect(x: 72.0, y: 762.0, width: 258.0, height: 84.0),
            videoButtonCenter: CGPoint(x: 356.0, y: 826.0)
        )
        XCTAssertEqual(row, CGRect(x: 26.0, y: 806.0, width: 350.0, height: 40.0))
    }

    private let keyboardUpHost = DualVideoMessageCameraScreen.Host(
        sourceRect: CGRect(x: 336.0, y: 500.0, width: 40.0, height: 40.0),
        inputRow: CGRect(x: 26.0, y: 500.0, width: 350.0, height: 40.0),
        chatArea: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0),
        attachRect: CGRect(x: 26.0, y: 500.0, width: 40.0, height: 40.0),
        attachIcon: nil,
        controlColumnTop: 120.0
    )

    /// The keyboard went down under the screen (its send menu's "Set a Reminder" takes it down, or the picker would be
    /// under it): the bar, the video button and the attach button go down with the panel, the column's top (a corner
    /// of the screen) stays.
    func testMovesWithTheInputPanelWhenTheKeyboardGoesDown() {
        let host = self.keyboardUpHost.movedWithInputPanel(
            from: CGRect(x: 0.0, y: 490.0, width: 402.0, height: 60.0),
            to: CGRect(x: 0.0, y: 796.0, width: 402.0, height: 60.0),
            chatArea: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        )
        XCTAssertEqual(host.inputRow, CGRect(x: 26.0, y: 806.0, width: 350.0, height: 40.0))
        XCTAssertEqual(host.sourceRect, CGRect(x: 336.0, y: 806.0, width: 40.0, height: 40.0))
        XCTAssertEqual(host.attachRect, CGRect(x: 26.0, y: 806.0, width: 40.0, height: 40.0))
        XCTAssertEqual(host.controlColumnTop, 120.0)
        XCTAssertEqual(host.chatArea, CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0))
    }

    /// The panel's bottom is the row's: a panel grown taller over the same bottom (a longer field) moves nothing.
    func testStaysWhenThePanelKeepsItsBottom() {
        let host = self.keyboardUpHost.movedWithInputPanel(
            from: CGRect(x: 0.0, y: 490.0, width: 402.0, height: 60.0),
            to: CGRect(x: 0.0, y: 446.0, width: 402.0, height: 104.0),
            chatArea: CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        )
        XCTAssertEqual(host.inputRow, self.keyboardUpHost.inputRow)
        XCTAssertEqual(host.sourceRect, self.keyboardUpHost.sourceRect)
        XCTAssertEqual(host.attachRect, self.keyboardUpHost.attachRect)
    }

    /// The chat's pane is the chat's as it is now, and a chat without an attach button has none to move.
    func testTakesTheChatsPaneAndKeepsNoAttachButton() {
        var keyboardUp = self.keyboardUpHost
        keyboardUp.attachRect = nil
        let host = keyboardUp.movedWithInputPanel(
            from: CGRect(x: 0.0, y: 490.0, width: 402.0, height: 60.0),
            to: CGRect(x: 0.0, y: 796.0, width: 402.0, height: 60.0),
            chatArea: CGRect(x: 320.0, y: 0.0, width: 704.0, height: 1366.0)
        )
        XCTAssertNil(host.attachRect)
        XCTAssertEqual(host.chatArea, CGRect(x: 320.0, y: 0.0, width: 704.0, height: 1366.0))
    }
}
