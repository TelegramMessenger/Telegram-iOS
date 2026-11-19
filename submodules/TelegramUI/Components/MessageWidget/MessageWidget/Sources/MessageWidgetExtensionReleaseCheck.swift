import CoreGraphics
import Foundation
import QuartzCore
import WidgetExtensionProtocol

/// The runtime extension's release check (the design's "Testing": "the corpus under hard-mode memory tagging, and the
/// live-widget budget"), through the extension's transport over a real channel, in three phases:
///
/// 1. **The corpus.** Every document is booted (waiting out a hold by the budget), drawn, run for half a second of real
///    frames and timers, tapped on a 3×3 grid and drawn again, then hidden; eight stay alive. A death of the process (a
///    tag fault under hard mode ends it) is recorded under the document whose request it was, whichever request; a
///    relaunch shows as a second process; a ping after the last close must answer from the first. A sample of documents
///    runs the same script in the app too, for the extension path's cost.
/// 2. **The budget.** Widgets that hold a canvas at their whole share each, more than the budget holds, booted and hidden in turn: the
///    budget must evict, and every evicted widget shown again must boot again, all in the one process.
/// 3. **Hard mode** (optional, last): a widget that writes through a freed block at a touch must end the process.
///
/// It passes with every document read and run, one process from first to last, no death, no widget that failed to
/// start, never booted or was stopped by the app (a refused publish, the decoder's paint limit, an extension failure),
/// evictions made and undone, and, when asked, the tag fault seen. A document stopped by its own runtime (a runaway, a
/// limit) is the runtime's verdict, as in the app, and only reported. Run it with widgets in the app (it shares the
/// extension with any widget the app runs there). DEBUG builds of the app run it at launch with
/// `-widget-extension-release-check`, the widget harness over its corpus.
public enum MessageWidgetExtensionReleaseCheck {
    public struct Options {
        public var alive = 8
        public var secondsPerDocument = 0.5
        public var budgetWidgets = 24
        /// Every n-th document also runs in the app, for the cost (0: none).
        public var costSampleEvery = 4
        public var tagFaultControl = false

        public init() {
        }
    }

    public struct Report: Codable, Equatable {
        public var expectedDocuments = 0
        public var documents = 0
        public var unreadable: [String] = []
        public var live = 0
        public var stoppedByRuntime: [String] = []
        public var stoppedByTheApp: [String] = []
        public var failedToStart: [String] = []
        public var neverBooted: [String] = []
        /// The documents (or `ping`, `exit`) whose request a session ended under or timed out.
        public var deathsUnder: [String] = []
        public var processes: [Int32] = []
        public var closingPingPid: Int32?
        /// The largest footprint a reply carried, and the process's own peak and limit from the closing ping.
        public var peakFootprintBytes: UInt64 = 0
        public var extensionPeakFootprintBytes: UInt64?
        public var extensionLimitBytes: UInt64?
        public var stoppedForSession = false
        public var budgetWidgets = 0
        public var holds = 0
        public var evictions = 0
        public var evictedBootedAgain = 0
        public var evictedNotBootedAgain: [String] = []
        /// Seconds the sampled documents' tasks took in the app and through the extension (round trips included).
        public var costSampleDocuments = 0
        public var inAppTaskSeconds = 0.0
        public var extensionTaskSeconds = 0.0
        /// "killed the process", "did not kill" or nil (not run).
        public var tagFaultControl: String?
        public var tagFaultRequired = false

        public var passed: Bool {
            return self.documents > 0 && self.documents == self.expectedDocuments && self.unreadable.isEmpty
                && self.processes.count == 1 && self.closingPingPid == self.processes.first && self.deathsUnder.isEmpty
                && self.failedToStart.isEmpty && self.stoppedByTheApp.isEmpty && self.neverBooted.isEmpty && !self.stoppedForSession
                && self.budgetWidgets > 0 && self.evictions > 0 && self.evictedBootedAgain > 0 && self.evictedNotBootedAgain.isEmpty
                && (!self.tagFaultRequired || self.tagFaultControl == "killed the process")
        }
    }

