import MessageWidgetRendering
import XCTest
@testable import MessageWidget

/// The widget core's task protocol (`WidgetCoreTask`) and its in-process transport: each task runs today's core call, a
/// touch and an evaluation answer in the snapshot, and a wake crosses as a token.
class InProcessTransportTests: MessageWidgetTestCase {
    private func makeTransport(_ source: String) -> InProcessWidgetCoreTransport {
        let setup = WidgetCoreSetup(source: source, stoppedLabel: "Widget stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: MessageWidgetContext(), startsStopped: false, scale: 1.0, limits: .strict, cpuLimits: .product)
        return InProcessWidgetCoreTransport(setup: setup, commitSink: MessageWidgetInstance.StorageCommitSink())
    }

    private func execute(_ transport: InProcessWidgetCoreTransport, _ task: WidgetCoreTask) -> WidgetSnapshot {
        return self.onWorker {
            transport.execute(task)
        }
    }

    private static let boot = WidgetCoreBoot(width: 300.0, maximumHeight: WidgetTreeRenderer.maximumHeight, theme: .light, visible: true, reducedMotion: false, contentSafeArea: .none, state: .empty)

    func testEveryTaskHasTodaysKind() {
        let touch = WidgetCoreTouch(action: 0, point: .zero, pointer: 1, primary: true, mouse: false, button: 0)
        let cases: [(WidgetCoreTask, WidgetSnapshot.Kind)] = [
            (.boot(InProcessTransportTests.boot), .boot),
            (.setWidth(300.0, fill: false), .layout),
            (.setWidth(300.0, fill: true), .layout),
            (.setMaximumHeight(400.0), .layout),
            (.setContentSafeArea(.none), .layout),
            (.setTheme(.light), .theme),
            (.setReducedMotion(true), .theme),
            (.setState(.empty), .state),
            (.completeRequest(id: 1, outcome: .timeout), .state),
            (.setVisible(false), .visibility),
            (.touch(touch), .touch),
            (.frame(time: 0.0), .frame),
            (.wake(key: "wake", token: 1), .wake),
            (.wake(key: "timer-1", token: 2), .timer),
            (.exportSelection(visibleHeight: 100.0), .selection),
            (.draw(request: 1), .draw),
            (.evaluate("1"), .event),
        ]
        for (task, kind) in cases {
            XCTAssertEqual(task.kind, kind, "\(task)")
        }
    }

    func testABootThenATouchDownAnswersTheWidgetsPress() {
        let transport = self.makeTransport("<!doctype html><body style='margin:0'><div style='height:40px'></div>"
            + "<div style='touch-action:none;height:40px'></div></body>")
        defer {
            self.onWorker { transport.teardown() }
        }
        XCTAssertEqual(self.execute(transport, .boot(InProcessTransportTests.boot)).state, .live)
        // A mouse press always claims sideways drags, and holds where its button is the primary one.
        let down = self.execute(transport, .touch(WidgetCoreTouch(action: 0, point: CGPoint(x: 50.0, y: 20.0), pointer: 1, primary: true, mouse: true, button: 0)))
        XCTAssertEqual(down.kind, .touch)
        XCTAssertEqual(down.press.claim, [.horizontal])
        XCTAssertTrue(down.press.hold)
        let up = self.execute(transport, .touch(WidgetCoreTouch(action: 3, point: CGPoint(x: 50.0, y: 20.0), pointer: 1, primary: true, mouse: true, button: 0)))
        XCTAssertEqual(up.press, .none, "only a down answers")
    }

    func testEvaluateReturnsItsResultInTheSnapshot() {
        let transport = self.makeTransport("<!doctype html><p>x</p>")
        defer {
            self.onWorker { transport.teardown() }
        }
        _ = self.execute(transport, .boot(InProcessTransportTests.boot))
        let snapshot = self.execute(transport, .evaluate("String(6 * 7)"))
        XCTAssertEqual(snapshot.kind, .event)
        XCTAssertEqual(snapshot.evaluation, "42")
    }

    /// The core's wakes fire on main as a key and a token; the token's task runs the wake once.
    func testAWakeRunsOnceForItsToken() {
        let transport = self.makeTransport("<!doctype html><p>x</p>")
        defer {
            self.onWorker { transport.teardown() }
        }
        var due: [(key: String, token: Int)] = []
        transport.onWakeDue = { key, token in
            XCTAssertTrue(Thread.isMainThread)
            due.append((key, token))
        }
        var runs = 0
        _ = transport.timers.schedule(after: 0.0, key: "wake") {
            runs += 1
        }
        XCTAssertTrue(self.pump(until: { !due.isEmpty }))
        XCTAssertEqual(due.first?.key, "wake")
        let token = due[0].token
        XCTAssertEqual(self.execute(transport, .wake(key: "wake", token: token)).kind, .wake)
        XCTAssertEqual(runs, 1)
        _ = self.execute(transport, .wake(key: "wake", token: token))
        XCTAssertEqual(runs, 1, "a token runs once")
    }

    /// A newer fire of the same key replaced the older one's task in the handshake: the older token runs nothing.
    func testAnOlderWakeTokenOfTheSameKeyRunsNothing() {
        let transport = self.makeTransport("<!doctype html><p>x</p>")
        defer {
            self.onWorker { transport.teardown() }
        }
        var due: [Int] = []
        transport.onWakeDue = { _, token in
            due.append(token)
        }
        var runs: [String] = []
        _ = transport.timers.schedule(after: 0.0, key: "wake") {
            runs.append("first")
        }
        _ = transport.timers.schedule(after: 0.0, key: "wake") {
            runs.append("second")
        }
        XCTAssertTrue(self.pump(until: { due.count == 2 }))
        XCTAssertLessThan(due[0], due[1])
        _ = self.execute(transport, .wake(key: "wake", token: due[1]))
        _ = self.execute(transport, .wake(key: "wake", token: due[0]))
        XCTAssertEqual(runs, ["second"])
    }

    func testAWakeAfterTeardownRunsNothing() {
        let transport = self.makeTransport("<!doctype html><p>x</p>")
        var due: [Int] = []
        transport.onWakeDue = { _, token in
            due.append(token)
        }
        var runs = 0
        _ = transport.timers.schedule(after: 0.0, key: "wake") {
            runs += 1
        }
        XCTAssertTrue(self.pump(until: { !due.isEmpty }))
        XCTAssertEqual(transport.pendingWakeCountForTesting, 1)
        self.onWorker { transport.teardown() }
        XCTAssertEqual(transport.pendingWakeCountForTesting, 0, "the teardown drops every stored wake")
        _ = self.execute(transport, .wake(key: "wake", token: due[0]))
        XCTAssertEqual(runs, 0)
    }
}
