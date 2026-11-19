import CoreGraphics
import Foundation
import QuartzCore
import XCTest

@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// Tier 1: the message widget runtime extension embedded in the harness (the extension plan's M1) answers from its own
/// process, boots fixtures exactly as the app's process does, and is launched again after it dies.
@available(iOS 26.0, *)
final class WidgetRuntimeExtensionTests: XCTestCase {
    private static let fixtures = ["01-weather-card", "02-split-bill", "03-faq-accordion", "04-poll", "05-countdown"]

    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: WidgetRuntimeExtensionTests.self).url(forResource: name, withExtension: "html"), name)
        return try Data(contentsOf: url)
    }

    func testTheExtensionAnswersFromAnotherProcess() async throws {
        let reply = try await MessageWidgetExtensionHost.shared.send(.ping)
        XCTAssertEqual(reply.protocolVersion, WidgetExtensionProtocol.version)
        XCTAssertNotEqual(reply.pid, getpid())
        XCTAssertNil(reply.failure)
    }

    func testFixturesMatchTheInAppRuntime() async throws {
        let local = WidgetExtensionService()
        for name in WidgetRuntimeExtensionTests.fixtures {
            let html = try self.fixture(name)
            let remote = try await MessageWidgetExtensionHost.shared.send(.selfTest(html: html, width: 360), timeout: 10.0)
            let expected = local.handle(.selfTest(html: html, width: 360))
            XCTAssertNil(remote.failure, name)
            XCTAssertNotEqual(remote.pid, getpid(), name)
            XCTAssertEqual(remote.width, expected.width, name)
            XCTAssertEqual(remote.height, expected.height, name)
            XCTAssertEqual(remote.treeDumpHash, expected.treeDumpHash, name)
            XCTAssertNotEqual(remote.treeDumpHash, 0, name)
        }
    }

    /// Bytes that are not HTML, and none, reach the real extension process: it answers and lives on.
    func testGarbageAndEmptyInputAreAnsweredByTheExtension() async throws {
        let before = try await MessageWidgetExtensionHost.shared.send(.ping)
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        let garbage = Data((0 ..< 65536).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 33)
        })
        for input in [garbage, Data()] {
            let reply = try await MessageWidgetExtensionHost.shared.send(.selfTest(html: input, width: 360), timeout: 10.0)
            XCTAssertEqual(reply.pid, before.pid)
        }
        let after = try await MessageWidgetExtensionHost.shared.send(.ping)
        XCTAssertEqual(after.pid, before.pid)
    }

    /// Requests that arrive together while no process runs launch one, not one each.
    func testConcurrentRequestsAfterADeathLaunchOneProcess() async throws {
        _ = try? await MessageWidgetExtensionHost.shared.send(.selfTest(html: Data(WidgetExtensionService.abortInput.utf8), width: 360))
        let launches = MessageWidgetExtensionHost.shared.launchCountForTesting
        let pids = try await withThrowingTaskGroup(of: Int32.self) { group -> Set<Int32> in
            for _ in 0 ..< 4 {
                group.addTask {
                    return try await MessageWidgetExtensionHost.shared.send(.ping).pid
                }
            }
            var pids = Set<Int32>()
            for try await pid in group {
                pids.insert(pid)
            }
            return pids
        }
        XCTAssertEqual(pids.count, 1)
        XCTAssertEqual(MessageWidgetExtensionHost.shared.launchCountForTesting, launches + 1)
    }

    func testARequestAfterTheExtensionDiesIsAnswered() async throws {
        let before = try await MessageWidgetExtensionHost.shared.send(.ping)
        // DEBUG builds of the service abort on this input (WidgetExtensionService.abortInput).
        _ = try? await MessageWidgetExtensionHost.shared.send(.selfTest(html: Data(WidgetExtensionService.abortInput.utf8), width: 360))
        let after = try await MessageWidgetExtensionHost.shared.send(.ping)
        XCTAssertNotEqual(after.pid, before.pid)
        XCTAssertNotEqual(after.pid, getpid())
    }

    // MARK: the extension transport (M4)

    /// A wake scheduler that never fires: these fixtures' boots need none.
    private final class IdleWakes: WidgetWakeScheduling {
        private final class Handle: WidgetWakeHandle {
            func cancel() {
            }
        }

        func schedule(after delay: TimeInterval, key: String, _ body: @escaping () -> Void) -> WidgetWakeHandle {
            return Handle()
        }
    }

    private func pixels(_ image: CGImage?) -> Data? {
        guard let image, let data = image.dataProvider?.data else {
            return nil
        }
        return data as Data
    }

    /// Fixtures 01–05 through `ExtensionWidgetCoreTransport` over the real XPC channel (the extension's own process):
    /// the boot, a draw and a tap give the in-process transport's states, sizes, trees, tiles and press.
    func testFixturesThroughTheExtensionTransportMatchTheApp() throws {
        for name in WidgetRuntimeExtensionTests.fixtures {
            let source = String(decoding: try self.fixture(name), as: UTF8.self)
            let setup = WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty,
                                        context: MessageWidgetContext(), startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product,
                                        pinnedPageClock: WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 1))
            let local = InProcessWidgetCoreTransport(setup: setup, timers: IdleWakes())
            let remote = ExtensionWidgetCoreTransport(setup: setup, channel: XPCWidgetExtensionChannel.shared, timers: IdleWakes())
            let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                          contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))
            let a = local.execute(boot)
            let b = remote.execute(boot)
            XCTAssertEqual(b.state, .live, name)
            XCTAssertEqual(b.state, a.state, name)
            XCTAssertEqual(b.size, a.size, name)
            XCTAssertNotNil(remote.treeDumpForTesting, name)
            XCTAssertEqual(remote.treeDumpForTesting, local.core.renderer?.treeDump, name)
            let localFrame = try XCTUnwrap(local.execute(.draw(request: 1)).frame, name)
            let remoteFrame = try XCTUnwrap(remote.execute(.draw(request: 1)).frame, name)
            XCTAssertEqual(Set(remoteFrame.tiles.keys), Set(localFrame.tiles.keys), name)
            for (key, tile) in localFrame.tiles {
                XCTAssertEqual(self.pixels(remoteFrame.tiles[key]), self.pixels(tile), "\(name) tile \(key)")
            }
            let center = CGPoint(x: 180, y: min(100, (a.size?.height ?? 160) / 2))
            for action: Int32 in [0, 2] {
                let touch = WidgetCoreTask.touch(WidgetCoreTouch(action: action, point: center, pointer: 1, primary: true, mouse: false, button: 0))
                let x = local.execute(touch)
                let y = remote.execute(touch)
                XCTAssertEqual(y.press, x.press, name)
                XCTAssertEqual(y.state, x.state, name)
                XCTAssertEqual(y.bridgeCalls, x.bridgeCalls, name)
            }
            XCTAssertEqual(remote.treeDumpForTesting, local.core.renderer?.treeDump, "\(name) after the tap")
            local.teardown()
            remote.teardown()
        }
    }

    /// A widget booted while the extension starts (it was just killed): main does not wait for it, the bubble keeps the
    /// placeholder, and the boot's snapshot applies when the extension answers. Synchronous: a late snapshot reaches main
    /// through the main queue, which a run loop spun inside an async test's main-actor job does not drain.
    func testABootWhileTheExtensionStartsAppliesLate() throws {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        defer {
            MessageWidgetExtensionSupervisor.shared.resetForTesting()
        }
        let killed = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await MessageWidgetExtensionHost.shared.send(.selfTest(html: Data(WidgetExtensionService.abortInput.utf8), width: 360))
            killed.signal()
        }
        XCTAssertEqual(killed.wait(timeout: .now() + 10.0), .success)
        MessageWidgetIsolation.usesExtension = true
        defer {
            MessageWidgetIsolation.usesExtension = false
        }
        let source = String(decoding: try self.fixture("01-weather-card"), as: UTF8.self)
        let instance = try XCTUnwrap(MessageWidgetInstance(source: source, theme: .light, stoppedLabel: "Stopped", maxMessageLength: 4096, scale: 2.0))
        XCTAssertTrue(instance.runsInExtensionForTesting)
        let version = instance.layoutVersion
        let start = CACurrentMediaTime()
        let first = instance.layout(width: 360)
        XCTAssertLessThan(CACurrentMediaTime() - start, 0.1, "main did not wait for the extension")
        XCTAssertEqual(first.height, MessageWidgetInstance.placeholderHeight)
        let deadline = Date(timeIntervalSinceNow: 10.0)
        while instance.layoutVersion == version, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertNotEqual(instance.layoutVersion, version, "the late boot applied")
        let later = instance.layout(width: 360)
        XCTAssertNotEqual(later.height, MessageWidgetInstance.placeholderHeight)
        XCTAssertFalse(instance.failedToStart)
        instance.destroy()
    }

    /// M4's review (I6): a wake through the production path, on the real extension. The extension's core asks for a
    /// wake; the app times it on main's run loop (`MessageWidgetTimers`), queues `.wake`, and the extension runs the
    /// timer, whose effect changes the widget's height. A timer the widget cancels never runs.
    func testATimerInTheExtensionRunsThroughTheAppsRunLoop() throws {
        MessageWidgetIsolation.usesExtension = true
        defer {
            MessageWidgetIsolation.usesExtension = false
        }
        let grows = "<body style='margin:0'><div id=b style='height:60px'></div><script>setTimeout(() => { document.getElementById('b').style.height = '240px' }, 300)</script></body>"
        let cancelled = "<body style='margin:0'><div id=b style='height:60px'></div><script>const t = setTimeout(() => { document.getElementById('b').style.height = '240px' }, 300); setTimeout(() => clearTimeout(t), 0)</script></body>"
        for (source, grows) in [(grows, true), (cancelled, false)] {
            let instance = try XCTUnwrap(MessageWidgetInstance(source: source, theme: .light, stoppedLabel: "Stopped", maxMessageLength: 4096, waitPolicy: .unbounded, scale: 2.0))
            XCTAssertTrue(instance.runsInExtensionForTesting)
            XCTAssertEqual(instance.layout(width: 300).height, 60, "booted")
            let deadline = Date(timeIntervalSinceNow: grows ? 5.0 : 1.5)
            while Date() < deadline, instance.layout(width: 300).height < 240 {
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            }
            XCTAssertEqual(instance.layout(width: 300).height, grows ? 240 : 60, grows ? "the timer ran in the extension" : "the cancelled timer never ran")
            instance.destroy()
        }
    }

    // MARK: M6: deaths and hangs on the real extension

    private var due: [(transport: ExtensionWidgetCoreTransport, key: String, token: Int)] = []

    private func deathTransport(_ marker: String = "") -> ExtensionWidgetCoreTransport {
        let source = "<!-- \(marker) --><p style='margin:0;height:80px'>x</p>"
        let setup = WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty,
                                    context: MessageWidgetContext(), startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product, pinnedPageClock: nil)
        let transport = ExtensionWidgetCoreTransport(setup: setup, channel: XPCWidgetExtensionChannel.shared, timers: IdleWakes())
        transport.onWakeDue = { [unowned self, unowned transport] key, token in
            self.due.append((transport, key, token))
        }
        let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                      contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))
        XCTAssertEqual(transport.execute(boot).state, .live)
        return transport
    }

    private func tap(_ transport: ExtensionWidgetCoreTransport) -> WidgetSnapshot {
        return transport.execute(.touch(WidgetCoreTouch(action: 0, point: CGPoint(x: 100, y: 40), pointer: 1, primary: true, mouse: false, button: 0)))
    }

    private func runDue() {
        for _ in 0 ..< 8 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
            let due = self.due
            self.due.removeAll()
            if due.isEmpty {
                return
            }
            for item in due {
                _ = item.transport.execute(.wake(key: item.key, token: item.token))
            }
        }
    }

    private func killExtension() {
        let killed = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await MessageWidgetExtensionHost.shared.send(.selfTest(html: Data(WidgetExtensionService.abortInput.utf8), width: 360))
            killed.signal()
        }
        _ = killed.wait(timeout: .now() + 10.0)
    }

    /// The widget whose request the extension died under reboots once, alone, in a new process; dying under it again
    /// stops it with its badge, and the other widget runs on.
    func testASuspectIsStoppedAtItsSecondDeathAndTheOthersRunOn() throws {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        defer {
            MessageWidgetExtensionSupervisor.shared.resetForTesting()
        }
        let launches = MessageWidgetExtensionHost.shared.launchCountForTesting
        let suspect = self.deathTransport(WidgetExtensionService.abortWidgetMarker)
        let other = self.deathTransport()
        XCTAssertEqual(self.tap(suspect).state, .live, "its first death: rebooted")
        self.runDue()
        XCTAssertEqual(other.execute(.frame(time: 1)).state, .live)
        XCTAssertEqual(self.tap(suspect).state, .frozen(ExtensionWidgetCoreTransport.stoppedTheRuntime))
        self.runDue()
        XCTAssertEqual(other.execute(.frame(time: 2)).state, .live)
        XCTAssertGreaterThanOrEqual(MessageWidgetExtensionHost.shared.launchCountForTesting, launches + 2)
        suspect.teardown()
        other.teardown()
    }

    /// A touch that never returns: past the timeout the app sends `.exit`, the process goes, and the widget reboots in a
    /// new one.
    func testAHangEndsTheProcessAndItComesBack() throws {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        defer {
            MessageWidgetExtensionSupervisor.shared.resetForTesting()
        }
        let hung = self.deathTransport(WidgetExtensionService.hangWidgetMarker)
        let launches = MessageWidgetExtensionHost.shared.launchCountForTesting
        let start = CACurrentMediaTime()
        let back = self.tap(hung)
        XCTAssertGreaterThanOrEqual(CACurrentMediaTime() - start, ExtensionWidgetCoreTransport.taskTimeout - 0.5)
        XCTAssertEqual(back.state, .live)
        XCTAssertNotNil(back.size)
        XCTAssertGreaterThan(MessageWidgetExtensionHost.shared.launchCountForTesting, launches, "a new process")
        hung.teardown()
    }

    /// An extension that ignores `.exit` is unusable for the session: every widget shows the pill.
    func testAnIgnoredExitGivesEveryWidgetThePill() throws {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        defer {
            // The process that ignores `.exit` still aborts.
            self.killExtension()
            MessageWidgetExtensionSupervisor.shared.resetForTesting()
        }
        let hung = self.deathTransport(WidgetExtensionService.hangWidgetMarker)
        let other = self.deathTransport()
        let ignored = DispatchSemaphore(value: 0)
        Task.detached {
            _ = try? await MessageWidgetExtensionHost.shared.send(.selfTest(html: Data(WidgetExtensionService.ignoreExitInput.utf8), width: 360))
            ignored.signal()
        }
        XCTAssertEqual(ignored.wait(timeout: .now() + 5.0), .success)
        XCTAssertEqual(self.tap(hung).state, .failedToStart)
        self.runDue()
        XCTAssertEqual(other.execute(.frame(time: 1)).state, .failedToStart)
        hung.teardown()
        other.teardown()
    }

    /// Three deaths in a minute of activity: the pill for every widget, and no process launched again, not even by the
    /// other widgets' closes (M6's review I3).
    func testThreeDeathsInAMinuteGiveEveryWidgetThePill() throws {
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
        defer {
            MessageWidgetExtensionSupervisor.shared.resetForTesting()
        }
        let widget = self.deathTransport()
        let other = self.deathTransport()
        for death in 1 ... 3 {
            self.killExtension()
            let state = widget.execute(.frame(time: Double(death))).state
            XCTAssertEqual(state, death < 3 ? .live : .failedToStart, "death \(death)")
            if death < 3 {
                self.runDue()
            }
        }
        // No process runs now (the abort's retry dies too): the other widgets' ends must not launch one to close in.
        self.killExtension()
        let launches = MessageWidgetExtensionHost.shared.launchCountForTesting
        self.runDue()
        XCTAssertEqual(other.execute(.frame(time: 4)).state, .failedToStart)
        XCTAssertEqual(widget.execute(.frame(time: 5)).state, .failedToStart)
        widget.teardown()
        other.teardown()
        XCTAssertEqual(MessageWidgetExtensionHost.shared.launchCountForTesting, launches, "nothing launched")
    }
}