    /// The documents under `folder`, named by their paths in it, and the ones that do not read as UTF-8.
    public static func documents(in folder: URL) -> (documents: [(name: String, source: String)], unreadable: [String]) {
        let paths = ((FileManager.default.enumerator(atPath: folder.path)?.allObjects as? [String]) ?? []).filter { $0.hasSuffix(".html") }.sorted()
        var documents: [(name: String, source: String)] = []
        var unreadable: [String] = []
        for path in paths {
            if let source = try? String(contentsOf: folder.appendingPathComponent(path), encoding: .utf8) {
                documents.append((path, source))
            } else {
                unreadable.append(path)
            }
        }
        return (documents, unreadable)
    }

    /// Records every reply's process and footprint, and which document's request a session ended under or timed out.
    private final class RecordingChannel: WidgetExtensionChannel {
        let inner: WidgetExtensionChannel
        private let lock = NSLock()
        private var processes: [Int32] = []
        private var deathsUnder: [String] = []
        private var peakFootprint: UInt64 = 0
        private var owners: [UInt64: String] = [:]
        private var openingName = ""
        private var expecting = false
        private var expectedSeen = false

        init(_ inner: WidgetExtensionChannel) {
            self.inner = inner
        }

        /// The document whose widget the next `.open` makes.
        func open(_ name: String) {
            self.lock.lock()
            self.openingName = name
            self.lock.unlock()
        }

        /// Deaths are expected from now on (the hard-mode control): recorded apart.
        func expectDeath() {
            self.lock.lock()
            self.expecting = true
            self.lock.unlock()
        }

        var expectedDeathSeen: Bool {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.expectedSeen
        }

        var recorded: (processes: [Int32], deathsUnder: [String], peakFootprint: UInt64) {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return (self.processes, self.deathsUnder, self.peakFootprint)
        }

        private func owner(of request: WidgetExtensionRequest) -> String {
            switch request {
            case let .open(widget, _):
                self.owners[widget] = self.openingName
                return self.openingName
            case let .task(widget, _), let .wake(widget, _), let .close(widget), let .documentElementAttribute(widget, _), let .stressStats(widget):
                return self.owners[widget] ?? "widget \(widget)"
            case .ping:
                return "ping"
            case .exit:
                return "exit"
            case .selfTest:
                return "self-test"
            }
        }

        func send(_ request: WidgetExtensionRequest, timeout: TimeInterval) -> Result<WidgetExtensionReply, MessageWidgetExtensionError> {
            self.lock.lock()
            let owner = self.owner(of: request)
            self.lock.unlock()
            let result = self.inner.send(request, timeout: timeout)
            self.lock.lock()
            switch result {
            case let .success(reply):
                if !self.expecting && !self.processes.contains(reply.pid) {
                    self.processes.append(reply.pid)
                }
                self.peakFootprint = max(self.peakFootprint, reply.task?.footprintBytes ?? reply.footprintBytes ?? 0)
            case .failure(.interrupted), .failure(.timedOut):
                if self.expecting {
                    self.expectedSeen = true
                } else if !self.deathsUnder.contains(owner) {
                    self.deathsUnder.append(owner)
                }
            default:
                break
            }
            self.lock.unlock()
            return result
        }
    }

    /// The wakes the transports post to main (their core's timers and their own), run on the check's thread.
    private final class Pump {
        private let lock = NSLock()
        private var due: [(transport: WidgetCoreTransport, key: String, token: Int)] = []
        /// Each transport's latest snapshot, by identity.
        private(set) var latest: [ObjectIdentifier: WidgetSnapshot] = [:]
        private(set) var executing = 0.0

        func attach(_ transport: WidgetCoreTransport) {
            transport.onWakeDue = { [weak self, weak transport] key, token in
                guard let self, let transport else {
                    return
                }
                self.lock.lock()
                self.due.append((transport, key, token))
                self.lock.unlock()
            }
        }

