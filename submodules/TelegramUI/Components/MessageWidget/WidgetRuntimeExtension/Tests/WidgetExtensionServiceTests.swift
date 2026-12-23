import Foundation
import XCTest

import WidgetCoreKit
import WidgetCoreValues
import WidgetExtensionProtocol
@testable import WidgetRuntimeExtensionLib
import WidgetRuntimeIOS

final class WidgetExtensionServiceTests: XCTestCase {
    private func fixture(_ name: String) throws -> Data {
        let url = try XCTUnwrap(Bundle(for: WidgetExtensionServiceTests.self).url(forResource: name, withExtension: "html"))
        return try Data(contentsOf: url)
    }

    func testPingAnswersTheVersionAndPid() {
        let reply = WidgetExtensionService().handle(.ping)
        XCTAssertEqual(reply.protocolVersion, WidgetExtensionProtocol.version)
        XCTAssertEqual(reply.pid, getpid())
        XCTAssertNil(reply.failure)
    }

    func testASelfTestBootsTheWeatherFixture() throws {
        let html = try self.fixture("01-weather-card")
        let service = WidgetExtensionService()
        let first = service.handle(.selfTest(html: html, width: 360))
        XCTAssertNil(first.failure)
        XCTAssertEqual(first.width, 360)
        XCTAssertGreaterThan(first.height ?? 0, 50)
        XCTAssertNotEqual(first.treeDumpHash, 0)
        let second = service.handle(.selfTest(html: html, width: 360))
        XCTAssertEqual(second.treeDumpHash, first.treeDumpHash)
        XCTAssertEqual(second.height, first.height)
    }

