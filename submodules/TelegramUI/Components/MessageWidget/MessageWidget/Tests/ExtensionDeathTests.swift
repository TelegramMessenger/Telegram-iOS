import CoreGraphics
import Foundation
import XCTest
@testable import MessageWidget
import WidgetExtensionProtocol
import WidgetRuntimeExtensionLib

/// The extension path through the runtime extension's deaths and hangs (M6 Task 3): widgets sharing one in-memory
/// "process" that a test kills, hangs or makes ignore `.exit`, and a supervisor of their own.
final class ExtensionDeathTests: XCTestCase {
    private static let clock = WidgetPinnedClock(epochMs: 1_800_000_000_000, seed: 5)
    private let supervisor = MessageWidgetExtensionSupervisor()
    private let channel = InMemoryWidgetExtensionChannel()
    private var now = 1000.0
    private var active = true
    private var due: [(transport: ExtensionWidgetCoreTransport, key: String, token: Int)] = []
    private var transports: [ExtensionWidgetCoreTransport] = []
    /// The widgets whose next task kills the process under it (in flight: the suspect), or hangs.
    private var killsUnder = Set<UInt64>()
    private var hangsUnder = Set<UInt64>()

    private func setup() -> WidgetCoreSetup {
        return WidgetCoreSetup(source: "<p style=\"margin:0;height:80px\">x</p>", stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty,
                               context: MessageWidgetContext(), startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product,
                               pinnedPageClock: ExtensionDeathTests.clock)
    }

