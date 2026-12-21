import XCTest
import UIKit
@testable import Display

/// A navigation controller presented over the covering view (the SIM-binding block) keeps the low-level presentations
/// of its own controllers; everything else goes to the window as before, so the hidden app's later presentations land
/// under it.
final class WindowPresentationRouteTests: XCTestCase {
    func testOnlyALowLevelFromACoveringNavigationStaysInIt() {
        XCTAssertEqual(windowPresentationRoute(level: .root, presenterIsInCoveringNavigation: true), .coveringNavigationOverlay)
        for rawValue: Int32 in [1, 2, 3] {
            XCTAssertEqual(windowPresentationRoute(level: PresentationSurfaceLevel(rawValue: rawValue), presenterIsInCoveringNavigation: true), .coveringNavigationOverlay, "level \(rawValue)")
        }
        XCTAssertEqual(windowPresentationRoute(level: PresentationSurfaceLevel(rawValue: 4), presenterIsInCoveringNavigation: true), .window)
        XCTAssertEqual(windowPresentationRoute(level: .root, presenterIsInCoveringNavigation: false), .window)
        for rawValue: Int32 in [1, 2, 3, 4, 5] {
            XCTAssertEqual(windowPresentationRoute(level: PresentationSurfaceLevel(rawValue: rawValue), presenterIsInCoveringNavigation: false), .window, "level \(rawValue)")
        }
    }
}