        func execute(_ transport: WidgetCoreTransport, _ task: WidgetCoreTask) -> WidgetSnapshot {
            let start = CACurrentMediaTime()
            let snapshot = transport.execute(task)
            self.executing += CACurrentMediaTime() - start
            self.latest[ObjectIdentifier(transport)] = snapshot
            return snapshot
        }

        /// Everything main has queued so far, delivered, and the wakes run, until none is left.
        func drain() {
            for _ in 0 ..< 64 {
                if Thread.isMainThread {
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
                } else {
                    DispatchQueue.main.sync {
                    }
                }
                self.lock.lock()
                let batch = self.due
                self.due.removeAll()
                self.lock.unlock()
                if batch.isEmpty {
                    return
                }
                for item in batch {
                    _ = self.execute(item.transport, .wake(key: item.key, token: item.token))
                }
            }
        }

        /// Drains until `done` holds or `seconds` pass.
        func wait(_ seconds: Double, until done: () -> Bool) {
            let deadline = CACurrentMediaTime() + seconds
            self.drain()
            while !done() && CACurrentMediaTime() < deadline {
                Thread.sleep(forTimeInterval: 0.01)
                self.drain()
            }
        }

        /// Paces `seconds` of real time at 60 Hz, draining as it goes.
        func pace(_ seconds: Double, _ step: () -> Void) {
            let end = CACurrentMediaTime() + seconds
            while CACurrentMediaTime() < end {
                step()
                self.drain()
                Thread.sleep(forTimeInterval: 1.0 / 60.0)
            }
        }
    }

    /// How long a held boot may wait for the budget to make room (evictions, each a close round trip), on a loaded machine
    /// too.
    static let admissionSeconds = 10.0

    private static func setup(_ source: String) -> WidgetCoreSetup {
        return WidgetCoreSetup(source: source, stoppedLabel: "Stopped", maxMessageLength: 4096, locale: "en-US", storage: .empty, context: MessageWidgetContext(),
                               startsStopped: false, scale: 3.0, limits: .strict, cpuLimits: .product, pinnedPageClock: nil)
    }

    private static func boot(visible: Bool, dark: Bool) -> WidgetCoreTask {
        return .boot(WidgetCoreBoot(width: 360, maximumHeight: 600, theme: dark ? .dark : .light, visible: visible, reducedMotion: false,
                                    contentSafeArea: MessageWidgetContentSafeArea(), state: .empty))
    }

    /// One document's script on `transport`: the boot (and its hold), a draw, `seconds` of frames and timers, a 3×3 grid of
    /// taps, a draw, then hidden. Its outcome after the last drain, and whether its boot was ever admitted.
    private static func script(_ transport: WidgetCoreTransport, pump: Pump, index: Int, seconds: Double, isParked: @escaping () -> Bool) -> (snapshot: WidgetSnapshot, booted: Bool) {
        let first = pump.execute(transport, MessageWidgetExtensionReleaseCheck.boot(visible: true, dark: index % 2 == 1))
        pump.wait(MessageWidgetExtensionReleaseCheck.admissionSeconds, until: { !isParked() })
        guard !isParked() else {
            return (pump.latest[ObjectIdentifier(transport)] ?? first, false)
        }
        _ = pump.execute(transport, .draw(request: 1))
        pump.pace(seconds) {
            if pump.latest[ObjectIdentifier(transport)]?.wantsFrame == true {
                _ = pump.execute(transport, .frame(time: CACurrentMediaTime() * 1000.0))
            }
        }
        let size = pump.latest[ObjectIdentifier(transport)]?.size ?? CGSize(width: 360, height: 160)
        var pointer: Int32 = 1
        for row in 1 ... 3 {
            for column in 1 ... 3 {
                let point = CGPoint(x: size.width * CGFloat(column) / 4.0, y: max(50.0, size.height) * CGFloat(row) / 4.0)
                for action: Int32 in [0, 2] {
                    _ = pump.execute(transport, .touch(WidgetCoreTouch(action: action, point: point, pointer: pointer, primary: true, mouse: false, button: 0)))
                    pump.drain()
                }
                pointer += 1
            }
        }
        _ = pump.execute(transport, .draw(request: 2))
        pump.drain()
        let outcome = pump.latest[ObjectIdentifier(transport)] ?? first
        _ = pump.execute(transport, .setVisible(false))
        pump.drain()
        return (outcome, true)
    }

