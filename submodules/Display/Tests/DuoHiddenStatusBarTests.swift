import XCTest
import UIKit
@testable import Display

/// iPhone Duo: while the app hides the status bar (a context menu, a media viewer), the system reports the status corner
/// without the status: only the camera's block (measured on the simulator, folded portrait: the 84x174 block becomes
/// 84x82). The window keeps the corner it had with the status bar shown, so the layout behind the overlay stays still
/// (#147: on the unfolded screen it shifted up).
final class DuoHiddenStatusBarTests: XCTestCase {
    private let cover = CGSize(width: 466.0, height: 678.0)
    private let inner = CGSize(width: 669.0, height: 951.0)
    private let coverCamera = CGRect(x: 399.67, y: 29.33, width: 37.0, height: 37.0)

    private func corners(topLeft: CGSize? = nil, topRight: CGSize? = nil, bottomLeft: CGSize? = nil, bottomRight: CGSize? = nil) -> ContainerViewLayoutCorners {
        return ContainerViewLayoutCorners(topLeft: topLeft, topRight: topRight, bottomLeft: bottomLeft, bottomRight: bottomRight)
    }

    private func coverPortrait(_ reports: IPhoneDuoShownStatusBarReports, block: CGFloat, isSettled: Bool = true, isStatusBarHidden: Bool, time: Double = 100.0) -> (safeInsets: UIEdgeInsets?, corners: ContainerViewLayoutCorners) {
        _ = reports.updateStatusBarHidden(isStatusBarHidden, time: time)
        return reports.reservedArea(windowSize: self.cover, orientation: .portrait, systemSafeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 84.0), systemOcclusions: [
            self.coverCamera,
            CGRect(x: 382.0, y: 0.0, width: 84.0, height: block)
        ], isSettled: isSettled, time: time)
    }

    // The measured report.

    func test_coverPortrait_hidden_keepsTheShownBlock() {
        let reports = IPhoneDuoShownStatusBarReports()
        let shown = self.coverPortrait(reports, block: 174.0, isStatusBarHidden: false)
        XCTAssertEqual(shown.corners, self.corners(topRight: CGSize(width: 84.0, height: 174.0)))

        let hidden = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: true)
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 84.0, height: 174.0)))
        XCTAssertEqual(hidden.safeInsets, UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0))
    }

    func test_coverPortrait_shownAgain_followsTheSystemOnceSettled() {
        let reports = IPhoneDuoShownStatusBarReports()
        _ = self.coverPortrait(reports, block: 174.0, isStatusBarHidden: false, time: 10.0)
        _ = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: true, time: 11.0)
        XCTAssertTrue(reports.updateStatusBarHidden(false, time: 12.0))
        let shown = self.coverPortrait(reports, block: 180.0, isStatusBarHidden: false, time: 12.0 + iPhoneDuoShownStatusBarSettleDelay)
        XCTAssertEqual(shown.corners, self.corners(topRight: CGSize(width: 84.0, height: 180.0)))
    }

    func test_coverPortrait_shownAgain_lateHiddenReport_keepsTheShownBlock() {
        // Measured: the first layout pass after the status bar returns (8ms later) still has the camera-only block.
        let reports = IPhoneDuoShownStatusBarReports()
        _ = self.coverPortrait(reports, block: 174.0, isStatusBarHidden: false, time: 10.0)
        _ = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: true, time: 11.0)
        XCTAssertTrue(reports.updateStatusBarHidden(false, time: 12.0))
        let late = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: false, time: 12.008)
        XCTAssertEqual(late.corners, self.corners(topRight: CGSize(width: 84.0, height: 174.0)))
    }

    // A Split View pane beside the status corner (#245) keeps its block too, and before it has a shown report the
    // inner landscape's block stands in, so the side tab bar does not drop to the bottom behind the overlay.

    func test_splitViewPane_hidden_keepsTheShownBlock() {
        let reports = IPhoneDuoShownStatusBarReports()
        let pane = CGSize(width: 468.0, height: 669.0)
        let insets = UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0)
        _ = reports.updateStatusBarHidden(false, time: 10.0)
        let shown = reports.reservedArea(windowSize: pane, orientation: .landscapeLeft, systemSafeInsets: insets, systemOcclusions: [CGRect(x: 384.0, y: 0.0, width: 84.0, height: 126.0)], isSettled: true, time: 10.0)
        XCTAssertEqual(shown.corners, self.corners(topRight: CGSize(width: 84.0, height: 126.0)))

        _ = reports.updateStatusBarHidden(true, time: 11.0)
        let hidden = reports.reservedArea(windowSize: pane, orientation: .landscapeLeft, systemSafeInsets: insets, systemOcclusions: [CGRect(x: 384.0, y: 0.0, width: 84.0, height: 40.0)], isSettled: true, time: 11.0)
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 84.0, height: 126.0)))
    }

    func test_splitViewPane_hiddenBeforeAnyReport_innerLandscapeBlock() {
        let reports = IPhoneDuoShownStatusBarReports()
        _ = reports.updateStatusBarHidden(true, time: 10.0)
        let hidden = reports.reservedArea(windowSize: CGSize(width: 468.0, height: 669.0), orientation: .landscapeLeft, systemSafeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0), systemOcclusions: [CGRect(x: 384.0, y: 0.0, width: 84.0, height: 40.0)], isSettled: true, time: 10.0)
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 84.0, height: 120.0)))
    }

    func test_updateStatusBarHidden_asksForAReadOnlyWhenShownAgain() {
        let reports = IPhoneDuoShownStatusBarReports()
        XCTAssertFalse(reports.updateStatusBarHidden(false, time: 1.0))
        XCTAssertFalse(reports.updateStatusBarHidden(true, time: 2.0))
        XCTAssertFalse(reports.updateStatusBarHidden(true, time: 3.0))
        XCTAssertTrue(reports.updateStatusBarHidden(false, time: 4.0))
        XCTAssertFalse(reports.updateStatusBarHidden(false, time: 5.0))
    }

    func test_hiddenBeforeAnyShownReport_table() {
        let reports = IPhoneDuoShownStatusBarReports()
        let hidden = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: true)
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 84.0, height: 170.0)))
        XCTAssertEqual(hidden.safeInsets, UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 84.0))
    }

    func test_unsettledShownReport_notKept() {
        // Transitional (after a rotation or a fold): the table stands in, and is what a hidden status bar keeps.
        let reports = IPhoneDuoShownStatusBarReports()
        let shown = self.coverPortrait(reports, block: 174.0, isSettled: false, isStatusBarHidden: false)
        XCTAssertEqual(shown.corners, self.corners(topRight: CGSize(width: 84.0, height: 170.0)))
        let hidden = self.coverPortrait(reports, block: 82.0, isStatusBarHidden: true)
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 84.0, height: 170.0)))
    }

    func test_shownReportOfAnotherPosture_notUsed() {
        let reports = IPhoneDuoShownStatusBarReports()
        _ = self.coverPortrait(reports, block: 174.0, isStatusBarHidden: false)
        _ = reports.updateStatusBarHidden(true, time: 100.0)
        let landscape = reports.reservedArea(windowSize: CGSize(width: 678.0, height: 466.0), orientation: .landscapeRight, systemSafeInsets: UIEdgeInsets(top: 0.0, left: 84.0, bottom: 34.0, right: 0.0), systemOcclusions: [
            CGRect(x: 0.0, y: 0.0, width: 84.0, height: 40.0)
        ], isSettled: true, time: 100.0)
        XCTAssertEqual(landscape.corners, self.corners(topLeft: CGSize(width: 84.0, height: 84.0)))
        XCTAssertEqual(landscape.safeInsets, UIEdgeInsets(top: 0.0, left: 84.0, bottom: 0.0, right: 0.0))
    }

    // The unfolded screen in portrait, where the status island's inset is the top one: with the status hidden, a
    // camera-only report would lower the top inset and move the whole layout up.

    func test_innerPortrait_hiddenCameraOnlyReport_keepsTheIslandAndTopInset() {
        let reports = IPhoneDuoShownStatusBarReports()
        let shown = reports.reservedArea(windowSize: self.inner, orientation: .portraitUpsideDown, systemSafeInsets: UIEdgeInsets(top: 82.0, left: 0.0, bottom: 20.0, right: 0.0), systemOcclusions: [
            CGRect(x: 535.0, y: 0.0, width: 134.0, height: 82.0)
        ], isSettled: true, time: 100.0)
        XCTAssertEqual(shown.safeInsets, UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0))

        _ = reports.updateStatusBarHidden(true, time: 101.0)
        let hidden = reports.reservedArea(windowSize: self.inner, orientation: .portraitUpsideDown, systemSafeInsets: UIEdgeInsets(top: 44.0, left: 0.0, bottom: 20.0, right: 0.0), systemOcclusions: [
            CGRect(x: 609.0, y: 0.0, width: 60.0, height: 44.0)
        ], isSettled: true, time: 101.0)
        XCTAssertEqual(hidden.safeInsets, UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0))
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 134.0, height: 82.0)))
    }

    func test_innerPortrait_hiddenWithoutTopInset_keepsTheTopInset() {
        let reports = IPhoneDuoShownStatusBarReports()
        _ = reports.updateStatusBarHidden(true, time: 100.0)
        let hidden = reports.reservedArea(windowSize: self.inner, orientation: .portrait, systemSafeInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 0.0), systemOcclusions: [], isSettled: true, time: 100.0)
        XCTAssertEqual(hidden.safeInsets, UIEdgeInsets(top: 82.0, left: 0.0, bottom: 0.0, right: 0.0))
        XCTAssertEqual(hidden.corners, self.corners(topRight: CGSize(width: 134.0, height: 82.0)))
    }
}
