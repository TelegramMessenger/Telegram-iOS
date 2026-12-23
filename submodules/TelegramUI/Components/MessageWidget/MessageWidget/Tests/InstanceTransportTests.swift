import XCTest
@testable import MessageWidget

/// A transport with no core: it records the tasks it is given and answers each with a snapshot the test shapes.
private final class RecordingWidgetCoreTransport: WidgetCoreTransport {
    var onWakeDue: ((_ key: String, _ token: Int) -> Void)?
    let commitSink = MessageWidgetInstance.StorageCommitSink()

    private let lock = NSLock()
    private var recordedTasks: [WidgetCoreTask] = []
    private var recordedEvents: [String] = []
    private var sequence = 0
    private var width: CGFloat = 0.0
    private var nextSize: CGSize? = CGSize(width: 320.0, height: 120.0)
    private var nextPress: MessageWidgetPress = .none
    private var gate: DispatchSemaphore?

    var tasks: [WidgetCoreTask] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.recordedTasks
    }

    /// "execute <kind>" and "teardown", in the order they ran.
    var events: [String] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.recordedEvents
    }

    var size: CGSize? {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.nextSize
        }
        set {
            self.lock.lock()
            self.nextSize = newValue
            self.lock.unlock()
        }
    }

    var press: MessageWidgetPress {
        get {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.nextPress
        }
        set {
            self.lock.lock()
            self.nextPress = newValue
            self.lock.unlock()
        }
    }

    /// While set, every task waits for the semaphore before it runs (a busy extension).
    func hold(_ gate: DispatchSemaphore?) {
        self.lock.lock()
        self.gate = gate
        self.lock.unlock()
    }

    func execute(_ task: WidgetCoreTask) -> WidgetSnapshot {
        self.lock.lock()
        let gate = self.gate
        self.lock.unlock()
        gate?.wait()
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        self.sequence += 1
        self.recordedTasks.append(task)
        self.recordedEvents.append("execute \(task.kind)")
        switch task {
        case let .boot(boot):
            self.width = boot.width
        case let .setWidth(width, _):
            self.width = width
        default:
            break
        }
        var drawRequest = 0
        if case let .draw(request) = task {
            drawRequest = request
        }
        var snapshot = WidgetSnapshot(sequence: self.sequence, kind: task.kind, width: self.width, size: self.nextSize, resizeAnchor: .top, frame: nil, needsDraw: false, drawRequest: drawRequest, state: .live, bridgeCalls: [], wantsFrame: false, lastError: nil, diagnostics: [], bootCpuMilliseconds: 0.0, cpuMilliseconds: 0.0, selectableText: nil, exportsSelection: false)
        if case .touch = task {
            snapshot.press = self.nextPress
        }
        return snapshot
    }

    func teardown() {
        self.lock.lock()
        self.recordedEvents.append("teardown")
        self.lock.unlock()
    }

    func documentElementAttribute(_ name: String) -> String? {
        return nil
    }

    func documentImage(rect: CGRect, scale: CGFloat) -> CGImage? {
        return nil
    }

    func stressStats() -> MessageWidgetStressStats? {
        return nil
    }
}

/// The instance reaches its widget's core only through `WidgetCoreTransport`: every test here runs it on a transport
/// that has no core.
class InstanceTransportTests: MessageWidgetTestCase {
    private func make(_ transport: RecordingWidgetCoreTransport, policy: MessageWidgetWaitPolicy = .unbounded, state: MessageWidgetState = .empty) -> MessageWidgetInstance {
        guard let instance = MessageWidgetInstance(transport: transport, theme: .light, state: state, pool: self.pool, waitPolicy: policy, turn: self.turn, scale: 1.0) else {
            XCTFail("no instance")
            fatalError()
        }
        return instance
    }

    func testTheFirstLayoutBootsWithTheInstancesParameters() {
        let transport = RecordingWidgetCoreTransport()
        transport.size = CGSize(width: 320.0, height: 150.0)
        let state = MessageWidgetState(chatData: Data("chat".utf8), publicData: nil)
        let instance = self.make(transport, state: state)
        defer {
            instance.destroy()
        }
        instance.maximumHeight = 400.0
        XCTAssertEqual(instance.layout(width: 320.0), CGSize(width: 320.0, height: 150.0))
        guard case let .boot(boot)? = transport.tasks.first else {
            return XCTFail("the first task is \(String(describing: transport.tasks.first))")
        }
        XCTAssertEqual(boot.width, 320.0)
        XCTAssertEqual(boot.maximumHeight, 400.0)
        XCTAssertEqual(boot.theme, .light)
        XCTAssertEqual(boot.visible, instance.isVisible)
        XCTAssertEqual(boot.contentSafeArea, .none)
        XCTAssertEqual(boot.state, state)
    }

