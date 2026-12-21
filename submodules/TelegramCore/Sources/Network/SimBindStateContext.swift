import Foundation
import Postbox
import SwiftSignalKit
import SimBindRules
internal import TelegramApi

/// The account's SIM binding (India), as `account.simBindState` reports it.
struct SimBindState: Equatable {
    var bound: Bool
    var primary: Bool
    var weak: Bool
    var untilDate: Int32?
    var required: Bool
    /// The session is frozen: the server answers every call but a few with `401 SIM_BIND_REQUIRED`.
    var restricted: Bool
    /// The session may read but not write: the server answers some calls `403 SIM_BIND_LIMITED`, which fail as usual.
    /// Never together with `restricted`.
    var limited: Bool = false
    /// What the server asks the app to show the user about the binding (`simBindPrompt*`).
    var prompt: SimBindPromptKind? = nil
    /// When the server wants the SIM checked again (Unix time).
    var nextCheck: Int32? = nil
    /// The last `seq` of `account.reportSimStatus` the server took (Part 3's reports go on from it).
    var lastSeq: Int64? = nil
}

extension SimBindState {
    init(apiState: Api.account.SimBindState) {
        switch apiState {
        case let .simBindState(data):
            let flags = data.flags
            self.init(
                bound: (flags & (1 << 0)) != 0,
                primary: (flags & (1 << 1)) != 0,
                weak: (flags & (1 << 2)) != 0,
                untilDate: data.untilDate,
                required: (flags & (1 << 4)) != 0,
                restricted: (flags & (1 << 5)) != 0,
                limited: (flags & (1 << 6)) != 0,
                prompt: data.prompt.map(SimBindPromptKind.init(apiPrompt:)),
                nextCheck: data.nextCheck,
                lastSeq: data.lastSeq
            )
        }
    }

    /// The flags as the server sent them, for logs: nothing else of the state is logged.
    var logDescription: String {
        var flags: [String] = []
        if self.bound {
            flags.append("bound")
        }
        if self.primary {
            flags.append("primary")
        }
        if self.weak {
            flags.append("weak")
        }
        if self.untilDate != nil {
            flags.append("until_date")
        }
        if self.required {
            flags.append("required")
        }
        if self.restricted {
            flags.append("restricted")
        }
        if self.limited {
            flags.append("limited")
        }
        if let prompt = self.prompt {
            flags.append("prompt=\(prompt.rawValue)")
        }
        if self.nextCheck != nil {
            flags.append("next_check")
        }
        if self.lastSeq != nil {
            flags.append("last_seq")
        }
        return "[\(flags.joined(separator: ","))]"
    }
}

extension SimBindPromptKind {
    init(apiPrompt: Api.SimBindPrompt) {
        switch apiPrompt {
        case .simBindPromptPermission:
            self = .permission
        case .simBindPromptWarning:
            self = .warning
        case .simBindPromptBind:
            self = .bind
        }
    }
}

/// The last `updateSimBindState` `updates` carries, or nil when it carries none.
func simBindState(from updates: Api.Updates) -> SimBindState? {
    var result: SimBindState?
    for update in updates.allUpdates {
        if case let .updateSimBindState(data) = update {
            result = SimBindState(apiState: data.state)
        }
    }
    return result
}

/// How long a probe waits after a hold starts: at once, unless the hold follows a release within 60 s, when the server
/// still answers `SIM_BIND_REQUIRED` right after saying the session is not restricted: then 1 s, doubling, at most 60 s,
/// so hold, probe and release never spin.
func simBindProbeDelay(previousDelay: Double, secondsSinceRelease: Double?) -> Double {
    guard let secondsSinceRelease, secondsSinceRelease < 60.0 else {
        return 0.0
    }
    return min(60.0, max(1.0, previousDelay * 2.0))
}

/// Part 3's clocks, shortened by tests.
struct SimBindTimings {
    /// Flow B: how often `account.confirmSimBindOutbound` asks whether the SMS arrived.
    var outboundPoll: Double = 3.0
    /// Flow C: a check older than this when the nonce comes back is made again, with a new nonce.
    var nativeRecheckAfter: Double = 100.0
    /// The silent push: how long the extension waits for its report's answer.
    var pushWait: Double = 25.0
    /// The last fresh state older than this is asked for again on the foreground (with the UI on).
    var freshStateMaxAge: Double = 3600.0

