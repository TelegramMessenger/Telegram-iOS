import Foundation
import UIKit
import XCTest
import Display
@testable import TelegramCallsUI

/// Pins which windows get the video chat's wide layout (video and participants side by side, or a fixed-width column,
/// with the call controls in a column on the right on a phone) instead of the phone's portrait one (video on top,
/// participants below, controls at the bottom).
///
/// iPhone Duo's unfolded portrait window is 669pt wide, more than the single column's maximum, and it took the wide
/// layout: the participants column was left about 207pt beside the video and the controls, and clipped names and the
/// invite rows (#321). Only that window leaves the wide layout; every other device keeps the rule "wider than the
/// single column", an iPad mini included, whose profile's device type is a phone's.
final class VideoChatWideLayoutTests: XCTestCase {
    private func isWide(_ width: CGFloat, _ height: CGFloat, _ deviceMetrics: DeviceMetrics) -> Bool {
        let size = CGSize(width: width, height: height)
        return VideoChatScreenComponent.isWideLayout(availableSize: size, deviceMetrics: deviceMetrics)
    }

    func testDuoUnfoldedPortraitTakesThePhoneLayout() {
        XCTAssertFalse(isWide(669.0, 951.0, .iPhoneDuo))
    }

    func testDuoFoldedPortraitTakesThePhoneLayout() {
        XCTAssertFalse(isWide(466.0, 678.0, .iPhoneDuo))
    }

    func testDuoLandscapeKeepsTheWideLayout() {
        // Unfolded landscape, then folded landscape.
        XCTAssertTrue(isWide(951.0, 669.0, .iPhoneDuo))
        XCTAssertTrue(isWide(678.0, 466.0, .iPhoneDuo))
    }

    func testDuoWindowOtherThanTheInnerScreenKeepsTheWidthRule() {
        // A portrait-shaped window wider than the single column that does not fill the inner screen (a resized scene).
        XCTAssertTrue(isWide(640.0, 669.0, .iPhoneDuo))
    }

    func testOnlyTheDuosProfileLeavesTheWideLayoutAtTheInnerScreensSize() {
        // Another device's profile, or the generic one a window gets when no profile matches its screen, keeps the
        // width rule at 669x951.
        XCTAssertTrue(isWide(669.0, 951.0, .iPhone18Pro))
        let generic = DeviceMetrics.unknown(
            screenSize: CGSize(width: 669.0, height: 951.0),
            statusBarHeight: 20.0,
            onScreenNavigationHeight: 20.0,
            screenCornerRadius: 39.0
        )
        XCTAssertTrue(isWide(669.0, 951.0, generic))
    }

    func testPhoneIsUnchanged() {
        XCTAssertFalse(isWide(402.0, 874.0, .iPhone18Pro))
        XCTAssertTrue(isWide(874.0, 402.0, .iPhone18Pro))
        // iPhone SE in landscape: not wider than the single column's maximum.
        XCTAssertFalse(isWide(568.0, 320.0, .iPhone5))
    }

    func testSingleColumnMaximumIsNotWide() {
        XCTAssertFalse(isWide(620.0, 400.0, .iPhone18Pro))
        XCTAssertTrue(isWide(621.0, 400.0, .iPhone18Pro))
    }

    func testIPadMiniKeepsTheWideLayout() {
        // Both iPad mini profiles are typed as phones (`DeviceMetrics.type`), so a device-type rule would have given
        // their portrait the phone's layout.
        XCTAssertTrue(isWide(744.0, 1133.0, .iPadMini6thGen))
        XCTAssertTrue(isWide(1133.0, 744.0, .iPadMini6thGen))
        XCTAssertTrue(isWide(744.0, 1133.0, .iPadMini))
        XCTAssertTrue(isWide(1133.0, 744.0, .iPadMini))
    }

    func testTabletIsUnchanged() {
        // Portrait and landscape, then a half-screen Split View pane in landscape and Slide Over.
        XCTAssertTrue(isWide(834.0, 1194.0, .iPadPro11Inch))
        XCTAssertTrue(isWide(1194.0, 834.0, .iPadPro11Inch))
        XCTAssertTrue(isWide(678.0, 1024.0, .iPadPro))
        XCTAssertFalse(isWide(320.0, 1024.0, .iPadPro))
    }
}

