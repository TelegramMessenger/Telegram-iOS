import Foundation
import UIKit
import XCTest
@testable import TelegramCallsUI

/// Pins where the participant list takes touches: the list scrolls on beneath the screen's control buttons (its bottom
/// inset, under the bottom shadow), but a row there is a backdrop only. A tap on a control, a disabled one included (the
/// speaker button on iPad, which has a single audio output), or between controls must never reach a row behind it.
final class VideoChatParticipantsListTouchFrameTests: XCTestCase {
    private func itemLayout(containerSize: CGSize, layout: VideoChatParticipantsComponent.Layout) -> VideoChatParticipantsComponent.ItemLayout {
        return VideoChatParticipantsComponent.ItemLayout(
            containerSize: containerSize,
            layout: layout,
            isUIHidden: false,
            expandedInsets: UIEdgeInsets(),
            safeInsets: UIEdgeInsets(),
            gridItemCount: 0,
            listItemCount: 30,
            listItemHeight: 56.0,
            listTrailingItemHeights: []
        )
    }

    func testSingleColumnListStopsTakingTouchesAboveTheControls() {
        // Phone or iPad portrait: one centred column, the controls in a row along the bottom.
        let containerSize = CGSize(width: 402.0, height: 874.0)
        let layout = VideoChatParticipantsComponent.Layout(
            leftInset: 16.0,
            rightInset: 16.0,
            videoColumn: nil,
            mainColumn: VideoChatParticipantsComponent.Layout.Column(width: 402.0, insets: UIEdgeInsets(top: 100.0, left: 16.0, bottom: 230.0, right: 16.0)),
            columnSpacing: 14.0,
            isMainColumnHidden: false
        )
        let itemLayout = self.itemLayout(containerSize: containerSize, layout: layout)

        XCTAssertEqual(itemLayout.scrollClippingFrame.maxY, containerSize.height, "the list itself scrolls on beneath the controls")
        XCTAssertEqual(itemLayout.listTouchFrame, CGRect(x: 16.0, y: 100.0, width: 370.0, height: 874.0 - 100.0 - 230.0))
        XCTAssertTrue(itemLayout.listTouchFrame.contains(CGPoint(x: 200.0, y: 400.0)))
        XCTAssertFalse(itemLayout.listTouchFrame.contains(CGPoint(x: 60.0, y: 760.0)), "a control's position must not reach a row")
    }

    func testTwoColumnListStopsTakingTouchesAboveTheControls() {
        // iPad landscape with video: the list column on the right, the controls in a row below it.
        let containerSize = CGSize(width: 1180.0, height: 820.0)
        let layout = VideoChatParticipantsComponent.Layout(
            leftInset: 16.0,
            rightInset: 16.0,
            videoColumn: VideoChatParticipantsComponent.Layout.Column(width: 778.0, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 20.0, right: 0.0)),
            mainColumn: VideoChatParticipantsComponent.Layout.Column(width: 356.0, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 200.0, right: 0.0)),
            columnSpacing: 14.0,
            isMainColumnHidden: false
        )
        let itemLayout = self.itemLayout(containerSize: containerSize, layout: layout)

        XCTAssertEqual(itemLayout.listTouchFrame, CGRect(x: 808.0, y: 100.0, width: 356.0, height: 820.0 - 100.0 - 200.0))
        XCTAssertFalse(itemLayout.listTouchFrame.contains(CGPoint(x: 840.0, y: 760.0)), "the speaker button's position must not reach a row")
    }

    func testListBesideSideControlsTakesTouchesToTheBottom() {
        // Phone landscape: the controls stand in a column at the side, nothing covers the list's bottom.
        let containerSize = CGSize(width: 874.0, height: 402.0)
        let layout = VideoChatParticipantsComponent.Layout(
            leftInset: 18.0,
            rightInset: 120.0,
            videoColumn: VideoChatParticipantsComponent.Layout.Column(width: 382.0, insets: UIEdgeInsets(top: 60.0, left: 0.0, bottom: 14.0, right: 0.0)),
            mainColumn: VideoChatParticipantsComponent.Layout.Column(width: 340.0, insets: UIEdgeInsets(top: 60.0, left: 0.0, bottom: 0.0, right: 0.0)),
            columnSpacing: 14.0,
            isMainColumnHidden: false
        )
        let itemLayout = self.itemLayout(containerSize: containerSize, layout: layout)

        XCTAssertEqual(itemLayout.listTouchFrame, itemLayout.scrollClippingFrame)
    }
}
