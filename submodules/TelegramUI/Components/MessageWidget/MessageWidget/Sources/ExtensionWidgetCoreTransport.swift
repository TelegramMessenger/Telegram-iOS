import CoreGraphics
import Foundation
import MessageWidgetRendering
import QuartzCore
import WidgetExtensionProtocol
import WidgetRuntimeIOS

/// A widget whose core runs in the runtime extension (the design's "Two transports, one protocol"): each task but a draw
/// goes over the channel, and the app keeps the rest of what the in-process core keeps for main: the layer tree (decoded
/// from each reply's publish, `WRTreeDecoder`, the trust boundary) in its own `WidgetTreeRenderer`, the tiles its own
/// drawer makes, the size, the frozen badge and the core's wakes, timed on main's run loop. Nothing the extension says
/// about the size, the frame or what needs drawing is read. Every method but `onWakeDue`'s fire runs on the widget's
/// queue, one at a time.
///
/// The extension's one memory budget and its deaths are `MessageWidgetExtensionSupervisor`'s (M6): a boot waits for its
/// admission, a widget evicted for room closes its extension widget, and a death (the session ended under a request, or
/// a reply from another process) or a hang (a task past `taskTimeout`: the app sends `.exit` and sees the process go)
/// parks every widget of the process. Meanwhile the transport answers every task itself, live (its tiles stay, it runs
/// nothing), keeping the boot's parameters and the storage as committed, and boots again under a new extension widget id
/// on a wake of its own once the supervisor lets it; a verdict of stop freezes it with its badge, one of stop-all gives it
/// the pill.
final class ExtensionWidgetCoreTransport: WidgetCoreTransport {
    /// How long a task may take in the extension before the app ends the process as hung.
    static let taskTimeout: TimeInterval = 5.0
    /// How long the app waits for a process told to `.exit` to go before it calls the extension unusable.
    static let exitTimeout: TimeInterval = 3.0
    /// The badge of a widget stopped as a suspect a second time.
    static let stoppedTheRuntime = "The widget stopped the widget runtime"
    /// The transport's own wakes: boot now (admitted, or back on screen), and close for room.
    static let bootWake = "extension-boot"
    static let evictWake = "extension-evict"
    private static let lock = NSLock()
    private static var nextWidget: UInt64 = 1
    private final class Weak {
        weak var transport: ExtensionWidgetCoreTransport?

        init(_ transport: ExtensionWidgetCoreTransport) {
            self.transport = transport
        }
    }
    /// The transports alive, by their supervisor key, so the supervisor's verdicts reach them.
    private static var live: [UInt64: Weak] = [:]

    private static func allocateWidget() -> UInt64 {
        ExtensionWidgetCoreTransport.lock.lock()
        defer {
            ExtensionWidgetCoreTransport.lock.unlock()
        }
        let id = ExtensionWidgetCoreTransport.nextWidget
        ExtensionWidgetCoreTransport.nextWidget += 1
        return id
    }

    /// Posts `wake` to the transport named `key` with the supervisor, if it is alive.
    private static func post(_ key: UInt64, _ wake: String) {
        ExtensionWidgetCoreTransport.lock.lock()
        let transport = ExtensionWidgetCoreTransport.live[key]?.transport
        ExtensionWidgetCoreTransport.lock.unlock()
        transport?.postOwn(wake)
    }

    var onWakeDue: ((_ key: String, _ token: Int) -> Void)?
    let commitSink: MessageWidgetStorageCommitSink

    private let setup: WidgetCoreSetup
    private let channel: WidgetExtensionChannel
    private let supervisor: MessageWidgetExtensionSupervisor
    /// The transport's name with the supervisor, for its whole life.
    private let key: UInt64
    /// The extension widget's id: a new one at each boot after the first.
    private var widget: UInt64
    private let timers: WidgetWakeScheduling
    private var drawer: WidgetTileDrawer
    private var decoder = WRTreeDecoder()
    /// The app's re-checks of every reply (M5): a boot starts them over, as it does the runtime's request gate.
    private var callGuard: WidgetCallGuard