    init(outboundPoll: Double = 3.0, nativeRecheckAfter: Double = 100.0, pushWait: Double = 25.0, freshStateMaxAge: Double = 3600.0) {
        self.outboundPoll = outboundPoll
        self.nativeRecheckAfter = nativeRecheckAfter
        self.pushWait = pushWait
        self.freshStateMaxAge = freshStateMaxAge
    }
}

/// SIM binding (India), the main app's side of the frozen session: it reads the account's `account.simBindState`
/// outside state sync (its own update sink, its own `account.getSimBindState` probes, never handed to the state manager,
/// whose queue the hold may stop) and releases the gate's hold (`NetworkRequestGate.releaseSimBindHold`) on a fresh state
/// without `restricted`. A state never starts a hold: only a request's `401 SIM_BIND_REQUIRED` does.
///
/// It saves every fresh state (the server's, never the debug simulation's) to the account's preferences
/// (`SavedSimBindState`), which the app reads to show the frozen screen from the first frame at launch. A saved state is
/// a cache: it never starts, keeps or lifts the hold.
///
/// It probes when a hold starts (after `simBindProbeDelay`), at start when the saved state is restricted, and while held
/// or restricted (the last state's `restricted`, the saved one's before the first) when the app comes to the
/// foreground, the session is reset, the connection comes online and (DEBUG builds) the simulated freeze is turned off;
/// a failed probe while held or restricted is tried again after 1 s, doubling, at most 60 s. At most one probe is in
/// flight.
///
/// Part 3: it also releases the gate's limited set (`releaseSimBindLimited`) on a fresh state with neither `limited` nor
/// `restricted`, probes once when a request parks as limited while the last state did not say `limited` (after
/// `simBindProbeDelay` from the last limited release, so refusals right after a release never spin), and probes on every
/// chance above while the last state is `limited` or anything waits as limited.
///
/// Both releases are called on every fresh state that ends them, held or not, so the gate can tell a late refusal (to a
/// request sent before that state) from the server's latest word (`NetworkRequestGate`'s header).
final class SimBindStateContext: NetworkEngineUpdateSink {
    private let queue = Queue()
    private weak var network: Network?
    /// Weak, as the network: the engine keeps its update sinks, so a strong one would keep a removed account's Postbox
    /// for as long as the network lives.
    private weak var postbox: Postbox?
    private let requestGate: NetworkRequestGate
    let accountPeerId: PeerId
    let timings: SimBindTimings
    /// Unix time, for what is kept across launches (the lineage's report times, the fresh state's age).
    let now: () -> Double
    /// Tells the account a report or flow is running, so the app keeps it alive in the background.
    let setReportRunning: (Bool) -> Void

    private let statePromise = ValuePromise<SimBindState?>(nil, ignoreRepeated: true)
    /// The last state the server reported (a push or a probe's answer) in this process, nil before the first.
    var state: Signal<SimBindState?, NoError> {
        return self.statePromise.get()
    }

    private let limitedEventsPipe = ValuePipe<Void>()
    /// One value each time a request parks as limited (for the app's toast).
    var limitedEvents: Signal<Void, NoError> {
        return self.limitedEventsPipe.signal()
    }

    /// The last state the server reported in this process (as it sent it, before the debug simulations), on `queue`.
    private(set) var lastFreshState: SimBindState?
    /// When `lastFreshState` came (`now()`), on `queue`.
    private(set) var lastFreshStateAt: Double?
    /// The state an earlier launch saved, read once at the start (as the server sent it), on `queue`.
    private var savedStateAtLaunch: SimBindState?
    /// What this process knows of the server's state: the last fresh one, else the saved one. On `queue`.
    var lastKnownState: SimBindState? {
        return self.lastFreshState ?? self.savedStateAtLaunch
    }

    /// The routine reports (Part 3), on `queue`.
    private(set) var reporter: SimBindReporter?
    /// Binding and verifying (Part 3), on `queue`.
    private(set) var flows: SimBindFlows?
    /// The diagnostics report (Part 4), on `queue`.
    private(set) var diagnostics: SimBindDiagnostics?
    /// What waits for the probe in flight (or the next one): `probeState`.
    private var probeWaiters: [(SimBindState?) -> Void] = []
    /// Reports and flows running, for the account's important tasks.
    private var reportRunningCount = 0

