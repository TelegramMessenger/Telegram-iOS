import XCTest
import AnimatedCountLabelNode
@testable import StoryFooterPanelComponent

final class StoryFooterCountSegmentTests: XCTestCase {
    private func text(_ count: Int) -> String {
        guard case let .number(value, string) = storyFooterCountSegment(count) else {
            XCTFail("expected a number segment")
            return ""
        }
        XCTAssertEqual(value, count)
        return string.string
    }

    func testSmallCountsReadInFull() {
        XCTAssertEqual(self.text(1), "1")
        XCTAssertEqual(self.text(999), "999")
    }

    // Issue #246: the likes beside "160.9K" views read "151140".
    func testThousandsAreCompact() {
        XCTAssertEqual(self.text(160936), "160.9K")
        XCTAssertEqual(self.text(151140), "151.1K")
        XCTAssertEqual(self.text(10000), "10K")
    }

    func testMillionsAreCompact() {
        XCTAssertEqual(self.text(1234567), "1.2M")
        XCTAssertEqual(self.text(3000000), "3M")
    }
}