    // The widget's queue only.
    private var opened = false
    /// A boot was sent: the next one is a new extension widget's.
    private var booted = false
    /// The extension widget is not running (its boot held for room, evicted, or its process dead): every task is answered
    /// here.
    private var parked = false
    /// Parked by a death: the supervisor's death verdict comes before the budget's admission.
    private var parkedByDeath = false
    /// Rebooted after a death: its first reply settles a suspect's probation.
    private var rebooting = false
    /// The widget ended on the app's side (`end`: a refused publish, the decoder's paint limit, an extension failure, the
    /// pill), not stopped by its own runtime.
    private(set) var endedByTheApp = false
    /// The held boot was logged (once a hold, not at every task it answers).
    private var loggedHeld = false
    /// The process the extension widget was opened in.
    private var pid: Int32?
    /// The boot as it would be sent now: the last boot's parameters, with every change since.
    private var bootParameters: WidgetCoreBoot?
    /// The storage as committed: the setup's, with every commit since.
    private var storage: MessageWidgetStorage
    private var visible = false
    /// The widget ended on the app's side (the extension did not answer, a refused publish, the paint limit): no task
    /// goes to the extension any more, and each snapshot repeats the frozen or failed state.
    private var ended = false
    private var renderer: WidgetTreeRenderer?
    private var state: WidgetSnapshot.State = .live
    private var resizeAnchor: MessageWidgetResizeAnchor = .top
    private var width: CGFloat = 0.0
    private var sequence = 0
    private var published = false
    /// The core's last uncaught error, which its snapshots repeat.
    private var lastError: String?
    /// Whether the session wanted a frame after the last task: a draw, which runs no script, repeats it, as the
    /// in-process core reads the session's own wish at every task.
    private var wantsFrame = false
    /// The wall time of the task being answered, as the app measured its round trip.
    private var measuredMilliseconds = 0.0
    /// What is left of the boot's demotion exemption (`MessageWidgetCore.bootDemotionExemptionSlices` slices in all), which
    /// a reply's claim can draw on only up to the time the app measured.
    private var bootExemptionLeft: Double

    // The wakes' mirror: written on the widget's queue (the replies) and main (the fires).
    private let wakeLock = NSLock()
    /// The extension's pending wakes, by its id, with the app's timer for each.
    private var mirrored: [UInt64: WidgetWakeHandle] = [:]
    private var nextToken = 1
    /// Fired wakes not run yet, by the app's token: the extension's id for each.
    private var fired: [Int: (key: String, wake: UInt64)] = [:]

    init(setup: WidgetCoreSetup, channel: WidgetExtensionChannel, timers: WidgetWakeScheduling? = nil, commitSink: MessageWidgetStorageCommitSink = MessageWidgetStorageCommitSink(), supervisor: MessageWidgetExtensionSupervisor = .shared) {
        self.setup = setup
        self.channel = channel
        self.supervisor = supervisor
        self.commitSink = commitSink
        self.storage = setup.storage
        self.drawer = WidgetTileDrawer(scale: setup.scale)
        self.callGuard = WidgetCallGuard(context: setup.context)
        self.bootExemptionLeft = MessageWidgetCore.bootDemotionExemptionSlices * setup.cpuLimits.cpuLimitMs
        self.widget = ExtensionWidgetCoreTransport.allocateWidget()
        self.key = self.widget
        if let timers {
            self.timers = timers
        } else {
            let mainTimers = MessageWidgetTimers()
            self.timers = mainTimers
            mainTimers.fire = { [weak self] key, body in
                self?.wakeFired(key: key, body)
            }
        }
        ExtensionWidgetCoreTransport.lock.lock()
        ExtensionWidgetCoreTransport.live[self.key] = Weak(self)
        ExtensionWidgetCoreTransport.lock.unlock()
    }

    deinit {
        ExtensionWidgetCoreTransport.lock.lock()
        ExtensionWidgetCoreTransport.live.removeValue(forKey: self.key)
        ExtensionWidgetCoreTransport.lock.unlock()
    }

    /// A wake of the transport's own, delivered as the core's are: on main, then run as a `.wake` task on the widget's queue.
    private func postOwn(_ wake: String) {
        self.wakeLock.lock()
        let token = self.nextToken
        self.nextToken += 1
        self.wakeLock.unlock()
        DispatchQueue.main.async { [weak self] in
            self?.onWakeDue?(wake, token)
        }
    }

    /// Tests with their own scheduler: a wake of theirs fired (main).
    func wakeFired(key: String, _ body: @escaping () -> Void) {
        self.wakeLock.lock()
        let token = self.nextToken
        self.nextToken += 1
        // The body, run here, names the extension's wake it was scheduled for.
        var wake: UInt64?
        self.pendingFire = { wake = $0 }
        body()
        self.pendingFire = nil
        if let wake {
            self.fired[token] = (key, wake)
        }
        self.wakeLock.unlock()
        self.onWakeDue?(key, token)
    }

    /// Set only while a fired body runs (under `wakeLock`): how the body hands back its wake's id.
    private var pendingFire: ((UInt64) -> Void)?

    func execute(_ task: WidgetCoreTask) -> WidgetSnapshot {
        switch task {
        case let .draw(request):
            return self.draw(request: request)
        case let .wake(key, _) where key == ExtensionWidgetCoreTransport.bootWake || key == ExtensionWidgetCoreTransport.evictWake:
            return self.ownWake(key, kind: task.kind)
        default:
            break
        }
        self.note(task)
        guard !self.ended else {
            return self.snapshot(task.kind, report: nil, diagnostics: [])
        }
        if self.supervisor.stoppedForSession {
            return self.end(task.kind, reason: "the widget runtime extension is stopped for the session", pill: true)
        }
        if case let .boot(boot) = task {
            self.supervisor.register(self.key, visible: boot.visible, now: MessageWidgetCore.mediaTime())
            self.parked = true
        }
        if self.parked {
            return self.unpark(task)
        }
        return self.send(task)
    }

