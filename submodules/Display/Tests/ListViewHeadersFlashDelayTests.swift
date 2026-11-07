import XCTest
@testable import Display

/// How long a list keeps its sticky headers after it stops scrolling: a forum's topic pills, stacked under the dates, stay
/// long enough to be tapped; other lists keep the short delay.
final class ListViewHeadersFlashDelayTests: XCTestCase {
    func test_plainHeaders_keepTheShortDelay() {
        XCTAssertEqual(listViewHeadersFlashDelay(hasStackedHeaders: false), 0.3)
    }

    func test_stackedHeaders_stayLongEnoughToTap() {
        XCTAssertEqual(listViewHeadersFlashDelay(hasStackedHeaders: true), listViewStackedHeadersFlashDelay)
        XCTAssertGreaterThanOrEqual(listViewStackedHeadersFlashDelay, 1.5)
    }
}
