import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The extension path under the runtime extension's one memory budget (M6 Task 2): transports over the in-memory channel,
/// a supervisor of their own, and footprints the channel puts in the replies.
final class ExtensionBudgetTests: XCTestCase {
    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 3)
    private let mb: UInt64 = 1 << 20
    private let supervisor = MessageWidgetExtensionSupervisor()
    private var channels: [InMemoryWidgetExtensionChannel] = []
    /// The footprint every reply carries from now on.
    private var footprint: UInt64 = 0 {
        didSet {
            for channel in self.channels {
                channel.footprint = self.footprint
            }
        }
    }
    private var due: [(transport: ExtensionWidgetCoreTransport, key: String, token: Int)] = []
    private var transports: [ExtensionWidgetCoreTransport] = []

    private func setup(_ source: String = "<p style=\"margin:0;height:80px\">x</p>", storage: MessageWidgetStorage = .empty) -> WidgetCoreSetup {
        return WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: storage, context: MessageWidgetContext(),
                               startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product, pinnedPageClock: ExtensionBudgetTests.clock)
    }

    private func boot(visible: Bool = true, width: CGFloat = 360) -> WidgetCoreTask {
        return .boot(WidgetCoreBoot(width: width, maximumHeight: 600, theme: .light, visible: visible, reducedMotion: false,
                                    contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))
    }

    private func transport(_ channel: InMemoryWidgetExtensionChannel, _ setup: WidgetCoreSetup? = nil) -> ExtensionWidgetCoreTransport {
        self.channels.append(channel)
        let transport = ExtensionWidgetCoreTransport(setup: setup ?? self.setup(), channel: channel, timers: ManualWakeScheduler(), supervisor: self.supervisor)
        transport.onWakeDue = { [unowned self, unowned transport] key, token in
            self.due.append((transport, key, token))
        }
        self.transports.append(transport)
        return transport
    }

    /// The wakes the transports posted to main, delivered, as the instance runs them.
    private func runDue() -> [(key: String, snapshot: WidgetSnapshot)] {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        let due = self.due
        self.due.removeAll()
        return due.map { ($0.key, $0.transport.execute(.wake(key: $0.key, token: $0.token))) }
    }

    private func opens(_ channel: InMemoryWidgetExtensionChannel) -> [WidgetCoreSetup] {
        return channel.requests.compactMap { request in
            if case let .open(_, setup) = request {
                return setup
            }
            return nil
        }
    }

    private func boots(_ channel: InMemoryWidgetExtensionChannel) -> [WidgetCoreBoot] {
        return channel.requests.compactMap { request in
            if case let .task(_, .boot(boot)) = request {
                return boot
            }
            return nil
        }
    }

    override func setUp() {
        super.setUp()
        MessageWidgetCore.mediaTimeForTesting = { 1000.0 }
    }

    override func tearDown() {
        for transport in self.transports {
            transport.teardown()
        }
        self.transports.removeAll()
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    /// A boot that does not fit waits with no size (the bubble keeps its placeholder) and nothing sent, and boots once
    /// another widget closes.
    func testABootThatDoesNotFitWaitsUntilAnotherWidgetCloses() {
        let first = InMemoryWidgetExtensionChannel(), second = InMemoryWidgetExtensionChannel()
        let a = self.transport(first), b = self.transport(second)
        self.footprint = 26 * self.mb
        XCTAssertNotNil(a.execute(self.boot()).size)
        let held = b.execute(self.boot())
        XCTAssertEqual(held.state, .live)
        XCTAssertNil(held.size, "the placeholder")
        XCTAssertFalse(held.needsDraw)
        XCTAssertTrue(second.requests.isEmpty, "nothing reached the extension")
        XCTAssertEqual(b.execute(.setTheme(.dark)).state, .live, "a held widget's tasks are its own")
        XCTAssertTrue(second.requests.isEmpty)
        XCTAssertTrue(self.runDue().isEmpty)

        self.footprint = 12 * self.mb
        a.teardown()
        let ran = self.runDue()
        XCTAssertEqual(ran.map(\.key), ["extension-boot"])
        XCTAssertNotNil(ran.first?.snapshot.size, "booted")
        XCTAssertEqual(ran.first?.snapshot.needsDraw, true)
        XCTAssertEqual(self.boots(second).map(\.theme.isDark), [true], "with the theme it was given while it waited")
    }

    /// Past the budget, the off-screen widget seen longest ago is stopped (its extension widget closed, its state live:
    /// its tiles stay), and boots again, with what it was given and committed since, once it is back on screen. A widget on
    /// screen is never evicted.
    func testPastTheBudgetTheOffScreenWidgetIsEvictedAndBootsAgainOnScreen() {
        let first = InMemoryWidgetExtensionChannel(), second = InMemoryWidgetExtensionChannel()
        // It commits k = 2 at its boot, over the k = 1 it was given.
        let source = "<p style=\"margin:0;height:80px\">x</p><script>localStorage.setItem('k', String(Number(localStorage.getItem('k')) + 1))</script>"
        let a = self.transport(first, self.setup(source, storage: MessageWidgetStorage(local: [MessageWidgetStorage.Entry(key: "k", value: "1")], session: [])))
        let b = self.transport(second)
        self.footprint = 20 * self.mb
        _ = a.execute(self.boot())
        _ = b.execute(self.boot())
        _ = a.execute(.setWidth(300, fill: false))
        _ = a.execute(.setVisible(false))

        self.footprint = 30 * self.mb
        _ = b.execute(.frame(time: 1000))
        let evicted = self.runDue()
        XCTAssertEqual(evicted.map(\.key), ["extension-evict"])
        XCTAssertEqual(evicted.first?.snapshot.state, .live, "never frozen: no badge, the tiles stay")
        XCTAssertTrue(first.requests.contains { if case .close = $0 { return true }; return false })
        _ = b.execute(.frame(time: 1001))
        XCTAssertTrue(self.runDue().isEmpty, "the widget on screen is never evicted")

        // The memory the eviction freed shows in the next reply.
        self.footprint = 14 * self.mb
        _ = b.execute(.frame(time: 1002))
        let back = a.execute(.setVisible(true))
        XCTAssertNotNil(back.size)
        XCTAssertEqual(back.needsDraw, true)
        let opens = self.opens(first)
        XCTAssertEqual(opens.count, 2, "opened again")
        XCTAssertEqual(opens.last?.storage.local, [MessageWidgetStorage.Entry(key: "k", value: "2")], "the storage as committed")
        XCTAssertEqual(self.boots(first).last?.width, 300)
        XCTAssertEqual(self.boots(first).last?.visible, true)
    }

    /// M6's review (M5): a held boot goes once a report shows the room, without waiting for a close.
    func testAHeldBootGoesOnceAReportShowsRoom() {
        let first = InMemoryWidgetExtensionChannel(), second = InMemoryWidgetExtensionChannel()
        let a = self.transport(first), b = self.transport(second)
        self.footprint = 26 * self.mb
        _ = a.execute(self.boot())
        XCTAssertNil(b.execute(self.boot()).size, "held")
        self.footprint = 12 * self.mb
        _ = a.execute(.frame(time: 1000))
        XCTAssertNotNil(self.runDue().first?.snapshot.size, "booted")
    }

    /// An evicted widget that stays off screen boots nothing, whatever it is asked.
    func testAnEvictedWidgetOffScreenStaysStopped() {
        let first = InMemoryWidgetExtensionChannel(), second = InMemoryWidgetExtensionChannel()
        let a = self.transport(first), b = self.transport(second)
        self.footprint = 20 * self.mb
        _ = a.execute(self.boot(visible: false))
        _ = b.execute(self.boot())
        self.footprint = 30 * self.mb
        _ = b.execute(.frame(time: 1000))
        XCTAssertEqual(self.runDue().map(\.key), ["extension-evict"])
        let sent = first.requests.count
        self.footprint = 10 * self.mb
        _ = a.execute(.setTheme(.dark))
        _ = a.execute(.wake(key: "extension-boot", token: 99))
        XCTAssertEqual(first.requests.count, sent)
    }
}
