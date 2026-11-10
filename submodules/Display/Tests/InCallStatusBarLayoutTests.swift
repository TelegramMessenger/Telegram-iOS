import XCTest
import UIKit
@testable import Display

/// The layout the navigation controller lays its screens out in below the in-call status bar (a call, a joined voice
/// chat or live stream). iPhone Duo, unfolded portrait (#178): the bar spans the top as tall as the status island, so the
/// island is inside the bar and a top bar is laid out below the bar, as on other phones, not beside the island over it.
final class InCallStatusBarLayoutTests: XCTestCase {
    private func layout(size: CGSize, safeInsets: UIEdgeInsets, corners: ContainerViewLayoutCorners, statusBarHeight: CGFloat?, deviceMetrics: DeviceMetrics = .iPhoneDuo) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(), safeInsets: safeInsets, reservedCorners: corners, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: statusBarHeight, inputHeight: nil, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    func test_unfoldedPortrait_islandInsideTheBar_topBarBelowTheBar() {
        let island = CGSize(width: 134.0, height: 82.0)
        let l = self.layout(size: CGSize(width: 669.0, height: 951.0), safeInsets: UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: island, bottomLeft: nil, bottomRight: nil), statusBarHeight: 82.0)
        XCTAssertEqual(l.navigationBarStatusBarHeight, 16.0)

        let below = l.belowInCallStatusBar(height: 82.0)
        XCTAssertEqual(below.statusBarHeight, 82.0)
        XCTAssertEqual(below.reservedCorners, .none)
        XCTAssertNil(below.topBarStatusIsland)
        XCTAssertEqual(below.navigationBarStatusBarHeight, 82.0)
        XCTAssertEqual(below.navigationBarTrailingButtonsInset, 0.0)
        XCTAssertEqual(below.safeInsets, l.safeInsets)
    }

    func test_foldedPortrait_blockReachesBelowTheBar_kept() {
        let block = CGSize(width: 84.0, height: 170.0)
        let l = self.layout(size: CGSize(width: 466.0, height: 678.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: block, bottomLeft: nil, bottomRight: nil), statusBarHeight: 0.0)
        let below = l.belowInCallStatusBar(height: 40.0)
        XCTAssertEqual(below.statusBarHeight, 40.0)
        XCTAssertEqual(below.reservedCorners.topRight, block)
        XCTAssertEqual(below.navigationBarStatusBarHeight, 40.0)
    }

    func test_unfoldedLandscape_blockReachesBelowTheBar_kept() {
        let block = CGSize(width: 84.0, height: 120.0)
        let l = self.layout(size: CGSize(width: 951.0, height: 669.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: block, bottomLeft: nil, bottomRight: nil), statusBarHeight: 20.0)
        let below = l.belowInCallStatusBar(height: 40.0)
        XCTAssertEqual(below.statusBarHeight, 40.0)
        XCTAssertEqual(below.reservedCorners.topRight, block)
    }

    func test_foldedLandscapeLeft_bottomBlock_kept() {
        let block = CGSize(width: 84.0, height: 82.0)
        let l = self.layout(size: CGSize(width: 678.0, height: 466.0), safeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0), corners: ContainerViewLayoutCorners(topLeft: nil, topRight: nil, bottomLeft: nil, bottomRight: block), statusBarHeight: 0.0)
        let below = l.belowInCallStatusBar(height: 82.0)
        XCTAssertEqual(below.reservedCorners.bottomRight, block)
    }

    func test_otherPhones_onlyTheStatusBarHeight() {
        let l = self.layout(size: CGSize(width: 402.0, height: 874.0), safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0), corners: .none, statusBarHeight: 62.0, deviceMetrics: .iPhone18Pro)
        var expected = l
        expected.statusBarHeight = 82.0
        XCTAssertEqual(l.belowInCallStatusBar(height: 82.0), expected)
    }
}