    private var probeInFlight = false
    private let probeDisposable = MetaDisposable()
    private let probeTimer = MetaDisposable()
    private var holdProbeDelay: Double = 0.0
    private var failedProbeDelay: Double = 0.0
    private var lastReleaseTimestamp: Double?
    private var limitedProbeDelay: Double = 0.0
    private var lastLimitedReleaseTimestamp: Double?
    /// A probe for a limited parking is waiting for its delay: later parkings add nothing.
    private var limitedProbeScheduled = false
    private let foregroundDisposable = MetaDisposable()
    private let connectionDisposable = MetaDisposable()
    private let savedStateDisposable = MetaDisposable()
    #if DEBUG
    private let simulationDisposable = MetaDisposable()
    /// `SimBindDebug.simulatesFreeze` as last seen, nil before the first.
    private var simulatesFreeze: Bool?
    private let limitedSimulationDisposable = MetaDisposable()
    /// `SimBindDebug.simulatesLimited` as last seen, nil before the first.
    private var simulatesLimited: Bool?
    #endif
    /// Whether the server has reported a state in this process: the saved one then no longer counts.
    private var hasFreshState = false
    /// The server's `restricted` in the last state it reported, or in the saved state before the first.
    private var lastRestricted = false
    /// The server's `limited`, the same way.
    private var lastLimited = false

    /// Whether the context asks the server on every chance: the gate is held, the session is restricted or limited, or a
    /// request waits as limited.
    private var shouldProbe: Bool {
        return self.requestGate.isSimBindHeld || self.lastRestricted || self.lastLimited || self.requestGate.hasSimBindLimitedParked
    }

    #if DEBUG
    /// The context's queue, for tests that call its queue-only members.
    var queueForTesting: Queue {
        return self.queue
    }
    #endif

    init(network: Network, postbox: Postbox, accountPeerId: PeerId, applicationInForeground: Signal<Bool, NoError>, diagnosticsForeground: Signal<Bool?, NoError>? = nil, networkType: Signal<NetworkType, NoError> = .single(.wifi), timings: SimBindTimings = SimBindTimings(), now: @escaping () -> Double = { Date().timeIntervalSince1970 }, setReportRunning: @escaping (Bool) -> Void = { _ in }) {
        self.network = network
        self.postbox = postbox
        self.requestGate = network.requestGate
        self.accountPeerId = accountPeerId
        self.timings = timings
        self.now = now
        self.setReportRunning = setReportRunning

        let queue = self.queue
        let reporter = SimBindReporter(queue: queue, context: self, network: network, postbox: postbox, accountPeerId: accountPeerId)
        self.reporter = reporter
        self.flows = SimBindFlows(queue: queue, context: self, network: network, postbox: postbox, accountPeerId: accountPeerId, timings: timings)
        let diagnostics = SimBindDiagnostics(queue: queue, context: self, network: network, postbox: postbox, applicationInForeground: diagnosticsForeground ?? (applicationInForeground |> map { Optional($0) }), networkType: networkType)
        self.diagnostics = diagnostics
        queue.async {
            reporter.start()
            diagnostics.start()
        }
        self.requestGate.setSimBindHoldStarted { [weak self] in
            queue.async {
                self?.holdStarted()
            }
        }
        self.requestGate.setSimBindLimitedParked { [weak self] in
            queue.async {
                self?.limitedParked()
            }
        }
        network.addUpdateSink(self)

        self.foregroundDisposable.set((applicationInForeground
        |> filter { $0 }
        |> deliverOn(queue)).start(next: { [weak self] _ in
            self?.probeIfNeeded(reason: "foreground")
            self?.reporter?.foreground()
        }))
        self.connectionDisposable.set((network.connectionStatus
        |> map { status -> Bool in
            if case .online = status {
                return true
            } else {
                return false
            }
        }
        |> distinctUntilChanged
        |> filter { $0 }
        |> deliverOn(queue)).start(next: { [weak self] _ in
            self?.probeIfNeeded(reason: "online")
        }))
        self.savedStateDisposable.set((savedSimBindState(postbox: postbox)
        |> take(1)
        |> deliverOn(queue)).start(next: { [weak self] saved in
            self?.savedStateLoaded(saved)
        }))
        #if DEBUG
        self.simulationDisposable.set((SimBindDebug.simulatesFreezeSignal
        |> deliverOn(queue)).start(next: { [weak self] simulatesFreeze in
            self?.simulationChanged(simulatesFreeze)
        }))
        self.limitedSimulationDisposable.set((SimBindDebug.simulatesLimitedSignal
        |> deliverOn(queue)).start(next: { [weak self] simulatesLimited in
            self?.limitedSimulationChanged(simulatesLimited)
        }))
        #endif
    }

