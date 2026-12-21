import XCTest
import UIKit
import SwiftSignalKit
@testable import Display

/// A root installed while an opaque controller covers the window's top layer (the SIM-binding block shown at launch,
/// before the account's root is installed; a context replaced under it) is hidden from VoiceOver, as one already there
/// when the cover came is.
final class WindowRootAccessibilityTests: XCTestCase {
    func testARootInstalledUnderAnOpaqueCoverIsHiddenFromVoiceOver() {
        // Plain views, not a UIWindow: a window made in a hostless test brings a window scene whose invalidation, once
        // the window is gone, traps in BackBoardServices after the last test (signal 5).
        let containerView = UIView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))
        let hostView = WindowHostView(
            containerView: containerView,
            eventView: containerView,
            isRotating: { false },
            systemUserInterfaceStyle: .single(.light),
            currentInterfaceOrientation: { .portrait },
            updateSupportedInterfaceOrientations: { _ in },
            updateDeferScreenEdgeGestures: { _ in },
            updatePrefersOnScreenNavigationHidden: { _ in },
            updateStatusBar: { _, _, _ in }
        )
        let window = Window1(hostView: hostView, statusBarHost: nil)
        let firstRoot = ViewController(navigationBarPresentationData: nil)
        window.viewController = firstRoot

        let cover = ViewController(navigationBarPresentationData: nil)
        cover.presentedOverCoveringView = true
        cover.isOpaqueWhenInOverlay = true
        window.present(cover, on: PresentationSurfaceLevel(rawValue: 4))
        XCTAssertTrue(firstRoot.displayNode.accessibilityElementsHidden, "the cover does not hide the root it came over")

        let root = ViewController(navigationBarPresentationData: nil)
        window.viewController = root

        XCTAssertTrue(root.displayNode.accessibilityElementsHidden, "VoiceOver reaches the root installed under the cover")
    }
}
