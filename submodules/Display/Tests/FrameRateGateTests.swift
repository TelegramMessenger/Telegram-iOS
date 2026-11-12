import XCTest
@testable import Display

/// `FrameRateGate` decides the app's 120 Hz requests from the screen the main window is on (#241: on an unfolded iPhone
/// Duo `UIScreen.main` is the cover screen, not the one the window is on). Where the window is on `UIScreen.main`,
/// every other device, it decides as the old `UIScreen.main.maximumFramesPerSecond > 61` did.
final class FrameRateGateTests: XCTestCase {
    func test_aWindowOnTheMainScreenDecidesAsTheMainScreenDid() {
        let promotion = FrameRateGate(windowScreenMaximumFramesPerSecond: nil, mainScreenMaximumFramesPerSecond: 120)
        XCTAssertEqual(promotion.maximumFramesPerSecond, 120)
        XCTAssertTrue(promotion.allowsHighRefreshRate)
        XCTAssertEqual(promotion.description, "UIScreen.main max 120 fps")

        let sixty = FrameRateGate(windowScreenMaximumFramesPerSecond: nil, mainScreenMaximumFramesPerSecond: 60)
        XCTAssertEqual(sixty.maximumFramesPerSecond, 60)
        XCTAssertFalse(sixty.allowsHighRefreshRate)
        XCTAssertEqual(sixty.description, "UIScreen.main max 60 fps")
    }

    func test_aWindowOnAnotherScreenDecidesByThatScreen() {
        // Unfolded iPhone Duo, if the cover screen reports less than the inner one.
        let unfolded = FrameRateGate(windowScreenMaximumFramesPerSecond: 120, mainScreenMaximumFramesPerSecond: 60)
        XCTAssertEqual(unfolded.maximumFramesPerSecond, 120)
        XCTAssertTrue(unfolded.allowsHighRefreshRate)
        XCTAssertEqual(unfolded.description, "the window's screen max 120 fps (UIScreen.main max 60 fps)")

        let slowerWindowScreen = FrameRateGate(windowScreenMaximumFramesPerSecond: 60, mainScreenMaximumFramesPerSecond: 120)
        XCTAssertEqual(slowerWindowScreen.maximumFramesPerSecond, 60)
        XCTAssertFalse(slowerWindowScreen.allowsHighRefreshRate)
    }
}
