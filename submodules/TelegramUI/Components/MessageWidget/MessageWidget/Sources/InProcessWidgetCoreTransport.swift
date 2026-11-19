import CoreGraphics
import Foundation

/// The widget's core in the app's process: `MessageWidgetCore` on the widget's queue in the pool. Each task runs the
/// core's calls for it; the core's wakes fire on main's run loop (`MessageWidgetTimers`) and cross as tokens.
final class InProcessWidgetCoreTransport: WidgetCoreTransport {
    let core: MessageWidgetCore
    /// The core's timers, on main's run loop (or a test's scheduler, whose fires it hands to `wakeFired`).
    let timers: WidgetWakeScheduling
    var onWakeDue: ((_ key: String, _ token: Int) -> Void)?
    /// The core posts its storage commits here.
    let commitSink: MessageWidgetInstance.StorageCommitSink

    private let lock = NSLock()
    private var nextToken = 1
    /// The wakes that fired and have not run, by token. Written on main (the fire), taken on the widget's queue.
    private var pendingWakes: [Int: (key: String, body: () -> Void)] = [:]

    init(setup: WidgetCoreSetup, commitSink: MessageWidgetInstance.StorageCommitSink = MessageWidgetInstance.StorageCommitSink(), timers testTimers: WidgetWakeScheduling? = nil) {
        let mainTimers = testTimers == nil ? MessageWidgetTimers() : nil
        let timers: WidgetWakeScheduling = testTimers ?? mainTimers!
        self.timers = timers
        self.commitSink = commitSink
        self.core = MessageWidgetCore(source: setup.source, stoppedLabel: setup.stoppedLabel, maxMessageLength: setup.maxMessageLength, locale: setup.locale, storage: setup.storage, context: setup.context, startsStopped: setup.startsStopped, commitSink: commitSink, timers: timers, scale: setup.scale, limits: setup.limits, cpuLimits: setup.cpuLimits, pinnedPageClock: setup.pinnedPageClock, engine: setup.engine ?? .quickJS)
        mainTimers?.fire = { [weak self] key, body in
            self?.wakeFired(key: key, body)
        }
    }

    /// Main: a wake's timer fired. Its body (which runs nothing once the core cancelled it) waits under a new token.
    func wakeFired(key: String, _ body: @escaping () -> Void) {
        self.lock.lock()
        let token = self.nextToken
        self.nextToken += 1
        self.pendingWakes[token] = (key, body)
        self.lock.unlock()
        self.onWakeDue?(key, token)
    }

    /// Tests only: the wakes stored and not yet run.
    var pendingWakeCountForTesting: Int {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.pendingWakes.count
    }

    /// The wake for `token`, taken with every older one of its key: a newer fire replaced their tasks in the handshake.
    /// Nil once it ran, or after the teardown.
    private func takeWake(key: String, token: Int) -> (() -> Void)? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        let body = self.pendingWakes.removeValue(forKey: token)?.body
        self.pendingWakes = self.pendingWakes.filter { !($0.value.key == key && $0.key < token) }
        return body
    }

    func execute(_ task: WidgetCoreTask) -> WidgetSnapshot {
        return self.core.execute(task, wakeBody: { key, token in
            return self.takeWake(key: key, token: token)
        })
    }

    func teardown() {
        self.core.teardown()
        self.lock.lock()
        self.pendingWakes.removeAll()
        self.lock.unlock()
    }

    func documentElementAttribute(_ name: String) -> String? {
        return self.core.documentElementAttribute(name)
    }

    func documentImage(rect: CGRect, scale: CGFloat) -> CGImage? {
        return self.core.renderer?.image(rect: rect, scale: scale)
    }

    func stressStats() -> MessageWidgetStressStats? {
        return self.core.stressStats()
    }
}