    private static let boot = WidgetCoreTask.boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: .light, visible: true, reducedMotion: false,
                                                                 contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))

    private func transport(boots: Bool = true) -> ExtensionWidgetCoreTransport {
        let transport = ExtensionWidgetCoreTransport(setup: self.setup(), channel: self.channel, timers: ManualWakeScheduler(), supervisor: self.supervisor)
        transport.onWakeDue = { [unowned self, unowned transport] key, token in
            self.due.append((transport, key, token))
        }
        self.transports.append(transport)
        if boots {
            XCTAssertEqual(transport.execute(ExtensionDeathTests.boot).state, .live)
        }
        return transport
    }

    /// The wakes posted to main, delivered as the instance runs them, until none is left.
    @discardableResult
    private func runDue() -> [WidgetSnapshot] {
        var ran: [WidgetSnapshot] = []
        for _ in 0 ..< 8 {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            let due = self.due
            self.due.removeAll()
            if due.isEmpty {
                break
            }
            ran.append(contentsOf: due.map { $0.transport.execute(.wake(key: $0.key, token: $0.token)) })
        }
        return ran
    }

    private var opens: Int {
        return self.channel.requests.filter { if case .open = $0 { return true }; return false }.count
    }

    override func setUp() {
        super.setUp()
        MessageWidgetCore.mediaTimeForTesting = { [unowned self] in self.now }
        self.supervisor.activity = { [unowned self] in self.active }
        self.channel.rewrite = { [unowned self] request, result in
            if case let .task(widget, _) = request {
                if self.killsUnder.remove(widget) != nil {
                    self.channel.kill()
                    return .failure(.interrupted)
                }
                if self.hangsUnder.remove(widget) != nil {
                    return .failure(.timedOut)
                }
            }
            return result
        }
    }

    override func tearDown() {
        for transport in self.transports {
            transport.teardown()
        }
        self.transports.removeAll()
        MessageWidgetCore.mediaTimeForTesting = nil
        super.tearDown()
    }

    private func widgetId(_ transport: ExtensionWidgetCoreTransport) -> UInt64 {
        return transport.extensionWidgetForTesting
    }

    /// A widget that finds its process gone reboots at once in the new one, and every other widget is woken and does too.
    func testInnocentWidgetsRebootAtOnceInTheNewProcess() {
        let a = self.transport(), b = self.transport()
        let opened = self.opens
        self.channel.kill()
        let parked = a.execute(.frame(time: 1))
        XCTAssertEqual(parked.state, .live)
        XCTAssertNotNil(parked.size, "its tiles kept meanwhile")
        let woken = self.runDue()
        XCTAssertTrue(!woken.isEmpty && woken.allSatisfy { $0.state == .live && $0.size != nil }, "live, with their tiles meanwhile")
        XCTAssertEqual(self.opens, opened + 2, "both opened again")
        XCTAssertEqual(b.execute(.frame(time: 2)).state, .live)
        XCTAssertEqual(self.opens, opened + 2)
    }

    /// The widget whose request the process died under is the suspect: it reboots (alone, on probation), and a second
    /// death under it stops it with its badge while the others run on.
    func testASuspectStopsAtASecondDeathAndTheOthersRunOn() {
        let a = self.transport(), b = self.transport()
        self.killsUnder.insert(self.widgetId(a))
        XCTAssertEqual(a.execute(.frame(time: 1)).state, .live, "its first death: rebooted")
        self.runDue()
        self.now += 10
        self.killsUnder.insert(self.widgetId(a))
        XCTAssertEqual(a.execute(.frame(time: 2)).state, .frozen(ExtensionWidgetCoreTransport.stoppedTheRuntime))
        self.runDue()
        XCTAssertEqual(b.execute(.frame(time: 3)).state, .live)
        XCTAssertEqual(a.execute(.frame(time: 4)).state, .frozen(ExtensionWidgetCoreTransport.stoppedTheRuntime), "for the session")
    }

    /// Three deaths in 60 s of activity: every widget shows the pill for the session, and nothing opens again.
    func testThreeDeathsInAMinuteGiveEveryWidgetThePill() {
        let a = self.transport(), b = self.transport()
        for second in [0.0, 20.0] {
            self.now = 1000 + second
            self.channel.kill()
            XCTAssertEqual(a.execute(.frame(time: second)).state, .live)
            self.runDue()
        }
        self.now = 1040
        self.channel.kill()
        XCTAssertEqual(a.execute(.frame(time: 40)).state, .failedToStart)
        self.runDue()
        let opened = self.opens
        XCTAssertEqual(b.execute(.frame(time: 41)).state, .failedToStart)
        XCTAssertEqual(self.transport(boots: false).execute(ExtensionDeathTests.boot).state, .failedToStart, "a widget made later too")
        XCTAssertEqual(self.opens, opened)
    }

    /// A death while the app is inactive blames no one and boots nothing; once active, the widget reboots on its next
    /// task, not as a suspect.
    func testADeathWhileInactiveBootsNothingUntilActive() {
        let a = self.transport()
        self.active = false
        let opened = self.opens
        self.killsUnder.insert(self.widgetId(a))
        XCTAssertEqual(a.execute(.setVisible(false)).state, .live)
        XCTAssertEqual(a.execute(.frame(time: 1)).state, .live)
        XCTAssertEqual(self.opens, opened, "nothing booted")
        self.active = true
        XCTAssertNotNil(a.execute(.setVisible(true)).size)
        XCTAssertEqual(self.opens, opened + 1)
        // Not a suspect then: a death under it now is its first.
        self.killsUnder.insert(self.widgetId(a))
        XCTAssertEqual(a.execute(.frame(time: 2)).state, .live)
    }

    /// A task past its timeout: the app sends `.exit`, sees the process go, and the hung widget reboots as the suspect.
    func testAHangSendsExitAndTheExtensionComesBack() {
        let a = self.transport()
        let pid = self.channel.pid
        self.hangsUnder.insert(self.widgetId(a))
        let back = a.execute(.frame(time: 1))
        XCTAssertTrue(self.channel.requests.contains(.exit))
        XCTAssertNotEqual(self.channel.pid, pid, "a new process")
        XCTAssertEqual(back.state, .live)
        XCTAssertNotNil(back.size)
    }

    // MARK: M6's review

    /// C1: an extension that cannot be launched (every open fails) ends in the pill after the third try, one try a task,
    /// never a loop of launches inside one task.
    func testAnExtensionThatCannotStartEndsInThePill() {
        let a = self.transport()
        self.channel.kill()
        self.channel.rewrite = { request, result in
            if case .open = request {
                return .failure(.interrupted)
            }
            return result
        }
        XCTAssertEqual(a.execute(.frame(time: 1)).state, .live, "parked: its process died")
        let before = self.opens
        let tries = self.runDue()
        XCTAssertEqual(tries.last?.state, .failedToStart)
        XCTAssertEqual(self.opens - before, 2, "the reboot's open and one more; with the death, three in all")
        XCTAssertTrue(self.supervisor.stoppedForSession)
    }

    /// I1: a widget its runtime stopped stays stopped: no death and no wake boots it again.
    func testAWidgetItsRuntimeStoppedIsNeverBootedAgain() {
        let stopped = ExtensionWidgetCoreTransport(setup: WidgetCoreSetup(source: "<!doctype html><p>x</p><script>for (;;) {}</script>", stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US",
                                                                          storage: .empty, context: MessageWidgetContext(), startsStopped: false, scale: 2.0, limits: .strict, cpuLimits: .product,
                                                                          pinnedPageClock: ExtensionDeathTests.clock),
                                                   channel: self.channel, timers: ManualWakeScheduler(), supervisor: self.supervisor)
        self.transports.append(stopped)
        stopped.onWakeDue = { [unowned self, unowned stopped] key, token in
            self.due.append((stopped, key, token))
        }
        guard case .frozen = stopped.execute(ExtensionDeathTests.boot).state else {
            return XCTFail("stopped by its runtime")
        }
        let other = self.transport()
        let opened = self.opens
        self.channel.kill()
        _ = other.execute(.frame(time: 1))
        self.runDue()
        guard case .frozen = stopped.execute(.wake(key: ExtensionWidgetCoreTransport.bootWake, token: 1)).state else {
            return XCTFail("still stopped")
        }
        XCTAssertEqual(self.opens, opened + 1, "only the other widget opened again")
    }

    /// An extension that ignores `.exit` is unusable: every widget shows the pill, for the session.
    func testAnIgnoredExitGivesEveryWidgetThePill() {
        let a = self.transport(), b = self.transport()
        XCTAssertNil(self.channel.send(.selfTest(html: Data(WidgetExtensionService.ignoreExitInput.utf8), width: 100), timeout: 2.0).failure)
        self.hangsUnder.insert(self.widgetId(a))
        XCTAssertEqual(a.execute(.frame(time: 1)).state, .failedToStart)
        self.runDue()
        XCTAssertEqual(b.execute(.frame(time: 2)).state, .failedToStart)
    }
}

private extension Result where Success == WidgetExtensionReply {
    var failure: String? {
        switch self {
        case let .success(reply):
            return reply.failure
        case let .failure(error):
            return "\(error)"
        }
    }
}
