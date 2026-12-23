import XCTest
@testable import TelegramCore

// Whether this test module was compiled with each switchable API's condition (`submodules/TelegramApi/CLAUDE.md`,
// "Parking an API").
#if TELEGRAM_NEWS_FEED_API
private let testsCompileTheFeedApi = true
#else
private let testsCompileTheFeedApi = false
#endif

#if TELEGRAM_AGENT_API
private let testsCompileTheAgentApi = true
#else
private let testsCompileTheAgentApi = false
#endif

#if TELEGRAM_BOT_PROFILE_WIDGET_API
private let testsCompileTheBotProfileWidgetApi = true
#else
private let testsCompileTheBotProfileWidgetApi = false
#endif

#if TELEGRAM_PAGE_BLOCK_GROUP_API
private let testsCompileThePageBlockGroupApi = true
#else
private let testsCompileThePageBlockGroupApi = false
#endif

/// The feed API and the agent API each sit behind a condition (`TELEGRAM_NEWS_FEED_API`, `TELEGRAM_AGENT_API`) so either
/// can be parked when the server's layer drops it. Each condition must be defined for this module exactly when
/// TelegramCore has it: otherwise the tests of that code (`FeedApiConversionTests`' Api cases) stay compiled out while
/// TelegramCore talks the API.
final class ParkedApiTests: XCTestCase {
    func testTheTestsModuleCompilesTheSameFeedApiAsTelegramCore() {
        XCTAssertEqual(testsCompileTheFeedApi, newsFeedApiIsAvailable)
    }

    func testTheTestsModuleCompilesTheSameAgentApiAsTelegramCore() {
        XCTAssertEqual(testsCompileTheAgentApi, agentApiIsAvailable)
    }

    func testTheTestsModuleCompilesTheSameBotProfileWidgetApiAsTelegramCore() {
        XCTAssertEqual(testsCompileTheBotProfileWidgetApi, botProfileWidgetApiIsAvailable)
    }

    func testTheTestsModuleCompilesTheSamePageBlockGroupApiAsTelegramCore() {
        XCTAssertEqual(testsCompileThePageBlockGroupApi, pageBlockGroupApiIsAvailable)
    }
}
