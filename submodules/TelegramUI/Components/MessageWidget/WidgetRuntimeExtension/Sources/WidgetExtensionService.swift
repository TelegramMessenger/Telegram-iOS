import CoreGraphics
import Foundation

import WidgetCoreKit
import WidgetCoreValues
import WidgetExtensionProtocol
import WidgetRuntimeIOS
import WidgetSandboxIntl

/// The runtime extension's side of the protocol: answers each request in the process it runs in. Linked by the
/// extension and, for comparison, by tests in the app's process.
public final class WidgetExtensionService {
    /// MessageWidgetPool's stack, which QuickJS's stack limit and litehtml's layout depth are sized for.
    private static let stackSize = 8 << 20
    /// MessageWidgetCore.maximumStepsPerTask: the boot's own loop runs at most this many steps.
    private static let maximumSteps = 256
    /// The self-test page's clock: 2027-01-15 08:00 UTC.
    private static let selfTestEpochMs: Double = 1_800_000_000_000

    /// DEBUG builds abort on a self-test of exactly this text: the harness kills the extension with it.
    public static let abortInput = "__widget_extension_abort__"
    /// DEBUG builds: a widget whose source holds this aborts the extension at a touch (in flight: the suspect).
    public static let abortWidgetMarker = "__widget_extension_abort_widget__"
    /// DEBUG builds: a widget whose source holds this never answers a touch (its pool thread spins in native code).
    public static let hangWidgetMarker = "__widget_extension_hang_widget__"
    /// DEBUG builds: a widget whose source holds this writes through a freed block at a touch (the protocol's marker).
    public static let useAfterFreeWidgetMarker = WidgetExtensionProtocol.useAfterFreeWidgetMarker
    /// DEBUG builds: a self-test of exactly this text makes the extension ignore every later `.exit`.
    public static let ignoreExitInput = "__widget_extension_ignore_exit__"

    /// The widgets' threads: the app pool's shape (two threads, 8 MB stacks, a queue per widget).
    private let pool: MessageWidgetPool
    private let lock = NSLock()
    private var widgets: [UInt64: ExtensionWidget] = [:]

    /// What `.exit` does after its reply: the extension's entry point passes `exit(0)`; tests pass their own.
    private let exitProcess: () -> Void
    private var ignoresExit = false

    public init(pool: MessageWidgetPool = MessageWidgetPool(threadCount: 2), exitProcess: @escaping () -> Void = {}) {
        self.pool = pool
        self.exitProcess = exitProcess
    }

