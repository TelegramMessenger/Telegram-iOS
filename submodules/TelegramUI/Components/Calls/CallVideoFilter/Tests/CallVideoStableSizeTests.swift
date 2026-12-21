import XCTest
import CoreGraphics
@testable import CallVideoFilter

final class CallVideoStableSizeTests: XCTestCase {
    func testStableAfterHalfASecond() {
        var stable = CallVideoStableSize()
        let size = CGSize(width: 640.0, height: 360.0)
        XCTAssertNil(stable.observe(size, at: 0.0))
        XCTAssertNil(stable.observe(size, at: 0.2))
        XCTAssertNil(stable.observe(size, at: 0.49))
        XCTAssertEqual(stable.observe(size, at: 0.5), size)
        XCTAssertEqual(stable.observe(size, at: 3.0), size)
    }

    func testChangeRestartsTheClock() {
        var stable = CallVideoStableSize()
        XCTAssertNil(stable.observe(CGSize(width: 640.0, height: 360.0), at: 0.0))
        let changed = CGSize(width: 320.0, height: 180.0)
        XCTAssertNil(stable.observe(changed, at: 0.3))
        XCTAssertNil(stable.observe(changed, at: 0.79))
        XCTAssertEqual(stable.observe(changed, at: 0.8), changed)
    }
}
