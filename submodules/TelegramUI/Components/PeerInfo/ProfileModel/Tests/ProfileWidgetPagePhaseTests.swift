import XCTest
@testable import ProfileModel

/// The bot's profile page's bottom button (the bot-profile widget design, §4 and §6.4): before Start while the cached
/// widget has no `can_query` and the chat is empty or the bot is blocked; then Open App with a main app, else Message.
final class ProfileWidgetPagePhaseTests: XCTestCase {
    func test_phase_beforeStartIsStart() {
        XCTAssertEqual(profileWidgetPagePhase(canQuery: false, chatIsEmpty: true, isBlocked: false, hasMainApp: true), .start)
    }

    func test_phase_aBlockedBotRestarts() {
        XCTAssertEqual(profileWidgetPagePhase(canQuery: false, chatIsEmpty: false, isBlocked: true, hasMainApp: false), .restart)
        XCTAssertEqual(profileWidgetPagePhase(canQuery: false, chatIsEmpty: true, isBlocked: true, hasMainApp: false), .restart)
        // The chat's rule: a blocked bot's chat offers Restart whatever the widget's flags.
        XCTAssertEqual(profileWidgetPagePhase(canQuery: true, chatIsEmpty: false, isBlocked: true, hasMainApp: true), .restart)
    }

    func test_phase_aChatWithMessagesIsPastStartWithoutTheFlag() {
        // A bot whose widget never queries: the server sends no can_query after Start either.
        XCTAssertEqual(profileWidgetPagePhase(canQuery: false, chatIsEmpty: false, isBlocked: false, hasMainApp: false), .message)
        XCTAssertEqual(profileWidgetPagePhase(canQuery: false, chatIsEmpty: false, isBlocked: false, hasMainApp: true), .openApp)
    }

    func test_phase_theFlagGuardsAnEmptyChat() {
        // A started bot's chat may hold nothing on a new device: the server's flag says Start happened.
        XCTAssertEqual(profileWidgetPagePhase(canQuery: true, chatIsEmpty: true, isBlocked: false, hasMainApp: false), .message)
        XCTAssertEqual(profileWidgetPagePhase(canQuery: true, chatIsEmpty: true, isBlocked: false, hasMainApp: true), .openApp)
    }
}
