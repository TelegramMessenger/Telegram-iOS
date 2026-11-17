import XCTest
@testable import ProfileModel

/// The page's polling of the bot's shared state (the bot-profile widget design, §6.4): after each answer's period, held
/// to 5…3600 s, and 30 s after a failure.
final class ProfileWidgetPollDelayTests: XCTestCase {
    func test_pollDelay_isTheAnswersPeriodWithinBounds() {
        XCTAssertEqual(profileWidgetPublicDataPollDelay(period: 60), 60.0)
        XCTAssertEqual(profileWidgetPublicDataPollDelay(period: 1), 5.0)
        XCTAssertEqual(profileWidgetPublicDataPollDelay(period: 0), 5.0)
        XCTAssertEqual(profileWidgetPublicDataPollDelay(period: 100000), 3600.0)
    }

    func test_pollDelay_afterAFailureIs30Seconds() {
        XCTAssertEqual(profileWidgetPublicDataPollDelay(period: nil), 30.0)
    }
}