    /// What a task changes of the boot to replay, and of what the app keeps.
    private func note(_ task: WidgetCoreTask) {
        switch task {
        case let .boot(boot):
            self.width = boot.width
            self.visible = boot.visible
            self.bootParameters = boot
        case let .setWidth(width, _):
            self.width = width
            self.renderer?.setWidth(width)
            self.bootParameters?.width = width
        case let .setMaximumHeight(maximumHeight):
            self.renderer?.setMaximumHeight(maximumHeight)
            self.bootParameters?.maximumHeight = maximumHeight
        case let .setTheme(theme):
            self.bootParameters?.theme = theme
        case let .setVisible(visible):
            self.visible = visible
            self.bootParameters?.visible = visible
            self.supervisor.setVisible(self.key, visible, now: MessageWidgetCore.mediaTime())
        case let .setReducedMotion(reducedMotion):
            self.bootParameters?.reducedMotion = reducedMotion
        case let .setContentSafeArea(area):
            self.bootParameters?.contentSafeArea = area
        case let .setSafeArea(area):
            self.bootParameters?.safeArea = area
        case let .setViewportHeight(height):
            self.bootParameters?.viewportHeight = height
        case let .setState(state):
            self.bootParameters?.state = state
        default:
            break
        }
    }

    /// A parked transport's task: the boot goes once the supervisor admits it (an evicted widget's only on screen), with
    /// every parameter as it is now, which answers the task; until then the task is answered here, live, with nothing new.
    private func unpark(_ task: WidgetCoreTask) -> WidgetSnapshot {
        if self.parkedByDeath {
            switch self.supervisor.mayReboot(self.key, active: self.supervisor.activity()) {
            case .reboot:
                break
            case .wait, .later:
                return self.snapshot(task.kind, report: nil, diagnostics: [])
            case .stop:
                return self.end(task.kind, reason: ExtensionWidgetCoreTransport.stoppedTheRuntime, diagnostic: (kind: "extension-suspect", detail: "a suspect at a second death"))
            case .stopAll:
                return self.end(task.kind, reason: "the widget runtime extension is stopped for the session", pill: true)
            }
        }
        guard let boot = self.bootParameters, !(self.supervisor.isEvicted(self.key) && !self.visible) else {
            return self.snapshot(task.kind, report: nil, diagnostics: [])
        }
        let admission = self.supervisor.admitBoot(self.key)
        if let victim = admission.evict {
            ExtensionWidgetCoreTransport.post(victim, ExtensionWidgetCoreTransport.evictWake)
        }
        guard admission.admitted else {
            if !self.loggedHeld {
                self.loggedHeld = true
                MessageWidgetIsolationLog.log("widget \(self.key): boot held for the budget\(admission.evict.map { ", evicting \($0)" } ?? "")")
            }
            return self.snapshot(task.kind, report: nil, diagnostics: [])
        }
        self.loggedHeld = false
        self.parked = false
        if self.parkedByDeath {
            self.parkedByDeath = false
            self.rebooting = true
        }
        if self.booted {
            // A new extension widget: its session's encoder, request gate and tree start over, and so do the app's.
            self.widget = ExtensionWidgetCoreTransport.allocateWidget()
            self.opened = false
            self.decoder = WRTreeDecoder()
            self.drawer = WidgetTileDrawer(scale: self.setup.scale)
            self.callGuard = WidgetCallGuard(context: self.setup.context)
        }
        self.booted = true
        return ExtensionWidgetCoreTransport.rekind(self.send(.boot(boot)), as: task.kind)
    }

    /// The transport's own wakes: an eviction closes the extension widget and parks; a boot wake tries to unpark.
    private func ownWake(_ key: String, kind: WidgetSnapshot.Kind) -> WidgetSnapshot {
        guard !self.ended else {
            return self.snapshot(kind, report: nil, diagnostics: [])
        }
        if self.supervisor.stoppedForSession {
            return self.end(kind, reason: "the widget runtime extension is stopped for the session", pill: true)
        }
        if !self.parked, self.opened, let pid = self.pid, self.supervisor.isDead(pid) {
            // Another widget saw this widget's process die: it reboots at once.
            return self.died(kind, suspect: false)
        }
        if key == ExtensionWidgetCoreTransport.evictWake {
            if !self.parked && self.booted {
                MessageWidgetIsolationLog.log("widget \(self.key): evicted for the budget")
                self.closeExtensionWidget()
                self.parked = true
            } else {
                // Nothing of it runs (held, parked by a death): the eviction is over, and frees nothing.
                for held in self.supervisor.closed(self.key, footprint: nil) where held != self.key {
                    ExtensionWidgetCoreTransport.post(held, ExtensionWidgetCoreTransport.bootWake)
                }
            }
            return self.snapshot(kind, report: nil, diagnostics: [])
        }
        guard self.parked else {
            return self.snapshot(kind, report: nil, diagnostics: [])
        }
        return self.unpark(.wake(key: key, token: 0))
    }