    /// A widget that holds a canvas at its whole share (1080×720, a full-width 240 pt canvas at 3x) and some script data:
    /// the budget phase's.
    static let heavyDocument = """
    <!doctype html><body style="margin:0"><canvas id="c" width="1080" height="720" style="width:360px;height:240px"></canvas>
    <script>
    const x = document.getElementById('c').getContext('2d');
    x.fillStyle = '#2a7'; x.fillRect(0, 0, 1080, 720);
    for (let i = 0; i < 64; i++) { x.fillStyle = 'hsl(' + (i * 5) + ',70%,50%)'; x.fillRect(i * 16, i * 8, 128, 128); }
    window.keep = []; for (let i = 0; i < 64; i++) { window.keep.push(new Array(1024).fill(i)); }
    </script></body>
    """

    /// The check over `documents` (`expected` should have been found; `unreadable` were not) through `channel`. Off the
    /// main thread, while main runs: the transports' wakes reach it through main.
    static func run(documents: [(name: String, source: String)], expected: Int? = nil, unreadable: [String] = [], channel: WidgetExtensionChannel, options: Options = Options(), log: ((String) -> Void)? = nil) -> Report {
        let recording = RecordingChannel(channel)
        let supervisor = MessageWidgetExtensionSupervisor()
        let pump = Pump()
        var report = Report()
        report.expectedDocuments = expected ?? documents.count
        report.unreadable = unreadable
        report.tagFaultRequired = options.tagFaultControl
        var running: [ExtensionWidgetCoreTransport] = []

        // 1. The corpus.
        for (index, document) in documents.enumerated() {
            if supervisor.stoppedForSession {
                break
            }
            recording.open(document.name)
            let transport = ExtensionWidgetCoreTransport(setup: MessageWidgetExtensionReleaseCheck.setup(document.source), channel: recording, supervisor: supervisor)
            pump.attach(transport)
            let before = pump.executing
            let result = MessageWidgetExtensionReleaseCheck.script(transport, pump: pump, index: index, seconds: options.secondsPerDocument, isParked: { [weak transport] in transport?.isParked ?? false })
            let extensionSeconds = pump.executing - before
            running.append(transport)
            if running.count > options.alive {
                running.removeFirst().teardown()
                pump.drain()
            }
            let outcome: String
            if !result.booted {
                report.neverBooted.append(document.name)
                outcome = "never booted"
            } else {
                switch result.snapshot.state {
                case .live:
                    report.live += 1
                    outcome = "live"
                case let .frozen(reason):
                    if transport.endedByTheApp {
                        report.stoppedByTheApp.append("\(document.name): \(reason)")
                        outcome = "stopped by the app: \(reason)"
                    } else {
                        report.stoppedByRuntime.append("\(document.name): \(reason)")
                        outcome = "stopped: \(reason)"
                    }
                case .failedToStart:
                    report.failedToStart.append(document.name)
                    outcome = "failed to start"
                }
            }
            report.documents += 1
            if options.costSampleEvery > 0 && index % options.costSampleEvery == 0 && result.booted {
                let local = InProcessWidgetCoreTransport(setup: MessageWidgetExtensionReleaseCheck.setup(document.source))
                pump.attach(local)
                let inAppBefore = pump.executing
                _ = MessageWidgetExtensionReleaseCheck.script(local, pump: pump, index: index, seconds: options.secondsPerDocument, isParked: { false })
                report.inAppTaskSeconds += pump.executing - inAppBefore
                report.extensionTaskSeconds += extensionSeconds
                report.costSampleDocuments += 1
                local.teardown()
            }
            log?("\(document.name): \(outcome)")
        }
        for transport in running {
            transport.teardown()
        }
        running.removeAll()
        pump.drain()

        // 2. The budget: more canvases than it holds, each hidden once run, then every evicted one shown again.
        var heavy: [ExtensionWidgetCoreTransport] = []
        for index in 0 ..< options.budgetWidgets where !supervisor.stoppedForSession {
            recording.open("budget \(index)")
            let transport = ExtensionWidgetCoreTransport(setup: MessageWidgetExtensionReleaseCheck.setup(MessageWidgetExtensionReleaseCheck.heavyDocument), channel: recording, supervisor: supervisor)
            pump.attach(transport)
            heavy.append(transport)
            _ = pump.execute(transport, MessageWidgetExtensionReleaseCheck.boot(visible: true, dark: false))
            pump.wait(MessageWidgetExtensionReleaseCheck.admissionSeconds, until: { !transport.isParked })
            _ = pump.execute(transport, .draw(request: 1))
            _ = pump.execute(transport, .setVisible(false))
            pump.drain()
        }
        report.budgetWidgets = heavy.count
        for (index, transport) in heavy.enumerated() where supervisor.isEvicted(transport.supervisorKey) && !supervisor.stoppedForSession {
            _ = pump.execute(transport, .setVisible(true))
            pump.wait(MessageWidgetExtensionReleaseCheck.admissionSeconds, until: { !transport.isParked })
            if transport.isParked || pump.latest[ObjectIdentifier(transport)]?.state != .live {
                report.evictedNotBootedAgain.append("budget \(index)")
            } else {
                report.evictedBootedAgain += 1
            }
            _ = pump.execute(transport, .setVisible(false))
            pump.drain()
        }
        let statistics = supervisor.statistics
        report.holds = statistics.holds
        report.evictions = statistics.evictions
        for transport in heavy {
            transport.teardown()
        }
        pump.drain()

        // The same process from first to last.
        Thread.sleep(forTimeInterval: 0.5)
        if case let .success(reply) = recording.send(.ping, timeout: 2.0) {
            report.closingPingPid = reply.pid
            report.extensionPeakFootprintBytes = reply.peakFootprintBytes
            if let footprint = reply.footprintBytes, let remaining = reply.limitRemainingBytes, remaining > 0 {
                report.extensionLimitBytes = footprint + remaining
            }
        }
        report.stoppedForSession = supervisor.stoppedForSession
        let recorded = recording.recorded
        report.processes = recorded.processes
        report.deathsUnder = recorded.deathsUnder
        report.peakFootprintBytes = recorded.peakFootprint

        // 3. Hard mode: a write through a freed block must end the process.
        if options.tagFaultControl && !supervisor.stoppedForSession {
            recording.expectDeath()
            recording.open("tag-fault control")
            let control = ExtensionWidgetCoreTransport(setup: MessageWidgetExtensionReleaseCheck.setup("<p>x</p><!-- \(WidgetExtensionProtocol.useAfterFreeWidgetMarker) -->"), channel: recording, supervisor: MessageWidgetExtensionSupervisor())
            pump.attach(control)
            _ = pump.execute(control, MessageWidgetExtensionReleaseCheck.boot(visible: true, dark: false))
            _ = pump.execute(control, .touch(WidgetCoreTouch(action: 0, point: CGPoint(x: 10, y: 10), pointer: 1, primary: true, mouse: false, button: 0)))
            report.tagFaultControl = recording.expectedDeathSeen ? "killed the process" : "did not kill"
            control.teardown()
            pump.drain()
        }
        return report
    }

    #if canImport(ExtensionFoundation)
    /// The check over the app's own extension (XPC).
    @available(iOS 26.0, *)
    public static func runInTheExtension(documents: [(name: String, source: String)], expected: Int? = nil, unreadable: [String] = [], options: Options = Options(), log: ((String) -> Void)? = nil) -> Report {
        return MessageWidgetExtensionReleaseCheck.run(documents: documents, expected: expected, unreadable: unreadable, channel: XPCWidgetExtensionChannel.shared, options: options, log: log)
    }
    #endif
}
