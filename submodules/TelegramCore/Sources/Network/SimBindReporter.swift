import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
import SimBindRules
internal import TelegramApi

/// SIM binding (India), Part 3: the main device's routine reports (spec D) and the probes the UI adds (spec E), on the
/// context's queue. Reports go whatever `sim_bind_enabled` says (the server's note of 2026-12-20); the probes only while
/// it is on.
///
/// Triggers: launch (once per process, when the conditions first hold), return to the app (`resume`), a due
/// `next_check` (`daily`: a timer at a future one; a due one found at launch, on the foreground or on a fresh state,
/// which goes before launch and resume and counts as the hour's report) and the silent push. Each asks
/// `simRoutineReportAllowed`. A report is a cached check (never iOS's prompt), a new `seq` and `account.reportSimStatus`
/// without the network's automatic flood wait; its answer's state goes to the context as a push's does.
final class SimBindReporter {
    private let queue: Queue
    private weak var context: SimBindStateContext?
    private weak var network: Network?
    private weak var postbox: Postbox?
    private let accountPeerId: PeerId

    private let inputsDisposable = MetaDisposable()
    private let reportDisposable = MetaDisposable()
    private let dueTimer = MetaDisposable()
    private var dueTimerAt: Int32?

    private var inputsReady = false
    private var switches: SimBindSwitches = .off
    private var phone: String?
    private var savedState: SimBindState?
    private var lineage = SavedSimBindLineage()

    /// A flow (Task 6) holds the lineage: routine triggers are dropped meanwhile.
    var flowRunning = false
    private(set) var reportInFlight = false
    /// `NOT_IN_SCOPE` or `MOBILE_REQUIRED` answered a report: none goes for the rest of the process.
    private var stopped = false
    private var floodWaitUntil: Int32?
    /// When a report or a flow's confirmation was last answered (Unix time): the push's one-minute floor.
    var lastAnswerAt: Int32?
    private var launchConsidered = false
    private var switchProbeDone = false
    private var foregroundCount = 0
    /// Counts sends, so that a send's end never clears a later send's `reportInFlight`.
    private var sendGeneration = 0
    private var pendingPushes: [() -> Void] = []
    /// The running report's iOS check, with what its diagnostics event is read from (taken as the check began), until
    /// the send ends (Part 4).
    private var pendingCheck: (generation: Int, check: SimDiagnosticCheck, snapshot: SimDiagnosticSnapshot)?

    init(queue: Queue, context: SimBindStateContext, network: Network, postbox: Postbox, accountPeerId: PeerId) {
        self.queue = queue
        self.context = context
        self.network = network
        self.postbox = postbox
        self.accountPeerId = accountPeerId
    }

    deinit {
        self.inputsDisposable.dispose()
        self.reportDisposable.dispose()
        self.dueTimer.dispose()
    }

    func start() {
        guard let postbox = self.postbox else {
            return
        }
        let accountPeerId = self.accountPeerId
        let phone = postbox.combinedView(keys: [.basicPeer(accountPeerId)])
        |> map { views -> String? in
            return ((views.views[.basicPeer(accountPeerId)] as? BasicPeerView)?.peer as? TelegramUser)?.phone
        }
        |> distinctUntilChanged
        let inputs = combineLatest(simBindSwitches(postbox: postbox), phone, savedSimBindState(postbox: postbox) |> take(1), simBindLineage(postbox: postbox))
        self.inputsDisposable.set((inputs
        |> deliverOn(self.queue)).start(next: { [weak self] switches, phone, savedState, lineage in
            guard let self else {
                return
            }
            let first = !self.inputsReady
            self.switches = switches
            self.phone = phone
            if first {
                self.savedState = savedState
                self.lineage = lineage
            }
            self.inputsReady = true
            self.evaluate()
            if first {
                let pushes = self.pendingPushes
                self.pendingPushes = []
                for completion in pushes {
                    self.push(completion: completion)
                }
            }
        }))
    }

    // MARK: - Triggers

    /// The app came to the foreground. The first time is the launch, not a return.
    func foreground() {
        self.foregroundCount += 1
        if self.foregroundCount == 1 || !self.inputsReady {
            return
        }
        if self.reportDueTokenIfAllowed() {
            return
        }
        if self.allowed(.resume) {
            self.send(.resume, dueToken: nil, completion: nil)
            return
        }
        guard self.switches.uiEnabled, let context = self.context, !self.reportInFlight else {
            return
        }
        let now = context.now()
        if let at = context.lastFreshStateAt, now >= at, now - at <= context.timings.freshStateMaxAge {
            return
        }
        // The last fresh state is old (or the clock went back): ask, so prompt, role and next_check are current.
        context.probe(reason: "stale")
    }

    /// A fresh state was applied: a due `next_check` or a launch whose conditions now hold may report.
    func stateApplied() {
        self.evaluate()
    }