    /// Closes the extension widget (its wakes go with it) and tells the supervisor what that left, whose held boots may
    /// then try again.
    private func closeExtensionWidget() {
        self.cancelWakes()
        var footprint: UInt64?
        if self.opened, case let .success(reply) = self.channel.send(.close(widget: self.widget), timeout: 1.0) {
            footprint = reply.footprintBytes
        }
        self.opened = false
        for held in self.supervisor.closed(self.key, footprint: footprint) where held != self.key {
            ExtensionWidgetCoreTransport.post(held, ExtensionWidgetCoreTransport.bootWake)
        }
    }

    private static func rekind(_ snapshot: WidgetSnapshot, as kind: WidgetSnapshot.Kind) -> WidgetSnapshot {
        guard snapshot.kind != kind else {
            return snapshot
        }
        return WidgetSnapshot(sequence: snapshot.sequence, kind: kind, width: snapshot.width, size: snapshot.size, resizeAnchor: snapshot.resizeAnchor,
                              frame: snapshot.frame, needsDraw: snapshot.needsDraw, drawRequest: snapshot.drawRequest, state: snapshot.state,
                              bridgeCalls: snapshot.bridgeCalls, wantsFrame: snapshot.wantsFrame, lastError: snapshot.lastError,
                              diagnostics: snapshot.diagnostics, bootCpuMilliseconds: snapshot.bootCpuMilliseconds, cpuMilliseconds: snapshot.cpuMilliseconds,
                              selectableText: snapshot.selectableText, exportsSelection: snapshot.exportsSelection, press: snapshot.press, evaluation: snapshot.evaluation)
    }

    /// One task through the extension, the widget's extension widget running.
    private func send(_ task: WidgetCoreTask) -> WidgetSnapshot {
        let request: WidgetExtensionRequest
        if case let .wake(key, token) = task {
            request = .wake(widget: self.widget, wake: self.takeWake(key: key, token: token) ?? 0)
        } else {
            request = .task(widget: self.widget, task: task)
        }
        if !self.opened {
            var setup = self.setup
            setup.storage = self.storage
            let opened = self.channel.send(.open(widget: self.widget, setup: setup), timeout: ExtensionWidgetCoreTransport.taskTimeout)
            switch opened {
            case .failure(.interrupted), .failure(.timedOut):
                // No process that answers: it could not be launched, died twice under the open (the host retried it
                // once), or took past the timeout. A failed launch, counted toward the stop as a death is.
                return self.launchFailed(task.kind)
            default:
                break
            }
            if let failure = self.failure(of: opened) {
                return self.end(task.kind, reason: failure)
            }
            if case let .success(reply) = opened {
                self.pid = reply.pid
                self.supervisor.heard(pid: reply.pid, now: MessageWidgetCore.mediaTime())
            }
            self.opened = true
        }
        self.callGuard.noteTask(task, now: MessageWidgetCore.mediaTime())
        let sent = CACurrentMediaTime()
        let result = self.channel.send(request, timeout: ExtensionWidgetCoreTransport.taskTimeout)
        // The task's cost as the app saw it: the demotion reads this, never the reply's claim.
        self.measuredMilliseconds = (CACurrentMediaTime() - sent) * 1000.0
        if let lost = self.death(of: result, kind: task.kind) {
            return lost
        }
        if let failure = self.failure(of: result) {
            return self.end(task.kind, reason: failure)
        }
        guard case let .success(reply) = result, let answer = reply.task else {
            return self.end(task.kind, reason: "the widget runtime extension answered no task")
        }
        self.supervisor.heard(pid: reply.pid, now: MessageWidgetCore.mediaTime())
        if self.rebooting {
            self.rebooting = false
            for next in self.supervisor.settled(self.key) {
                ExtensionWidgetCoreTransport.post(next, ExtensionWidgetCoreTransport.bootWake)
            }
        }
        if let victim = self.supervisor.reported(self.key, footprint: answer.footprintBytes) {
            ExtensionWidgetCoreTransport.post(victim, ExtensionWidgetCoreTransport.evictWake)
        }
        for held in self.supervisor.heldThatFit() where held != self.key {
            ExtensionWidgetCoreTransport.post(held, ExtensionWidgetCoreTransport.bootWake)
        }
        // The runtime keeps one request or wallet call in flight (the policy's gate, freed only by an answer task), so a task
        // posts at most one: more is a forgery, ended before the app answers any of them.
        let requests = answer.report.bridgeCalls.filter { call in
            switch call {
            case .request, .wallet:
                return true
            default:
                return false
            }
        }
        guard requests.count <= 1 else {
            return self.end(task.kind, reason: "Widget core error", diagnostic: (kind: "extension-error", detail: "the extension's reply holds \(requests.count) requests"))
        }
        let checked = self.callGuard.filter(answer)
        if let first = checked.refused.diagnostics.first {
            MessageWidgetIsolationLog.log("widget \(self.key): refused \(checked.refused.diagnostics.count) call(s), the first: \(ExtensionWidgetCoreTransport.cut(first.detail))")
        }
        var snapshot = self.apply(checked.reply, to: task, refused: checked.refused.diagnostics)
        // A request or wallet call the app refused is answered to the extension at once, failed (a wallet call rejected):
        // the runtime keeps it in flight until its answer, which would hold every later one of the widget's.
        for refused in checked.refused.requests where !self.ended {
            let answerTask = WidgetCoreTask.completeRequest(id: refused.id, outcome: refused.wallet ? .rejected : .failed)
            let followUp = self.channel.send(.task(widget: self.widget, task: answerTask), timeout: ExtensionWidgetCoreTransport.taskTimeout)
            if let lost = self.death(of: followUp, kind: task.kind) {
                return lost
            }
            if let failure = self.failure(of: followUp) {
                return self.end(task.kind, reason: failure)
            }
            guard case let .success(followReply) = followUp, let followAnswer = followReply.task else {
                return self.end(task.kind, reason: "the widget runtime extension answered no task")
            }
            let followChecked = self.callGuard.filter(followAnswer)
            let next = self.apply(followChecked.reply, to: answerTask, refused: followChecked.refused.diagnostics)
            snapshot = ExtensionWidgetCoreTransport.merge(snapshot, then: next, as: task.kind)
        }
        return snapshot
    }