    /// A down answers with its own snapshot's press; a down whose wait runs out is unanswered.
    func testATouchAnswersWithItsOwnSnapshotsPress() {
        let transport = RecordingWidgetCoreTransport()
        let instance = self.make(transport)
        defer {
            instance.destroy()
        }
        _ = instance.layout(width: 320.0)
        transport.press = .pointer
        XCTAssertEqual(instance.touch(action: 0, at: CGPoint(x: 10.0, y: 10.0), pointer: 1, primary: true), .pointer)
        transport.press = .none
        XCTAssertEqual(instance.touch(action: 0, at: CGPoint(x: 10.0, y: 10.0), pointer: 1, primary: true), .none, "never an earlier touch's press")

        let busy = RecordingWidgetCoreTransport()
        let capped = self.make(busy, policy: MessageWidgetWaitPolicy(cap: 0.0))
        _ = capped.layout(width: 320.0)
        XCTAssertTrue(self.pump(until: { capped.isIdleForTesting }))
        let gate = DispatchSemaphore(value: 0)
        busy.hold(gate)
        busy.press = .pointer
        XCTAssertEqual(capped.touch(action: 0, at: CGPoint(x: 10.0, y: 10.0), pointer: 1, primary: true), .unanswered)
        busy.hold(nil)
        gate.signal()
        XCTAssertTrue(self.pump(until: { capped.isIdleForTesting }))
        capped.destroy()
    }

    func testAWakeDueQueuesAWakeTaskWithItsKeyAndToken() {
        let transport = RecordingWidgetCoreTransport()
        let instance = self.make(transport)
        defer {
            instance.destroy()
        }
        _ = instance.layout(width: 320.0)
        XCTAssertNotNil(transport.onWakeDue, "the instance listens for wakes")
        transport.onWakeDue?("wake", 7)
        XCTAssertTrue(self.pump(until: { transport.tasks.contains(.wake(key: "wake", token: 7)) }))
        // Visible and not demoted: waited for, as today's timer fires are.
        XCTAssertTrue(instance.isVisible)
        XCTAssertEqual(instance.queuedForTesting[.wake]?.waited, 1)
    }

    /// The core goes after its last task, once, whether the instance is destroyed or released after.
    func testDestroyTearsTheTransportDownAfterItsLastTask() {
        let transport = RecordingWidgetCoreTransport()
        var instance: MessageWidgetInstance? = self.make(transport)
        _ = instance?.layout(width: 320.0)
        let gate = instance!.gateNextTaskForTesting()
        // Never waited for, so main does not wait for the gated task.
        instance?.completeRequest(id: 1, outcome: .timeout)
        gate.started.wait()
        instance?.destroy()
        XCTAssertFalse(transport.events.contains("teardown"), "not while a task runs")
        gate.release.signal()
        XCTAssertTrue(self.pump(until: { transport.events.contains("teardown") }))
        XCTAssertEqual(Array(transport.events.suffix(2)), ["execute state", "teardown"])
        instance = nil
        self.pump(0.2)
        XCTAssertEqual(transport.events.filter { $0 == "teardown" }.count, 1)
    }

    /// One sink, the transport's: what the transport posts to it reaches the host's `onStorageCommit`.
    func testStorageCommitsReachTheHostThroughTheTransportsSink() {
        let transport = RecordingWidgetCoreTransport()
        let instance = self.make(transport)
        defer {
            instance.destroy()
        }
        var commits: [MessageWidgetInstance.StorageCommit] = []
        instance.onStorageCommit = { commit in
            commits.append(commit)
        }
        let commit = MessageWidgetInstance.StorageCommit(area: .local, entries: [MessageWidgetStorage.Entry(key: "k", value: "v")])
        transport.commitSink.callback?(commit)
        XCTAssertEqual(commits, [commit])
    }

    func testOnCoreIsNilWithoutTheInProcessTransport() {
        let transport = RecordingWidgetCoreTransport()
        let instance = self.make(transport)
        defer {
            instance.destroy()
        }
        _ = instance.layout(width: 320.0)
        XCTAssertNil(instance.onCoreForTesting { _ in 1 })
    }
}
