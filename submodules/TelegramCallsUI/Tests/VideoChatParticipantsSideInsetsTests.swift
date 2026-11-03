import Foundation
import UIKit
import XCTest
@testable import TelegramCallsUI

/// Pins the participants column's horizontal layout in the single-column (portrait) group call: the video grid, the
/// participant rows and the invite row keep to the column's own left and right insets.
///
/// On iPhone Duo's folded portrait screen (466pt wide, an 84pt side strip on the right) the insets differ. One inset
/// used for both sides took the strip's 84pt off the left edge as well, squeezing the tiles and rows into the middle
/// (#140). With equal insets, every other phone, the layout is the same as before.
final class VideoChatParticipantsSideInsetsTests: XCTestCase {
    private func makeItemLayout(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, safeInsets: UIEdgeInsets) -> VideoChatParticipantsComponent.ItemLayout {
        let layout = VideoChatParticipantsComponent.Layout(
            leftInset: leftInset,
            rightInset: rightInset,
            videoColumn: nil,
            mainColumn: VideoChatParticipantsComponent.Layout.Column(
                width: width,
                insets: UIEdgeInsets(top: 120.0, left: leftInset, bottom: 160.0, right: rightInset)
            ),
            columnSpacing: 14.0,
            isMainColumnHidden: false
        )
        return VideoChatParticipantsComponent.ItemLayout(
            containerSize: CGSize(width: width, height: 678.0),
            layout: layout,
            isUIHidden: false,
            expandedInsets: UIEdgeInsets(top: safeInsets.top, left: safeInsets.left, bottom: 160.0, right: safeInsets.right),
            safeInsets: safeInsets,
            gridItemCount: 3,
            listItemCount: 2,
            listItemHeight: 52.0,
            listTrailingItemHeights: [56.0]
        )
    }

    /// The horizontal extent of everything in the column, in the screen's coordinates.
    private func contentExtents(_ itemLayout: VideoChatParticipantsComponent.ItemLayout) -> [ClosedRange<CGFloat>] {
        var frames: [CGRect] = []
        for index in 0 ..< 3 {
            frames.append(itemLayout.gridItemFrame(at: index))
        }
        for index in 0 ..< 2 {
            frames.append(itemLayout.listItemFrame(at: index))
        }
        frames.append(itemLayout.listTrailingItemFrame(index: 0))
        return frames.map { frame in
            let minX = itemLayout.listFrame.minX + frame.minX
            return minX ... minX + frame.width
        }
    }

    func testFoldedPortraitColumnKeepsToEachSidesInset() {
        // iPhone Duo, folded portrait: no left safe inset, the 84pt strip on the right.
        let itemLayout = self.makeItemLayout(width: 466.0, leftInset: 16.0, rightInset: 84.0, safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 14.0, right: 84.0))

        let extents = self.contentExtents(itemLayout)
        XCTAssertEqual(extents.map(\.lowerBound).min(), 16.0)
        XCTAssertEqual(extents.map(\.upperBound).max(), 382.0)
        // A full grid row and a list row both span the column from 16 to 382.
        XCTAssertEqual(itemLayout.listFrame.minX + itemLayout.gridItemFrame(at: 0).minX, 16.0)
        XCTAssertEqual(itemLayout.listFrame.minX + itemLayout.gridItemFrame(at: 1).maxX, 382.0)
        XCTAssertEqual(itemLayout.listFrame.minX + itemLayout.listItemFrame(at: 0).minX, 16.0)
        XCTAssertEqual(itemLayout.listFrame.minX + itemLayout.listItemFrame(at: 0).maxX, 382.0)
        XCTAssertEqual(itemLayout.listFrame.minX + itemLayout.listTrailingItemFrame(index: 0).maxX, 382.0)

        XCTAssertEqual(itemLayout.scrollClippingFrame.minX, 16.0)
        XCTAssertEqual(itemLayout.scrollClippingFrame.maxX, 382.0)
    }

    func testEqualInsetsKeepTheSymmetricLayout() {
        // iPhone 18 Pro, portrait.
        let itemLayout = self.makeItemLayout(width: 402.0, leftInset: 16.0, rightInset: 16.0, safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0))

        XCTAssertEqual(itemLayout.listFrame, CGRect(x: 0.0, y: 0.0, width: 402.0, height: 678.0))
        XCTAssertEqual(itemLayout.gridItemFrame(at: 0), CGRect(x: 16.0, y: 0.0, width: 183.0, height: 180.0))
        XCTAssertEqual(itemLayout.gridItemFrame(at: 1), CGRect(x: 203.0, y: 0.0, width: 183.0, height: 180.0))
        // The last row's single item spans the row.
        XCTAssertEqual(itemLayout.gridItemFrame(at: 2), CGRect(x: 16.0, y: 184.0, width: 370.0, height: 180.0))
        XCTAssertEqual(itemLayout.listItemFrame(at: 1), CGRect(x: 16.0, y: 52.0, width: 370.0, height: 52.0))
        XCTAssertEqual(itemLayout.listTrailingItemFrame(index: 0), CGRect(x: 16.0, y: 104.0, width: 370.0, height: 56.0))
        XCTAssertEqual(itemLayout.scrollClippingFrame, CGRect(x: 16.0, y: 120.0, width: 370.0, height: 558.0))
    }
}

/// Pins the screen's side of #140: the single column takes each side's own inset, not the larger one on both sides.
final class VideoChatSingleColumnLayoutTests: XCTestCase {
    func testFoldedPortraitTakesEachSidesInset() {
        // iPhone Duo, folded portrait: max(0, 16) on the left, the 84pt strip on the right.
        let layout = VideoChatScreenComponent.singleColumnLayout(availableWidth: 466.0, maxSingleColumnWidth: 620.0, leftInset: 16.0, rightInset: 84.0)
        XCTAssertEqual(layout.width, 466.0)
        XCTAssertEqual(layout.sideInsets.left, 16.0)
        XCTAssertEqual(layout.sideInsets.right, 84.0)
    }

    func testPhonePortraitIsUnchanged() {
        let layout = VideoChatScreenComponent.singleColumnLayout(availableWidth: 402.0, maxSingleColumnWidth: 620.0, leftInset: 16.0, rightInset: 16.0)
        XCTAssertEqual(layout.width, 402.0)
        XCTAssertEqual(layout.sideInsets.left, 16.0)
        XCTAssertEqual(layout.sideInsets.right, 16.0)
    }

    func testWideScreenKeepsTheFixedWidthColumn() {
        let layout = VideoChatScreenComponent.singleColumnLayout(availableWidth: 874.0, maxSingleColumnWidth: 620.0, leftInset: 64.0, rightInset: 104.0)
        XCTAssertEqual(layout.width, 420.0)
        XCTAssertEqual(layout.sideInsets.left, 0.0)
        XCTAssertEqual(layout.sideInsets.right, 0.0)
    }
}
