import XCTest
@testable import ProfileModel

final class ProfileTextCollapseTests: XCTestCase {
    func test_collapsed_showsThreeLines() {
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 5, isExpanded: false), 3)
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 12, isExpanded: false), 3)
    }

    func test_collapsed_exactlyFourLines_showsAllFour() {
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 4, isExpanded: false), 4)
    }

    func test_collapsed_shortText_keepsTheThreeLineLimit() {
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 1, isExpanded: false), 3)
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 3, isExpanded: false), 3)
    }

    func test_expanded_isUnlimited() {
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 4, isExpanded: true), 0)
        XCTAssertEqual(profileCollapsedMaximumLines(measuredLineCount: 30, isExpanded: true), 0)
    }

    func test_callsTitle_isTheEarliestEntry() {
        let entries = [
            ProfileCallEntry(timestamp: 300, kind: .incoming, isVideo: false, isConference: false),
            ProfileCallEntry(timestamp: 100, kind: .missed, isVideo: true, isConference: false),
            ProfileCallEntry(timestamp: 200, kind: .outgoing, isVideo: false, isConference: false)
        ]
        XCTAssertEqual(profileCallsTitleTimestamp(entries), 100)
    }

    func test_callsTitle_noEntries_isNil() {
        XCTAssertNil(profileCallsTitleTimestamp([]))
    }
}