    /// The death or hang a send's outcome shows, handled: the session ended under the request (its widget the suspect),
    /// a reply from another process than the widget's (the process died since), or no reply in time (a hang).
    private func death(of result: Result<WidgetExtensionReply, MessageWidgetExtensionError>, kind: WidgetSnapshot.Kind) -> WidgetSnapshot? {
        switch result {
        case .failure(.interrupted):
            return self.died(kind, suspect: true)
        case .failure(.timedOut):
            return self.hung(kind)
        case let .success(reply) where self.pid != nil && reply.pid != self.pid:
            return self.died(kind, suspect: false)
        default:
            return nil
        }
    }

    /// The widget's process is gone: it parks, keeping its tree and tiles, and follows the supervisor's verdict; a death
    /// not seen before wakes every other widget, which reboots at once.
    private func died(_ kind: WidgetSnapshot.Kind, suspect: Bool) -> WidgetSnapshot {
        self.cancelWakes()
        self.opened = false
        self.parked = true
        self.parkedByDeath = true
        self.rebooting = false
        let outcome = self.supervisor.died(self.key, pid: self.pid ?? -1, suspect: suspect, now: MessageWidgetCore.mediaTime(), active: self.supervisor.activity())
        MessageWidgetIsolationLog.log("widget \(self.key): death of pid \(self.pid ?? -1)\(suspect ? " under its request" : ""), verdict \(outcome.verdict)")
        for other in outcome.wake {
            ExtensionWidgetCoreTransport.post(other, ExtensionWidgetCoreTransport.bootWake)
        }
        switch outcome.verdict {
        case .reboot:
            // On a wake of its own, a task of its own: never a reboot inside the task that found the death, whose own
            // failure would recurse.
            self.postOwn(ExtensionWidgetCoreTransport.bootWake)
            return self.snapshot(kind, report: nil, diagnostics: [])
        case .wait, .later:
            return self.snapshot(kind, report: nil, diagnostics: [])
        case .stop:
            return self.end(kind, reason: ExtensionWidgetCoreTransport.stoppedTheRuntime, diagnostic: (kind: "extension-suspect", detail: "a suspect at a second death"))
        case .stopAll:
            return self.end(kind, reason: "the widget runtime extension is stopped for the session", pill: true)
        }
    }

    /// The open found no process that answers: parked as after a death (no one blamed), the launch counted, and tried
    /// again on a wake of its own; the third failure in 60 s of activity is the stop for the session.
    private func launchFailed(_ kind: WidgetSnapshot.Kind) -> WidgetSnapshot {
        self.cancelWakes()
        self.opened = false
        self.parked = true
        self.parkedByDeath = true
        self.rebooting = false
        let verdict = self.supervisor.launchFailed(self.key, now: MessageWidgetCore.mediaTime(), active: self.supervisor.activity())
        MessageWidgetIsolationLog.log("widget \(self.key): launch failed, verdict \(verdict)")
        switch verdict {
        case .reboot:
            self.postOwn(ExtensionWidgetCoreTransport.bootWake)
            return self.snapshot(kind, report: nil, diagnostics: [])
        case .stopAll:
            for other in self.supervisor.registered() where other != self.key {
                ExtensionWidgetCoreTransport.post(other, ExtensionWidgetCoreTransport.bootWake)
            }
            return self.end(kind, reason: "the widget runtime extension could not be started", pill: true)
        case .wait, .later, .stop:
            return self.snapshot(kind, report: nil, diagnostics: [])
        }
    }