    deinit {
        self.probeDisposable.dispose()
        self.probeTimer.dispose()
        self.foregroundDisposable.dispose()
        self.connectionDisposable.dispose()
        self.savedStateDisposable.dispose()
        #if DEBUG
        self.simulationDisposable.dispose()
        self.limitedSimulationDisposable.dispose()
        #endif
    }

    // MARK: - NetworkEngineUpdateSink

    func networkSessionDidReset(valid: NetworkSessionResetValidRequests) {
        self.queue.async { [weak self] in
            self?.probeIfNeeded(reason: "session reset")
        }
    }

    func networkSessionDidReceive(message: Any) {
        guard let updates = (message as? BoxedMessage)?.body as? Api.Updates, let state = simBindState(from: updates) else {
            return
        }
        self.queue.async { [weak self] in
            self?.apply(state, source: "push")
        }
    }

    // MARK: - Private, on queue

    private func holdStarted() {
        let now = CFAbsoluteTimeGetCurrent()
        let delay = simBindProbeDelay(previousDelay: self.holdProbeDelay, secondsSinceRelease: self.lastReleaseTimestamp.map { now - $0 })
        self.holdProbeDelay = delay
        Logger.shared.log("SimBind", "hold: probe in \(delay) s")
        self.scheduleProbe(after: delay, reason: "hold")
    }

