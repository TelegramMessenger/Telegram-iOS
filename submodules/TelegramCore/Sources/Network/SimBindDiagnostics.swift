import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import SimBindRules

/// SIM binding (India), Part 4: one diagnostics event as `account.reportSimBindDiagnostics` sends it. iOS sends what
/// it can know and nothing else: `subscriptions` is always the empty vector and `active_subscription_count` always 0
/// (the server's answer of 2026-12-18: iOS has no subscription list, and 0 is never read as "no SIM"); the Android-only
/// fields (`sim_present`, `sim_changed`, `local_bound_subscription_id`, `code_entry`, `retriever_result`,
/// `retriever_error`, `sim`) are never set. Flag bits as `inputSimBindDiagnosticEvent#ca57b6f6`.
func makeInputSimBindDiagnosticEvent(_ event: SimDiagnosticEvent) -> Api.InputSimBindDiagnosticEvent {
    var flags: Int32 = (1 << 0) | (1 << 1)
    if event.backgroundSeconds != nil {
        flags |= 1 << 2
    }
    if event.checkDurationMs != nil {
        flags |= 1 << 3
    }
    if event.reason != nil {
        flags |= 1 << 4
    }
    if event.uiEvent != nil {
        flags |= 1 << 5
    }
    if event.cachedStateAgeSeconds != nil {
        flags |= 1 << 9
    }
    if event.lastServerOutcome != nil {
        flags |= 1 << 10
    }
    if event.correlationId != nil {
        flags |= 1 << 14
    }
    return .inputSimBindDiagnosticEvent(Api.InputSimBindDiagnosticEvent.Cons_inputSimBindDiagnosticEvent(
        flags: flags,
        eventId: event.eventId,
        correlationId: event.correlationId,
        trigger: event.trigger.rawValue,
        network: event.network.rawValue,
        clientDate: event.clientDate,
        subscriptions: [],
        activeSubscriptionCount: 0,
        backgroundSeconds: event.backgroundSeconds,
        checkDurationMs: event.checkDurationMs,
        reason: event.reason?.rawValue,
        uiEvent: event.uiEvent?.rawValue,
        localBoundSubscriptionId: nil,
        codeEntry: nil,
        retrieverResult: nil,
        retrieverError: nil,
        cachedStateAgeSeconds: event.cachedStateAgeSeconds,
        lastServerOutcome: event.lastServerOutcome,
        sim: nil
    ))
}

/// A check's `check_duration_ms`, from its start (`CFAbsoluteTimeGetCurrent()`).
func simDiagnosticDurationMs(since start: Double) -> Int32 {
    return Int32(clamping: Int64(max(0.0, CFAbsoluteTimeGetCurrent() - start) * 1000.0))
}

/// What the network type reads as in an event: `other` before the first value.
private func simDiagnosticNetwork(_ type: NetworkType) -> SimDiagnosticNetwork {
    switch type {
    case .none:
        return .offline
    case .wifi:
        return .wifi
    #if os(iOS)
    case .cellular:
        return .cellular
    #endif
    }
}

/// SIM binding (India), Part 4: records what the user went through into the account's diagnostics queue and sends it
/// (`account.reportSimBindDiagnostics`, design `docs/superpowers/specs/2026-12-20-sim-binding-part4-diagnostics-design.md`).
/// The rules are `simDiagnosticsRecord` (SimBindRules); this keeps what an event is read from (the app's state, the
/// network, the time in the background, the last fresh state's age) and the one send in flight. Main app only, on the
/// context's queue.
///
/// The server's `sim_bind_diagnostics` decides: off, nothing is recorded or sent (the queue's upkeep still runs: the
/// episode, the last outcome, a sign-in marker dropped); unknown (no app configuration yet: right after a sign-in), what
/// is observed waits in memory and is applied with the switch's value once it is known, so that an episode seen
/// meanwhile is not spent silently.
///
/// The app's state is unknown until the app first sets it (`AccountApplicationInForeground.reported`): a check saved
/// before then waits for it, and a check that ran while the app was active at its start or at its end is a foreground
/// one. A prompt shown while the app is not active is recorded when it next is, if the state still has one.
final class SimBindDiagnostics {
    private let queue: Queue
    private weak var context: SimBindStateContext?
    private weak var network: Network?
    private weak var postbox: Postbox?
    private let applicationInForeground: Signal<Bool?, NoError>
    private let networkType: Signal<NetworkType, NoError>
    private let now: () -> Double