    /// 64 KB of bytes from a fixed LCG: the same garbage every run.
    static func garbage() -> Data {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15
        return Data((0 ..< 65536).map { _ in
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> 33)
        })
    }

    /// HTML accepts any bytes, so garbage boots as text: the reply comes back, never a crash.
    func testASelfTestOfGarbageAnswers() {
        for input in [WidgetExtensionServiceTests.garbage(), Data()] {
            let reply = WidgetExtensionService().handle(.selfTest(html: input, width: 360))
            XCTAssertEqual(reply.pid, getpid())
            XCTAssertEqual(reply.protocolVersion, WidgetExtensionProtocol.version)
        }
    }

    /// The self-test pins the page's clock and Math.random, so two boots of one document compare equal whenever they run.
    func testASelfTestIsDeterministic() {
        let html = Data("<p id=t></p><script>document.getElementById('t').textContent = Date.now() + ' ' + Math.random()</script>".utf8)
        let service = WidgetExtensionService()
        let first = service.handle(.selfTest(html: html, width: 360))
        Thread.sleep(forTimeInterval: 0.02)
        let second = service.handle(.selfTest(html: html, width: 360))
        XCTAssertNil(first.failure)
        XCTAssertNotEqual(first.treeDumpHash, 0)
        XCTAssertEqual(second.treeDumpHash, first.treeDumpHash)
    }

    func testTheDumpHashIsFNV1a() {
        XCTAssertEqual(WidgetExtensionService.treeDumpHash(""), 0)
        // FNV-1a 64 of "a": 0xaf63dc4c8601ec8c.
        XCTAssertEqual(WidgetExtensionService.treeDumpHash("a"), 0xaf63_dc4c_8601_ec8c)
    }

    // MARK: hosted widgets (M4)

    private final class TestWakes: WidgetWakeScheduling {
        private final class Handle: WidgetWakeHandle {
            func cancel() {
            }
        }

        func schedule(after delay: TimeInterval, key: String, _ body: @escaping () -> Void) -> WidgetWakeHandle {
            return Handle()
        }
    }

    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 1)

    private func setup(_ html: String, cpuLimitMs: Double = 500.0) -> WidgetCoreSetup {
        let limits = MessageWidgetCpuLimits(cpuLimitMs: cpuLimitMs, cpuQuotaMs: max(300.0, cpuLimitMs), cpuQuotaWindowMs: 1000.0, cpuKillAfterMs: 0.0, mainThreadQuotaMs: 100.0)
        return WidgetCoreSetup(source: html, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: MessageWidgetContext(),
                               startsStopped: false, scale: 1.0, limits: .strict, cpuLimits: limits, pinnedPageClock: Self.clock)
    }

    private static let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                                 contentSafeArea: MessageWidgetContentSafeArea(), state: MessageWidgetState(chatData: nil, publicData: nil)))

    private func dump(_ publish: Data?) -> String? {
        guard let publish else {
            return nil
        }
        return try? WRTreeDecoder().decode(publish).tree?.dump
    }

    override func tearDown() {
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    /// The extension's widget publishes the tree the app's own core makes of the same document.
    func testAWidgetBootsAndItsPublishDecodesToTheAppsTree() throws {
        let html = String(decoding: try self.fixture("01-weather-card"), as: UTF8.self)
        let service = WidgetExtensionService()
        XCTAssertNil(service.handle(.open(widget: 1, setup: self.setup(html))).failure)
        let reply = service.handle(.task(widget: 1, task: Self.boot))
        XCTAssertNil(reply.failure)
        let task = try XCTUnwrap(reply.task)
        XCTAssertEqual(task.report.kind, .boot)
        XCTAssertEqual(task.report.state, .live)
        let extensionDump = try XCTUnwrap(self.dump(task.publish))

        let setup = self.setup(html)
        let core = MessageWidgetCore(source: setup.source, stoppedLabel: setup.stoppedLabel, maxMessageLength: setup.maxMessageLength, locale: setup.locale,
                                     timers: TestWakes(), scale: 1.0, cpuLimits: setup.cpuLimits, pinnedPageClock: Self.clock)
        _ = core.execute(Self.boot, wakeBody: { _, _ in nil })
        XCTAssertEqual(extensionDump, core.renderer?.treeDump)
        core.teardown()
        _ = service.handle(.close(widget: 1))
    }

    /// A timer's wake is reported with the reply; asked for once it is due it runs the timer, and asked for again it
    /// runs nothing.
    func testAWakeRoundTripsOnce() throws {
        var now = 1000.0
        MessageWidgetCore.mediaTimeForTesting = { now }
        let html = "<body><p id=p>wait</p><script>setTimeout(() => { document.getElementById('p').textContent = 'done' }, 50)</script></body>"
        let service = WidgetExtensionService()
        _ = service.handle(.open(widget: 2, setup: self.setup(html)))
        let booted = try XCTUnwrap(service.handle(.task(widget: 2, task: Self.boot)).task)
        let wake = try XCTUnwrap(booted.wakes.first)
        XCTAssertEqual(wake.key, "wake")
        XCTAssertGreaterThanOrEqual(wake.at, 1000.04)
        XCTAssertFalse(self.dump(booted.publish)?.contains("done") ?? true)
        now = 1000.1
        let woken = try XCTUnwrap(service.handle(.wake(widget: 2, wake: wake.id)).task)
        XCTAssertEqual(woken.report.kind, .wake)
        XCTAssertTrue(self.dump(woken.publish)?.contains("done") ?? false, "the timer ran")
        XCTAssertTrue(woken.wakes.isEmpty)
        let again = try XCTUnwrap(service.handle(.wake(widget: 2, wake: wake.id)).task)
        XCTAssertNil(self.dump(again.publish) ?? nil, "nothing new: an unchanged message carries no tree")
        _ = service.handle(.close(widget: 2))
    }

    func testAClosedOrUnknownWidgetAnswersAFailure() {
        let service = WidgetExtensionService()
        XCTAssertNotNil(service.handle(.task(widget: 9, task: Self.boot)).failure)
        _ = service.handle(.open(widget: 3, setup: self.setup("<p>x</p>")))
        XCTAssertNil(service.handle(.task(widget: 3, task: Self.boot)).failure)
        XCTAssertNotNil(service.handle(.task(widget: 3, task: .draw(request: 1))).failure, "the app draws")
        _ = service.handle(.close(widget: 3))
        XCTAssertNotNil(service.handle(.task(widget: 3, task: .setVisible(false))).failure)
    }

    /// One widget spinning holds one of the extension's threads; two others' tasks still run, on the other.
    func testTwoWidgetsRunWhileAThirdSpins() {
        let service = WidgetExtensionService()
        _ = service.handle(.open(widget: 10, setup: self.setup("<body><script>const end = Date.now() + 1e9; while (true) {}</script></body>", cpuLimitMs: 3000.0)))
        _ = service.handle(.open(widget: 11, setup: self.setup("<p>a</p>")))
        _ = service.handle(.open(widget: 12, setup: self.setup("<p>b</p>")))
        let spun = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var spinnerDone = false
        service.handle(.task(widget: 10, task: Self.boot)) { _ in
            lock.lock()
            spinnerDone = true
            lock.unlock()
            spun.signal()
        }
        Thread.sleep(forTimeInterval: 0.1)
        let start = Date()
        XCTAssertNil(service.handle(.task(widget: 11, task: Self.boot)).failure)
        XCTAssertNil(service.handle(.task(widget: 12, task: Self.boot)).failure)
        lock.lock()
        let spinnerFinishedFirst = spinnerDone
        lock.unlock()
        XCTAssertFalse(spinnerFinishedFirst, "the other widgets waited for the spinning one")
        XCTAssertLessThan(Date().timeIntervalSince(start), 2.0)
        XCTAssertEqual(spun.wait(timeout: .now() + 10.0), .success, "the spinner stops at its slice")
        for id: UInt64 in [10, 11, 12] {
            _ = service.handle(.close(widget: id))
        }
    }

    // MARK: M6: the limits on the wall clock

    /// The extension cannot read CPU clocks (they read 0 there on a device), so its cores run their limits on the uptime
    /// clock.
    func testAnExtensionCoreReadsTheUptimeClock() {
        let service = WidgetExtensionService()
        _ = service.handle(.open(widget: 20, setup: self.setup("<p>a</p>")))
        XCTAssertNil(service.handle(.task(widget: 20, task: Self.boot)).failure)
        XCTAssertEqual(service.widgetForTesting(20)?.usesUptimeClockForCpu, true)
        _ = service.handle(.close(widget: 20))
    }

    /// A runaway in the extension stops at its slice, in widget-sandbox's words.
    func testARunawayInTheExtensionStopsAtItsSlice() {
        let service = WidgetExtensionService()
        _ = service.handle(.open(widget: 21, setup: self.setup("<!doctype html><p>x</p><script>for (;;) {}</script>", cpuLimitMs: 200.0)))
        let started = Date()
        let reply = service.handle(.task(widget: 21, task: Self.boot))
        guard case let .frozen(reason)? = reply.task?.report.state else {
            return XCTFail("\(String(describing: reply.task?.report.state))")
        }
        XCTAssertEqual(reason, "CPU limit exceeded: more than 200 ms of continuous execution (script)")
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.0)
        _ = service.handle(.close(widget: 21))
    }

    // MARK: M6: the budget

    /// Every task's reply and a close's carry the process footprint the app keeps under the budget.
    func testRepliesCarryTheFootprint() {
        let service = WidgetExtensionService()
        _ = service.handle(.open(widget: 30, setup: self.setup("<p>a</p>")))
        let booted = service.handle(.task(widget: 30, task: Self.boot))
        XCTAssertGreaterThan(booted.task?.footprintBytes ?? 0, 1 << 20)
        let closed = service.handle(.close(widget: 30))
        XCTAssertGreaterThan(closed.footprintBytes ?? 0, 1 << 20)
    }

    // MARK: M8's review: the renderer's caches in a process whose widgets come and go

    /// A close past the purge threshold (this test process always is) empties the renderer's process-wide caches: no
    /// font is cached once the last widget has closed (they grew with every widget the extension ever laid out).
    func testACloseEmptiesTheRenderersSharedCaches() {
        let service = WidgetExtensionService()
        var sizes = ""
        for size in 9 ... 40 {
            sizes += "<p style='font-size:\(size)px;font-weight:\(size % 2 == 0 ? 400 : 700)'>text at \(size)</p>"
        }
        _ = service.handle(.open(widget: 40, setup: self.setup("<body>\(sizes)</body>")))
        XCTAssertNil(service.handle(.task(widget: 40, task: Self.boot)).failure)
        XCTAssertGreaterThan(WRSession.sharedCachedFontCount(), 0)
        XCTAssertGreaterThan(WidgetExtensionService.footprint(), WidgetExtensionService.purgeFootprintBytes)
        _ = service.handle(.close(widget: 40))
        XCTAssertEqual(WRSession.sharedCachedFontCount(), 0)
    }
}
