import XCTest
@testable import EntityKeyboard

final class MediaPanelZoomHeaderSnapTests: XCTestCase {
    func testOffsetInUpperHalfOfBandShowsHeader() {
        XCTAssertEqual(MediaPanelZoomHeaderSnap.restingOffset(offset: 20.0, headerBandEnd: 62.0, maxOffset: 1000.0), 0.0)
    }

    func testOffsetInLowerHalfOfBandHidesHeader() {
        XCTAssertEqual(MediaPanelZoomHeaderSnap.restingOffset(offset: 40.0, headerBandEnd: 62.0, maxOffset: 1000.0), 62.0)
    }

    func testOffsetOutsideBandStays() {
        XCTAssertNil(MediaPanelZoomHeaderSnap.restingOffset(offset: 0.0, headerBandEnd: 62.0, maxOffset: 1000.0))
        XCTAssertNil(MediaPanelZoomHeaderSnap.restingOffset(offset: 62.0, headerBandEnd: 62.0, maxOffset: 1000.0))
        XCTAssertNil(MediaPanelZoomHeaderSnap.restingOffset(offset: 300.0, headerBandEnd: 62.0, maxOffset: 1000.0))
    }

    func testNoHeaderNoSnap() {
        XCTAssertNil(MediaPanelZoomHeaderSnap.restingOffset(offset: 20.0, headerBandEnd: 0.0, maxOffset: 1000.0))
    }

    func testHidingIsLimitedByContent() {
        // Content that scrolls only 50 pt cannot scroll the header away fully: the offset goes to the end.
        XCTAssertEqual(MediaPanelZoomHeaderSnap.restingOffset(offset: 40.0, headerBandEnd: 62.0, maxOffset: 50.0), 50.0)
        XCTAssertNil(MediaPanelZoomHeaderSnap.restingOffset(offset: 50.0, headerBandEnd: 62.0, maxOffset: 50.0))
    }
}