    /// The silent push: one report, whatever the state, unless one was answered in the last minute. `completion` runs
    /// on the queue once it is answered or skipped.
    func push(completion: @escaping () -> Void) {
        if !self.inputsReady {
            self.pendingPushes.append(completion)
            return
        }
        guard self.allowed(.push) else {
            Logger.shared.log("SimBind", "push: no report")
            completion()
            return
        }
        self.send(.push, dueToken: nil, completion: completion)
    }

    // MARK: - Private

    private var currentState: SimBindState? {
        return self.context?.lastFreshState ?? self.savedState
    }

    private func nowSeconds() -> Int32 {
        guard let context = self.context else {
            return Int32(Date().timeIntervalSince1970)
        }
        return Int32(clamping: Int64(context.now()))
    }

    private func input(_ trigger: SimReportTrigger, ignoringFloor: Bool = false) -> SimRoutineInput {
        let state = self.currentState
        return SimRoutineInput(
            trigger: trigger,
            role: simDeviceRole(bound: state?.bound ?? false, primary: state?.primary ?? false),
            checkerAvailable: currentSimStatusChecker()?.isAvailable ?? false,
            hasPhoneNumber: !(self.phone ?? "").isEmpty,
            restricted: state?.restricted ?? false,
            limited: state?.limited ?? false,
            flowRunning: self.flowRunning,
            reportInFlight: self.reportInFlight,
            stopped: self.stopped,
            floodWaitUntil: self.floodWaitUntil,
            lastRoutineReportAt: ignoringFloor ? nil : self.lineage.lastRoutineReportAt,
            lastAnswerAt: self.lastAnswerAt,
            now: self.nowSeconds()
        )
    }

    private func allowed(_ trigger: SimReportTrigger) -> Bool {
        return simRoutineReportAllowed(self.input(trigger))
    }

    private func evaluate() {
        guard self.inputsReady else {
            return
        }
        var reporting = self.reportDueTokenIfAllowed()
        if !reporting && !self.launchConsidered && simRoutineReportAllowed(self.input(.launch, ignoringFloor: true)) {
            // The conditions hold for the first time in this process: the launch report, unless within the hour.
            self.launchConsidered = true
            if self.allowed(.launch) {
                self.send(.launch, dueToken: nil, completion: nil)
                reporting = true
            }
        }
        if self.switches.uiEnabled && !self.switchProbeDone {
            self.switchProbeDone = true
            if !reporting && !self.reportInFlight {
                // The switch is on for the first time in this process: learn prompt, role and next_check now.
                self.context?.probe(reason: "switch on")
            }
        }
    }

    /// Reports a due `next_check` when allowed, or arms the timer for a future one. True when a report went.
    private func reportDueTokenIfAllowed() -> Bool {
        let now = self.nowSeconds()
        switch simRoutineDue(nextCheck: self.currentState?.nextCheck, now: now, handledToken: self.lineage.handledDueToken) {
        case .none:
            self.dueTimer.set(nil)
            self.dueTimerAt = nil
            return false
        case let .at(time):
            self.armDueTimer(at: time, now: now)
            return false
        case let .now(token):
            self.dueTimer.set(nil)
            self.dueTimerAt = nil
            if self.allowed(.daily) {
                self.send(.daily, dueToken: token, completion: nil)
                return true
            }
            return false
        }
    }

    private func armDueTimer(at time: Int32, now: Int32) {
        if self.dueTimerAt == time {
            return
        }
        self.dueTimerAt = time
        let seconds = max(0.0, Double(Int64(time) - Int64(now)))
        self.dueTimer.set((Signal<Never, NoError>.complete()
        |> delay(seconds, queue: self.queue)).start(completed: { [weak self] in
            guard let self else {
                return
            }
            self.dueTimerAt = nil
            self.evaluate()
        }))
    }

