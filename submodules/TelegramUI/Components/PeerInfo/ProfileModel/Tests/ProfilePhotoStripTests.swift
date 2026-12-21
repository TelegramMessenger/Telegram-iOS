import XCTest
import CoreGraphics
@testable import ProfileModel

/// The expanded photo's page strip (the photos' position lines) sits under the status bar; on a Dynamic Island it sat
/// 1.5 pt under the island's bottom, too close (the user, 2026-11-17): it keeps 6 pt from a cutout.
final class ProfilePhotoStripTests: XCTestCase {
    /// Simulator B, an iPhone 18 Pro: the island ends at 50.67 (14 + 36.67), the status bar is 54 pt.
    func test_aDynamicIslandLeavesSixPointsAboveTheStrip() {
        XCTAssertEqual(profilePhotoStripY(statusBarHeight: 54.0, cutoutBottom: 14.0 + 110.0 / 3.0), 14.0 + 110.0 / 3.0 + 6.0, accuracy: 0.001)
    }

    /// A notch ends well above today's place (status bar 47, notch 30 tall): unchanged.
    func test_aNotchKeepsTodaysPlace() {
        XCTAssertEqual(profilePhotoStripY(statusBarHeight: 47.0, cutoutBottom: 30.0), 44.0, accuracy: 0.001)
    }

    /// No cutout: today's rule, 2 pt under a short status bar, 3 pt into a tall one.
    func test_noCutoutKeepsTodaysPlace() {
        XCTAssertEqual(profilePhotoStripY(statusBarHeight: 20.0, cutoutBottom: nil), 22.0, accuracy: 0.001)
        XCTAssertEqual(profilePhotoStripY(statusBarHeight: 44.0, cutoutBottom: nil), 41.0, accuracy: 0.001)
    }
}
