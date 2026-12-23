import XCTest
@testable import ProfileModel

/// The bot-profile widget design, §6.6 "Failures": a page whose widget failed (no decode, a failed start, a stop) is not
/// made again for that (account, bot, payload, flags) until the app restarts, on any profile screen; a new payload or
/// new flags clear it, and so does another placement or engine, as the bubbles' registry keys its failures by both.
final class ProfileWidgetFailureMemoryTests: XCTestCase {
    private let payload = Data([1, 2, 3])

    private func widget(_ payload: Data, canQuery: Bool = false, backgroundQuery: Bool = false, host: AnyHashable = "app/jsc") -> ProfileWidgetFailureMemory.Widget {
        return ProfileWidgetFailureMemory.Widget(payload: payload, canQuery: canQuery, backgroundQuery: backgroundQuery, host: host)
    }

    func test_aFailedWidgetIsNotMadeAgainOnAnyScreen() {
        let memory = ProfileWidgetFailureMemory()
        let failed = self.widget(self.payload)
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: failed))
        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        // The screen that saw it fail, and the next one opened on the bot: one memory for the app.
        XCTAssertFalse(memory.admits(accountId: 1, botId: 10, widget: failed))
        XCTAssertFalse(memory.admits(accountId: 1, botId: 10, widget: failed))
    }

    func test_theFailureIsTheAccountsAndTheBots() {
        let memory = ProfileWidgetFailureMemory()
        let failed = self.widget(self.payload)
        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertTrue(memory.admits(accountId: 2, botId: 10, widget: failed))
        XCTAssertTrue(memory.admits(accountId: 1, botId: 11, widget: failed))
        XCTAssertFalse(memory.admits(accountId: 1, botId: 10, widget: failed))
    }

    func test_aNewPayloadClearsIt() {
        let memory = ProfileWidgetFailureMemory()
        let failed = self.widget(self.payload)
        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: self.widget(Data([4]))))
        // Cleared: the old payload, seen again, is tried again.
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: failed))
    }

    func test_newFlagsClearIt() {
        let memory = ProfileWidgetFailureMemory()
        let failed = self.widget(self.payload)
        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: self.widget(self.payload, canQuery: true)))
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: failed))

        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: self.widget(self.payload, backgroundQuery: true)))
    }

    /// A widget that failed in the app on one engine is tried again once the isolation switch or the engine switch moves
    /// it (the page is made again there in place).
    func test_anotherPlacementOrEngineClearsIt() {
        let memory = ProfileWidgetFailureMemory()
        let failed = self.widget(self.payload, host: "app/jsc")
        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertFalse(memory.admits(accountId: 1, botId: 10, widget: self.widget(self.payload, host: "app/jsc")))
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: self.widget(self.payload, host: "app/quickjs")))

        memory.recordFailure(accountId: 1, botId: 10, widget: failed)
        XCTAssertTrue(memory.admits(accountId: 1, botId: 10, widget: self.widget(self.payload, host: "extension/quickjs")))
    }
}
