import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The extension path's events in the app's log, under the app configuration's flag (M7 Task 3): deaths with their
/// verdicts, held boots, evictions, failed starts and the app's refusals, nothing at all without a sink.
final class ExtensionLogTests: XCTestCase {
    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 11)
    private let supervisor = MessageWidgetExtensionSupervisor()
    private var lines: [String] = []
    private var transports: [ExtensionWidgetCoreTransport] = []

    private static let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                                 contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))

    private func transport(_ channel: InMemoryWidgetExtensionChannel, source: String = "<p style=\"margin:0;height:80px\">x</p>") -> ExtensionWidgetCoreTransport {
        let setup = WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: MessageWidgetContext(),
                                    startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product, pinnedPageClock: ExtensionLogTests.clock)
        let transport = ExtensionWidgetCoreTransport(setup: setup, channel: channel, timers: ManualWakeScheduler(), supervisor: self.supervisor)
        self.transports.append(transport)
        return transport
    }

    override func setUp() {
        super.setUp()
        MessageWidgetCore.mediaTimeForTesting = { 1000.0 }
        MessageWidgetIsolationLog.sink = { [unowned self] line in
            self.lines.append(line)
        }
    }

    override func tearDown() {
        MessageWidgetIsolationLog.sink = nil
        for transport in self.transports {
            transport.teardown()
        }
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    private func logged(_ part: String) -> Bool {
        return self.lines.contains { $0.contains(part) }
    }

    func testADeathIsLoggedWithItsVerdict() {
        let channel = InMemoryWidgetExtensionChannel()
        let widget = self.transport(channel)
        _ = widget.execute(ExtensionLogTests.boot)
        channel.kill()
        _ = widget.execute(.frame(time: 1))
        XCTAssertTrue(self.logged("death"), self.lines.joined(separator: "\n"))
        XCTAssertTrue(self.logged("reboot"), self.lines.joined(separator: "\n"))
    }

    func testAHeldBootIsLogged() {
        let channel = InMemoryWidgetExtensionChannel()
        channel.footprint = 26 << 20
        _ = self.transport(channel).execute(ExtensionLogTests.boot)
        _ = self.transport(channel).execute(ExtensionLogTests.boot)
        XCTAssertTrue(self.logged("held"), self.lines.joined(separator: "\n"))
    }

    func testAFailedStartIsLogged() {
        let channel = InMemoryWidgetExtensionChannel()
        channel.rewrite = { _, _ in .failure(.unavailable) }
        XCTAssertEqual(self.transport(channel).execute(ExtensionLogTests.boot).state, .failedToStart)
        XCTAssertTrue(self.logged("failed to start"), self.lines.joined(separator: "\n"))
    }

    func testARefusalIsLogged() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        channel.rewrite = { _, result in
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.report.bridgeCalls = [.openLink("https://example.com")]
            reply.task = task
            return .success(reply)
        }
        let widget = self.transport(channel)
        _ = widget.execute(ExtensionLogTests.boot)
        forge = true
        _ = widget.execute(.frame(time: 1))
        XCTAssertTrue(self.logged("refused"), self.lines.joined(separator: "\n"))
    }

    func testNothingIsFormattedWithoutASink() {
        MessageWidgetIsolationLog.sink = nil
        var formatted = 0
        MessageWidgetIsolationLog.log({
            formatted += 1
            return "x"
        }())
        XCTAssertEqual(formatted, 0)
    }

    // MARK: M7's review (minor 4): what a compromised extension can put in the app's log

    func testAHeldBootIsLoggedOnceWhateverItIsAsked() {
        let channel = InMemoryWidgetExtensionChannel()
        channel.footprint = 26 << 20
        _ = self.transport(channel).execute(ExtensionLogTests.boot)
        let held = self.transport(channel)
        _ = held.execute(ExtensionLogTests.boot)
        for frame in 0 ..< 5 {
            _ = held.execute(.frame(time: Double(frame)))
        }
        XCTAssertEqual(self.lines.filter { $0.contains("held") }.count, 1, self.lines.joined(separator: "\n"))
    }

    func testRefusalsAreOneLineAReply() {
        let channel = InMemoryWidgetExtensionChannel()
        var forge = false
        channel.rewrite = { _, result in
            guard forge, case var .success(reply) = result, var task = reply.task else {
                return result
            }
            task.report.bridgeCalls = Array(repeating: .openLink("https://example.com"), count: 200)
            reply.task = task
            return .success(reply)
        }
        let widget = self.transport(channel)
        _ = widget.execute(ExtensionLogTests.boot)
        forge = true
        _ = widget.execute(.frame(time: 1))
        XCTAssertEqual(self.lines.filter { $0.contains("refused") }.count, 1, self.lines.joined(separator: "\n"))
    }

    func testTheExtensionsTextIsCut() {
        let channel = InMemoryWidgetExtensionChannel()
        channel.rewrite = { request, result in
            guard case .open = request, case var .success(reply) = result else {
                return result
            }
            reply.failure = String(repeating: "x", count: 100_000)
            return .success(reply)
        }
        _ = self.transport(channel).execute(ExtensionLogTests.boot)
        XCTAssertFalse(self.lines.isEmpty)
        XCTAssertTrue(self.lines.allSatisfy { $0.utf16.count <= 512 }, "\(self.lines.map(\.utf16.count))")
    }
}
