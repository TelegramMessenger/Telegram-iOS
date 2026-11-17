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

    /// Hidden and shown again, a page keeps its last answer's period: the poll that answer scheduled stays due when it
    /// was, rather than a poll at once on each show.
    func test_pollStart_keepsThePollTheLastAnswerScheduled() {
        XCTAssertEqual(profileWidgetPublicDataPollStartDelay(now: 100.0, due: 160.0), 60.0)
        XCTAssertEqual(profileWidgetPublicDataPollStartDelay(now: 100.0, due: 100.5), 0.5, accuracy: 1e-9)
    }

    func test_pollStart_isAtOnceWhenNothingIsScheduledOrItIsPastDue() {
        // Its first start, or a poll still unanswered when the page was hidden.
        XCTAssertEqual(profileWidgetPublicDataPollStartDelay(now: 100.0, due: nil), 0.0)
        XCTAssertEqual(profileWidgetPublicDataPollStartDelay(now: 100.0, due: 40.0), 0.0)
        XCTAssertEqual(profileWidgetPublicDataPollStartDelay(now: 100.0, due: 100.0), 0.0)
    }
}
