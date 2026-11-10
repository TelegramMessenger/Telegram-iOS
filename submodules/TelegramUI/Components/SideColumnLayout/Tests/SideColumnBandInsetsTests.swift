import XCTest
import UIKit
import Display
import SideColumnLayout

/// A bottom panel's side insets beside the column (ItemList spec, section 2.3).
final class SideColumnBandInsetsTests: XCTestCase {
    private func layout(size: CGSize, safeInsets: UIEdgeInsets, corners: ContainerViewLayoutCorners) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: .iPhoneDuo, intrinsicInsets: UIEdgeInsets(), safeInsets: safeInsets, reservedCorners: corners, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: nil, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    private var coverPortrait: ContainerViewLayout {
        return self.layout(size: CGSize(width: 466.0, height: 678.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 170.0), bottomLeft: nil, bottomRight: nil))
    }

    private var coverLandscapeLeft: ContainerViewLayout {
        return self.layout(size: CGSize(width: 678.0, height: 466.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: CGSize(width: 84.0, height: 82.0)))
    }

    func test_bandBelowTheColumn_runsIntoTheStrip() {
        XCTAssertEqual(sideColumnBandInsets(layout: self.coverPortrait, bandMinY: 600.0, bandMaxY: 644.0, column: (edge: .right, maxY: 346.0)).right, 0.0)
    }

    func test_bandReachingTheColumn_keepsTheStrip() {
        XCTAssertEqual(sideColumnBandInsets(layout: self.coverPortrait, bandMinY: 300.0, bandMaxY: 350.0, column: (edge: .right, maxY: 346.0)).right, 84.0)
    }

    func test_noColumn_bottomBlock_keepsTheStrip() {
        XCTAssertEqual(sideColumnBandInsets(layout: self.coverLandscapeLeft, bandMinY: 390.0, bandMaxY: 432.0, column: nil).right, 84.0)
    }

    private var unfoldedDetailPane: ContainerViewLayout {
        return self.layout(size: CGSize(width: 631.0, height: 669.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: CGSize(width: 84.0, height: 120.0), bottomLeft: nil, bottomRight: nil))
    }

    // The emoji / stickers / GIFs keyboard (#175): collapsed, its rows are below the status corner and the column, so it
    // spans the strip, in unfolded landscape and folded portrait.
    func test_keyboard_collapsed_spansTheStrip() {
        XCTAssertEqual(expandableBottomPanelSideInsets(layout: self.unfoldedDetailPane, height: 300.0, expandedHeight: 560.0, isExpanding: false, column: (edge: .right, maxY: 238.0)).right, 0.0)
        XCTAssertEqual(expandableBottomPanelSideInsets(layout: self.coverPortrait, height: 290.0, expandedHeight: 560.0, isExpanding: false, column: (edge: .right, maxY: 322.0)).right, 0.0)
    }

    // Expanding toward the top it reaches the status corner and keeps the strip, from the drag's start.
    func test_keyboard_expanding_keepsTheStrip() {
        XCTAssertEqual(expandableBottomPanelSideInsets(layout: self.unfoldedDetailPane, height: 300.0, expandedHeight: 560.0, isExpanding: true, column: (edge: .right, maxY: 238.0)).right, 84.0)
        XCTAssertEqual(expandableBottomPanelSideInsets(layout: self.coverPortrait, height: 290.0, expandedHeight: 560.0, isExpanding: true, column: nil).right, 84.0)
    }

    // Folded landscape-left: the bottom-right block reaches the keyboard's rows.
    func test_keyboard_bottomBlock_keepsTheStrip() {
        XCTAssertEqual(expandableBottomPanelSideInsets(layout: self.coverLandscapeLeft, height: 200.0, expandedHeight: 400.0, isExpanding: false, column: nil).right, 84.0)
    }

    // Every other device: the safe insets, whatever the state.
    func test_keyboard_noCorners_safeInsets() {
        let notched = self.layout(size: CGSize(width: 874.0, height: 402.0), safeInsets: UIEdgeInsets(top: 0.0, left: 62.0, bottom: 21.0, right: 62.0), corners: .none)
        for isExpanding in [false, true] {
            let insets = expandableBottomPanelSideInsets(layout: notched, height: 200.0, expandedHeight: 360.0, isExpanding: isExpanding, column: nil)
            XCTAssertEqual(insets.left, 62.0)
            XCTAssertEqual(insets.right, 62.0)
        }
    }
}
