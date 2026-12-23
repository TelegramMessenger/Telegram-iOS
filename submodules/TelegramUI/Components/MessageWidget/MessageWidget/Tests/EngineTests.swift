import XCTest
import WidgetRuntimeIOS
@testable import MessageWidget

/// Which engine a widget made now runs (the replaceable-engine design's §9): JSC by default, QuickJS when the server's
/// `ios_widgets_engine` says `quickjs` for any live account; Debug Settings' override; JSC only where it is available;
/// the extension always QuickJS; and a flip boots each affected widget again once.
final class EngineTests: MessageWidgetTestCase {
    override func tearDown() {
        MessageWidgetEngine.debugOverride = .server
        MessageWidgetEngine.serverEngine = .jsc
        MessageWidgetEngine.jscAvailableForTesting = nil
        MessageWidgetIsolation.usesExtension = false
        MessageWidgetIsolation.serverMode = .off
        MessageWidgetIsolation.channelForTesting = nil
        MessageWidgetIsolation.extensionAvailableForTesting = nil
        super.tearDown()
    }

    /// The engine's own wording of a TypeError tells which one runs a widget.
    private static let probe = "(() => { try { null.x } catch (e) { return e.message } })()"

    private func engine(of instance: MessageWidgetInstance?) -> MessageWidgetEngineKind? {
        guard let message = instance?.evaluateForTesting(EngineTests.probe) else {
            return nil
        }
        return message.contains("is not an object") ? .jsc : .quickJS
    }

    private func makeRegistry() -> MessageWidgetRegistry {
        let pool = self.pool!, turn = self.turn!
        return MessageWidgetRegistry(factory: { source, theme, label, max, locale, storage, context, state, _ in
            MessageWidgetInstance(source: source, theme: theme, stoppedLabel: label, maxMessageLength: max, locale: locale, storage: storage, context: context, state: state, pool: pool, waitPolicy: .unbounded, turn: turn, scale: 1.0)
        })
    }

    private func pass(_ registry: MessageWidgetRegistry, _ source: String) -> MessageWidgetInstance? {
        registry.beginPass(ownerId: 1, theme: .light)
        _ = registry.size(path: [], source: source, width: 300.0)
        registry.endPass()
        return (registry.view(path: [], source: source) as? MessageWidgetView)?.instance
    }

    func testTheServersValues() {
        XCTAssertEqual(MessageWidgetEngine.vote(configurationValue: "quickjs"), .quickJS)
        XCTAssertEqual(MessageWidgetEngine.vote(configurationValue: "jsc"), .jsc)
        XCTAssertEqual(MessageWidgetEngine.vote(configurationValue: nil), .jsc, "the default")
        XCTAssertEqual(MessageWidgetEngine.vote(configurationValue: "QuickJS"), .jsc, "a value this build does not know is the default")
        XCTAssertEqual(MessageWidgetEngine.vote(configurationValue: 1), .jsc)
    }

    /// The one builder of an account's switches, the app's (AccountContextImpl reads its configuration's JSON through
    /// it) and these tests': the engine's key is read with the others (M3 review: the app's own builder never read it).
    func testTheBuilderReadsEveryKey() {
        let data: [String: Any] = ["ios_widgets_engine": "quickjs", "ios_widgets_isolation": "isolate", "ios_widgets_isolation_log": true]
        let switches = MessageWidgetAppConfiguration.Switches(lookup: { data[$0] })
        XCTAssertEqual(switches.engine, .quickJS)
        XCTAssertEqual(switches.isolation, .isolate)
        XCTAssertTrue(switches.log)
        XCTAssertFalse(switches.killSwitch)
        XCTAssertEqual(MessageWidgetAppConfiguration.Switches(lookup: { _ in nil }), MessageWidgetAppConfiguration.Switches())
    }