    /// A request parked as limited: the app hears of it, and the server is asked unless its last state said `limited`
    /// (it then answers on the next chance), after the backoff from the last limited release.
    private func limitedParked() {
        self.limitedEventsPipe.putNext(())
        if self.lastLimited || self.limitedProbeScheduled || self.probeInFlight {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let delay = simBindProbeDelay(previousDelay: self.limitedProbeDelay, secondsSinceRelease: self.lastLimitedReleaseTimestamp.map { now - $0 })
        self.limitedProbeDelay = delay
        Logger.shared.log("SimBind", "limited: probe in \(delay) s")
        if delay > 0.0 {
            self.limitedProbeScheduled = true
        }
        self.scheduleProbe(after: delay, reason: "limited")
    }

    /// A launch with a saved restriction (or limitation) asks the server at once: a freeze lifted while the app was not
    /// running is otherwise never heard of (its push went nowhere).
    private func savedStateLoaded(_ saved: SimBindState?) {
        self.savedStateAtLaunch = saved
        if !self.hasFreshState, let saved {
            // What the app shows from the saved state until the server answers (an episode it opens reads
            // `cached_server_state`).
            self.diagnostics?.record(.state(SimDiagnosticStateRead(restricted: saved.restricted, limited: saved.limited, hasPrompt: saved.prompt != nil, fresh: false, userStarted: false, call: false)))
        }
        guard !self.hasFreshState, let saved, saved.restricted || saved.limited else {
            return
        }
        self.lastRestricted = saved.restricted
        self.lastLimited = saved.limited
        Logger.shared.log("SimBind", "saved state \(saved.logDescription)")
        self.probe(reason: "saved")
    }

    #if DEBUG
    /// Turning the simulation off asks the server at once while held: the hold it left is released by the server's state
    /// without waiting for the next foreground.
    private func simulationChanged(_ simulatesFreeze: Bool) {
        let previous = self.simulatesFreeze
        self.simulatesFreeze = simulatesFreeze
        if previous == true && !simulatesFreeze {
            self.probeIfNeeded(reason: "simulation off")
        }
    }

    /// Turning the limited simulation off asks the server at once while anything waits: its state releases the set.
    private func limitedSimulationChanged(_ simulatesLimited: Bool) {
        let previous = self.simulatesLimited
        self.simulatesLimited = simulatesLimited
        if previous == true && !simulatesLimited {
            self.probeIfNeeded(reason: "limited simulation off")
        }
    }
    #endif

    private func probeIfNeeded(reason: String) {
        if self.shouldProbe {
            self.probeTimer.set(nil)
            self.limitedProbeScheduled = false
            self.probe(reason: reason)
        }
    }

    private func scheduleProbe(after seconds: Double, reason: String) {
        if seconds <= 0.0 {
            self.probeTimer.set(nil)
            self.probe(reason: reason)
            return
        }
        self.probeTimer.set((Signal<Never, NoError>.complete()
        |> delay(seconds, queue: self.queue)).start(completed: { [weak self] in
            guard let self else {
                return
            }
            self.limitedProbeScheduled = false
            if self.shouldProbe {
                self.probe(reason: reason)
            }
        }))
    }

    /// Tells the account a report or flow started (`+1`) or ended (`-1`). On `queue`.
    func reportRunning(_ delta: Int) {
        let wasRunning = self.reportRunningCount > 0
        self.reportRunningCount = max(0, self.reportRunningCount + delta)
        let running = self.reportRunningCount > 0
        if running != wasRunning {
            self.setReportRunning(running)
        }
    }

    /// The silent push's report (spec M): completes when it is answered or skipped, or after `timings.pushWait`; the
    /// account counts as running a task meanwhile.
    func reportForPush() -> Signal<Never, NoError> {
        let queue = self.queue
        let pushWait = self.timings.pushWait
        return Signal { [weak self] subscriber in
            let finished = Atomic<Bool>(value: false)
            let timeout = MetaDisposable()
            let finish: () -> Void = {
                if !finished.swap(true) {
                    timeout.dispose()
                    queue.async {
                        self?.reportRunning(-1)
                    }
                    subscriber.putCompletion()
                }
            }
            queue.async {
                if finished.with({ $0 }) {
                    // Disposed before it started.
                    return
                }
                guard let self, let reporter = self.reporter else {
                    let _ = finished.swap(true)
                    subscriber.putCompletion()
                    return
                }
                self.reportRunning(+1)
                timeout.set((Signal<Never, NoError>.complete()
                |> delay(pushWait, queue: queue)).start(completed: {
                    Logger.shared.log("SimBind", "push: no answer within \(pushWait) s")
                    finish()
                }))
                reporter.push(completion: finish)
            }
            return ActionDisposable {
                finish()
            }
        }
    }

    /// The app showed the server's prompt (the sheet or the chat-list notice): the prompt's episode opens with
    /// `verify_shown`, once (Part 4).
    func promptShown() {
        self.queue.async { [weak self] in
            guard let self else {
                return
            }
            self.diagnostics?.promptShown()
        }
    }

    /// The flows' progress (Part 3).
    var flowProgress: Signal<EngineSimBindProgress, NoError> {
        return self.flows?.progress ?? .single(EngineSimBindProgress())
    }

    /// Runs `f` with the flows on `queue`.
    func withFlows(_ f: @escaping (SimBindFlows) -> Void) {
        self.queue.async { [weak self] in
            if let flows = self?.flows {
                f(flows)
            }
        }
    }

    /// The state the server reports now: one probe (or the one in flight), resolved with the state it applied (as the
    /// app sees it), or nil when it failed or carried none.
    func probeState(reason: String) -> Signal<SimBindState?, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            let finished = Atomic<Bool>(value: false)
            queue.async {
                if finished.with({ $0 }) {
                    return
                }
                guard let self else {
                    let _ = finished.swap(true)
                    subscriber.putNext(nil)
                    subscriber.putCompletion()
                    return
                }
                self.probeWaiters.append({ state in
                    if !finished.swap(true) {
                        subscriber.putNext(state)
                        subscriber.putCompletion()
                    }
                })
                self.probe(reason: reason)
            }
            return ActionDisposable {
                let _ = finished.swap(true)
            }
        }
    }

    private func resolveProbeWaiters(_ state: SimBindState?) {
        let waiters = self.probeWaiters
        self.probeWaiters = []
        for waiter in waiters {
            waiter(state)
        }
    }

    /// Asks the server for the state now, unless a probe is in flight. On `queue`.
    func probe(reason: String) {
        guard let network = self.network, !network.requestGate.closed else {
            // A gone account's request is never answered.
            self.resolveProbeWaiters(nil)
            return
        }
        if self.probeInFlight {
            return
        }
        self.probeInFlight = true
        Logger.shared.log("SimBind", "probe (\(reason))")
        let queue = self.queue
        self.probeDisposable.set((network.request(Api.functions.account.getSimBindState())
        |> deliverOn(queue)).start(next: { [weak self] updates in
            guard let self else {
                return
            }
            self.probeInFlight = false
            if let state = simBindState(from: updates) {
                self.failedProbeDelay = 0.0
                let applied = self.apply(state, source: "probe")
                self.resolveProbeWaiters(applied)
            } else {
                self.resolveProbeWaiters(nil)
                self.probeFailed(reason: "no state")
            }
        }, error: { [weak self] error in
            guard let self else {
                return
            }
            self.probeInFlight = false
            self.diagnostics?.record(.callFailed(error: error.errorDescription ?? ""))
            self.resolveProbeWaiters(nil)
            self.probeFailed(reason: "\(error.errorCode)")
        }))
    }

    private func probeFailed(reason: String) {
        if !self.shouldProbe {
            self.failedProbeDelay = 0.0
            return
        }
        let delay = min(60.0, max(1.0, self.failedProbeDelay * 2.0))
        self.failedProbeDelay = delay
        Logger.shared.log("SimBind", "probe failed (\(reason)), again in \(delay) s")
        self.scheduleProbe(after: delay, reason: "retry")
    }

    /// Applies the state an answer carries (a report's or a flow's), as a push's; nil when it carries none. On `queue`.
    func applyAnswer(_ updates: Api.Updates, source: String) -> SimBindState? {
        guard let state = simBindState(from: updates) else {
            return nil
        }
        return self.apply(state, source: source)
    }

    /// Saves and publishes a fresh state and releases what it ends. The state as the app sees it (the debug simulations
    /// laid over).
    @discardableResult
    private func apply(_ reported: SimBindState, source: String) -> SimBindState {
        self.hasFreshState = true
        self.lastRestricted = reported.restricted
        self.lastLimited = reported.limited
        self.lastFreshState = reported
        self.lastFreshStateAt = self.now()
        if let postbox = self.postbox {
            let _ = saveSimBindState(postbox: postbox, state: reported, receivedAt: Int32(Date().timeIntervalSince1970)).start()
        }
        #if DEBUG
        var state = reported
        if SimBindDebug.simulatesFreeze {
            state.restricted = true
            state.limited = false
        } else if SimBindDebug.simulatesLimited && !state.restricted {
            state.limited = true
        }
        #else
        let state = reported
        #endif
        Logger.shared.log("SimBind", "state \(state.logDescription) from \(source)")
        // Recorded before the releases and before the `defer` (which may end a flow): `userStarted` is whether a flow the
        // user started is running as the state comes.
        self.diagnostics?.record(.state(SimDiagnosticStateRead(restricted: state.restricted, limited: state.limited, hasPrompt: state.prompt != nil, fresh: true, userStarted: self.flows?.isActive ?? false, call: source == "report" || source == "flow" || source == "probe")))
        self.statePromise.set(state)
        defer {
            self.reporter?.stateApplied()
            self.flows?.stateApplied(state)
        }
        // The limited set first: while the gate is held it joins the held requests, and the hold's release then sends
        // them all in their first order. Both releases are called on every state that ends them, waiting or not: the gate
        // counts them, and a refusal to a request sent before it is late (sent again at once, the server's note of
        // 2026-12-20). The release's own bookkeeping (the timestamp the next probe backs off from, the probe's timer) is
        // only for a real one: a report's answer must not delay a real freeze's first probe.
        if !state.restricted && !state.limited {
            if self.requestGate.hasSimBindLimitedParked {
                self.lastLimitedReleaseTimestamp = CFAbsoluteTimeGetCurrent()
                self.probeTimer.set(nil)
                self.limitedProbeScheduled = false
                self.failedProbeDelay = 0.0
            }
            self.requestGate.releaseSimBindLimited()
        }
        if !state.restricted {
            if self.requestGate.isSimBindHeld {
                self.lastReleaseTimestamp = CFAbsoluteTimeGetCurrent()
                self.probeTimer.set(nil)
                self.failedProbeDelay = 0.0
            }
            self.requestGate.releaseSimBindHold()
        }
        return state
    }
}