    /// At most this many observations wait for the switch or the app's state.
    private static let maxPendingObservations = 50

    /// Whether the app is in the foreground (a check's trigger reads it); nil until the app first says.
    private var appActive: Bool?
    /// When the app last went from the foreground to the background (`now()`), kept when it returns; nil in a process
    /// that has not (a cold launch has no time in the background).
    private var backgroundedAt: Double?
    /// The open episode's id, kept here as the queue is written, for the snapshots: a check's or an attempt's event keeps
    /// the episode it began in, though the answer that ends it is applied first.
    private var episodeId: String?
    private var episodeWritten = false
    /// A prompt shown while the app was not active: recorded when it next is.
    private var promptShownWaiting = false
    private var networkKind: SimDiagnosticNetwork = .other
    /// The queue's `lastFreshStateAt`, kept here as it is written, for the snapshots.
    private var lastFreshStateAt: Int32?
    /// The server's switch; nil while unknown.
    private var switchValue: Bool?
    private var switchKnown = false
    /// What is observed before the switch is known, and checks before the app's state is: applied once they are.
    private var pendingObservations: [(SimDiagnosticObservation, SimDiagnosticSnapshot)] = []
    private var sendInFlight = false

    private let switchDisposable = MetaDisposable()
    private let foregroundDisposable = MetaDisposable()
    private let networkTypeDisposable = MetaDisposable()
    private let loadDisposable = MetaDisposable()
    private let sendDisposable = MetaDisposable()
    private let floodTimer = MetaDisposable()

    init(queue: Queue, context: SimBindStateContext, network: Network, postbox: Postbox, applicationInForeground: Signal<Bool?, NoError>, networkType: Signal<NetworkType, NoError>) {
        self.queue = queue
        self.context = context
        self.network = network
        self.postbox = postbox
        self.applicationInForeground = applicationInForeground
        self.networkType = networkType
        self.now = context.now
    }

    deinit {
        self.switchDisposable.dispose()
        self.foregroundDisposable.dispose()
        self.networkTypeDisposable.dispose()
        self.loadDisposable.dispose()
        self.sendDisposable.dispose()
        self.floodTimer.dispose()
    }

    private func nowSeconds() -> Int32 {
        return Int32(clamping: Int64(self.now()))
    }

    /// On `queue`.
    func start() {
        guard let postbox = self.postbox else {
            return
        }
        self.loadDisposable.set((simBindDiagnosticsQueue(postbox: postbox)
        |> deliverOn(self.queue)).start(next: { [weak self] saved in
            guard let self else {
                return
            }
            if self.lastFreshStateAt == nil {
                self.lastFreshStateAt = saved.lastFreshStateAt
            }
            if !self.episodeWritten {
                self.episodeId = saved.episode?.id
            }
        }))
        self.networkTypeDisposable.set((self.networkType
        |> deliverOn(self.queue)).start(next: { [weak self] type in
            self?.networkKind = simDiagnosticNetwork(type)
        }))
        self.foregroundDisposable.set((self.applicationInForeground
        |> distinctUntilChanged
        |> deliverOn(self.queue)).start(next: { [weak self] active in
            self?.foregroundChanged(active)
        }))
        self.switchDisposable.set((simBindDiagnosticsSwitch(postbox: postbox)
        |> deliverOn(self.queue)).start(next: { [weak self] value in
            self?.switchChanged(value)
        }))
    }