    private func send(_ trigger: SimReportTrigger, dueToken: Int32?, completion: (() -> Void)?) {
        guard let context = self.context, let network = self.network, let postbox = self.postbox, let checker = currentSimStatusChecker(), let phone = self.phone, !phone.isEmpty else {
            completion?()
            return
        }
        self.reportInFlight = true
        self.sendGeneration += 1
        let generation = self.sendGeneration
        context.reportRunning(+1)
        let queue = self.queue
        let finish: () -> Void = { [weak self, weak context] in
            if let self, self.sendGeneration == generation {
                self.reportInFlight = false
            }
            context?.reportRunning(-1)
            completion?()
        }
        Logger.shared.log("SimBind", "report (\(trigger.rawValue))")
        let snapshot = context.diagnostics?.snapshot()
        let checkStart = CFAbsoluteTimeGetCurrent()
        // One chain: `deliverOn` runs at once when already on the queue, so a stage that set `reportDisposable` from
        // inside the previous stage's handler would be disposed by that stage's own `set`.
        let chain: Signal<Api.Updates?, MTRpcError> = checker.check(phoneNumber: phone, interactive: false)
        |> take(1)
        |> castError(MTRpcError.self)
        |> deliverOn(queue)
        |> mapToSignal { [weak self, weak context] observation -> Signal<Api.Updates?, MTRpcError> in
            guard let context else {
                return .single(nil)
            }
            if let self, let snapshot {
                self.pendingCheck = (generation, SimDiagnosticCheck(trigger: trigger, observation: observation, durationMs: simDiagnosticDurationMs(since: checkStart)), snapshot)
            }
            guard let report = simStatusReport(observation) else {
                // iOS threw: such a check is never reported, and takes no seq.
                Logger.shared.log("SimBind", "report: the check failed, nothing sent")
                return .single(nil)
            }
            return allocateSimBindSeq(postbox: postbox, freshLastSeq: context.lastFreshState?.lastSeq, nowMilliseconds: Int64(context.now() * 1000.0))
            |> castError(MTRpcError.self)
            |> mapToSignal { seq -> Signal<Api.Updates?, MTRpcError> in
                let status = makeInputSimStatus(report, trigger: trigger, seq: seq)
                return network.request(Api.functions.account.reportSimStatus(status: status), automaticFloodWait: false)
                |> map { updates -> Api.Updates? in
                    return updates
                }
            }
        }
        |> deliverOn(queue)
        self.reportDisposable.set(chain.start(next: { [weak self] updates in
            guard let self else {
                finish()
                return
            }
            guard let updates else {
                // Nothing sent (iOS threw).
                self.checked(dueToken: dueToken)
                self.recordCheck(self.takeCheck(generation: generation))
                finish()
                return
            }
            self.answered(trigger: trigger, dueToken: dueToken)
            finish()
            // Taken before the answer is applied, which may start another report at once; recorded after it, so that
            // it carries the answer's outcome.
            let check = self.takeCheck(generation: generation)
            // The answer's state goes to the context as a push's (which evaluates again); without one, evaluate.
            if self.context?.applyAnswer(updates, source: "report") == nil {
                self.evaluate()
            }
            self.recordCheck(check)
        }, error: { [weak self] error in
            if let self {
                self.checked(dueToken: dueToken)
                self.failed(error, trigger: trigger)
                self.recordCheck(self.takeCheck(generation: generation))
            }
            finish()
        }))
    }

    private func takeCheck(generation: Int) -> (check: SimDiagnosticCheck, snapshot: SimDiagnosticSnapshot)? {
        guard let pending = self.pendingCheck, pending.generation == generation else {
            return nil
        }
        self.pendingCheck = nil
        return (pending.check, pending.snapshot)
    }

    private func recordCheck(_ check: (check: SimDiagnosticCheck, snapshot: SimDiagnosticSnapshot)?) {
        if let check {
            self.context?.diagnostics?.record(.check(check.check), snapshot: check.snapshot)
        }
    }

    /// A due token whose check ended unanswered (iOS threw, or the report failed) is handled all the same: one check per
    /// value. A state that carries the token again must not start another check, and the answer to that very check's
    /// diagnostics event is such a state (a loop for as long as iOS throws). Launch and resume, whose floor it leaves
    /// alone, are the fallback.
    private func checked(dueToken: Int32?) {
        guard let dueToken else {
            return
        }
        self.lineage.handledDueToken = dueToken
        if let postbox = self.postbox {
            let _ = updateSimBindLineage(postbox: postbox, { lineage in
                var lineage = lineage
                lineage.handledDueToken = dueToken
                return lineage
            }).start()
        }
    }

    private func answered(trigger: SimReportTrigger, dueToken: Int32?) {
        let now = self.nowSeconds()
        self.lastAnswerAt = now
        self.lineage.lastRoutineReportAt = now
        if let dueToken {
            self.lineage.handledDueToken = dueToken
        }
        if let postbox = self.postbox {
            let _ = updateSimBindLineage(postbox: postbox, { lineage in
                var lineage = lineage
                lineage.lastRoutineReportAt = now
                if let dueToken {
                    lineage.handledDueToken = dueToken
                }
                return lineage
            }).start()
        }
        Logger.shared.log("SimBind", "report (\(trigger.rawValue)) answered")
    }

    private func failed(_ error: MTRpcError, trigger: SimReportTrigger) {
        let text: String = error.errorDescription ?? ""
        self.context?.diagnostics?.record(.callFailed(error: text))
        switch simBindErrorAction(flow: .report, error: text) {
        case let .floodWait(seconds):
            self.floodWaitUntil = self.nowSeconds() + seconds
            Logger.shared.log("SimBind", "report (\(trigger.rawValue)): flood wait \(seconds) s")
        case .notInScope, .mobileRequired:
            self.stopped = true
            Logger.shared.log("SimBind", "report (\(trigger.rawValue)): \(text), no more reports in this process")
        default:
            Logger.shared.log("SimBind", "report (\(trigger.rawValue)) failed: \(error.errorCode) \(text)")
        }
    }
}
