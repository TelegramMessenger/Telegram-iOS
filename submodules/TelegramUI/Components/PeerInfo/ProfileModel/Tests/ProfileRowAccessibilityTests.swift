import XCTest
@testable import ProfileModel

/// A card row is one VoiceOver element (its label and value), so what sits inside it — the trailing icon (the QR code,
/// a gift) and the bio's "more" — is offered as custom actions, beside the row's menu (today exposes them as elements
/// of their own: `PeerInfoScreenLabeledValueItem`'s icon and expand buttons).
final class ProfileRowAccessibilityTests: XCTestCase {
    func test_rowAccessibility_usernameRow_offersQrCodeAndMenu() {
        XCTAssertEqual(profileRowAccessibilityActions(hasTappableIcon: true, isCollapsed: false, hasMenu: true), [.icon, .menu])
    }

    func test_rowAccessibility_collapsedBio_offersMoreAndMenu() {
        XCTAssertEqual(profileRowAccessibilityActions(hasTappableIcon: false, isCollapsed: true, hasMenu: true), [.expand, .menu])
        // Once expanded, "more" is gone.
        XCTAssertEqual(profileRowAccessibilityActions(hasTappableIcon: false, isCollapsed: false, hasMenu: true), [.menu])
    }

    func test_rowShowsMore_onlyWhenSomethingIsHidden() {
        // A bio short enough to fit carries a collapse but hides nothing: no "more", seen or spoken.
        XCTAssertFalse(profileRowShowsMore(isExpanded: false, isTruncated: false, collapsedLength: 12, fullLength: 12))
        // Cut to its first lines, or truncated by the layout: "more".
        XCTAssertTrue(profileRowShowsMore(isExpanded: false, isTruncated: false, collapsedLength: 120, fullLength: 300))
        XCTAssertTrue(profileRowShowsMore(isExpanded: false, isTruncated: true, collapsedLength: 300, fullLength: 300))
        // Expanded for good.
        XCTAssertFalse(profileRowShowsMore(isExpanded: true, isTruncated: true, collapsedLength: 120, fullLength: 300))
    }

    func test_rowAccessibility_plainRows_offerNothingExtra() {
        // An action row (its icon is a picture) and a row without a menu.
        XCTAssertEqual(profileRowAccessibilityActions(hasTappableIcon: false, isCollapsed: false, hasMenu: false), [])
    }
}