/// The single column on iPhone Duo's unfolded portrait screen spans the window as on other phones' portrait, rather
/// than the wide layout's fixed-width column (#321).
final class VideoChatUnfoldedPortraitSingleColumnTests: XCTestCase {
    func testUnfoldedPortraitSpansTheWindow() {
        let layout = VideoChatScreenComponent.singleColumnLayout(availableWidth: 669.0, isWideLayout: false, leftInset: 16.0, rightInset: 16.0)
        XCTAssertEqual(layout.width, 669.0)
        XCTAssertEqual(layout.sideInsets.left, 16.0)
        XCTAssertEqual(layout.sideInsets.right, 16.0)
    }
}

/// The expanded video's pin control, at its top right, keeps clear of iPhone Duo's unfolded-portrait status island
/// (134x82 at the top right) now that unfolded portrait takes the single column (#321): the video starts below the island
/// and the screen's top row, a conference's encryption key included, not at the compact status bar height of a top bar
/// beside the island (16).
final class VideoChatParticipantsExpandedInsetsTests: XCTestCase {
    private func insets(isTwoColumnLayout: Bool, isTwoColumnSidebarHidden: Bool = false, statusBarHeight: CGFloat, fullStatusBarHeight: CGFloat, navigationHeight: CGFloat = 74.0) -> UIEdgeInsets {
        return VideoChatScreenComponent.participantsExpandedInsets(
            isTwoColumnLayout: isTwoColumnLayout,
            isTwoColumnSidebarHidden: isTwoColumnSidebarHidden,
            navigationHeight: navigationHeight,
            fullStatusBarHeight: fullStatusBarHeight,
            safeInsets: UIEdgeInsets(top: statusBarHeight, left: 0.0, bottom: 14.0, right: 0.0),
            singleColumnBottomInset: 180.0
        )
    }

    func testDuoUnfoldedPortraitSingleColumnStaysBelowTheIsland() {
        // The top row ends at 74 (16 + 2 + 56), above the island's bottom.
        let result = insets(isTwoColumnLayout: false, statusBarHeight: 16.0, fullStatusBarHeight: 82.0, navigationHeight: 74.0)
        XCTAssertEqual(result.top, 82.0)
        XCTAssertEqual(result.bottom, 180.0)
    }

    func testDuoUnfoldedPortraitConferenceStaysBelowTheEncryptionKey() {
        // A conference: the key (31pt) and its spacing (16pt) under the 72pt row reach below the island.
        let result = insets(isTwoColumnLayout: false, statusBarHeight: 16.0, fullStatusBarHeight: 82.0, navigationHeight: 72.0 + 31.0 + 16.0)
        XCTAssertEqual(result.top, 119.0)
    }

    func testPhoneConferenceIsUnchanged() {
        // On other phones the expanded video starts at the status bar and covers the top row and the key.
        let result = insets(isTwoColumnLayout: false, statusBarHeight: 62.0, fullStatusBarHeight: 62.0, navigationHeight: 62.0 + 2.0 + 56.0 - 2.0 + 31.0 + 16.0)
        XCTAssertEqual(result.top, 62.0)
    }

    func testPhoneSingleColumnIsUnchanged() {
        let result = insets(isTwoColumnLayout: false, statusBarHeight: 62.0, fullStatusBarHeight: 62.0)
        XCTAssertEqual(result, UIEdgeInsets(top: 62.0, left: 0.0, bottom: 180.0, right: 0.0))
    }

    func testTwoColumnIsUnchanged() {
        XCTAssertEqual(insets(isTwoColumnLayout: true, statusBarHeight: 24.0, fullStatusBarHeight: 24.0), UIEdgeInsets(top: 74.0, left: 14.0, bottom: 14.0, right: 14.0))
        XCTAssertEqual(insets(isTwoColumnLayout: true, isTwoColumnSidebarHidden: true, statusBarHeight: 16.0, fullStatusBarHeight: 82.0).top, 82.0)
    }
}
