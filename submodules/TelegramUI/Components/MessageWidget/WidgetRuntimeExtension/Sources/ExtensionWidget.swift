import Foundation

import WidgetCoreKit
import WidgetCoreValues
import WidgetExtensionProtocol
import WidgetRuntimeIOS

/// The wakes a widget's core asks for, recorded rather than timed: each task's reply lists the pending ones, the app
/// times them on its own run loop (`ExtensionWidgetCoreTransport`) and asks for one by its id when it is due.
final class RecordingWakeScheduler: WidgetWakeScheduling {
    private final class Handle: WidgetWakeHandle {
        let id: UInt64
        weak var scheduler: RecordingWakeScheduler?

        init(id: UInt64, scheduler: RecordingWakeScheduler) {
            self.id = id
            self.scheduler = scheduler
        }

        func cancel() {
            self.scheduler?.remove(self.id)
        }
    }

    private let lock = NSLock()
    private var nextId: UInt64 = 1
    private var wakes: [UInt64: (key: String, at: Double, body: () -> Void)] = [:]

    func schedule(after delay: TimeInterval, key: String, _ body: @escaping () -> Void) -> WidgetWakeHandle {
        let at = MessageWidgetCore.mediaTime() + max(0.0, delay)
        self.lock.lock()
        let id = self.nextId
        self.nextId += 1
        self.wakes[id] = (key, at, body)
        self.lock.unlock()
        return Handle(id: id, scheduler: self)
    }

    /// Every pending wake, oldest first.
    var pending: [WidgetPendingWake] {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.wakes.keys.sorted().map { id in
            let wake = self.wakes[id]!
            return WidgetPendingWake(id: id, key: wake.key, at: wake.at)
        }
    }

    /// The wake `id`'s key and body, taken: nil once it ran or was cancelled.
    func take(_ id: UInt64) -> (key: String, body: () -> Void)? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        guard let wake = self.wakes.removeValue(forKey: id) else {
            return nil
        }
        return (wake.key, wake.body)
    }

    func removeAll() {
        self.lock.lock()
        self.wakes.removeAll()
        self.lock.unlock()
    }

    private func remove(_ id: UInt64) {
        self.lock.lock()
        self.wakes.removeValue(forKey: id)
        self.lock.unlock()
    }
}

/// One widget the extension hosts: its core (the app's `MessageWidgetCore`, the same logic) on its own queue in the
/// extension's pool. Every method runs on that queue.
final class ExtensionWidget {
    let queue: WidgetTaskQueue
    private let source: String
    private let core: MessageWidgetCore
    private let wakes = RecordingWakeScheduler()
    private let commits = MessageWidgetStorageCommitSink(collecting: true)
    /// The session's layer-tree encoder's message for the task running now.
    private var publish: Data?

    init(setup: WidgetCoreSetup, pool: MessageWidgetPool) {
        self.source = setup.source
        self.queue = pool.makeQueue()
        self.core = MessageWidgetCore(source: setup.source, stoppedLabel: setup.stoppedLabel, maxMessageLength: setup.maxMessageLength, locale: setup.locale,
                                      storage: setup.storage, context: setup.context, startsStopped: setup.startsStopped, commitSink: self.commits,
                                      timers: self.wakes, scale: setup.scale, limits: setup.limits, cpuLimits: setup.cpuLimits,
                                      cpuClock: .uptime, pinnedPageClock: setup.pinnedPageClock,
                                      // The extension always runs QuickJS (spec D3; its CPU clocks read 0 on a device, which
                                      // JSC's time limit reads), whatever the setup says.
                                      engine: .quickJS)
        self.core.onPublish = { [weak self] session, rects in
            self?.encode(session, rects: rects)
        }
    }

    /// Tests only: whether the core's session runs its limits on the uptime clock.
    var usesUptimeClockForCpu: Bool {
        return self.core.session?.usesUptimeClockForCpu ?? false
    }

    /// One task (never `.draw`) and its reply.
    func run(_ task: WidgetCoreTask) -> WidgetTaskReply {
        #if DEBUG
        // The harness's probes: a widget whose touch kills the extension, or never ends (native code no slice stops), once
        // it has booted and drawn (so a stop shows its badge).
        if case .touch = task {
            if self.source.contains(WidgetExtensionService.abortWidgetMarker) {
                abort()
            }
            if self.source.contains(WidgetExtensionService.hangWidgetMarker) {
                while true {
                    sleep(1)
                }
            }
            if self.source.contains(WidgetExtensionService.useAfterFreeWidgetMarker) {
                let block = malloc(64)!
                free(block)
                // The tag check fails at this write under hard mode (EXC_ARM_MTE_TAGCHECK_FAIL).
                block.storeBytes(of: UInt64(0xdead_beef), as: UInt64.self)
            }
        }
        #endif
        return self.reply(self.core.execute(task, wakeBody: { _, _ in nil }))
    }

    /// The recorded wake `id` as a `.wake` task; one that ran or was cancelled runs nothing.
    func runWake(_ id: UInt64) -> WidgetTaskReply {
        let wake = self.wakes.take(id)
        return self.reply(self.core.execute(.wake(key: wake?.key ?? "wake", token: Int(truncatingIfNeeded: id)), wakeBody: { _, _ in wake?.body }))
    }

    func documentElementAttribute(_ name: String) -> String? {
        return self.core.documentElementAttribute(name)
    }

    func stressStats() -> MessageWidgetStressStats? {
        return self.core.stressStats()
    }

    func teardown() {
        self.core.teardown()
        self.wakes.removeAll()
    }

    private func encode(_ session: WRSession, rects: [NSValue]?) {
        self.publish = try? session.encodePublish(withChangedRects: rects)
    }

    private func reply(_ snapshot: WidgetSnapshot) -> WidgetTaskReply {
        let publish = self.publish
        self.publish = nil
        return WidgetTaskReply(report: WidgetCoreReport(snapshot), publish: publish, commits: self.commits.takeCollected(), wakes: self.wakes.pending)
    }
}