    /// QuickJS when any live account says `quickjs` (the override always takes effect), else JSC; an account that goes
    /// takes its vote with it.
    func testQuickJSWhenAnyAccountSaysSo() {
        defer {
            MessageWidgetAppConfiguration.set(nil, owner: "a")
            MessageWidgetAppConfiguration.set(nil, owner: "b")
        }
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .jsc, "no account: the default")
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_engine": "quickjs"]), owner: "a")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .quickJS)
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: [:]), owner: "b")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .quickJS, "an account without the key does not lift another's override")
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_engine": "jsc"]), owner: "a")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .jsc)
        MessageWidgetAppConfiguration.set(MessageWidgetAppConfiguration.Switches(data: ["ios_widgets_engine": "quickjs"]), owner: "b")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .quickJS, "a rollback on one account takes effect")
        MessageWidgetAppConfiguration.set(nil, owner: "b")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .jsc, "b went")
        MessageWidgetAppConfiguration.set(nil, owner: "a")
        XCTAssertEqual(MessageWidgetEngine.serverEngine, .jsc, "no account")
    }

    /// The app's engine: the server's or the override, whether or not JSC can run here (where it cannot, a widget on it
    /// fails to start: the user, no fallback but the server's or Debug Settings').
    func testTheAppEngine() {
        let cases: [(MessageWidgetEngineKind, MessageWidgetEngine.Override, Bool, MessageWidgetEngineKind)] = [
            (.jsc, .server, true, .jsc),
            (.jsc, .server, false, .jsc),
            (.quickJS, .server, true, .quickJS),
            (.quickJS, .jsc, true, .jsc),
            (.quickJS, .jsc, false, .jsc),
            (.jsc, .quickJS, true, .quickJS),
        ]
        for (server, override, available, engine) in cases {
            MessageWidgetEngine.serverEngine = server
            MessageWidgetEngine.debugOverride = override
            MessageWidgetEngine.jscAvailableForTesting = available
            XCTAssertEqual(MessageWidgetEngine.appEngine, engine, "\(server) \(override) available \(available)")
        }
    }

    /// Isolation decides first: the extension (and the pill) always run QuickJS (D3).
    func testOutsideTheAppItIsAlwaysQuickJS() {
        MessageWidgetEngine.jscAvailableForTesting = true
        MessageWidgetEngine.debugOverride = .jsc
        XCTAssertEqual(MessageWidgetEngine.engine(for: .app), .jsc)
        XCTAssertEqual(MessageWidgetEngine.engine(for: .extension), .quickJS)
        XCTAssertEqual(MessageWidgetEngine.engine(for: .disabled), .quickJS)
    }

    /// A change of the app's engine moves the generation once; one that changes nothing does not.
    func testAChangeOfTheEngineMovesTheGeneration() {
        MessageWidgetEngine.jscAvailableForTesting = true
        let before = MessageWidgetEngine.generation
        MessageWidgetEngine.debugOverride = .jsc
        XCTAssertEqual(MessageWidgetEngine.generation, before, "JSC already")
        MessageWidgetEngine.debugOverride = .quickJS
        XCTAssertEqual(MessageWidgetEngine.generation, before + 1)
        MessageWidgetEngine.serverEngine = .quickJS
        XCTAssertEqual(MessageWidgetEngine.generation, before + 1, "the override decides")
    }

    /// A flip boots a running widget in the app again once, on the new engine, and ends the old one; passes on the same
    /// engine keep it.
    func testAFlipBootsTheWidgetAgainOnceOnTheNewEngine() throws {
        try XCTSkipUnless(MessageWidgetEngine.jscAvailable, "JSC is not available here")
        let registry = self.makeRegistry()
        defer {
            registry.destroyAll()
        }
        let source = "<!doctype html><p>x</p>"
        let first = try XCTUnwrap(self.pass(registry, source))
        XCTAssertEqual(self.engine(of: first), .jsc, "the default")
        MessageWidgetEngine.debugOverride = .quickJS
        let second = try XCTUnwrap(self.pass(registry, source))
        XCTAssertFalse(first === second)
        XCTAssertTrue(first.isDestroyedForTesting, "the old one ended")
        XCTAssertEqual(self.engine(of: second), .quickJS)
        XCTAssertTrue(self.pass(registry, source) === second, "once")
        MessageWidgetEngine.debugOverride = .server
        let third = try XCTUnwrap(self.pass(registry, source))
        XCTAssertEqual(self.engine(of: third), .jsc)
        XCTAssertTrue(second.isDestroyedForTesting)
    }

    /// With isolation on, a widget runs QuickJS in the extension whatever the engine says, and a flip of the engine
    /// boots none of them again.
    func testIsolationWinsOverTheEngine() throws {
        MessageWidgetEngine.jscAvailableForTesting = true
        MessageWidgetIsolation.channelForTesting = InMemoryWidgetExtensionChannel()
        MessageWidgetIsolation.usesExtension = true
        MessageWidgetEngine.debugOverride = .jsc
        let registry = self.makeRegistry()
        defer {
            registry.destroyAll()
        }
        let source = "<!doctype html><p>x</p>"
        let isolated = try XCTUnwrap(self.pass(registry, source))
        XCTAssertTrue(isolated.runsInExtensionForTesting)
        XCTAssertEqual(self.engine(of: isolated), .quickJS)
        MessageWidgetEngine.debugOverride = .quickJS
        XCTAssertTrue(self.pass(registry, source) === isolated, "an engine flip does not touch a widget in the extension")
    }

    /// A widget's stop reaches the log with the engine it ran (§9: telemetry names the engine).
    func testAStopIsLoggedWithItsEngine() throws {
        try XCTSkipUnless(MessageWidgetEngine.jscAvailable, "JSC is not available here")
        let lock = NSLock()
        var lines: [String] = []
        MessageWidgetIsolationLog.sink = { line in
            lock.lock()
            lines.append(line)
            lock.unlock()
        }
        defer {
            MessageWidgetIsolationLog.sink = nil
        }
        MessageWidgetEngine.debugOverride = .jsc
        // A loop that calls a binding: JSC stops script only there (WidgetRuntime/Tests/JSC/Expectations.md).
        let instance = try XCTUnwrap(MessageWidgetInstance(source: "<!doctype html><p>x</p><script>for (;;) document.body</script>", theme: .light, stoppedLabel: "Stopped", maxMessageLength: 4096, pool: self.pool, waitPolicy: .unbounded, turn: self.turn, scale: 1.0))
        defer {
            instance.destroy()
        }
        _ = instance.layout(width: 300)
        XCTAssertNotNil(instance.deadReason)
        lock.lock()
        let logged = lines
        lock.unlock()
        XCTAssertTrue(logged.contains { $0.hasPrefix("widget stopped (jsc): CPU limit exceeded") }, "\(logged)")
    }
}