    /// Answers `request` through `reply`, from the widget's queue for a widget's request (so the session's handler never
    /// waits and two widgets' tasks run at once) and at once for the rest.
    public func handle(_ request: WidgetExtensionRequest, reply: @escaping (WidgetExtensionReply) -> Void) {
        switch request {
        case .ping:
            var answer = self.reply()
            let memory = WidgetExtensionService.memory()
            answer.footprintBytes = memory.footprint
            answer.peakFootprintBytes = memory.peak
            answer.limitRemainingBytes = memory.remaining
            reply(answer)
        case .exit:
            reply(self.reply())
            self.lock.lock()
            let ignores = self.ignoresExit
            self.lock.unlock()
            if !ignores {
                // After the reply has left: the session's queue is free, and the process goes.
                let exitProcess = self.exitProcess
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.05) {
                    exitProcess()
                }
            }
        case let .selfTest(html, width):
            #if DEBUG
            if html == Data(WidgetExtensionService.abortInput.utf8) {
                abort()
            }
            if html == Data(WidgetExtensionService.ignoreExitInput.utf8) {
                self.lock.lock()
                self.ignoresExit = true
                self.lock.unlock()
                reply(self.reply())
                return
            }
            #endif
            reply(self.onWidgetThread { self.selfTest(html: html, width: width) })
        case let .open(id, setup):
            let widget = ExtensionWidget(setup: setup, pool: self.pool)
            self.lock.lock()
            let previous = self.widgets.updateValue(widget, forKey: id)
            self.lock.unlock()
            if let previous {
                previous.queue.close {
                    previous.teardown()
                }
            }
            reply(self.reply())
        case let .task(id, task):
            if case .draw = task {
                reply(self.reply(failure: "the app draws"))
                return
            }
            self.onWidget(id, reply: reply) { widget in
                self.reply(task: widget.run(task))
            }
        case let .wake(id, wake):
            self.onWidget(id, reply: reply) { widget in
                self.reply(task: widget.runWake(wake))
            }
        case let .close(id):
            self.lock.lock()
            let widget = self.widgets.removeValue(forKey: id)
            self.lock.unlock()
            guard let widget else {
                var answer = self.reply()
                answer.footprintBytes = WidgetExtensionService.footprint()
                reply(answer)
                return
            }
            // Answered once the widget is gone and the pages it freed are returned, with the footprint that leaves.
            widget.queue.close {
                widget.teardown()
                // The renderer's caches outlive every widget (fonts, laid-out lines): emptied once the footprint is past a
                // third of the app's budget, then the freed pages returned.
                if WidgetExtensionService.footprint() > WidgetExtensionService.purgeFootprintBytes {
                    WRSession.purgeSharedCaches()
                }
                malloc_zone_pressure_relief(nil, 0)
                var answer = self.reply()
                answer.footprintBytes = WidgetExtensionService.footprint()
                reply(answer)
            }
        case let .documentElementAttribute(id, name):
            self.onWidget(id, reply: reply) { widget in
                var answer = self.reply()
                answer.attribute = widget.documentElementAttribute(name)
                return answer
            }
        case let .stressStats(id):
            self.onWidget(id, reply: reply) { widget in
                var answer = self.reply()
                answer.stats = widget.stressStats()
                return answer
            }
        }
    }

    /// `handle`, waited for (tests, and callers that may block).
    public func handle(_ request: WidgetExtensionRequest) -> WidgetExtensionReply {
        let done = DispatchSemaphore(value: 0)
        var result: WidgetExtensionReply?
        self.handle(request) { reply in
            result = reply
            done.signal()
        }
        done.wait()
        return result!
    }

    /// Tests only: widget `id`, if open.
    func widgetForTesting(_ id: UInt64) -> ExtensionWidget? {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return self.widgets[id]
    }

    /// `body` on widget `id`'s queue, its answer to `reply`; an unknown or closed widget answers a failure at once.
    private func onWidget(_ id: UInt64, reply: @escaping (WidgetExtensionReply) -> Void, _ body: @escaping (ExtensionWidget) -> WidgetExtensionReply) {
        self.lock.lock()
        let widget = self.widgets[id]
        self.lock.unlock()
        guard let widget else {
            reply(self.reply(failure: "no widget \(id)"))
            return
        }
        let queued = widget.queue.enqueue {
            reply(body(widget))
        }
        if !queued {
            reply(self.reply(failure: "widget \(id) is closed"))
        }
    }

    /// FNV-1a 64 over the dump's UTF-8 bytes; 0 for an empty dump.
    public static func treeDumpHash(_ dump: String) -> UInt64 {
        if dump.isEmpty {
            return 0
        }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in dump.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }

    private func reply(width: Double? = nil, height: Double? = nil, treeDumpHash: UInt64 = 0, failure: String? = nil, task: WidgetTaskReply? = nil) -> WidgetExtensionReply {
        var task = task
        task?.footprintBytes = WidgetExtensionService.footprint()
        return WidgetExtensionReply(protocolVersion: WidgetExtensionProtocol.version, pid: getpid(), width: width, height: height,
                                    treeDumpHash: treeDumpHash, failure: failure, task: task)
    }

    /// The footprint past which a close empties the renderer's shared caches (a third of the app's 28 MB budget).
    static let purgeFootprintBytes: UInt64 = 9 << 20

    /// The process's physical footprint, what its memory limit is measured on (0 when unreadable).
    static func footprint() -> UInt64 {
        return WidgetExtensionService.memory().footprint
    }

    /// The footprint now, its peak so far and what is left of the limit (`TASK_VM_INFO`; zeros when unreadable).
    static func memory() -> (footprint: UInt64, peak: UInt64, remaining: UInt64) {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { raw in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), raw, &count)
            }
        }
        guard result == KERN_SUCCESS else {
            return (0, 0, 0)
        }
        return (info.phys_footprint, UInt64(max(0, info.ledger_phys_footprint_peak)), info.limit_bytes_remaining)
    }

    /// Runs `body` on a thread of its own with the widget pool's stack, and waits for it.
    private func onWidgetThread(_ body: @escaping () -> WidgetExtensionReply) -> WidgetExtensionReply {
        let done = DispatchSemaphore(value: 0)
        var result: WidgetExtensionReply?
        let thread = Thread {
            result = body()
            done.signal()
        }
        thread.stackSize = WidgetExtensionService.stackSize
        thread.start()
        done.wait()
        return result ?? self.reply(failure: "the self-test did not finish")
    }

    /// Boots `html` as MessageWidgetCore does (strict policy, the product's CPU limits, the light theme, scale 1) and
    /// runs what is runnable at once, as the boot's own loop does.
    private func selfTest(html: Data, width: Double) -> WidgetExtensionReply {
        let delegate = SelfTestDelegate()
        guard let session = WRSession(width: CGFloat(width), dark: false, themeParams: [:], buttonTokens: [:], textTokens: [:], scale: 1.0,
                                      delegate: delegate, policy: .strict) else {
            return self.reply(failure: "the widget runtime could not be created")
        }
        // A fixed page clock and Math.random seed: the extension's boot and the app's compare equal whenever they run.
        session.pinClock(forSelfTest: WidgetExtensionService.selfTestEpochMs, seed: 1)
        guard session.boot(withSource: String(decoding: html, as: UTF8.self)) else {
            return self.reply(failure: session.stopDetail ?? (session.failed ? "the widget runtime failed" : "the widget did not start"))
        }
        let now = ProcessInfo.processInfo.systemUptime * 1000.0
        var steps = 0
        while steps < WidgetExtensionService.maximumSteps, session.hasRunnableTask(at: now) {
            steps += 1
            if session.runNextTask(at: now) != .ran {
                break
            }
        }
        guard let tree = session.tree() else {
            return self.reply(failure: session.stopDetail ?? "nothing was published")
        }
        // The published tree's size, the one the app paints: the layout width and the document's height.
        let size = tree.size
        return self.reply(width: Double(size.width), height: Double(size.height), treeDumpHash: WidgetExtensionService.treeDumpHash(tree.dump))
    }
}

/// The self-test's delegate: Intl answers as the app's do; everything else is dropped.
private final class SelfTestDelegate: NSObject, WRSessionDelegate {
    func session(_ session: WRSession, diagnostic kind: String, detail: String) {
    }

    func session(_ session: WRSession, log level: Int, text: String) {
    }

    func session(_ session: WRSession, bridge method: String, args argsJson: String) {
    }

    func session(_ session: WRSession, intl requestJson: String) -> String {
        return WidgetSandboxIntl.answer(requestJson)
    }
}