    /// A task past its timeout: `.exit` (answered on the session's queue, which no widget's work holds), then the process
    /// must be gone, seen as a ping answered by another; one that stays makes the extension unusable for the session.
    private func hung(_ kind: WidgetSnapshot.Kind) -> WidgetSnapshot {
        let hungPid = self.pid
        _ = self.channel.send(.exit, timeout: 1.0)
        let deadline = CACurrentMediaTime() + ExtensionWidgetCoreTransport.exitTimeout
        var gone = false
        while !gone && CACurrentMediaTime() < deadline {
            Thread.sleep(forTimeInterval: 0.1)
            if case let .success(reply) = self.channel.send(.ping, timeout: 1.0) {
                gone = reply.pid != hungPid
            }
        }
        MessageWidgetIsolationLog.log("widget \(self.key): hang past \(ExtensionWidgetCoreTransport.taskTimeout) s, exit \(gone ? "obeyed" : "ignored")")
        guard gone else {
            for other in self.supervisor.extensionUnusable() where other != self.key {
                ExtensionWidgetCoreTransport.post(other, ExtensionWidgetCoreTransport.bootWake)
            }
            self.opened = false
            return self.end(kind, reason: "the widget runtime extension ignored its exit", pill: true)
        }
        return self.died(kind, suspect: true)
    }

    private func failure(of result: Result<WidgetExtensionReply, MessageWidgetExtensionError>) -> String? {
        switch result {
        case let .failure(error):
            return "the widget runtime extension: \(error)"
        case let .success(reply):
            // The extension's own words, cut: they reach the badge's reason and the app's log.
            return reply.failure.map { "the widget runtime extension: \(ExtensionWidgetCoreTransport.cut($0))" }
        }
    }

    /// At most 200 UTF-16 units of a text the extension wrote.
    private static func cut(_ text: String) -> String {
        guard text.utf16.count > 200 else {
            return text
        }
        return (text as NSString).substring(to: 200)
    }

    /// One task's reply, applied as the in-process core would have left it.
    private func apply(_ reply: WidgetTaskReply, to task: WidgetCoreTask, refused: [WidgetDiagnostic] = []) -> WidgetSnapshot {
        let report = reply.report
        var diagnostics: [(kind: String, detail: String)] = []
        // The core keeps at most one wake, keyed `wake`, at a finite time: anything else would put timers on main's run
        // loop, or task keys into the handshake that replace the instance's own queued tasks.
        guard reply.wakes.count <= 1, reply.wakes.allSatisfy({ $0.key == "wake" && $0.at.isFinite }) else {
            return self.end(task.kind, reason: "Widget core error", diagnostic: (kind: "extension-error", detail: "the extension's reply asks for wakes the core never makes"))
        }
        if case let .boot(boot) = task {
            // The core keeps a renderer unless the widget failed to start (a widget made stopped draws its badge alone).
            if report.state != .failedToStart {
                self.renderer = WidgetTreeRenderer(width: boot.width, maximumHeight: boot.maximumHeight, ceiling: self.setup.context.surface == .profile ? WidgetTreeRenderer.pageMaximumHeight : WidgetTreeRenderer.maximumHeight)
            }
        }
        // Every task of a live widget publishes (the extension encodes each): a live reply without one is an encode the
        // extension could not make (a tree past a codec limit), or a forgery. The widget stops, as the spec has a tree past a
        // limit stop it, rather than drawing a tree it no longer runs.
        if reply.publish == nil, report.state == .live, self.renderer != nil {
            return self.end(task.kind, reason: "Widget core error", report: report, diagnostic: (kind: "render-internal", detail: "the extension sent no publish"))
        }
        if let publish = reply.publish, let renderer = self.renderer {
            do {
                let decoded = try self.decoder.decode(publish)
                let rects = decoded.changedRects?.map { value -> CGRect in
                    var rect = CGRect.zero
                    value.getValue(&rect, size: MemoryLayout<CGRect>.size)
                    return rect
                }
                if let tree = decoded.tree {
                    renderer.publish(tree, changed: rects, contentSize: decoded.contentSize)
                    self.published = true
                } else {
                    renderer.republish(changed: rects, contentSize: decoded.contentSize, drawsEffects: decoded.drawsEffects)
                }
                if decoded.overPaintLimit && report.state == .live {
                    // The decoder's paint limit (twice the runtime's) on a widget the extension calls live: it stops as the
                    // runtime's own stops. One the runtime stopped itself keeps its own reason; its tree draws without
                    // effects either way.
                    return self.end(task.kind, reason: "Paint limit exceeded", report: report, diagnostic: (kind: "paint-limit", detail: "the decoded tree passes the app's paint limit"))
                }
            } catch {
                return self.end(task.kind, reason: "Widget core error", report: report, diagnostic: (kind: "render-internal", detail: "the extension's publish was refused: \(error.localizedDescription)"))
            }
        }
        if case .frozen = report.state {
            self.renderer?.freeze(label: self.setup.stoppedLabel)
        }
        self.state = report.state
        if report.state != .live {
            // Stopped by its runtime, or failed to start: for good, as in the app. Its extension widget goes now, and no
            // death, eviction or return on screen boots it again.
            self.ended = true
            self.closeExtensionWidget()
            for next in self.supervisor.unregister(self.key) {
                ExtensionWidgetCoreTransport.post(next, ExtensionWidgetCoreTransport.bootWake)
            }
        }
        self.lastError = report.lastError
        self.wantsFrame = report.wantsFrame
        self.resizeAnchor = report.resizeAnchor
        if !reply.commits.isEmpty {
            for commit in reply.commits {
                switch commit.area {
                case .local:
                    self.storage.local = commit.entries
                case .session:
                    self.storage.session = commit.entries
                }
            }
            // Before the snapshot is handed over, as the in-process core posts them, so they reach main ahead of the
            // snapshot's bridge calls.
            self.commitSink.post(reply.commits)
        }
        self.mirror(reply.wakes)
        diagnostics.append(contentsOf: report.diagnostics.map { (kind: $0.kind, detail: $0.detail) })
        diagnostics.append(contentsOf: refused.map { (kind: $0.kind, detail: $0.detail) })
        return self.snapshot(task.kind, report: report, diagnostics: diagnostics)
    }