    private func foregroundChanged(_ active: Bool?) {
        let previous = self.appActive
        self.appActive = active
        if previous == true && active == false {
            self.backgroundedAt = self.now()
        }
        if previous == nil && active != nil {
            self.replayPending()
        }
        if active == true {
            if self.promptShownWaiting {
                self.promptShownWaiting = false
                self.promptShown()
            }
            self.sendIfNeeded()
        }
    }

    private func switchChanged(_ value: Bool?) {
        let wasOn = self.switchValue == true
        self.switchValue = value
        if value != nil && !self.switchKnown {
            self.switchKnown = true
            // The first start whose switch is known: a sign-in's marker becomes its `login` event (or goes, if off), and
            // what was observed before is applied with the switch's value.
            self.record(.login)
            self.replayPending()
        }
        if value == true && !wasOn {
            self.sendIfNeeded()
        }
    }

    private func replayPending() {
        let pending = self.pendingObservations
        self.pendingObservations = []
        for (observation, snapshot) in pending {
            self.record(observation, snapshot: snapshot)
        }
    }

    /// The app showed a prompt (the sheet or the chat list's notice). Recorded while the app is active; otherwise when it
    /// next is, if the state still has a prompt: a notice chosen in the background was seen by nobody yet.
    func promptShown() {
        guard self.appActive == true else {
            self.promptShownWaiting = true
            return
        }
        self.record(.promptShown(hasPrompt: self.context?.lastKnownState?.prompt != nil))
    }

    /// What an event recorded now is read from.
    func snapshot() -> SimDiagnosticSnapshot {
        let now = self.nowSeconds()
        return SimDiagnosticSnapshot(
            clientDate: now,
            network: self.networkKind,
            appActive: self.appActive == true,
            backgroundSeconds: self.backgroundedAt.map { Int32(clamping: Int64(now) - Int64($0)) },
            cachedStateAgeSeconds: self.lastFreshStateAt.map { Int32(clamping: Int64(now) - Int64($0)) },
            episodeId: self.episodeId
        )
    }

    /// Applies one observation to the saved queue (`simDiagnosticsRecord`), then sends. `snapshot` nil: taken now.
    func record(_ observation: SimDiagnosticObservation, snapshot: SimDiagnosticSnapshot? = nil) {
        guard let postbox = self.postbox else {
            return
        }
        var snapshot = snapshot ?? self.snapshot()
        if case let .state(read) = observation, read.fresh {
            // Never back: a replayed observation is older than one already applied.
            self.lastFreshStateAt = max(self.lastFreshStateAt ?? snapshot.clientDate, snapshot.clientDate)
        }
        let isCheck: Bool
        if case .check = observation {
            isCheck = true
        } else {
            isCheck = false
        }
        if !self.switchKnown || (isCheck && self.appActive == nil) {
            if self.pendingObservations.count >= SimBindDiagnostics.maxPendingObservations {
                self.pendingObservations.removeFirst()
            }
            self.pendingObservations.append((observation, snapshot))
            return
        }
        if isCheck && self.appActive == true {
            // Active at its end: a check that began before the app's state was known (a launch's), or as the app came
            // to the foreground, ran in front of the user.
            snapshot.appActive = true
        }
        let recording: Bool
        if let switchValue = self.switchValue {
            recording = switchValue
        } else {
            switch observation {
            case .state, .callFailed:
                recording = false
            default:
                return
            }
        }
        let _ = (updateSimBindDiagnosticsQueue(postbox: postbox, { queue in
            let updated = simDiagnosticsRecord(queue, observation, snapshot: snapshot, recording: recording, newId: simDiagnosticNewId)
            // An appended event is the new last one (ids are random).
            if let event = updated.events.last, event.eventId != queue.events.last?.eventId {
                Logger.shared.log("SimBind", "diagnostics: recorded \(event.trigger.rawValue) \(event.reason?.rawValue ?? event.uiEvent?.rawValue ?? "-"), queue \(updated.events.count)")
            }
            return updated
        })
        |> deliverOn(self.queue)).start(next: { [weak self] written in
            self?.episodeWritten = true
            self?.episodeId = written.episode?.id
        }, completed: { [weak self] in
            self?.sendIfNeeded()
        })
    }

