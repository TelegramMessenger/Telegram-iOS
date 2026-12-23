import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The release check can fail (M8's review: it passed with nothing run, a death after the last reply, the app's own
/// stops, held boots never driven, and no budget acting) and can pass: driven over the in-memory extension, which a test
/// kills or forges, with a footprint per open widget so the budget acts.
final class ExtensionReleaseCheckTests: XCTestCase {
    private let documents: [(name: String, source: String)] = [
        ("a.html", "<p style='margin:0;height:60px'>a</p>"),
        ("b.html", "<p style='margin:0;height:80px'>b</p><script>setTimeout(() => document.body.style.background = '#eee', 50)</script>"),
        ("c.html", "<button onclick=\"this.textContent = 'tapped'\">c</button>"),
    ]

    private var options: MessageWidgetExtensionReleaseCheck.Options {
        var options = MessageWidgetExtensionReleaseCheck.Options()
        options.alive = 2
        options.secondsPerDocument = 0.05
        options.budgetWidgets = 10
        options.costSampleEvery = 0
        return options
    }

    private func channel() -> InMemoryWidgetExtensionChannel {
        let channel = InMemoryWidgetExtensionChannel()
        channel.footprintPerWidget = 5 << 20
        return channel
    }

    private func run(_ channel: InMemoryWidgetExtensionChannel, expected: Int? = nil) -> MessageWidgetExtensionReleaseCheck.Report {
        var report: MessageWidgetExtensionReleaseCheck.Report?
        let done = DispatchSemaphore(value: 0)
        let documents = self.documents, options = self.options
        DispatchQueue.global().async {
            report = MessageWidgetExtensionReleaseCheck.run(documents: documents, expected: expected, channel: channel, options: options)
            done.signal()
        }
        while done.wait(timeout: .now()) == .timedOut {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
        return report!
    }

    /// The widget id the n-th `.open` named.
    private final class Opens {
        private let lock = NSLock()
        private var ids: [UInt64] = []

        func note(_ request: WidgetExtensionRequest) {
            if case let .open(widget, _) = request {
                self.lock.lock()
                self.ids.append(widget)
                self.lock.unlock()
            }
        }

        func id(_ index: Int) -> UInt64? {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return index < self.ids.count ? self.ids[index] : nil
        }
    }

    func testAnHonestRunPasses() {
        let report = self.run(self.channel())
        XCTAssertTrue(report.passed, "\(report)")
        XCTAssertEqual(report.live, 3)
        XCTAssertGreaterThan(report.evictions, 0)
        XCTAssertGreaterThan(report.evictedBootedAgain, 0)
    }

    func testNothingRunIsNoPass() {
        let missing = self.channel()
        missing.rewrite = { request, result in
            if case .open = request {
                return .failure(.unavailable)
            }
            return result
        }
        let report = self.run(missing)
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.failedToStart.count, 3)
        XCTAssertFalse(self.run(self.channel(), expected: 5).passed, "fewer documents than expected")
    }

    func testADeathUnderADocumentFailsAndNamesIt() {
        let channel = self.channel()
        let opens = Opens()
        var killed = false
        channel.rewrite = { [unowned channel] request, result in
            opens.note(request)
            if !killed, case let .task(widget, .touch) = request, widget == opens.id(1) {
                killed = true
                channel.kill()
                return .failure(.interrupted)
            }
            return result
        }
        let report = self.run(channel)
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.deathsUnder, ["b.html"])
    }

    func testADeathAfterTheLastReplyFails() {
        let channel = self.channel()
        var killed = false
        channel.rewrite = { [unowned channel] request, result in
            if !killed, case .ping = request {
                // The process went after the last close answered: the ping reaches a new one.
                killed = true
                channel.kill()
                return channel.send(.ping, timeout: 1.0)
            }
            return result
        }
        let report = self.run(channel)
        XCTAssertFalse(report.passed)
        XCTAssertNotEqual(report.closingPingPid, report.processes.first)
    }

    func testTheAppsOwnStopFails() {
        let channel = self.channel()
        let opens = Opens()
        channel.rewrite = { request, result in
            opens.note(request)
            guard case let .task(widget, .draw) = request, widget == opens.id(0) else {
                if case let .task(widget, _) = request, widget == opens.id(0), case var .success(reply) = result, reply.task?.publish != nil {
                    reply.task?.publish = Data([0xff, 0x00, 0x13])
                    return .success(reply)
                }
                return result
            }
            return result
        }
        let report = self.run(channel)
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.stoppedByTheApp.count, 1, "\(report.stoppedByTheApp)")
        XCTAssertTrue(report.stoppedByRuntime.isEmpty)
    }

    func testABudgetThatNeverActsIsNoPass() {
        let channel = InMemoryWidgetExtensionChannel()
        let report = self.run(channel)
        XCTAssertFalse(report.passed)
        XCTAssertEqual(report.evictions, 0)
    }
}