    /// The widget ends on the app's side: frozen with its badge once it has a renderer, failed to start before; `pill`
    /// (the extension stopped for the session) shows the pill either way.
    private func end(_ kind: WidgetSnapshot.Kind, reason: String, report: WidgetCoreReport? = nil, diagnostic: (kind: String, detail: String)? = nil, pill: Bool = false) -> WidgetSnapshot {
        self.ended = true
        self.endedByTheApp = true
        MessageWidgetIsolationLog.log("widget \(self.key): \(pill || self.renderer == nil ? "failed to start" : "stopped"): \(reason)")
        if pill {
            self.state = .failedToStart
        } else if let renderer = self.renderer {
            renderer.freeze(label: self.setup.stoppedLabel)
            self.state = .frozen(reason)
        } else {
            self.state = .failedToStart
        }
        self.closeExtensionWidget()
        for next in self.supervisor.unregister(self.key) {
            ExtensionWidgetCoreTransport.post(next, ExtensionWidgetCoreTransport.bootWake)
        }
        var diagnostics = report?.diagnostics.map { (kind: $0.kind, detail: $0.detail) } ?? []
        diagnostics.append(diagnostic ?? (kind: "extension-error", detail: reason))
        // The calls of a task whose publish was refused are dropped with it: the widget is stopped.
        return self.snapshot(kind, report: nil, diagnostics: diagnostics)
    }

    /// `first`'s task, with what the answer task after it (`then`) changed: its state, size and calls on top.
    private static func merge(_ first: WidgetSnapshot, then next: WidgetSnapshot, as kind: WidgetSnapshot.Kind) -> WidgetSnapshot {
        return WidgetSnapshot(sequence: next.sequence, kind: kind, width: next.width, size: next.size, resizeAnchor: next.resizeAnchor, frame: first.frame,
                              needsDraw: first.needsDraw || next.needsDraw, drawRequest: first.drawRequest, state: next.state,
                              bridgeCalls: first.bridgeCalls + next.bridgeCalls, wantsFrame: next.wantsFrame, lastError: next.lastError,
                              diagnostics: first.diagnostics + next.diagnostics, bootCpuMilliseconds: first.bootCpuMilliseconds + next.bootCpuMilliseconds,
                              cpuMilliseconds: first.cpuMilliseconds + next.cpuMilliseconds, selectableText: first.selectableText,
                              exportsSelection: first.exportsSelection, press: first.press, evaluation: first.evaluation)
    }

    private func draw(request: Int) -> WidgetSnapshot {
        let frame = self.renderer.map { self.drawer.draw($0) }
        var diagnostics: [(kind: String, detail: String)] = []
        if let renderer = self.renderer, renderer.hasTree, self.drawer.needsDraw(renderer) {
            diagnostics.append((kind: "tile-draw-failed", detail: "the last frame stays at \(Int(renderer.documentSize.width))x\(Int(renderer.documentSize.height))"))
        }
        return self.snapshot(.draw, report: nil, diagnostics: diagnostics, frame: frame, drawRequest: request, wantsFrame: self.state == .live && self.wantsFrame)
    }

