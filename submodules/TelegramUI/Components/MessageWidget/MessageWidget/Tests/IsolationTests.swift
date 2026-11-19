import XCTest
@testable import MessageWidget

/// Debug Settings' switch (M4): a widget made while it is on runs its core in the runtime extension, one made while it
/// is off in the app.
final class IsolationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
    }

    override func tearDown() {
        MessageWidgetIsolation.usesExtension = false
        MessageWidgetIsolation.serverMode = .off
        MessageWidgetIsolation.channelForTesting = nil
        MessageWidgetIsolation.extensionAvailableForTesting = nil
        MessageWidgetKillSwitch.isEngaged = false
        super.tearDown()
    }

    // MARK: M7: the server's switch and the platform gate

    func testTheServersValues() {
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: "isolate"), .isolate)
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: "isolate-or-disable"), .isolateOrDisable)
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: "off"), .off)
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: nil), .off)
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: "isolate-maybe"), .off, "a value this build does not know is the status quo")
        XCTAssertEqual(MessageWidgetIsolation.Mode(configurationValue: 1), .off)
    }

    /// Where a widget made now runs: the server's mode, whether this build and platform have the extension, and Debug
    /// Settings' switch (which takes effect only where the extension exists).
    func testThePlacement() {
        let cases: [(MessageWidgetIsolation.Mode, Bool, Bool, MessageWidgetIsolation.Placement)] = [
            (.off, true, false, .app),
            (.off, false, false, .app),
            (.isolate, true, false, .extension),
            (.isolate, false, false, .app),
            (.isolateOrDisable, true, false, .extension),
            (.isolateOrDisable, false, false, .disabled),
            (.off, true, true, .extension),
            (.off, false, true, .app),
            (.isolateOrDisable, false, true, .disabled),
        ]
        for (mode, available, debug, placement) in cases {
            MessageWidgetIsolation.serverMode = mode
            MessageWidgetIsolation.extensionAvailableForTesting = available
            MessageWidgetIsolation.usesExtension = debug
            XCTAssertEqual(MessageWidgetIsolation.placement, placement, "\(mode) available \(available) debug \(debug)")
        }
    }

    /// The pill under `isolate-or-disable` without the extension, and under the kill switch whatever the placement.
    func testTheRenderingGate() {
        MessageWidgetIsolation.extensionAvailableForTesting = false
        MessageWidgetIsolation.serverMode = .isolate
        XCTAssertTrue(MessageWidgetAvailability.renderingEnabled)
        MessageWidgetIsolation.serverMode = .isolateOrDisable
        XCTAssertFalse(MessageWidgetAvailability.renderingEnabled)
        MessageWidgetIsolation.extensionAvailableForTesting = true
        XCTAssertTrue(MessageWidgetAvailability.renderingEnabled)
        MessageWidgetKillSwitch.isEngaged = true
        XCTAssertFalse(MessageWidgetAvailability.renderingEnabled, "the kill switch wins")
    }

    /// A change of placement moves the generation and tells the bubbles; a setting that leaves it as it was does neither.
    func testAChangeOfPlacementMovesTheGeneration() {
        MessageWidgetIsolation.extensionAvailableForTesting = true
        let start = MessageWidgetIsolation.generation
        let changed = expectation(forNotification: MessageWidgetAvailability.didChangeNotification, object: nil)
        MessageWidgetIsolation.serverMode = .isolate
        wait(for: [changed], timeout: 1.0)
        XCTAssertEqual(MessageWidgetIsolation.generation, start + 1)
        MessageWidgetIsolation.usesExtension = true
        XCTAssertEqual(MessageWidgetIsolation.generation, start + 1, "already in the extension")
        MessageWidgetIsolation.serverMode = .off
        XCTAssertEqual(MessageWidgetIsolation.generation, start + 1, "Debug Settings' switch keeps it there")
        MessageWidgetIsolation.usesExtension = false
        XCTAssertEqual(MessageWidgetIsolation.generation, start + 2)
    }

    /// The server's `isolate` makes widgets in the extension; Debug Settings' switch without the extension makes them in
    /// the app (it gave every widget the pill: the M4 review's minor M8).
    func testTheServersSwitchPicksTheTransport() throws {
        let channel = InMemoryWidgetExtensionChannel()
        MessageWidgetIsolation.channelForTesting = channel
        MessageWidgetIsolation.serverMode = .isolate
        let isolated = try XCTUnwrap(self.makeInstance())
        XCTAssertTrue(isolated.runsInExtensionForTesting)
        isolated.destroy()
        MessageWidgetIsolation.serverMode = .off
        MessageWidgetIsolation.channelForTesting = nil
        MessageWidgetIsolation.extensionAvailableForTesting = false
        MessageWidgetIsolation.usesExtension = true
        let debug = try XCTUnwrap(self.makeInstance())
        XCTAssertFalse(debug.runsInExtensionForTesting)
        debug.destroy()
    }

    private func makeInstance() -> MessageWidgetInstance? {
        let pool = MessageWidgetPool(threadCount: 1)
        return MessageWidgetInstance(source: "<p style='margin:0;height:80px'>x</p>", theme: .light, stoppedLabel: "Stopped", maxMessageLength: 4096, pool: pool, waitPolicy: .unbounded, scale: 2.0)
    }

    func testAWidgetMadeWithTheSwitchOnRunsInTheExtension() throws {
        MessageWidgetIsolation.usesExtension = true
        let channel = InMemoryWidgetExtensionChannel()
        MessageWidgetIsolation.channelForTesting = channel
        let instance = try XCTUnwrap(self.makeInstance())
        XCTAssertTrue(instance.runsInExtensionForTesting)
        let size = instance.layout(width: 300)
        XCTAssertEqual(size.width, 300)
        XCTAssertGreaterThanOrEqual(size.height, 80)
        XCTAssertTrue(channel.requests.contains { if case .open = $0 { return true } else { return false } }, "the extension made the widget")
        instance.destroy()
    }

    func testAWidgetMadeWithTheSwitchOffRunsInTheApp() throws {
        MessageWidgetIsolation.usesExtension = false
        MessageWidgetIsolation.channelForTesting = InMemoryWidgetExtensionChannel()
        let instance = try XCTUnwrap(self.makeInstance())
        XCTAssertFalse(instance.runsInExtensionForTesting)
        instance.destroy()
    }

    /// M4's review (I3): main reads a query's answer from a widget on the extension within a bound, never for as long as
    /// the extension takes (a launch, a hang).
    func testAQueryOnTheExtensionPathWaitsABoundedTime() throws {
        MessageWidgetIsolation.usesExtension = true
        let channel = InMemoryWidgetExtensionChannel()
        channel.rewrite = { request, result in
            if case .stressStats = request {
                Thread.sleep(forTimeInterval: 4.0)
            }
            return result
        }
        MessageWidgetIsolation.channelForTesting = channel
        let instance = try XCTUnwrap(self.makeInstance())
        _ = instance.layout(width: 300)
        let start = Date()
        XCTAssertNil(instance.stressStats())
        XCTAssertLessThan(Date().timeIntervalSince(start), MessageWidgetInstance.extensionQueryTimeout + 0.5)
        instance.destroy()
    }

    /// M6: a widget whose boot the budget holds keeps its placeholder, and lays out at its own height once another
    /// widget's close makes room.
    func testAHeldBootKeepsThePlaceholderUntilRoomFrees() throws {
        MessageWidgetIsolation.usesExtension = true
        let channel = InMemoryWidgetExtensionChannel()
        channel.footprint = 26 << 20
        MessageWidgetIsolation.channelForTesting = channel
        let first = try XCTUnwrap(self.makeInstance())
        let height = first.layout(width: 300).height
        XCTAssertNotEqual(height, MessageWidgetInstance.placeholderHeight)
        let second = try XCTUnwrap(self.makeInstance())
        XCTAssertEqual(second.layout(width: 300).height, MessageWidgetInstance.placeholderHeight, "held")
        let version = second.layoutVersion
        channel.footprint = 0
        first.destroy()
        let deadline = Date(timeIntervalSinceNow: 5.0)
        while second.layoutVersion == version && Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01))
        }
        XCTAssertEqual(second.layout(width: 300).height, height, "booted once the first widget closed")
        second.destroy()
    }

    // MARK: M7's review

    /// C1: the switches are every account's at once: the strictest applies (any kill switch, the strictest mode, any log
    /// flag), and an account that goes takes its own with it; a temporary context sets none.
    func testTheStrictestAccountsSwitchesApply() {
        MessageWidgetIsolation.extensionAvailableForTesting = true
        defer {
            MessageWidgetAppConfiguration.set(nil, owner: "a")
            MessageWidgetAppConfiguration.set(nil, owner: "b")
            MessageWidgetIsolationLog.sink = nil
        }
        MessageWidgetIsolationLog.appLogger = { _ in }
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_isolation": "isolate"]), owner: "a")
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: [:]), owner: "b")
        XCTAssertEqual(MessageWidgetIsolation.serverMode, .isolate, "an account without the switch does not turn it off")
        XCTAssertNil(MessageWidgetIsolationLog.sink)
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_isolation": "isolate-or-disable", "ios_widgets_isolation_log": true, "ios_killswitch_disable_message_widgets": true]), owner: "b")
        XCTAssertEqual(MessageWidgetIsolation.serverMode, .isolateOrDisable)
        XCTAssertTrue(MessageWidgetKillSwitch.isEngaged)
        XCTAssertNotNil(MessageWidgetIsolationLog.sink)
        MessageWidgetAppConfiguration.set(nil, owner: "b")
        XCTAssertEqual(MessageWidgetIsolation.serverMode, .isolate, "b went")
        XCTAssertFalse(MessageWidgetKillSwitch.isEngaged)
        XCTAssertNil(MessageWidgetIsolationLog.sink)
    }

    /// I1: a configuration's switches all land before the bubbles hear of the change: the notice is posted later, never
    /// between two settings (a pass between them booted widgets in the app with the kill switch lifted and the mode not
    /// yet set).
    func testTheChangeIsPostedAfterEverySettingLands() {
        MessageWidgetIsolation.extensionAvailableForTesting = true
        MessageWidgetKillSwitch.isEngaged = true
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        defer {
            MessageWidgetAppConfiguration.set(nil, owner: "a")
        }
        var seen: [(Bool, MessageWidgetIsolation.Placement)] = []
        let observer = NotificationCenter.default.addObserver(forName: MessageWidgetAvailability.didChangeNotification, object: nil, queue: nil) { _ in
            seen.append((MessageWidgetKillSwitch.isEngaged, MessageWidgetIsolation.placement))
        }
        defer {
            NotificationCenter.default.removeObserver(observer)
        }
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_isolation": "isolate"]), owner: "a")
        XCTAssertTrue(seen.isEmpty, "not posted inside the setting")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        XCTAssertFalse(seen.isEmpty)
        XCTAssertTrue(seen.allSatisfy { !$0.0 && $0.1 == .extension }, "every notice sees both settings")
    }

    /// I2: under `disabled` no widget runs in the app, whoever makes it: it fails to start (the pill).
    func testUnderDisabledNoWidgetRunsInTheApp() throws {
        MessageWidgetIsolation.extensionAvailableForTesting = false
        MessageWidgetIsolation.serverMode = .isolateOrDisable
        XCTAssertEqual(MessageWidgetIsolation.placement, .disabled)
        let instance = try XCTUnwrap(self.makeInstance())
        _ = instance.layout(width: 300)
        XCTAssertTrue(instance.failedToStart)
        XCTAssertTrue(instance.runsInExtensionForTesting, "not the app's transport")
        instance.destroy()
    }
}