    /// Sends the next batch: the switch on, none in flight, the account not gone, no flood wait ahead.
    private func sendIfNeeded() {
        guard self.switchValue == true, !self.sendInFlight, let network = self.network, !network.requestGate.closed, let postbox = self.postbox else {
            return
        }
        self.sendInFlight = true
        self.sendDisposable.set((simBindDiagnosticsQueue(postbox: postbox)
        |> deliverOn(self.queue)).start(next: { [weak self] saved in
            guard let self else {
                return
            }
            let now = self.nowSeconds()
            let batch = simDiagnosticsBatch(saved, now: now)
            if batch.isEmpty {
                self.sendInFlight = false
                if let floodUntil = saved.floodUntil, floodUntil > now {
                    self.armFloodTimer(seconds: floodUntil - now)
                }
                return
            }
            self.send(batch, network: network)
        }))
    }

    /// The handlers hold the Postbox weakly, as the class does: a call the server never answers must not keep a removed
    /// account's store.
    private func send(_ batch: [SimDiagnosticEvent], network: Network) {
        let ids = Set(batch.map(\.eventId))
        let queue = self.queue
        self.sendDisposable.set((network.request(Api.functions.account.reportSimBindDiagnostics(events: batch.map(makeInputSimBindDiagnosticEvent)), automaticFloodWait: false)
        |> deliverOn(queue)).start(next: { [weak self] updates in
            guard let self, let postbox = self.postbox else {
                return
            }
            Logger.shared.log("SimBind", "diagnostics: sent \(batch.count)")
            // The sent events go by id first; the answer's state is then applied, whose own event is added after them.
            let removed = updateSimBindDiagnosticsQueue(postbox: postbox, { simDiagnosticsRemoving($0, ids: ids) })
            let _ = (removed |> deliverOn(queue)).start(completed: { [weak self] in
                self?.sendInFlight = false
                self?.sendIfNeeded()
            })
            let _ = self.context?.applyAnswer(updates, source: "diagnostics")
        }, error: { [weak self] error in
            guard let self, let postbox = self.postbox else {
                return
            }
            let text = error.errorDescription ?? ""
            switch simDiagnosticsSendFailure(error: text) {
            case let .floodWait(seconds):
                Logger.shared.log("SimBind", "diagnostics: flood \(seconds) s")
                let until = Int32(clamping: Int64(self.nowSeconds()) + Int64(seconds))
                let _ = (updateSimBindDiagnosticsQueue(postbox: postbox, { queue in
                    var queue = queue
                    queue.floodUntil = until
                    return queue
                })
                |> deliverOn(queue)).start(completed: { [weak self] in
                    self?.sendInFlight = false
                    self?.armFloodTimer(seconds: seconds)
                })
            case .dropBatch:
                Logger.shared.log("SimBind", "diagnostics: invalid batch dropped (\(batch.count))")
                let _ = (updateSimBindDiagnosticsQueue(postbox: postbox, { simDiagnosticsRemoving($0, ids: ids) })
                |> deliverOn(queue)).start(completed: { [weak self] in
                    self?.sendInFlight = false
                })
            case .keep:
                Logger.shared.log("SimBind", "diagnostics: error \(error.errorCode) \(text), kept")
                self.sendInFlight = false
            }
        }))
    }

    /// Sends again when the flood wait ends; a timer that fires early by the clock arms again for the rest.
    private func armFloodTimer(seconds: Int32) {
        self.floodTimer.set((Signal<Never, NoError>.complete()
        |> delay(Double(max(1, seconds)), queue: self.queue)).start(completed: { [weak self] in
            self?.sendIfNeeded()
        }))
    }
}

