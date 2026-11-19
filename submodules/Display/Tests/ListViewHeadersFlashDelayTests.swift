import XCTest
@testable import Display

/// How long a sticky header stays after the list stops scrolling: a header stacked under another (a forum's topic pill
/// under its date) stays long enough to be tapped; the others keep the short delay.
final class ListViewHeadersFlashDelayTests: XCTestCase {
    func test_plainHeaders_keepTheShortDelay() {
        XCTAssertEqual(listViewHeaderFlashDelay(isStacked: false), 0.3)
    }

    func test_stackedHeaders_stayLongEnoughToTap() {
        XCTAssertEqual(listViewHeaderFlashDelay(isStacked: true), listViewStackedHeaderFlashDelay)
        XCTAssertGreaterThanOrEqual(listViewStackedHeaderFlashDelay, 1.5)
    }
}