    private func snapshot(_ kind: WidgetSnapshot.Kind, report: WidgetCoreReport?, diagnostics: [(kind: String, detail: String)], frame: WidgetFrame? = nil, drawRequest: Int = 0, wantsFrame: Bool? = nil) -> WidgetSnapshot {
        self.sequence += 1
        let needsDraw = kind != .draw && self.renderer.map { self.drawer.needsDraw($0) } == true
        let cpu = report == nil ? 0.0 : self.measuredMilliseconds
        let claimed = report?.bootCpuMilliseconds ?? 0.0
        let bootCpu = min(claimed.isFinite ? max(0.0, claimed) : 0.0, cpu, self.bootExemptionLeft)
        self.bootExemptionLeft -= max(0.0, bootCpu)
        self.measuredMilliseconds = 0.0
        // A task that stopped the widget still carries what it did before the stop, as the in-process core's does; a task
        // the app ended carries nothing of the extension's (`end` passes no report).
        return WidgetSnapshot(sequence: self.sequence, kind: kind, width: self.width, size: self.renderer?.documentSize, resizeAnchor: self.resizeAnchor,
                              frame: frame, needsDraw: needsDraw, drawRequest: drawRequest, state: self.state,
                              bridgeCalls: report?.bridgeCalls ?? [], wantsFrame: wantsFrame ?? report?.wantsFrame ?? false, lastError: self.lastError,
                              diagnostics: diagnostics, bootCpuMilliseconds: bootCpu, cpuMilliseconds: cpu,
                              selectableText: report?.selectableText, exportsSelection: report?.exportsSelection ?? (kind == .selection),
                              press: report?.press ?? .none, evaluation: report?.evaluation)
    }

    // MARK: wakes

    /// The extension's pending wakes after a task: a new one gets a timer on main's run loop at its time, one that is
    /// gone (it ran, or the core cancelled it) loses its timer.
    private func mirror(_ wakes: [WidgetPendingWake]) {
        self.wakeLock.lock()
        let pending = Set(wakes.map(\.id))
        for (id, handle) in self.mirrored where !pending.contains(id) {
            handle.cancel()
            self.mirrored.removeValue(forKey: id)
        }
        let now = MessageWidgetCore.mediaTime()
        for wake in wakes where self.mirrored[wake.id] == nil {
            let id = wake.id
            self.mirrored[id] = self.timers.schedule(after: max(0.0, wake.at - now), key: wake.key) { [weak self] in
                self?.pendingFire?(id)
            }
        }
        self.wakeLock.unlock()
    }

    /// The extension's wake for `token`, taken with every older fired one of its key (a newer fire replaced their tasks in
    /// the handshake). Nil once it ran, or after the teardown.
    private func takeWake(key: String, token: Int) -> UInt64? {
        self.wakeLock.lock()
        defer {
            self.wakeLock.unlock()
        }
        let wake = self.fired.removeValue(forKey: token)?.wake
        self.fired = self.fired.filter { !($0.value.key == key && $0.key < token) }
        if let wake {
            self.mirrored.removeValue(forKey: wake)
        }
        return wake
    }

    private func cancelWakes() {
        self.wakeLock.lock()
        for handle in self.mirrored.values {
            handle.cancel()
        }
        self.mirrored.removeAll()
        self.fired.removeAll()
        self.wakeLock.unlock()
    }

    // MARK: the rest of the protocol

    func teardown() {
        for next in self.supervisor.unregister(self.key) {
            ExtensionWidgetCoreTransport.post(next, ExtensionWidgetCoreTransport.bootWake)
        }
        if !self.ended {
            self.closeExtensionWidget()
        } else {
            self.cancelWakes()
        }
        self.ended = true
        self.renderer = nil
    }

    func documentElementAttribute(_ name: String) -> String? {
        guard self.opened, !self.ended, case let .success(reply) = self.channel.send(.documentElementAttribute(widget: self.widget, name: name), timeout: ExtensionWidgetCoreTransport.taskTimeout) else {
            return nil
        }
        return reply.attribute
    }

    func documentImage(rect: CGRect, scale: CGFloat) -> CGImage? {
        return self.renderer?.image(rect: rect, scale: scale)
    }

    func stressStats() -> MessageWidgetStressStats? {
        guard self.opened, !self.ended, case let .success(reply) = self.channel.send(.stressStats(widget: self.widget), timeout: ExtensionWidgetCoreTransport.taskTimeout) else {
            return nil
        }
        return reply.stats
    }

    /// Tests only: the renderer's tree dump (the equality gate).
    var treeDumpForTesting: String? {
        return self.renderer?.treeDump
    }

    /// Whether the extension widget is not running now (held, evicted, its process dead).
    var isParked: Bool {
        return self.parked
    }

    /// The transport's name with the supervisor.
    var supervisorKey: UInt64 {
        return self.key
    }

    /// Tests only: the extension widget's id now.
    var extensionWidgetForTesting: UInt64 {
        return self.widget
    }

    /// Tests only: the app's renderer of the extension's tree (the equality gate paints a tile from it again).
    var rendererForTesting: WidgetTreeRenderer? {
        return self.renderer
    }
}