/// SIM binding (India), Part 4: the diagnostics step before `auth.logOut` (design I). With the server's switch on (or
/// the DEBUG override) it records a `logout` event and sends one batch of the oldest 20 (which holds it), unless a flood
/// wait lasts; the answer and any error are ignored. The whole step ends within `timeout` whatever happens, and never
/// fails: it can only delay the logout, never change it. Switch off or unknown: it completes at once.
func simBindDiagnosticsBeforeLogout(postbox: Postbox, network: Network, timeout: Double = 5.0, networkType: Signal<NetworkType, NoError> = currentNetworkType(), now: @escaping () -> Double = { Date().timeIntervalSince1970 }) -> Signal<Never, NoError> {
    // The network type only labels the event: waited for briefly, `other` without it.
    let kind: Signal<SimDiagnosticNetwork, NoError> = networkType
    |> take(1)
    |> map(simDiagnosticNetwork)
    |> SwiftSignalKit.timeout(0.5, queue: Queue.concurrentDefaultQueue(), alternate: .single(.other))
    let step: Signal<Never, NoError> = combineLatest(simBindDiagnosticsSwitch(postbox: postbox) |> take(1), kind)
    |> take(1)
    |> mapToSignal { value, kind -> Signal<Never, NoError> in
        guard value == true else {
            Logger.shared.log("SimBind", "diagnostics: logout attempt skipped")
            return .complete()
        }
        let nowSeconds = Int32(clamping: Int64(now()))
        return updateSimBindDiagnosticsQueue(postbox: postbox, { queue in
            let snapshot = SimDiagnosticSnapshot(clientDate: nowSeconds, network: kind, appActive: true, backgroundSeconds: nil, cachedStateAgeSeconds: queue.lastFreshStateAt.map { Int32(clamping: Int64(nowSeconds) - Int64($0)) })
            return simDiagnosticsRecord(queue, .logout, snapshot: snapshot, recording: true, newId: simDiagnosticNewId)
        })
        |> mapToSignal { queue -> Signal<Never, NoError> in
            let batch = simDiagnosticsBatch(queue, now: nowSeconds)
            if batch.isEmpty {
                Logger.shared.log("SimBind", "diagnostics: logout attempt skipped (flood wait)")
                return .complete()
            }
            return network.request(Api.functions.account.reportSimBindDiagnostics(events: batch.map(makeInputSimBindDiagnosticEvent)), automaticFloodWait: false)
            |> ignoreValues
            |> `catch` { _ -> Signal<Never, NoError> in
                return .complete()
            }
            |> afterCompleted {
                Logger.shared.log("SimBind", "diagnostics: logout attempt sent")
            }
        }
    }
    return step
    |> SwiftSignalKit.timeout(timeout, queue: Queue.concurrentDefaultQueue(), alternate: Signal<Never, NoError>.complete() |> afterCompleted {
        Logger.shared.log("SimBind", "diagnostics: logout attempt timed out")
    })
}

/// `auth.logOut` as a logged-out account's cleanup sends it (an error reads as nil), after the diagnostics step when
/// `runsSimBindDiagnostics` (the main app only).
func simBindLogOut(postbox: Postbox, network: Network, runsSimBindDiagnostics: Bool, diagnosticsTimeout: Double = 5.0, networkType: Signal<NetworkType, NoError> = currentNetworkType()) -> Signal<Api.auth.LoggedOut?, NoError> {
    let logOut: Signal<Api.auth.LoggedOut?, NoError> = network.request(Api.functions.auth.logOut())
    |> map(Optional.init)
    |> `catch` { _ -> Signal<Api.auth.LoggedOut?, NoError> in
        return .single(nil)
    }
    guard runsSimBindDiagnostics else {
        return logOut
    }
    return (simBindDiagnosticsBeforeLogout(postbox: postbox, network: network, timeout: diagnosticsTimeout, networkType: networkType)
    |> map { _ -> Api.auth.LoggedOut? in })
    |> then(logOut)
}
