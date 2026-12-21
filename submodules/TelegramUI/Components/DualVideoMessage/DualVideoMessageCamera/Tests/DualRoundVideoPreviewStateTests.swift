import XCTest
@testable import DualVideoMessageCamera

/// A camera that never shows leaves a line in the log a while after the screen opened, with what the preview was doing
/// then: whether its display link runs, whether it is in a window and has a drawable, which cameras' pictures it has.
@available(iOS 17.0, *)
final class DualRoundVideoPreviewStateTests: XCTestCase {
    func testAPreviewNotYetOnScreenSaysItHasNoPictureNoLinkAndNoWindow() {
        let view = DualRoundVideoPreviewView()
        let description = view.stateDescription
        XCTAssertTrue(description.contains("live picture false"), description)
        XCTAssertTrue(description.contains("link none"), description)
        XCTAssertTrue(description.contains("window false"), description)
        XCTAssertTrue(description.contains("pictures none"), description)
    }
}
